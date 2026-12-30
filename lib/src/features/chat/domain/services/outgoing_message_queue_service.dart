import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/constants/api_constants.dart';
import '../../../subscription/domain/services/ad_manager_service.dart';
import '../entities/chat_message.dart';
import 'local_chat_storage.dart';
import 'outgoing_attachment_manager.dart';
import 'server_chat_manager.dart';
import 'socket_chat_service.dart';

enum OutgoingMessageEventType { queued, retrying, sent, failed, discarded }

class OutgoingMessageEvent {
  final OutgoingMessageEventType type;
  final String chatId;
  final String localId;
  final ChatMessage? message;
  final String? errorMessage;
  final bool isNetworkError;

  const OutgoingMessageEvent({
    required this.type,
    required this.chatId,
    required this.localId,
    this.message,
    this.errorMessage,
    this.isNetworkError = false,
  });
}

class QueuedOutgoingMessage {
  final String localId;
  final String chatId;
  final String peerName;
  final int? peerUserId;
  final String text;
  final String? filePath;
  final String? fileName;
  final String? fileType;
  final int? replyToId;
  final bool forwarded;
  final int localTimestampMs;
  String status; // 'queued', 'sending', 'failed'
  String? errorMessage;
  bool autoRetryOnReconnect;
  int retryCount;
  int lastAttemptMs;

  QueuedOutgoingMessage({
    required this.localId,
    required this.chatId,
    required this.peerName,
    this.peerUserId,
    required this.text,
    this.filePath,
    this.fileName,
    this.fileType,
    this.replyToId,
    this.forwarded = false,
    required this.localTimestampMs,
    this.status = 'queued',
    this.errorMessage,
    this.autoRetryOnReconnect = true,
    this.retryCount = 0,
    this.lastAttemptMs = 0,
  });

  ChatMessage toLocalChatMessage() {
    final effectiveType = (fileType != null && fileType!.isNotEmpty)
        ? fileType!
        : 'text';
    return ChatMessage(
      id: localId,
      senderId: 'user',
      content: text,
      timestamp: DateTime.fromMillisecondsSinceEpoch(localTimestampMs),
      type: effectiveType,
      mediaUrl: filePath,
      fileName: fileName,
      isRead: false,
      isDelivered: false,
      status: status == 'failed' ? 'failed' : 'sending',
      clientId: localId,
      replyToId: replyToId,
      isForwarded: forwarded,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'localId': localId,
        'chatId': chatId,
        'peerName': peerName,
        'peerUserId': peerUserId,
        'text': text,
        'filePath': filePath,
        'fileName': fileName,
        'fileType': fileType,
        'replyToId': replyToId,
        'forwarded': forwarded,
        'localTimestampMs': localTimestampMs,
        'status': status,
        'errorMessage': errorMessage,
        'autoRetryOnReconnect': autoRetryOnReconnect,
        'retryCount': retryCount,
        'lastAttemptMs': lastAttemptMs,
      };

  factory QueuedOutgoingMessage.fromJson(Map<String, dynamic> json) {
    return QueuedOutgoingMessage(
      localId: json['localId']?.toString() ?? '',
      chatId: json['chatId']?.toString() ?? '',
      peerName: json['peerName']?.toString() ?? 'Chat',
      peerUserId: int.tryParse(json['peerUserId']?.toString() ?? ''),
      text: json['text']?.toString() ?? '',
      filePath: json['filePath']?.toString(),
      fileName: json['fileName']?.toString(),
      fileType: json['fileType']?.toString(),
      replyToId: int.tryParse(json['replyToId']?.toString() ?? ''),
      forwarded: json['forwarded'] == true,
      localTimestampMs: (json['localTimestampMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
      status: json['status']?.toString() ?? 'failed',
      errorMessage: json['errorMessage']?.toString(),
      autoRetryOnReconnect: json['autoRetryOnReconnect'] != false,
      retryCount: (json['retryCount'] as num?)?.toInt() ?? 0,
      lastAttemptMs: (json['lastAttemptMs'] as num?)?.toInt() ?? 0,
    );
  }
}

typedef OutgoingSendExecutor = Future<SendMessageResult> Function(
  QueuedOutgoingMessage item,
);

/// Persistent FIFO queue for outgoing text, sticker, and GIF messages.
///
/// Guarantees:
/// - Messages never appear stuck on a single `✓` sent tick before server REST confirmation.
/// - Offline / slow-network failures persist across restarts and show a clear error + Resend UI.
/// - When connectivity recovers, queued messages flush automatically in the background in FIFO order
///   and update timestamps/IDs/ticks from the API response.
class OutgoingMessageQueueService {
  OutgoingMessageQueueService._();

  static final OutgoingMessageQueueService instance =
      OutgoingMessageQueueService._();

  static const String _baseQueueKey = 'PREF_OUTGOING_MSG_QUEUE';
  static const Duration _offlinePollInterval = Duration(seconds: 4);
  static const Duration _slowRecoveryInterval = Duration(seconds: 20);

  final ValueNotifier<bool> isOnlineNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<int> pendingCountNotifier = ValueNotifier<int>(0);

  final StreamController<OutgoingMessageEvent> _events =
      StreamController<OutgoingMessageEvent>.broadcast();
  Stream<OutgoingMessageEvent> get events => _events.stream;

  final List<QueuedOutgoingMessage> _items = <QueuedOutgoingMessage>[];
  SharedPreferences? _prefs;
  int? _accountId;
  int _accountEpoch = 0;
  bool _pumping = false;
  bool _flushing = false;
  Timer? _reachabilityTimer;
  int _seq = 0;

  /// Injectable hooks for deterministic unit testing.
  @visibleForTesting
  Future<bool> Function()? reachabilityProbe;

  @visibleForTesting
  OutgoingSendExecutor? sendExecutor;

  @visibleForTesting
  bool autoFlushAttachments = true;

  @visibleForTesting
  bool enableReachabilityTimer = true;

  String get _queueKey =>
      _accountId == null ? _baseQueueKey : '${_baseQueueKey}_ACCOUNT_$_accountId';

  List<QueuedOutgoingMessage> itemsForChat(String chatId) =>
      _items.where((item) => item.chatId == chatId).toList(growable: false);

  String? errorForMessage(String localId) {
    for (final item in _items) {
      if (item.localId == localId) return item.errorMessage;
    }
    return null;
  }

  bool hasPendingForChat(String chatId) =>
      _items.any((item) => item.chatId == chatId);

  Future<void> initForAccount(int? accountId) async {
    _prefs ??= await SharedPreferences.getInstance();
    final switchedAccount = _accountId != accountId;
    if (switchedAccount) {
      _accountId = accountId;
      _accountEpoch++;
      _items.clear();
      _reachabilityTimer?.cancel();
      _reachabilityTimer = null;
    }

    final epoch = _accountEpoch;
    final raw = _prefs?.getString(_queueKey);
    _items.clear();

    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final entry in decoded) {
            if (entry is Map) {
              final item = QueuedOutgoingMessage.fromJson(
                Map<String, dynamic>.from(entry),
              );
              if (item.localId.isEmpty || item.chatId.isEmpty) continue;
              // Any item left 'sending' when the app closed is not confirmed sent.
              if (item.status == 'sending') {
                item.status = 'failed';
                item.errorMessage ??= 'Message not sent';
                item.autoRetryOnReconnect = true;
              }
              _items.add(item);
            }
          }
        }
      } catch (e) {
        debugPrint('[MSG QUEUE] Failed to restore queue: $e');
      }
    }

    if (epoch != _accountEpoch) return;
    _publishPendingCount();

    // Ensure LocalChatStorage reflects restored failed/queued items.
    for (final item in List<QueuedOutgoingMessage>.of(_items)) {
      unawaited(
        LocalChatStorage.instance.updateLocalMessageStatus(
          item.chatId,
          item.localId,
          item.status == 'failed' ? 'failed' : 'sending',
        ),
      );
    }

    if (_items.isNotEmpty) {
      final online = await checkReachability();
      if (epoch != _accountEpoch) return;
      if (online) {
        unawaited(flushQueue());
      } else {
        _scheduleReachabilityMonitor();
      }
    }
  }

  Future<void> clearForLogout() async {
    _accountEpoch++;
    _reachabilityTimer?.cancel();
    _reachabilityTimer = null;
    _items.clear();
    _publishPendingCount();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.remove(_queueKey);
    _accountId = null;
  }

  @visibleForTesting
  Future<void> resetForTesting({int? accountId}) async {
    _accountEpoch++;
    _reachabilityTimer?.cancel();
    _reachabilityTimer = null;
    _items.clear();
    _pumping = false;
    _flushing = false;
    isOnlineNotifier.value = true;
    _accountId = accountId;
    _publishPendingCount();
    _prefs = await SharedPreferences.getInstance();
    await _prefs?.remove(_queueKey);
  }

  Future<bool> checkReachability() async {
    final wasOnline = isOnlineNotifier.value;
    bool online;
    if (reachabilityProbe != null) {
      try {
        online = await reachabilityProbe!();
      } catch (_) {
        online = false;
      }
    } else {
      online = await _defaultReachabilityProbe();
    }

    isOnlineNotifier.value = online;
    if (!wasOnline && online) {
      debugPrint('[MSG QUEUE] Reachability restored (offline -> online).');
      if (autoFlushAttachments) {
        unawaited(OutgoingAttachmentManager.instance.retryNetworkFailedJobs());
      }
      if (_items.isNotEmpty) {
        unawaited(flushQueue(triggerAttachments: false));
      }
    }
    return online;
  }

  Future<bool> _defaultReachabilityProbe() async {
    try {
      final host = Uri.tryParse(ApiConstants.baseUrl)?.host ?? 'synqerp.com';
      final lookupHost = host.isNotEmpty ? host : 'synqerp.com';
      final res = await InternetAddress.lookup(lookupHost)
          .timeout(const Duration(seconds: 2));
      return res.isNotEmpty && res.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Called on socket reconnect, app resume, or syncChats success.
  void onConnectivityChanged({bool isLikelyOnline = true}) {
    if (isLikelyOnline) {
      unawaited(() async {
        final online = await checkReachability();
        if (online) {
          if (autoFlushAttachments) {
            unawaited(
              OutgoingAttachmentManager.instance.retryNetworkFailedJobs(),
            );
          }
          if (_items.isNotEmpty) {
            await flushQueue(triggerAttachments: false);
          }
        }
      }());
    } else {
      isOnlineNotifier.value = false;
      if (_items.any((e) => e.autoRetryOnReconnect)) {
        _scheduleReachabilityMonitor();
      }
    }
  }

  /// Enqueues an outgoing text, sticker, or GIF message, persists it locally,
  /// and sends it via REST API (or marks failed/queued if offline/slow).
  Future<ChatMessage> enqueueAndSend({
    required String chatId,
    required String peerName,
    required String text,
    int? peerUserId,
    String? filePath,
    String? fileName,
    String? fileType,
    int? replyToId,
    bool forwarded = false,
    DateTime? localTimestamp,
    String? localId,
  }) async {
    final effectiveId = (localId != null && localId.isNotEmpty)
        ? localId
        : 'local_${DateTime.now().microsecondsSinceEpoch}_${_seq++}';
    final ts = localTimestamp ?? DateTime.now();

    final item = QueuedOutgoingMessage(
      localId: effectiveId,
      chatId: chatId,
      peerName: peerName,
      peerUserId: peerUserId,
      text: text,
      filePath: filePath,
      fileName: fileName,
      fileType: (fileType != null && fileType.isNotEmpty) ? fileType : 'text',
      replyToId: replyToId,
      forwarded: forwarded,
      localTimestampMs: ts.millisecondsSinceEpoch,
      status: 'sending',
      autoRetryOnReconnect: true,
    );

    final optimistic = item.toLocalChatMessage();

    AdManagerService.instance.recordMessageSent();
    _items.add(item);
    await _persistQueue();
    _publishPendingCount();

    await LocalChatStorage.instance.saveMessage(
      deviceId: chatId,
      peerName: peerName,
      message: optimistic,
      clearTyping: true,
      peerUserId: peerUserId,
    );

    _events.add(
      OutgoingMessageEvent(
        type: OutgoingMessageEventType.queued,
        chatId: chatId,
        localId: effectiveId,
        message: optimistic,
      ),
    );

    unawaited(_pump());
    return optimistic;
  }

  /// Manually retries a failed/queued message by [localId].
  Future<void> retry(String localId) async {
    final idx = _items.indexWhere((item) => item.localId == localId);
    if (idx < 0) return;

    final item = _items[idx];
    if (item.status == 'sending') return;

    item.status = 'sending';
    item.errorMessage = null;
    item.autoRetryOnReconnect = true;
    await _persistQueue();

    await LocalChatStorage.instance.updateLocalMessageStatus(
      item.chatId,
      item.localId,
      'sending',
    );

    _events.add(
      OutgoingMessageEvent(
        type: OutgoingMessageEventType.retrying,
        chatId: item.chatId,
        localId: item.localId,
      ),
    );

    unawaited(_pump(forceManual: true));
  }

  /// Retries a failed message even if it originated before queue persistence
  /// (e.g. a legacy failed local message loaded from cache).
  Future<void> retryFromMessage({
    required String chatId,
    required String peerName,
    int? peerUserId,
    required ChatMessage message,
  }) async {
    final existingIdx = _items.indexWhere((i) => i.localId == message.id);
    if (existingIdx >= 0) {
      await retry(message.id);
      return;
    }

    final item = QueuedOutgoingMessage(
      localId: message.id,
      chatId: chatId,
      peerName: peerName,
      peerUserId: peerUserId,
      text: message.content,
      filePath: message.mediaUrl,
      fileName: message.fileName,
      fileType: message.type,
      replyToId: message.replyToId,
      forwarded: message.isForwarded,
      localTimestampMs: message.timestamp.millisecondsSinceEpoch,
      status: 'sending',
      autoRetryOnReconnect: true,
    );

    _items.add(item);
    await _persistQueue();
    _publishPendingCount();

    await LocalChatStorage.instance.updateLocalMessageStatus(
      chatId,
      message.id,
      'sending',
    );

    _events.add(
      OutgoingMessageEvent(
        type: OutgoingMessageEventType.retrying,
        chatId: chatId,
        localId: message.id,
      ),
    );

    unawaited(_pump(forceManual: true));
  }

  /// Discards a failed/queued message from both the queue and local storage.
  Future<void> discard(String localId) async {
    final idx = _items.indexWhere((item) => item.localId == localId);
    String? chatId;
    if (idx >= 0) {
      chatId = _items[idx].chatId;
      _items.removeAt(idx);
      await _persistQueue();
      _publishPendingCount();
    }

    if (chatId != null) {
      await LocalChatStorage.instance.deleteLocalMessage(chatId, localId);
      _events.add(
        OutgoingMessageEvent(
          type: OutgoingMessageEventType.discarded,
          chatId: chatId,
          localId: localId,
        ),
      );
    }
    _cancelTimerIfIdle();
  }

  /// Flushes all auto-retryable failed/queued items sequentially in FIFO order.
  Future<void> flushQueue({bool triggerAttachments = true}) async {
    if (_flushing) return;
    _flushing = true;
    try {
      if (triggerAttachments && autoFlushAttachments) {
        unawaited(OutgoingAttachmentManager.instance.retryNetworkFailedJobs());
      }
      if (_items.isEmpty) {
        _cancelTimerIfIdle();
        return;
      }

      final online = await checkReachability();
      if (!online) {
        _scheduleReachabilityMonitor();
        return;
      }

      var promotedAny = false;
      for (final item in _items) {
        if (item.status == 'failed' && item.autoRetryOnReconnect) {
          item.status = 'queued';
          item.errorMessage = null;
          promotedAny = true;
          await LocalChatStorage.instance.updateLocalMessageStatus(
            item.chatId,
            item.localId,
            'sending',
          );
          _events.add(
            OutgoingMessageEvent(
              type: OutgoingMessageEventType.retrying,
              chatId: item.chatId,
              localId: item.localId,
            ),
          );
        }
      }

      if (promotedAny) {
        await _persistQueue();
      }
      await _pump();
    } finally {
      _flushing = false;
    }
  }

  Future<void> _pump({bool forceManual = false}) async {
    if (_pumping) return;
    _pumping = true;
    final epoch = _accountEpoch;

    try {
      while (epoch == _accountEpoch) {
        final nextIdx = _items.indexWhere(
          (item) => item.status == 'queued' || item.status == 'sending',
        );
        if (nextIdx < 0) break;

        final item = _items[nextIdx];
        item.status = 'sending';
        item.lastAttemptMs = DateTime.now().millisecondsSinceEpoch;
        await _persistQueue();

        final online = await checkReachability();
        if (epoch != _accountEpoch) return;

        if (!online) {
          isOnlineNotifier.value = false;
          await _failWaitingItemsOffline(epoch);
          break;
        }

        final result = await _executeSend(item);
        if (epoch != _accountEpoch) return;

        // Item might have been discarded while in flight.
        final stillIdx =
            _items.indexWhere((entry) => entry.localId == item.localId);
        if (stillIdx < 0) continue;

        if (result.message != null) {
          isOnlineNotifier.value = true;
          _items.removeAt(stillIdx);
          await _persistQueue();
          _publishPendingCount();

          _events.add(
            OutgoingMessageEvent(
              type: OutgoingMessageEventType.sent,
              chatId: item.chatId,
              localId: item.localId,
              message: result.message,
            ),
          );
          continue;
        }

        // Handle failure cleanly (never mark as 1-tick 'sent').
        final isOfflineErr = result.isOffline;
        final isTimeoutErr = result.isTimeout;
        final statusCode = result.statusCode;
        final isPermanent4xx = statusCode != null &&
            statusCode >= 400 &&
            statusCode < 500 &&
            statusCode != 401 &&
            statusCode != 408 &&
            statusCode != 429;

        if (isOfflineErr) {
          isOnlineNotifier.value = false;
        }

        final errText = isOfflineErr
            ? 'No internet connection'
            : (isTimeoutErr
                ? 'Network is slow · Tap Resend'
                : (result.error ?? 'Message not sent'));

        item.status = 'failed';
        item.errorMessage = errText;
        item.retryCount++;
        item.autoRetryOnReconnect = !isPermanent4xx;

        await _persistQueue();
        await LocalChatStorage.instance.updateLocalMessageStatus(
          item.chatId,
          item.localId,
          'failed',
        );

        _events.add(
          OutgoingMessageEvent(
            type: OutgoingMessageEventType.failed,
            chatId: item.chatId,
            localId: item.localId,
            errorMessage: errText,
            isNetworkError: isOfflineErr || isTimeoutErr,
          ),
        );

        // If we hit offline right now, immediately fail any queued followers
        // behind it so they also show error + Resend instead of spinning.
        if (isOfflineErr) {
          await _failWaitingItemsOffline(epoch);
          break;
        }
      }
    } finally {
      _pumping = false;
      if (_items.any((e) => e.autoRetryOnReconnect)) {
        _scheduleReachabilityMonitor();
      } else {
        _cancelTimerIfIdle();
      }
    }
  }

  Future<void> _failWaitingItemsOffline(int epoch) async {
    var changed = false;
    for (final entry in List<QueuedOutgoingMessage>.of(_items)) {
      if (epoch != _accountEpoch) return;
      if (entry.status == 'queued' || entry.status == 'sending') {
        entry.status = 'failed';
        entry.errorMessage = 'No internet connection';
        entry.autoRetryOnReconnect = true;
        entry.retryCount++;
        changed = true;

        await LocalChatStorage.instance.updateLocalMessageStatus(
          entry.chatId,
          entry.localId,
          'failed',
        );
        _events.add(
          OutgoingMessageEvent(
            type: OutgoingMessageEventType.failed,
            chatId: entry.chatId,
            localId: entry.localId,
            errorMessage: 'No internet connection',
            isNetworkError: true,
          ),
        );
      }
    }
    if (changed) {
      await _persistQueue();
    }
  }

  Future<SendMessageResult> _executeSend(QueuedOutgoingMessage item) async {
    if (sendExecutor != null) {
      return sendExecutor!(item);
    }
    final hasFile = item.filePath != null && item.filePath!.trim().isNotEmpty;
    final isPlainText = !hasFile &&
        (item.fileType == null ||
            item.fileType == 'text' ||
            item.fileType == 'text/plain');
    return ServerChatManager.instance.sendMessageDetailed(
      chatId: item.chatId,
      peerName: item.peerName,
      text: item.text,
      filePath: isPlainText ? null : item.filePath,
      fileName: isPlainText ? null : item.fileName,
      fileType: isPlainText ? null : item.fileType,
      peerUserId: item.peerUserId,
      replyToId: item.replyToId,
      forwarded: item.forwarded,
      clientId: item.localId,
    );
  }

  void _scheduleReachabilityMonitor() {
    if (!enableReachabilityTimer) return;
    if (_reachabilityTimer != null && _reachabilityTimer!.isActive) return;

    final hasOfflineItems = _items.any((e) => e.autoRetryOnReconnect);
    if (!hasOfflineItems) return;

    final interval = isOnlineNotifier.value
        ? _slowRecoveryInterval
        : _offlinePollInterval;

    _reachabilityTimer = Timer.periodic(interval, (_) async {
      if (!_items.any((e) => e.autoRetryOnReconnect)) {
        _cancelTimerIfIdle();
        return;
      }

      final wasOnline = isOnlineNotifier.value;
      final nowOnline = await checkReachability();
      if (!nowOnline) {
        // Keep polling at fast interval while offline.
        if (wasOnline && interval != _offlinePollInterval) {
          _reachabilityTimer?.cancel();
          _reachabilityTimer = null;
          _scheduleReachabilityMonitor();
        }
        return;
      }

      if (!SocketChatService.instance.isConnected) {
        SocketChatService.instance.connect();
      }

      // If we just recovered from offline, or enough time elapsed since a slow-network failure, flush.
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final hasReadySlowItem = _items.any(
        (e) =>
            e.status == 'failed' &&
            e.autoRetryOnReconnect &&
            (!wasOnline || (nowMs - e.lastAttemptMs) >= 20000),
      );
      if (hasReadySlowItem) {
        await flushQueue();
      }
    });
  }

  void _cancelTimerIfIdle() {
    if (!_items.any((e) => e.autoRetryOnReconnect)) {
      _reachabilityTimer?.cancel();
      _reachabilityTimer = null;
    }
  }

  Future<void> _persistQueue() async {
    final epoch = _accountEpoch;
    _prefs ??= await SharedPreferences.getInstance();
    if (epoch != _accountEpoch) return;
    final encoded = jsonEncode(_items.map((e) => e.toJson()).toList());
    await _prefs?.setString(_queueKey, encoded);
  }

  void _publishPendingCount() {
    pendingCountNotifier.value = _items.length;
  }
}
