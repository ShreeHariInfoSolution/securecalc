import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/core/utils/app_toast.dart';
import 'package:securecalc/src/core/utils/media_compression_service.dart';

import '../entities/chat_message.dart';
import '../utils/chat_link_parser.dart';
import '../utils/forward_marker.dart';
import 'attachment_cache_service.dart';
import 'attachment_upload_service.dart';
import 'e2e_crypto_service.dart';
import 'local_chat_storage.dart';
import 'outgoing_message_queue_service.dart';
import 'server_api_service.dart';
import 'server_chat_manager.dart';
import '../../../subscription/domain/services/ad_manager_service.dart';

typedef _Up = ({
  String path,
  String? serverId,
  DateTime? serverTs,
  bool isDelivered,
  bool isRead,
  bool allDelivered,
  DateTime? deliveredAt,
  DateTime? readAt,
});

Uint8List _encryptInIsolate((Uint8List, String) a) =>
    E2eCryptoService.instance.encryptFileBytes(a.$1, a.$2);

enum OutgoingEventType { sent, failed, discarded, retrying }

class OutgoingEvent {
  final OutgoingEventType type;
  final String chatId, localId;
  final ChatMessage? message;
  const OutgoingEvent(this.type, this.chatId, this.localId, [this.message]);
}

class OutgoingJob {
  final String localId, chatId, peerName, fileName, fileType, messageText, secretKey;
  final int? peerUserId, replyToId;
  final File file; // permanent staged copy, never deleted
  final DateTime localTimestamp;
  final bool isHd;
  final String? bundleId;
  int attempt = 0;
  bool autoRetryOnReconnect;
  OutgoingJob({
    required this.localId,
    required this.chatId,
    required this.peerName,
    required this.fileName,
    required this.fileType,
    required this.messageText,
    required this.secretKey,
    required this.file,
    required this.localTimestamp,
    this.peerUserId,
    this.replyToId,
    this.isHd = false,
    this.bundleId,
    this.autoRetryOnReconnect = false,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'localId': localId,
        'chatId': chatId,
        'peerName': peerName,
        'peerUserId': peerUserId,
        'fileName': fileName,
        'fileType': fileType,
        'messageText': messageText,
        'secretKey': secretKey,
        'filePath': file.path,
        'localTimestampMs': localTimestamp.millisecondsSinceEpoch,
        'replyToId': replyToId,
        'isHd': isHd,
        'bundleId': bundleId,
        'autoRetryOnReconnect': autoRetryOnReconnect,
      };

  static OutgoingJob? fromJson(Map<String, dynamic> json) {
    final localId = json['localId']?.toString() ?? '';
    final chatId = json['chatId']?.toString() ?? '';
    final filePath = json['filePath']?.toString() ?? '';
    if (localId.isEmpty || chatId.isEmpty || filePath.isEmpty) return null;
    return OutgoingJob(
      localId: localId,
      chatId: chatId,
      peerName: json['peerName']?.toString() ?? 'Chat',
      peerUserId: int.tryParse(json['peerUserId']?.toString() ?? ''),
      fileName: json['fileName']?.toString() ?? 'attachment',
      fileType: json['fileType']?.toString() ?? 'application/octet-stream',
      messageText: json['messageText']?.toString() ?? '',
      secretKey: json['secretKey']?.toString() ?? 'chat_key_$chatId',
      file: File(filePath),
      localTimestamp: DateTime.fromMillisecondsSinceEpoch(
        (json['localTimestampMs'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      ),
      replyToId: int.tryParse(json['replyToId']?.toString() ?? ''),
      isHd: json['isHd'] == true,
      bundleId: json['bundleId']?.toString(),
      autoRetryOnReconnect: json['autoRetryOnReconnect'] == true,
    );
  }
}

class OutgoingAttachmentManager {
  OutgoingAttachmentManager._();
  static final instance = OutgoingAttachmentManager._();
  static const _stall = Duration(seconds: 35);
  static const _baseQueueKey = 'PREF_OUTGOING_ATTACHMENT_QUEUE';

  final _jobs = <String, OutgoingJob>{};
  final _active = <String>{}; // queued or running
  final _localToReal = <String, String>{};
  final _queue = <String>[];
  String? _current;
  bool _running = false;
  SharedPreferences? _prefs;
  int? _accountId;
  int _accountEpoch = 0;
  DateTime? _lastOfflineToastAt;

  final _events = StreamController<OutgoingEvent>.broadcast();
  Stream<OutgoingEvent> get events => _events.stream;

  String get _queueKey =>
      _accountId == null ? _baseQueueKey : '${_baseQueueKey}_ACCOUNT_$_accountId';

  bool isActive(String id) => _active.contains(id);
  String? realIdFor(String id) => _localToReal[id];

  Future<void> initForAccount(int? accountId) async {
    _prefs ??= await SharedPreferences.getInstance();
    if (_accountId != accountId) {
      _accountId = accountId;
      _accountEpoch++;
      _jobs.clear();
      _active.clear();
      _queue.clear();
    }

    final epoch = _accountEpoch;
    final raw = _prefs?.getString(_queueKey);
    if (raw == null || raw.isEmpty) return;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final item in decoded) {
        if (item is! Map) continue;
        final job = OutgoingJob.fromJson(Map<String, dynamic>.from(item));
        if (job == null) continue;
        if (!job.file.existsSync()) continue;
        _jobs[job.localId] = job;
        _register(job.localId);
        AttachmentUploadService.instance.markFailed(
          job.localId,
          job.autoRetryOnReconnect
              ? 'Waiting for internet connection'
              : 'Upload interrupted',
        );
        unawaited(
          LocalChatStorage.instance.updateLocalMessageStatus(
            job.chatId,
            job.localId,
            'failed',
          ),
        );
      }
      if (epoch == _accountEpoch &&
          _jobs.values.any((j) => j.autoRetryOnReconnect)) {
        final online =
            await OutgoingMessageQueueService.instance.checkReachability();
        if (online && epoch == _accountEpoch) {
          await retryNetworkFailedJobs();
        }
      }
    } catch (e) {
      debugPrint('[OUTGOING] Restore attachment queue failed: $e');
    }
  }

  Future<void> clearForLogout() async {
    _accountEpoch++;
    for (final j in _jobs.values) {
      j.attempt++;
    }
    _jobs.clear();
    _active.clear();
    _queue.clear();
    _current = null;
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.remove(_queueKey);
    _accountId = null;
  }

  void enqueue(OutgoingJob j) {
    AdManagerService.instance.recordMessageSent();
    _jobs[j.localId] = j;
    _register(j.localId);
    AttachmentUploadService.instance.resetForRetry(j.localId);
    unawaited(_persistJobs());
    _push(j.localId);
  }

  /// For uploads left over from a killed app: show Retry/Delete, don't run until online/retried.
  void adopt(OutgoingJob j) {
    if (_active.contains(j.localId) || _jobs.containsKey(j.localId)) return;
    _jobs[j.localId] = j;
    _register(j.localId);
    AttachmentUploadService.instance.markFailed(j.localId, 'Upload interrupted');
    unawaited(_persistJobs());
  }

  void _register(String id) => AttachmentUploadService.instance.registerActions(
        id,
        onRetry: () => retry(id),
        onDiscard: () => discard(id),
      );

  void retry(String id) {
    final j = _jobs[id];
    if (j == null || !j.file.existsSync()) {
      AppToast.show('The original file is no longer available.', isError: true);
      return;
    }
    if (_active.contains(id)) return;
    j.autoRetryOnReconnect = false;
    AttachmentUploadService.instance.resetForRetry(id);
    unawaited(
      LocalChatStorage.instance.updateLocalMessageStatus(
        j.chatId,
        id,
        'sending',
      ),
    );
    _events.add(OutgoingEvent(OutgoingEventType.retrying, j.chatId, id));
    _push(id);
  }

  /// Auto-retries attachments that failed due to offline/timeout once connectivity returns.
  Future<void> retryNetworkFailedJobs() async {
    final candidates = _jobs.values
        .where(
          (j) =>
              j.autoRetryOnReconnect &&
              !_active.contains(j.localId) &&
              j.file.existsSync(),
        )
        .toList();
    if (candidates.isEmpty) return;

    final online =
        await OutgoingMessageQueueService.instance.checkReachability();
    if (!online) return;

    for (final j in candidates) {
      retry(j.localId);
    }
  }

  Future<void> discard(String id) async {
    final svc = AttachmentUploadService.instance;
    final j = _jobs.remove(id);
    j?.attempt++; // orphan any in-flight work
    _queue.remove(id);
    _active.remove(id);
    svc.cancelUpload(id);
    if (_current == id) {
      unawaited(MediaCompressionService.instance.cancelVideoCompression());
    }
    svc.clearActions(id);
    await _persistJobs();
    if (j != null) {
      await LocalChatStorage.instance.deleteLocalMessage(j.chatId, id);
      _events.add(OutgoingEvent(OutgoingEventType.discarded, j.chatId, id));
    }
  }

  void _push(String id) {
    _active.add(id);
    _queue.add(id);
    _pump();
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    while (_queue.isNotEmpty) {
      final id = _queue.removeAt(0);
      final j = _jobs[id];
      if (j == null) {
        _active.remove(id);
        continue;
      }
      _current = id;
      try {
        await _run(j);
      } catch (e) {
        debugPrint('[OUTGOING] $e');
      }
      _current = null;
      _active.remove(id);
    }
    _running = false;
  }

  Future<void> _run(OutgoingJob j) async {
    final svc = AttachmentUploadService.instance;
    if (svc.isCancelled(j.localId)) return;
    final attempt = ++j.attempt;
    bool stale() => j.attempt != attempt || svc.isCancelled(j.localId);

    final online =
        await OutgoingMessageQueueService.instance.checkReachability();
    if (stale()) return;
    if (!online) {
      j.autoRetryOnReconnect = true;
      await _persistJobs();
      svc.markFailed(j.localId, 'No internet connection');
      await LocalChatStorage.instance.updateLocalMessageStatus(
        j.chatId,
        j.localId,
        'failed',
      );
      _events.add(OutgoingEvent(OutgoingEventType.failed, j.chatId, j.localId));
      OutgoingMessageQueueService.instance.onConnectivityChanged(
        isLikelyOnline: false,
      );
      final now = DateTime.now();
      if (_lastOfflineToastAt == null ||
          now.difference(_lastOfflineToastAt!).inSeconds >= 3) {
        _lastOfflineToastAt = now;
        AppToast.show(
          'No internet connection. Attachments will send when online.',
          isError: true,
        );
      }
      return;
    }

    final stalled = Completer<_Up>()..future.ignore();
    Timer? dog;
    void kick() {
      dog?.cancel();
      dog = Timer(_stall, () {
        if (!stalled.isCompleted) {
          stalled.completeError(TimeoutException('Upload timed out'));
        }
      });
    }

    final notifier = svc.getProgressNotifier(j.localId);
    void onNotify() {
      if (notifier.value.isFailed && !stalled.isCompleted) {
        stalled.completeError(StateError('cancelled'));
      }
    }

    notifier.addListener(onNotify);
    kick();
    var sentAll = false;

    Future<_Up> upload() async {
      var send = j.file;
      int? mediaW;
      int? mediaH;
      final ticker = Timer.periodic(const Duration(seconds: 10), (_) => kick());
      late final Uint8List enc;
      try {
        final mc = MediaCompressionService.instance;
        if (mc.isImage(send.path) || mc.isVideo(send.path)) {
          send = await mc.compressMedia(
            send,
            isHd: j.isHd,
            onProgress: (_) => kick(),
          );
        }
        if (mc.isImage(send.path)) {
          try {
            final buf = await ui.ImmutableBuffer.fromFilePath(send.path);
            final desc = await ui.ImageDescriptor.encoded(buf);
            if (desc.width > 0 && desc.height > 0) {
              mediaW = desc.width;
              mediaH = desc.height;
            }
            desc.dispose();
            buf.dispose();
          } catch (_) {}
        }
        if (stale()) throw StateError('cancelled');
        svc.updateProgress(j.localId, 0, await send.length());
        final raw = await send.readAsBytes();
        enc = await compute(_encryptInIsolate, (raw, j.secretKey));
        if (stale()) throw StateError('cancelled');
      } finally {
        ticker.cancel();
      }
      kick();

      final tmpDir = await getTemporaryDirectory();
      final tmp = File(
        '${tmpDir.path}${Platform.pathSeparator}enc_${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await tmp.writeAsBytes(enc, flush: true);

      void onProgress(int s, int t) {
        kick();
        if (t > 0 && s >= t) sentAll = true;
        if (!stale()) svc.updateProgress(j.localId, s, t);
      }

      final linksPayload = ChatLinkParser.buildEncryptedLinksPayload(
        j.messageText,
        j.secretKey,
        encryptFn: (u, k) => E2eCryptoService.instance.encryptText(u, k),
      );

      try {
        try {
          final sm = await ServerApiService.instance.sendMessageREST(
            chatId: int.tryParse(j.chatId) ?? 0,
            message: E2eCryptoService.instance.encryptText(
              encodeMessageMarkers(
                j.messageText,
                bundleId: j.bundleId,
                mediaWidth: mediaW,
                mediaHeight: mediaH,
              ),
              j.secretKey,
            ),
            file: tmp,
            fileName: j.fileName,
            fileType: j.fileType,
            replyToId: j.replyToId,
            clientId: j.localId,
            links: linksPayload.isNotEmpty ? linksPayload : null,
            onProgress: onProgress,
          );
          final isGroup = LocalChatStorage.instance
                  .getConversationSync(j.chatId)
                  ?.isGroup ??
              false;
          final allDeliv = isGroup
              ? (sm.allDelivered ?? (sm.isRead || sm.isDelivered))
              : (sm.allDelivered ?? true);
          return (
            path: sm.filePath ?? '',
            serverId: sm.id.toString(),
            serverTs: DateTime.tryParse(sm.createdAt)?.toLocal(),
            isDelivered: sm.isRead || (sm.isDelivered && allDeliv),
            isRead: sm.isRead,
            allDelivered: allDeliv,
            deliveredAt: DateTime.tryParse(sm.deliveredAt ?? '')?.toLocal(),
            readAt: DateTime.tryParse(sm.readAt ?? '')?.toLocal(),
          );
        } catch (e) {
          // never fall back once all bytes were sent: the server may already have the message
          if (stale() || e is TimeoutException || e is SocketException || sentAll) {
            rethrow;
          }
          final uploaded = await ServerApiService.instance.uploadFile(
            tmp,
            filename: j.fileName,
            onProgress: onProgress,
          );
          if (uploaded == null || uploaded.isEmpty) {
            throw Exception('The file could not be uploaded.');
          }
          final fb = await ServerChatManager.instance.sendMessage(
            chatId: j.chatId,
            peerName: j.peerName,
            text: j.messageText,
            filePath: uploaded,
            fileName: j.fileName,
            fileType: j.fileType,
            peerUserId: j.peerUserId,
            replyToId: j.replyToId,
            clientId: j.localId,
            bundleId: j.bundleId,
          );
          if (fb == null) throw Exception('The file message could not be sent.');
          return (
            path: uploaded,
            serverId: fb.id,
            serverTs: fb.timestamp,
            isDelivered: fb.isDelivered,
            isRead: fb.isRead,
            allDelivered: fb.allDelivered,
            deliveredAt: fb.deliveredAt,
            readAt: fb.readAt,
          );
        }
      } finally {
        try {
          await tmp.delete();
        } catch (_) {}
        if (send.path != j.file.path) {
          try {
            await send.delete();
          } catch (_) {}
        }
      }
    }

    try {
      final fut = upload()..ignore();
      final r = await Future.any<_Up>([fut, stalled.future]);
      if (j.attempt != attempt) return;
      if (r.path.isEmpty) {
        throw Exception('The file could not be sent. Please try again.');
      }

      svc.markCompleted(j.localId);
      final realId =
          (r.serverId?.isNotEmpty ?? false) ? r.serverId! : j.localId;

      // The staged file is permanent, so this mapping never goes stale.
      AttachmentCacheService.instance.updateCache(r.path, j.file.path);

      final sent = ChatMessage(
        id: realId,
        senderId: 'user',
        content: j.messageText,
        timestamp: r.serverTs ?? j.localTimestamp,
        type: j.fileType,
        mediaUrl: r.path,
        fileName: j.fileName,
        isDelivered: r.isDelivered,
        isRead: r.isRead,
        allDelivered: r.allDelivered,
        deliveredAt: r.deliveredAt,
        readAt: r.readAt,
        clientId: j.localId,
        status: r.isRead
            ? 'read'
            : (r.isDelivered ? 'delivered' : 'sent'),
        replyToId: j.replyToId,
        bundleId: j.bundleId,
      );
      await LocalChatStorage.instance.saveMessage(
        deviceId: j.chatId,
        peerName: j.peerName,
        message: sent,
        peerUserId: j.peerUserId,
      );

      _localToReal[j.localId] = realId;
      _jobs.remove(j.localId);
      svc.clearActions(j.localId);
      await _persistJobs();
      _events.add(
        OutgoingEvent(OutgoingEventType.sent, j.chatId, j.localId, sent),
      );
    } catch (error) {
      debugPrint('[OUTGOING] upload error: $error');
      if (j.attempt != attempt) return; // discarded or superseded
      final userCancelled = svc.isCancelled(j.localId);
      final lower = error.toString().toLowerCase();
      final timedOut = error is TimeoutException || lower.contains('timed out');
      final isOffline = error is SocketException ||
          lower.contains('socketexception') ||
          lower.contains('failed host lookup') ||
          lower.contains('no internet');

      j.autoRetryOnReconnect = !userCancelled && (timedOut || isOffline);
      await _persistJobs();

      final errLabel = isOffline
          ? 'No internet connection'
          : (timedOut ? 'Upload timed out' : error.toString());
      svc.markFailed(j.localId, errLabel);
      await LocalChatStorage.instance.updateLocalMessageStatus(
        j.chatId,
        j.localId,
        'failed',
      );
      _events.add(OutgoingEvent(OutgoingEventType.failed, j.chatId, j.localId));
      if (!userCancelled) {
        if (isOffline) {
          OutgoingMessageQueueService.instance.onConnectivityChanged(
            isLikelyOnline: false,
          );
        }
        AppToast.show(
          isOffline
              ? 'No internet connection. ${j.fileName} queued.'
              : (timedOut
                  ? 'Upload timed out. Tap Retry.'
                  : 'Failed to send ${j.fileName}. Tap Retry.'),
          isError: true,
        );
      }
    } finally {
      dog?.cancel();
      notifier.removeListener(onNotify);
    }
  }

  Future<void> _persistJobs() async {
    final epoch = _accountEpoch;
    _prefs ??= await SharedPreferences.getInstance();
    if (epoch != _accountEpoch) return;
    final list = _jobs.values.map((j) => j.toJson()).toList();
    await _prefs?.setString(_queueKey, jsonEncode(list));
  }
}
