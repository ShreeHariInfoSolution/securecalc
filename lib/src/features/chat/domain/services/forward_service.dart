import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../entities/chat_conversation.dart';
import '../entities/chat_message.dart';
import '../utils/forward_marker.dart';
import 'attachment_cache_service.dart';
import 'chat_media_downloader.dart';
import 'e2e_crypto_service.dart';
import 'local_chat_storage.dart';
import 'server_api_service.dart';
import 'server_chat_manager.dart';

Uint8List _encIso((Uint8List, String) a) =>
    E2eCryptoService.instance.encryptFileBytes(a.$1, a.$2);

class ForwardService {
  ForwardService._();

  /// Returns the number of failed (target, message) pairs.
  static Future<int> forward({
    required List<ChatMessage> messages,
    required String sourceChatId,
    required List<ChatConversation> targets,
  }) async {
    var failures = 0;
    final ordered = [...messages]
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    for (var targetIdx = 0; targetIdx < targets.length; targetIdx++) {
      final t = targets[targetIdx];
      final bundleIds = _computeBundleIdsForBatch(ordered, targetIdx);
      for (var i = 0; i < ordered.length; i++) {
        final m = ordered[i];
        if (m.isDeleted || m.type == 'call' || m.msgType == 'call') continue;
        final bundleId = bundleIds[i];
        try {
          if (_isFileBacked(m)) {
            await _forwardFile(m, sourceChatId, t, bundleId: bundleId);
          } else {
            await _forwardPlain(m, t, bundleId: bundleId);
          }
        } catch (e) {
          failures++;
          debugPrint('[FORWARD] ${t.id} / ${m.id} failed: $e');
        }
      }
    }
    unawaited(ServerChatManager.instance.syncChats());
    return failures;
  }

  static bool _isPhotoOrVideo(ChatMessage m) {
    if (m.isDeleted || m.isCallMessage) return false;
    final type = m.type.toLowerCase().trim();
    if (type.contains('gif') || type == 'sticker') return false;
    final url = (m.mediaUrl ?? '').toLowerCase().trim();
    final name = (m.fileName ?? '').toLowerCase().trim();
    final isImage = type.contains('image') ||
        type == 'photo' ||
        ['jpg', 'jpeg', 'png', 'webp', 'heic']
            .any((e) => url.contains('.$e') || name.endsWith('.$e'));
    final isVideo = type.contains('video') ||
        ['mp4', 'mov', 'avi', 'mkv', 'webm', 'm4v']
            .any((e) => url.contains('.$e') || name.endsWith('.$e'));
    return (isImage || isVideo) && url.isNotEmpty;
  }

  /// Assigns a shared [bundleId] to each contiguous run of 2+ photo/video items
  /// in a single forward batch so albums preserve WhatsApp-style grouping.
  static List<String?> _computeBundleIdsForBatch(
    List<ChatMessage> ordered,
    int targetIdx,
  ) {
    final result = List<String?>.filled(ordered.length, null);
    final baseTs = DateTime.now().microsecondsSinceEpoch;
    var i = 0;
    while (i < ordered.length) {
      if (!_isPhotoOrVideo(ordered[i])) {
        i++;
        continue;
      }
      var end = i + 1;
      while (end < ordered.length && _isPhotoOrVideo(ordered[end])) {
        end++;
      }
      if (end - i >= 2) {
        final bid = 'b_${baseTs}_${targetIdx}_$i';
        for (var j = i; j < end; j++) {
          result[j] = bid;
        }
      }
      i = end;
    }
    return result;
  }

  static bool _isSticker(ChatMessage m) =>
      m.type == 'sticker' || m.content.trim().startsWith('stk_');

  static bool _isRemoteLink(ChatMessage m) =>
      (m.mediaUrl ?? '').startsWith('http://') ||
      (m.mediaUrl ?? '').startsWith('https://');

  // Files stored on OUR server are encrypted with the source chat key.
  static bool _isFileBacked(ChatMessage m) =>
      m.hasMedia && !_isSticker(m) && !_isRemoteLink(m);

  static Future<void> _forwardPlain(
    ChatMessage m,
    ChatConversation t, {
    String? bundleId,
  }) async {
    final sticker = _isSticker(m);
    final link = _isRemoteLink(m);
    final sent = await ServerChatManager.instance.sendMessage(
      chatId: t.id,
      peerName: t.name,
      text: m.content,
      filePath: (sticker || link) ? (m.mediaUrl ?? m.content) : null,
      fileType: sticker ? 'sticker' : (link ? m.type : null),
      peerUserId: t.peerUserId,
      forwarded: true,
      bundleId: bundleId,
    );
    if (sent == null) throw Exception('send failed');
  }

  static Future<File> _plainFile(ChatMessage m, String sourceChatId) async {
    final url = m.mediaUrl!;
    final cached = await AttachmentCacheService.instance.resolveLocalPath(url);
    if (cached != null) return File(cached);
    final name =
        (m.fileName?.isNotEmpty == true) ? m.fileName! : url.split('/').last;
    final p = await ChatMediaDownloader.instance.fetch(
      mediaUrl: url,
      chatId: sourceChatId, // decrypt with the SOURCE chat key
      fileName: name,
      kind: ChatMediaDownloader.kindOf(type: m.type, name: m.fileName, url: url),
    );
    return File(p);
  }

  static Future<void> _forwardFile(
    ChatMessage m,
    String sourceChatId,
    ChatConversation t, {
    String? bundleId,
  }) async {
    final plain = await _plainFile(m, sourceChatId);
    final targetKey = 'chat_key_${t.id}';
    final fileName = (m.fileName?.isNotEmpty == true)
        ? m.fileName!
        : plain.path.split(RegExp(r'[/\\]')).last;

    // Re-encrypt with the TARGET chat key.
    final enc = await compute(_encIso, (await plain.readAsBytes(), targetKey));
    final tmpDir = await getTemporaryDirectory();
    final tmp = File(
        '${tmpDir.path}${Platform.pathSeparator}fwd_${DateTime.now().microsecondsSinceEpoch}.tmp');
    await tmp.writeAsBytes(enc, flush: true);

    final fwdClientId = 'fwd_${DateTime.now().microsecondsSinceEpoch}';
    try {
      final sm = await ServerApiService.instance.sendMessageREST(
        chatId: int.parse(t.id),
        // marker travels inside the encrypted text
        message: E2eCryptoService.instance.encryptText(
          encodeMessageMarkers(
            m.content,
            forwarded: true,
            bundleId: bundleId,
          ),
          targetKey,
        ),
        file: tmp,
        fileName: fileName,
        fileType: m.type,
        clientId: fwdClientId,
      );
      final serverPath = sm.filePath ?? '';

      // Decrypted local copy so the sender sees it instantly.
      final docs = await getApplicationDocumentsDirectory();
      final dir =
          Directory('${docs.path}${Platform.pathSeparator}chat_attachments');
      await dir.create(recursive: true);
      final key = serverPath
          .split('/')
          .last
          .split('\\')
          .last
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final safe = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final local = '${dir.path}${Platform.pathSeparator}${key}_$safe';
      await plain.copy(local);
      if (serverPath.isNotEmpty) {
        AttachmentCacheService.instance.updateCache(serverPath, local);
      }

      await LocalChatStorage.instance.saveMessage(
        deviceId: t.id,
        peerName: t.name,
        markUnread: false,
        peerUserId: t.peerUserId,
        message: ChatMessage(
          id: sm.id.toString(),
          senderId: 'user',
          content: m.content,
          timestamp:
              DateTime.tryParse(sm.createdAt)?.toLocal() ?? DateTime.now(),
          type: m.type,
          mediaUrl: serverPath,
          fileName: fileName,
          clientId: sm.clientId ?? fwdClientId,
          status: 'sent',
          isForwarded: true,
          bundleId: bundleId,
        ),
      );
    } finally {
      try {
        await tmp.delete();
      } catch (_) {}
    }
  }
}
