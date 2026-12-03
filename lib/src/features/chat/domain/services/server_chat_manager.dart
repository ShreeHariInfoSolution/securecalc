import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/config/app_preferences.dart';
import '../entities/chat_conversation.dart';
import '../entities/chat_message.dart';
import '../models/server_models.dart';
import '../utils/forward_marker.dart';
import 'e2e_crypto_service.dart';
import 'local_chat_storage.dart';
import 'presence_store.dart';
import 'server_api_service.dart';
import 'socket_chat_service.dart';

/// Container for paginated chat message history
class PaginatedMessagesResult {
  final List<ChatMessage> messages;
  final int page;
  final int totalPages;
  final int total;
  final bool hasMore;

  PaginatedMessagesResult({
    required this.messages,
    required this.page,
    required this.totalPages,
    required this.total,
    required this.hasMore,
  });
}

/// Central Server-based Chat Manager orchestrating REST API & Socket.IO.
class ServerChatManager {
  ServerChatManager._();

  static final ServerChatManager instance = ServerChatManager._();

  void Function(String? activeChatId)? onActiveChatIdChanged;

  String? _activeChatId;
  String? get activeChatId => _activeChatId;
  set activeChatId(String? val) {
    _activeChatId = val;
    onActiveChatIdChanged?.call(val);
  }

  int _socketGeneration = 0;

  final List<StreamSubscription> _socketSubscriptions = [];
  final Map<String, Timer> _typingTimers = {};
  final Set<String> _typingChatIds = {};
  final Map<String, int> _lastAckedMessageIdByChat = {};

  /// Ends the active account session, clears local chat cache, profile preferences, and media attachments.
  Future<void> logout() async {
    _socketGeneration++;
    for (final sub in _socketSubscriptions) {
      await sub.cancel();
    }
    _socketSubscriptions.clear();
    SocketChatService.instance.disconnect();
    activeChatId = null;
    for (final timer in _typingTimers.values) {
      timer.cancel();
    }
    _typingTimers.clear();
    _typingChatIds.clear();
    _lastAckedMessageIdByChat.clear();

    // Invalidate the in-memory identity, profile, and local chats storage
    await ServerApiService.instance.clearSession();
    await LocalChatStorage.instance.clearChats();
    await AppPreferences.clearAccountProfile();

    // Clean up cached attachments directory from disk
    try {
      final documents = await getApplicationDocumentsDirectory();
      final attachmentDir = Directory(
        '${documents.path}${Platform.pathSeparator}chat_attachments',
      );
      if (await attachmentDir.exists()) {
        await attachmentDir.delete(recursive: true);
      }
    } catch (e) {
      debugPrint('[LOGOUT] Attachment directory cleanup error: $e');
    }
  }

  /// Initializes Server API session, loads server chats, and connects Socket.IO.
  Future<void> init() async {
    await ServerApiService.instance.init();

    if (ServerApiService.instance.authToken != null) {
      _listenToSocketEvents();
      SocketChatService.instance.connect();
      await syncChats();
    }
  }

  final Set<int> _resolvingPeerIds = {};

  Future<void> _resolvePeerProfile(int userId, int chatId) async {
    if (_resolvingPeerIds.contains(userId)) return;
    _resolvingPeerIds.add(userId);
    try {
      final user = await ServerApiService.instance.getUser(userId);
      if (user != null) {
        String displayName = user.name;
        if (displayName.trim().isEmpty ||
            displayName == 'User' ||
            displayName.startsWith('User #')) {
          if (user.phone?.isNotEmpty == true) {
            displayName = user.phone!;
          } else if (user.email?.isNotEmpty == true) {
            displayName = user.email!;
          } else if (user.id > 0) {
            displayName = 'User #${user.id}';
          }
        }
        await LocalChatStorage.instance.updatePeerProfile(
          deviceId: chatId.toString(),
          displayName: displayName,
          avatarUrl: user.avatar,
        );
      }
    } catch (e) {
      debugPrint(
        '[SERVER CHAT] Resolve peer profile failed for user $userId: $e',
      );
    } finally {
      _resolvingPeerIds.remove(userId);
    }
  }

  int _syncSequence = 0;

  /// Fetches paginated chats from GET /api/chats?page={page}&limit={limit} and updates the chat list.
  Future<List<ChatConversation>> syncChats({
    int page = 1,
    int limit = 20,
    bool append = false,
  }) async {
    final currentSyncSeq = ++_syncSequence;
    final syncUserId = ServerApiService.instance.currentUserId;
    final syncToken = ServerApiService.instance.authToken;

    final ServerChatListPageModel pageRes;
    try {
      pageRes = await ServerApiService.instance.getChatsPage(
        page: page,
        limit: limit,
      );
    } catch (e) {
      debugPrint('[SERVER CHAT MANAGER] syncChats REST error: $e');
      return LocalChatStorage.instance.conversationsNotifier.value;
    }

    final allServerChats = <ServerChatModel>[];
    allServerChats.addAll(pageRes.chats);

    Set<String> lockedChatIds = {};
    try {
      final lockedPage = await ServerApiService.instance.getLockedChats(limit: 100);
      for (final lc in lockedPage.chats) {
        lockedChatIds.add(lc.id.toString());
        if (!allServerChats.any((sc) => sc.id == lc.id)) {
          allServerChats.add(lc);
        }
      }
    } catch (_) {}

    if (currentSyncSeq != _syncSequence ||
        syncUserId != ServerApiService.instance.currentUserId ||
        syncToken != ServerApiService.instance.authToken) {
      return LocalChatStorage.instance.conversationsNotifier.value;
    }

    // Capture the absolute latest live conversations AFTER the API request completes.
    // This includes any real-time WebSocket messages that arrived during the REST API call!
    final liveConversations =
        LocalChatStorage.instance.conversationsNotifier.value.isNotEmpty
        ? LocalChatStorage.instance.conversationsNotifier.value
        : await LocalChatStorage.instance.loadConversations();

    final liveById = {for (final conv in liveConversations) conv.id: conv};

    final newConversations = <ChatConversation>[];

    for (final sc in allServerChats) {
      final chatIdStr = sc.id.toString();
      final liveLocal = liveById[chatIdStr];

      // Load cached messages for this conversation (includes live WebSocket messages)
      final cachedMessages = await LocalChatStorage.instance.loadMessages(
        chatIdStr,
      );

      if (sc.lastMessageId != null) {
        if (!cachedMessages.any((m) => m.id == sc.lastMessageId.toString())) {
          await LocalChatStorage.instance.markHistoryIncomplete(chatIdStr);
        }
      }

      final currentUserId = pageRes.viewerId > 0
          ? pageRes.viewerId
          : ServerApiService.instance.currentUserId;

      final serverLastMsgTime = DateTime.tryParse(
        sc.lastMessageCreatedAt ?? sc.updatedAt ?? '',
      )?.toLocal();

      // Reconcile delivery/read state on cached outgoing messages from GET /chats snapshot
      if (sc.lastMessageId != null &&
          sc.lastMessageSenderId != null &&
          currentUserId != null &&
          sc.lastMessageSenderId == currentUserId) {
        if (sc.lastMessageIsRead == true) {
          for (var i = 0; i < cachedMessages.length; i++) {
            final m = cachedMessages[i];
            if (m.senderId == 'user' &&
                !m.isRead &&
                (serverLastMsgTime == null ||
                    !m.timestamp.isAfter(serverLastMsgTime))) {
              cachedMessages[i] = m.copyWith(
                isRead: true,
                isDelivered: true,
                status: 'read',
              );
            }
          }
          unawaited(
            LocalChatStorage.instance.markAllOutgoingMessagesAsRead(
              chatIdStr,
              readThrough: serverLastMsgTime,
            ),
          );
        } else if (sc.lastMessageIsDelivered == true) {
          for (var i = 0; i < cachedMessages.length; i++) {
            final m = cachedMessages[i];
            if (m.senderId == 'user' &&
                !m.isDelivered &&
                !m.isRead &&
                m.status.toLowerCase() != 'sending' &&
                m.status.toLowerCase() != 'failed' &&
                !m.id.startsWith('local_') &&
                (serverLastMsgTime == null ||
                    !m.timestamp.isAfter(serverLastMsgTime))) {
              cachedMessages[i] = m.copyWith(
                isDelivered: true,
                status: 'delivered',
              );
            }
          }
          unawaited(
            LocalChatStorage.instance.markAllOutgoingMessagesAsDelivered(
              chatIdStr,
              messageIds: [sc.lastMessageId.toString()],
              deliveredThrough: serverLastMsgTime,
            ),
          );
        }
      }

      // Recipient catch-up: ACK any chat with unread or undelivered incoming messages
      final hasPendingIncomingDelivery = sc.unreadCount > 0 ||
          (sc.lastMessageId != null &&
              sc.lastMessageSenderId != null &&
              currentUserId != null &&
              sc.lastMessageSenderId != currentUserId &&
              sc.lastMessageIsDelivered == false);
      if (sc.id > 0 && hasPendingIncomingDelivery) {
        final ackMarker = sc.lastMessageId ?? -1;
        if (_lastAckedMessageIdByChat[chatIdStr] != ackMarker) {
          _lastAckedMessageIdByChat[chatIdStr] = ackMarker;
          unawaited(
            ServerApiService.instance.markDeliveredREST(
              chatId: sc.id,
              messageId: sc.lastMessageId,
            ),
          );
          SocketChatService.instance.markDelivered(
            chatHeadId: sc.id,
            messageId: sc.lastMessageId,
          );
        }
      }
      final otherMembers = sc.members
          .where((member) => member.id != currentUserId)
          .toList();
      final peer = otherMembers.isNotEmpty
          ? otherMembers.first
          : (sc.members.isNotEmpty ? sc.members.first : null);

      // Determine peer display name: PRESERVE valid non-generic name from local if API gives generic
      String peerDisplayName = peer?.name ?? '';
      final isApiPeerGeneric =
          peerDisplayName.trim().isEmpty ||
          peerDisplayName == 'User' ||
          peerDisplayName.startsWith('User #');

      if (isApiPeerGeneric && liveLocal != null) {
        final localName = liveLocal.name;
        if (localName.isNotEmpty &&
            !localName.startsWith('User #') &&
            !localName.startsWith('Chat #') &&
            localName != 'User') {
          peerDisplayName = localName;
        }
      }

      if (peerDisplayName.trim().isEmpty || peerDisplayName == 'User') {
        if (peer != null && peer.phone?.isNotEmpty == true) {
          peerDisplayName = peer.phone!;
        } else if (peer != null && peer.email?.isNotEmpty == true) {
          peerDisplayName = peer.email!;
        } else if (peer != null && peer.id > 0) {
          peerDisplayName = 'User #${peer.id}';
        } else {
          peerDisplayName = 'User';
        }
      }

      // Trigger background profile resolution if peer display name is generic or avatar is missing
      if (peer != null &&
          peer.id > 0 &&
          (peerDisplayName.startsWith('User #') ||
              peerDisplayName == 'User' ||
              peer.avatar == null ||
              peer.avatar!.isEmpty)) {
        unawaited(_resolvePeerProfile(peer.id, sc.id));
      }

      final name = sc.isGroup
          ? ((sc.groupName != null && sc.groupName!.isNotEmpty)
                ? sc.groupName!
                : (liveLocal?.name.isNotEmpty == true &&
                          !liveLocal!.name.startsWith('Chat #')
                      ? liveLocal.name
                      : 'Group chat'))
          : (peer != null
                ? peerDisplayName
                : (liveLocal?.name.isNotEmpty == true
                      ? liveLocal!.name
                      : (sc.groupName ?? 'Chat #${sc.id}')));

      final avatar = sc.isGroup
          ? (sc.groupAvatar?.isNotEmpty == true
                ? sc.groupAvatar!
                : (liveLocal?.avatarUrl ?? ''))
          : (peer?.avatar?.isNotEmpty == true
                ? peer!.avatar!
                : (liveLocal?.avatarUrl.isNotEmpty == true
                      ? liveLocal!.avatarUrl
                      : (sc.groupAvatar ?? '')));

      // Compare message timestamps to determine whether WebSocket / Local state is newer than API snapshot
      final newestCachedMessage = cachedMessages.isEmpty
          ? null
          : cachedMessages.last;
      final serverLastMessageTime = DateTime.tryParse(
        sc.lastMessageCreatedAt ?? sc.updatedAt ?? '',
      )?.toLocal();

      final localActivityTime =
          newestCachedMessage?.timestamp ?? liveLocal?.lastActivityAt;

      final bool isLocalStateNewer =
          localActivityTime != null &&
          (serverLastMessageTime == null ||
              localActivityTime.isAfter(serverLastMessageTime) ||
              localActivityTime.isAtSameMomentAs(serverLastMessageTime));

      // Determine last message text (Prioritize real-time WebSocket message text)
      String lastMsgText;
      if (isLocalStateNewer &&
          liveLocal != null &&
          liveLocal.lastMessage.isNotEmpty) {
        lastMsgText = liveLocal.lastMessage;
      } else {
        var apiText = sc.lastMessage ?? sc.lastMessageCiphertext ?? '';
        if (apiText.isEmpty && sc.lastMessageFilePath != null) {
          apiText = sc.lastMessageFileName ?? 'Attachment';
        } else if (apiText.isNotEmpty) {
          apiText = stripFwdMarker(E2eCryptoService.instance.decryptText(
            apiText,
            'chat_key_${sc.id}',
          ));
        }
        if (apiText.isEmpty) {
          apiText = newestCachedMessage?.previewText.isNotEmpty == true
              ? newestCachedMessage!.previewText
              : 'No messages yet';
        }
        if (apiText.trim().startsWith('{') &&
            (apiText.contains('"latitude"') || apiText.contains('"location_id"'))) {
          final isLive = apiText.contains('"is_live":true') ||
              apiText.contains('"isLive":true') ||
              sc.lastMessageMsgType == 'live_location';
          apiText = isLive ? '📍 Live location' : '📍 Location';
        } else if (sc.lastMessageMsgType == 'location' || sc.lastMessageMsgType == 'live_location') {
          apiText = sc.lastMessageMsgType == 'live_location' ? '📍 Live location' : '📍 Location';
        }
        lastMsgText = apiText;
      }

      // Determine timestamp
      final DateTime? finalLastActivityAt = isLocalStateNewer
          ? localActivityTime
          : (serverLastMessageTime ?? liveLocal?.lastActivityAt);

      final String finalLastMessageTimeStr = isLocalStateNewer
          ? (newestCachedMessage != null
                ? _formatChatTime(
                    newestCachedMessage.timestamp.toIso8601String(),
                  )
                : (liveLocal?.lastMessageTime ??
                      _formatChatTime(sc.lastMessageCreatedAt ?? sc.updatedAt)))
          : _formatChatTime(sc.lastMessageCreatedAt ?? sc.updatedAt);

      // Determine unread count (prioritize WebSocket updates)
      int finalUnreadCount;
      if (activeChatId == chatIdStr) {
        finalUnreadCount = 0;
      } else if (isLocalStateNewer && liveLocal != null) {
        finalUnreadCount = liveLocal.unreadCount > sc.unreadCount
            ? liveLocal.unreadCount
            : sc.unreadCount;
      } else {
        finalUnreadCount = sc.unreadCount;
      }

      // Transient WebSocket states (typing / presence / pin / mute / archive)
      final livePresence = peer != null ? PresenceStore.instance.getPresence(peer.id) : null;

      if (peer != null && livePresence == null) {
        PresenceStore.instance.updatePresence({
          'user_id': peer.id,
          'is_online': peer.isOnline,
          'last_seen_at': peer.lastSeenAt,
          'last_seen_text': peer.lastSeenText ?? (peer.isOnline ? 'online' : null),
          'chat_head_id': chatIdStr,
        });
      }

      final isOnline = livePresence != null
          ? livePresence.isOnline
          : (peer?.isOnline == true || (liveLocal?.isOnline ?? false));
      final peerLastSeen = peer?.lastSeenAt != null
          ? DateTime.tryParse(peer!.lastSeenAt!)?.toLocal()
          : null;
      final lastSeenAt = peerLastSeen ?? liveLocal?.lastSeenAt;

      final isTyping =
          _typingChatIds.contains(chatIdStr) || (liveLocal?.isTyping ?? false);
      final isPinned = liveLocal?.isPinned ?? false;
      final isMuted = liveLocal?.isMuted ?? false;
      final isArchived = liveLocal?.isArchived ?? false;
      final isProfileHidden = liveLocal != null
          ? liveLocal.isProfileHidden
          : (peer != null ? !peer.profileVisible : false);
      final isLocked = lockedChatIds.contains(chatIdStr) || sc.isLocked;

      final conversation = ChatConversation(
        id: chatIdStr,
        name: name,
        avatarUrl: avatar,
        lastMessage: lastMsgText,
        lastMessageTime: finalLastMessageTimeStr,
        lastActivityAt: finalLastActivityAt,
        unreadCount: finalUnreadCount,
        isOnline: isOnline,
        lastSeenAt: lastSeenAt,
        isTyping: isTyping,
        peerUserId: sc.isGroup ? null : peer?.id,
        isGroup: sc.isGroup,
        disappearType: sc.disappearType,
        memberNames: {for (final member in sc.members) member.id: member.name},
        isPinned: isPinned,
        isMuted: isMuted,
        isArchived: isArchived,
        isBlocked: sc.isBlocked,
        isProfileHidden: isProfileHidden,
        isLocked: isLocked,
        backgroundUrl: sc.backgroundUrl,
        messages: cachedMessages,
      );

      newConversations.add(conversation);
    }

    if (currentSyncSeq != _syncSequence ||
        syncUserId != ServerApiService.instance.currentUserId ||
        syncToken != ServerApiService.instance.authToken) {
      return LocalChatStorage.instance.conversationsNotifier.value;
    }

    // Combine all live local/WebSocket conversations with the updated API conversations
    // so no conversation is ever lost!
    final mergedMap = <String, ChatConversation>{
      for (final c in liveConversations)
        c.id: c.copyWith(isLocked: lockedChatIds.contains(c.id)),
    };

    for (final c in newConversations) {
      mergedMap[c.id] = c;
    }

    final finalConversations = mergedMap.values.toList();

    // Sort by lastActivityAt descending
    finalConversations.sort((a, b) {
      final aTime = a.lastActivityAt?.millisecondsSinceEpoch ?? 0;
      final bTime = b.lastActivityAt?.millisecondsSinceEpoch ?? 0;
      return bTime.compareTo(aTime);
    });

    await LocalChatStorage.instance.replaceConversations(finalConversations);

    return finalConversations;
  }

  String _formatChatTime(String? raw) {
    if (raw == null) return '';
    final parsed = DateTime.tryParse(raw)?.toLocal();
    if (parsed == null) return '';
    final now = DateTime.now();
    final day = DateTime(parsed.year, parsed.month, parsed.day);
    final today = DateTime(now.year, now.month, now.day);
    if (day == today) {
      final hour24 = parsed.hour;
      final hour = hour24 > 12 ? hour24 - 12 : (hour24 == 0 ? 12 : hour24);
      final min = parsed.minute.toString().padLeft(2, '0');
      final period = hour24 >= 12 ? 'PM' : 'AM';
      return '$hour:$min $period';
    }
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    if (parsed.year == now.year) return '${parsed.day}/${parsed.month}';
    return '${parsed.day}/${parsed.month}/${parsed.year}';
  }

  /// Loads a single page of message history
  Future<PaginatedMessagesResult> loadMessagesPage(
    String chatId, {
    int page = 1,
    int limit = 20,
    int chatDisappearType = 0,
    bool keepReadSessionMessages = false,
  }) async {
    final requestUserId = ServerApiService.instance.currentUserId;
    final requestToken = ServerApiService.instance.authToken;
    final numericId = int.tryParse(chatId) ?? 0;
    if (numericId <= 0) {
      final cached = await LocalChatStorage.instance.loadMessages(
        chatId,
        chatDisappearType: chatDisappearType,
        keepReadSessionMessages: keepReadSessionMessages,
      );
      return PaginatedMessagesResult(
        messages: cached,
        page: 1,
        totalPages: 1,
        total: cached.length,
        hasMore: false,
      );
    }

    try {
      if (numericId > 0) {
        unawaited(ServerApiService.instance.markDeliveredREST(chatId: numericId));
        SocketChatService.instance.markDelivered(chatHeadId: numericId);
      }
      final pageRes = await ServerApiService.instance.getMessagesPage(
        numericId,
        page: page,
        limit: limit,
      );

      if (requestUserId != ServerApiService.instance.currentUserId ||
          requestToken != ServerApiService.instance.authToken) {
        final cached = await LocalChatStorage.instance.loadMessages(
          chatId,
          chatDisappearType: chatDisappearType,
          keepReadSessionMessages: keepReadSessionMessages,
        );
        return PaginatedMessagesResult(
          messages: cached,
          page: 1,
          totalPages: 1,
          total: cached.length,
          hasMore: false,
        );
      }

      final cachedMessages = await LocalChatStorage.instance.loadMessages(
        chatId,
        chatDisappearType: chatDisappearType,
        keepReadSessionMessages: keepReadSessionMessages,
      );
      final cachedById = {
        for (final message in cachedMessages) message.id: message,
      };
      final currentUserId = ServerApiService.instance.currentUserId;
      final clearedAtMs = LocalChatStorage.instance.getClearedAt(chatId);

      final messages = <ChatMessage>[];
      for (final sm in pageRes.messages) {
        final isMe = currentUserId != null && sm.senderId == currentUserId;
        final targetChatId = sm.chatHeadId > 0 ? sm.chatHeadId : numericId;
        final plaintext = sm.decryptedContent('chat_key_$targetChatId');

        DateTime ts;
        try {
          ts = DateTime.parse(sm.createdAt).toLocal();
        } catch (_) {
          ts = DateTime.now();
        }

        if (clearedAtMs != null && ts.millisecondsSinceEpoch <= clearedAtMs) {
          continue;
        }

        final cachedMessage = cachedById[sm.id.toString()];
        final isSmCall = sm.msgType == 'call' || sm.callStatus != null || sm.callId != null;
        final smFileType = sm.fileType?.toLowerCase().trim();
        final rawFilePath = sm.filePath?.trim();
        final rawFileName = sm.fileName?.trim();

        final rawMsgContent = sm.isDeleted
            ? 'This message was deleted'
            : (plaintext.isEmpty
                ? (cachedMessage?.content.isNotEmpty == true
                    ? cachedMessage!.content
                    : (sm.message ?? ''))
                : plaintext);
        final msgContent = cleanMessageContentString(rawMsgContent);

        final msgText = msgContent.trim();
        final isGifContent = smFileType == 'image/gif' ||
            smFileType == 'gif' ||
            (msgText.startsWith('http://') || msgText.startsWith('https://')) &&
                (msgText.toLowerCase().contains('.gif') ||
                    msgText.toLowerCase().contains('giphy.com') ||
                    msgText.toLowerCase().contains('tenor.com'));

        final isStickerContent = smFileType == 'sticker' || msgText.startsWith('stk_');

        final isMediaContent = isGifContent ||
            isStickerContent ||
            (rawFilePath != null && rawFilePath.isNotEmpty) ||
            (rawFileName != null && rawFileName.isNotEmpty);

        final isSmText = !isSmCall &&
            !isMediaContent &&
            (smFileType == 'text' || smFileType == 'text/plain' || smFileType == null || smFileType.isEmpty);

        final effectiveType = isSmCall
            ? 'call'
            : (isStickerContent
                ? 'sticker'
                : (isGifContent
                    ? 'image/gif'
                    : (isSmText
                        ? 'text'
                        : (inferAttachmentType(
                              fileType: sm.fileType,
                              fileName: sm.fileName,
                              filePath: sm.filePath,
                            ) ??
                            cachedMessage?.type ??
                            'application/octet-stream'))));

        final effectiveMediaUrl = isSmText || isSmCall
            ? null
            : ((rawFilePath != null && rawFilePath.isNotEmpty)
                ? rawFilePath
                : (isGifContent ? msgText : cachedMessage?.mediaUrl));

        final msg = ChatMessage(
          id: sm.id.toString(),
          senderId: isMe ? 'user' : sm.senderId.toString(),
          content: msgContent,
          timestamp: ts,
          type: effectiveType,
          mediaUrl: effectiveMediaUrl,
          fileName: isSmText || isSmCall
              ? null
              : ((sm.fileName != null && sm.fileName!.trim().isNotEmpty)
                  ? sm.fileName
                  : cachedMessage?.fileName),
          isRead: isMe ? sm.isRead : (cachedMessage?.isRead ?? sm.isRead),
          isDelivered: isMe ? (sm.isDelivered || sm.isRead) : true,
          status: isMe ? sm.status : ((cachedMessage?.isRead ?? sm.isRead) ? 'read' : sm.status),
          isEdited: sm.isEdited,
          isDeleted: sm.isDeleted,
          isSaved: sm.isSaved,
          disappearType: sm.disappearType,
          expiresAt: DateTime.tryParse(sm.expiresAt ?? ''),
          updatedAt: DateTime.tryParse(sm.updatedAt ?? ''),
          reaction: sm.chatReact,
          replyToId: sm.replyToId,
          msgType: sm.msgType ?? (isSmCall ? 'call' : null),
          callId: sm.callId,
          callType: sm.callType,
          callStatus: sm.callStatus,
          callDuration: sm.callDuration,
          isForwarded: sm.forwardedFlag('chat_key_$targetChatId') ||
              (cachedMessage?.isForwarded ?? false),
        );

        if (!isMessageExpired(
          msg,
          chatDisappearType: chatDisappearType,
          keepReadSessionMessages: keepReadSessionMessages,
        )) {
          messages.add(msg);
        }
      }

      messages.sort((a, b) => a.timestamp.compareTo(b.timestamp));

      final mergedById = {
        for (final message in cachedMessages)
          if (!isMessageExpired(
            message,
            chatDisappearType: chatDisappearType,
            keepReadSessionMessages: keepReadSessionMessages,
          ))
            message.id: message,
      };
      for (final message in messages) {
        mergedById[message.id] = message;
      }
      final mergedAll =
          mergedById.values
              .where(
                (m) => !isMessageExpired(
                  m,
                  chatDisappearType: chatDisappearType,
                  keepReadSessionMessages: keepReadSessionMessages,
                ),
              )
              .toList()
            ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
      await LocalChatStorage.instance.cacheMessages(
        chatId,
        mergedAll,
        chatDisappearType: chatDisappearType,
        keepReadSessionMessages: keepReadSessionMessages,
      );

      return PaginatedMessagesResult(
        messages: messages,
        page: pageRes.page,
        totalPages: pageRes.totalPages,
        total: pageRes.total,
        hasMore: pageRes.hasMore,
      );
    } catch (e) {
      debugPrint('[ServerChatManager] Page $page load failed for $chatId: $e');
      final cached = await LocalChatStorage.instance.loadMessages(
        chatId,
        chatDisappearType: chatDisappearType,
        keepReadSessionMessages: keepReadSessionMessages,
      );
      return PaginatedMessagesResult(
        messages: cached,
        page: page,
        totalPages: page,
        total: cached.length,
        hasMore: false,
      );
    }
  }

  /// Loads latest message page
  Future<List<ChatMessage>> loadMessages(String chatId) async {
    final res = await loadMessagesPage(chatId, page: 1, limit: 20);
    return res.messages;
  }

  /// Sends a new message via REST API and Socket.IO
  Future<ChatMessage?> sendMessage({
    required String chatId,
    required String peerName,
    required String text,
    File? file,
    String? filePath,
    String? fileName,
    String? fileType,
    int? peerUserId,
    int? replyToId,
    bool forwarded = false,
  }) async {
    final requestUserId = ServerApiService.instance.currentUserId;
    final requestToken = ServerApiService.instance.authToken;
    final numericId = int.tryParse(chatId) ?? 0;
    ServerMessageModel? serverMessage;
    final clientId = 'local_${DateTime.now().millisecondsSinceEpoch}';

    final encryptedText = E2eCryptoService.instance.encryptText(
      forwarded ? addFwdMarker(text) : text,
      'chat_key_$chatId',
    );

    // Persist via REST API (single authoritative source of truth for message creation)
    if (numericId > 0) {
      try {
        serverMessage = await ServerApiService.instance.sendMessageREST(
          chatId: numericId,
          message: encryptedText,
          file: file,
          filePath: filePath,
          fileName: fileName,
          fileType: fileType,
          replyToId: replyToId,
          clientId: clientId,
        );
      } catch (e) {
        debugPrint('[SERVER CHAT] Send Message REST Error: $e');
        // Fallback to Socket.IO ONLY if REST fails and socket is connected
        if (SocketChatService.instance.isConnected) {
          try {
            await SocketChatService.instance.sendMessage(
              chatId: numericId,
              message: encryptedText,
              filePath: filePath,
              fileName: fileName,
              fileType: fileType,
              replyToId: replyToId,
              clientId: clientId,
            );
          } catch (_) {
            return null;
          }
        } else {
          return null;
        }
      }
    }

    DateTime timestamp = DateTime.now();
    if (serverMessage != null) {
      timestamp =
          DateTime.tryParse(serverMessage.createdAt)?.toLocal() ?? timestamp;
    }

    if (requestUserId != ServerApiService.instance.currentUserId ||
        requestToken != ServerApiService.instance.authToken) {
      return null;
    }

    final msg = ChatMessage(
      id:
          serverMessage?.id.toString() ??
          'local_${DateTime.now().millisecondsSinceEpoch}',
      senderId: 'user',
      content: text,
      timestamp: timestamp,
      type: fileType ?? (filePath != null ? 'image' : 'text'),
      mediaUrl: filePath,
      fileName: fileName,
      isRead: serverMessage?.isRead ?? false,
      isDelivered: serverMessage?.isDelivered ?? false,
      status: serverMessage?.status ?? 'sent',
      isEdited: serverMessage?.isEdited ?? false,
      replyToId: serverMessage?.replyToId ?? replyToId,
      isForwarded: forwarded,
    );

    await LocalChatStorage.instance.saveMessage(
      deviceId: chatId,
      peerName: peerName,
      message: msg,
      clearTyping: true,
      peerUserId: peerUserId,
    );

    unawaited(syncChats());

    return msg;
  }

  /// Marks a chat as read via Socket.IO & REST API
  Future<void> markChatRead(String chatId) async {
    final numericId = int.tryParse(chatId) ?? 0;
    if (numericId > 0) {
      if (SocketChatService.instance.isConnected) {
        SocketChatService.instance.markRead(chatHeadId: numericId);
      }
      unawaited(ServerApiService.instance.markChatRead(numericId));
    }
    await LocalChatStorage.instance.markAsRead(chatId);
  }

  /// Blocks a user by ID and updates local conversation state.
  Future<bool> blockUser(int userId) async {
    final success = await ServerApiService.instance.blockUser(userId);
    if (success) {
      final conversations = List<ChatConversation>.from(
        LocalChatStorage.instance.conversationsNotifier.value,
      );
      var updated = false;
      for (var i = 0; i < conversations.length; i++) {
        final c = conversations[i];
        if (c.peerUserId == userId || c.id == userId.toString()) {
          conversations[i] = c.copyWith(isBlocked: true);
          updated = true;
        }
      }
      if (updated) {
        LocalChatStorage.instance.conversationsNotifier.value = conversations;
      }
      unawaited(syncChats());
    }
    return success;
  }

  /// Unblocks a user by ID and updates local conversation state.
  Future<bool> unblockUser(int userId) async {
    final success = await ServerApiService.instance.unblockUser(userId);
    if (success) {
      final conversations = List<ChatConversation>.from(
        LocalChatStorage.instance.conversationsNotifier.value,
      );
      var updated = false;
      for (var i = 0; i < conversations.length; i++) {
        final c = conversations[i];
        if (c.peerUserId == userId || c.id == userId.toString()) {
          conversations[i] = c.copyWith(isBlocked: false);
          updated = true;
        }
      }
      if (updated) {
        LocalChatStorage.instance.conversationsNotifier.value = conversations;
      }
      unawaited(syncChats());
    }
    return success;
  }

  /// Gets the list of blocked users.
  Future<List<UserModel>> getBlockedUsers() async {
    return await ServerApiService.instance.getBlockedUsers();
  }

  /// Locks a chat by ID and updates local conversation state immediately.
  Future<bool> lockChat(int chatId) async {
    final success = await ServerApiService.instance.lockChat(chatId);
    final chatIdStr = chatId.toString();
    final conversations = List<ChatConversation>.from(
      LocalChatStorage.instance.conversationsNotifier.value,
    );
    var updated = false;
    for (var i = 0; i < conversations.length; i++) {
      final c = conversations[i];
      if (c.id == chatIdStr) {
        conversations[i] = c.copyWith(isLocked: true);
        updated = true;
      }
    }
    if (updated) {
      await LocalChatStorage.instance.replaceConversations(conversations);
    }
    unawaited(syncChats());
    return success;
  }

  /// Unlocks a chat by ID and updates local conversation state immediately.
  Future<bool> unlockChat(int chatId) async {
    final success = await ServerApiService.instance.unlockChat(chatId);
    final chatIdStr = chatId.toString();
    final conversations = List<ChatConversation>.from(
      LocalChatStorage.instance.conversationsNotifier.value,
    );
    var updated = false;
    for (var i = 0; i < conversations.length; i++) {
      final c = conversations[i];
      if (c.id == chatIdStr) {
        conversations[i] = c.copyWith(isLocked: false);
        updated = true;
      }
    }
    if (updated) {
      await LocalChatStorage.instance.replaceConversations(conversations);
    }
    unawaited(syncChats());
    return success;
  }

  /// Resolves server chat metadata (peer name, avatar, members) when a new chat event arrives.
  Future<void> _resolveChatDetailsAndSync(int chatId) async {
    final chatIdStr = chatId.toString();
    try {
      final details = await ServerApiService.instance.getChatDetails(chatId);
      if (details != null) {
        final currentUserId = ServerApiService.instance.currentUserId;
        final otherMembers = details.members
            .where((member) => member.id != currentUserId)
            .toList();
        final peer = otherMembers.isNotEmpty
            ? otherMembers.first
            : (details.members.isNotEmpty ? details.members.first : null);

        final name = details.isGroup
            ? (details.groupName ?? 'Group chat')
            : (peer?.name ?? 'User #$chatId');
        final avatar = details.isGroup
            ? (details.groupAvatar ?? '')
            : (peer?.avatar ?? details.groupAvatar ?? '');

        await LocalChatStorage.instance.updatePeerProfile(
          deviceId: chatIdStr,
          displayName: name,
          avatarUrl: avatar,
        );
      }
    } catch (e) {
      debugPrint('[SERVER CHAT] Resolve details failed for $chatId: $e');
    }
    unawaited(syncChats());
  }

  Future<void> _handleEditedMessage(Map<String, dynamic> event) async {
    var data = event;
    if (event['data'] is Map) {
      data = Map<String, dynamic>.from(event['data'] as Map);
    }
    if (data['message'] is Map) {
      data = Map<String, dynamic>.from(data['message'] as Map);
    }

    final messageId = (data['id'] ?? data['message_id'] ?? data['messageId'])
        ?.toString();
    final chatId =
        (data['chat_head_id'] ??
                data['chat_id'] ??
                data['chatHeadId'] ??
                data['chatId'] ??
                event['chat_head_id'] ??
                event['chat_id'])
            ?.toString();
    final rawValue = data['ciphertext'] ?? data['content'] ?? data['message'];
    final rawText = rawValue is String ? rawValue : null;
    if (messageId == null || chatId == null || rawText == null) return;

    final rawDecrypted = E2eCryptoService.instance.decryptText(
      rawText,
      'chat_key_$chatId',
    );
    final decryptedText = stripFwdMarker(rawDecrypted);
    // A failed encrypted decode returns the original ciphertext. Keeping the
    // previous local plaintext is safer than persisting ciphertext to disk.
    if (rawText.startsWith('ENC:v1:') && rawDecrypted == rawText) return;

    final messages = await LocalChatStorage.instance.loadMessages(chatId);
    final index = messages.indexWhere((message) => message.id == messageId);
    if (index < 0) return;

    final updated = messages[index].copyWith(
      content: decryptedText,
      isEdited: true,
    );
    await LocalChatStorage.instance.saveMessage(
      deviceId: chatId,
      peerName: 'Chat #$chatId',
      message: updated,
      markUnread: false,
    );
  }

  Future<void> _handleDeletedMessage(Map<String, dynamic> event) async {
    var data = event;
    if (event['data'] is Map) {
      data = Map<String, dynamic>.from(event['data'] as Map);
    }
    if (data['message'] is Map) {
      data = Map<String, dynamic>.from(data['message'] as Map);
    }
    final messageId = (data['id'] ?? data['message_id'] ?? data['messageId'])
        ?.toString();
    final chatId =
        (data['chat_head_id'] ??
                data['chat_id'] ??
                data['chatHeadId'] ??
                data['chatId'])
            ?.toString();
    if (messageId == null || chatId == null) return;

    final rawDeleteType = data['type'] ?? data['delete_type'];
    final deleteType = rawDeleteType is int
        ? rawDeleteType
        : int.tryParse(rawDeleteType?.toString() ?? '1') ?? 1;

    if (deleteType == 2) {
      // Delete for me
      await LocalChatStorage.instance.deleteLocalMessage(chatId, messageId);
      return;
    }

    // Delete for everyone (deleteType == 1)
    final messages = await LocalChatStorage.instance.loadMessages(chatId);
    final index = messages.indexWhere((message) => message.id == messageId);
    if (index < 0) return;
    await LocalChatStorage.instance.saveMessage(
      deviceId: chatId,
      peerName: 'Chat #$chatId',
      message: messages[index].copyWith(
        content: 'This message was deleted',
        isDeleted: true,
      ),
      markUnread: false,
    );
  }

  Future<void> _handleReactionEvent(Map<String, dynamic> event) async {
    var data = event;
    if (event['data'] is Map) {
      data = Map<String, dynamic>.from(event['data'] as Map);
    }
    if (data['message'] is Map) {
      data = Map<String, dynamic>.from(data['message'] as Map);
    }
    final messageId = (data['id'] ?? data['message_id'] ?? data['messageId'])
        ?.toString();
    final chatId =
        (data['chat_head_id'] ??
                data['chat_id'] ??
                data['chatHeadId'] ??
                data['chatId'])
            ?.toString();
    final reaction = normalizeChatReaction(
      data['chat_react'] ?? data['reaction'],
    );
    if (messageId == null || chatId == null || reaction == null) return;

    final messages = await LocalChatStorage.instance.loadMessages(chatId);
    final index = messages.indexWhere((message) => message.id == messageId);
    if (index < 0) return;
    await LocalChatStorage.instance.saveMessage(
      deviceId: chatId,
      peerName: 'Chat #$chatId',
      message: messages[index].copyWith(reaction: reaction),
      markUnread: false,
    );
  }

  Future<void> _handleTypingEvent(Map<String, dynamic> event) async {
    final data = event['data'] is Map
        ? Map<String, dynamic>.from(event['data'] as Map)
        : event;
    final chatId =
        (data['chat_head_id'] ??
                data['chat_id'] ??
                data['chatHeadId'] ??
                data['chatId'])
            ?.toString();
    if (chatId == null) return;
    final senderId = int.tryParse(
      (data['user_id'] ??
                  data['userId'] ??
                  data['sender_id'] ??
                  data['senderId'])
              ?.toString() ??
          '',
    );
    if (senderId != null &&
        senderId == ServerApiService.instance.currentUserId) {
      return;
    }
    final typingValue = data['is_typing'] ?? data['typing'] ?? data['isTyping'];
    final isTyping =
        typingValue == true ||
        typingValue == 1 ||
        typingValue?.toString().toLowerCase() == 'true';

    _typingTimers.remove(chatId)?.cancel();
    if (isTyping) {
      _typingChatIds.add(chatId);
    } else {
      _typingChatIds.remove(chatId);
    }

    final existingList = LocalChatStorage.instance.conversationsNotifier.value;
    final exists = existingList.any((c) => c.id == chatId);
    if (exists) {
      await LocalChatStorage.instance.updateConversation(
        chatId,
        (conversation) => conversation.copyWith(isTyping: isTyping),
      );
    } else if (isTyping) {
      unawaited(_resolveChatDetailsAndSync(int.parse(chatId)));
    }

    if (isTyping) {
      _typingTimers[chatId] = Timer(const Duration(seconds: 5), () {
        _typingTimers.remove(chatId);
        _typingChatIds.remove(chatId);
        unawaited(
          LocalChatStorage.instance.updateConversation(
            chatId,
            (conversation) => conversation.copyWith(isTyping: false),
          ),
        );
      });
    }
  }

  Future<void> _handlePresenceEvent(Map<String, dynamic> event) async {
    final data = event['data'] is Map
        ? Map<String, dynamic>.from(event['data'] as Map)
        : event;
    final userId = int.tryParse(
      (data['user_id'] ?? data['userId'] ?? data['id'])?.toString() ?? '',
    );

    final myUserId = ServerApiService.instance.currentUserId;
    if (myUserId != null && myUserId > 0 && userId != null && userId == myUserId) {
      // Do not process presence events for myself
      return;
    }

    PresenceStore.instance.updatePresence(event);

    final chatHeadId =
        (data['chat_head_id'] ?? data['chat_id'] ?? data['chatHeadId'])
            ?.toString();

    final rawOnline = data['is_online'] ?? data['online'] ?? data['status'];
    if (rawOnline == null) return;

    final isOnline =
        rawOnline == true ||
        rawOnline == 1 ||
        rawOnline.toString().toLowerCase() == 'online' ||
        rawOnline.toString().toLowerCase() == 'true';

    final rawLastSeen =
        data['last_seen_at'] ?? data['lastSeenAt'] ?? data['updated_at'];
    final parsedLastSeen =
        rawLastSeen != null
            ? DateTime.tryParse(rawLastSeen.toString())?.toLocal()
            : null;

    final conversations = LocalChatStorage.instance.conversationsNotifier.value;
    final matchingChatIds = <String>{};

    if (userId != null && userId > 0) {
      for (final c in conversations) {
        final effectivePeerId =
            c.peerUserId ?? (c.isGroup ? null : int.tryParse(c.id));
        if (effectivePeerId != null && effectivePeerId == userId) {
          matchingChatIds.add(c.id);
        } else if (!c.isGroup && c.id == userId.toString()) {
          matchingChatIds.add(c.id);
        }
      }
    }
    if (chatHeadId != null && chatHeadId.isNotEmpty && chatHeadId != '0') {
      matchingChatIds.add(chatHeadId);
    }

    for (final chatId in matchingChatIds) {
      await LocalChatStorage.instance.updateConversation(
        chatId,
        (conversation) => conversation.copyWith(
          isOnline: isOnline,
          lastSeenAt:
              isOnline
                  ? null
                  : (parsedLastSeen ?? conversation.lastSeenAt),
        ),
      );
    }
  }

  void _listenToSocketEvents() {
    final generation = ++_socketGeneration;
    for (final sub in _socketSubscriptions) {
      sub.cancel();
    }
    _socketSubscriptions.clear();

    _socketSubscriptions.add(
      SocketChatService.instance.onReconnected.listen((_) {
        if (generation == _socketGeneration &&
            ServerApiService.instance.authToken != null) {
          debugPrint('[SERVER CHAT] Socket reconnected — syncing chats & pending delivery ACKs.');
          unawaited(syncChats());
        }
      }),
    );

    // 1. New message
    _socketSubscriptions.add(
      SocketChatService.instance.onNewMessage.listen((sm) async {
        if (generation != _socketGeneration) return;
        final incomingChatId = sm.chatHeadId.toString();
        _typingTimers.remove(incomingChatId)?.cancel();
        _typingChatIds.remove(incomingChatId);
        final currentUserId = ServerApiService.instance.currentUserId;
        final isMe = currentUserId != null && sm.senderId == currentUserId;

        final plaintext = sm.decryptedContent('chat_key_${sm.chatHeadId}');
        final isSmCall = sm.msgType == 'call' || sm.callStatus != null || sm.callId != null;

        // Safety check: Ignore malformed socket message events that carry no valid message id, content, or media
        if (sm.id <= 0 ||
            (!sm.isDeleted &&
                plaintext.trim().isEmpty &&
                (sm.filePath == null || sm.filePath!.trim().isEmpty) &&
                !isSmCall)) {
          debugPrint(
            '[SERVER CHAT] Ignoring malformed socket new_message event with empty content for id=${sm.id}',
          );
          return;
        }

        final smFileType = sm.fileType?.toLowerCase().trim();
        final rawFilePath = sm.filePath?.trim();
        final rawFileName = sm.fileName?.trim();

        final rawMsgContent = sm.isDeleted
            ? 'This message was deleted'
            : (plaintext.isEmpty ? (sm.message ?? '') : plaintext);
        final msgContent = cleanMessageContentString(rawMsgContent);

        final msgText = msgContent.trim();
        final isGifContent = smFileType == 'image/gif' ||
            smFileType == 'gif' ||
            (msgText.startsWith('http://') || msgText.startsWith('https://')) &&
                (msgText.toLowerCase().contains('.gif') ||
                    msgText.toLowerCase().contains('giphy.com') ||
                    msgText.toLowerCase().contains('tenor.com'));

        final isStickerContent = smFileType == 'sticker' || msgText.startsWith('stk_');

        final isMediaContent = isGifContent ||
            isStickerContent ||
            (rawFilePath != null && rawFilePath.isNotEmpty) ||
            (rawFileName != null && rawFileName.isNotEmpty);

        final isSmText = !isSmCall &&
            !isMediaContent &&
            (smFileType == 'text' || smFileType == 'text/plain' || smFileType == null || smFileType.isEmpty);

        final effectiveType = isSmCall
            ? 'call'
            : (isStickerContent
                ? 'sticker'
                : (isGifContent
                    ? 'image/gif'
                    : (isSmText
                        ? 'text'
                        : (inferAttachmentType(
                              fileType: sm.fileType,
                              fileName: sm.fileName,
                              filePath: sm.filePath,
                            ) ??
                            'application/octet-stream'))));

        final effectiveMediaUrl = isSmText || isSmCall
            ? null
            : ((rawFilePath != null && rawFilePath.isNotEmpty)
                ? rawFilePath
                : (isGifContent ? msgText : null));

        final msg = ChatMessage(
          id: sm.id.toString(),
          senderId: isMe ? 'user' : sm.senderId.toString(),
          content: msgContent,
          timestamp:
              DateTime.tryParse(sm.createdAt)?.toLocal() ?? DateTime.now(),
          type: effectiveType,
          mediaUrl: effectiveMediaUrl,
          fileName: isSmText || isSmCall
              ? null
              : ((sm.fileName != null && sm.fileName!.trim().isNotEmpty)
                  ? sm.fileName
                  : null),
          isRead: isMe ? sm.isRead : false,
          isDelivered: isMe ? (sm.isDelivered || sm.isRead) : true,
          status: isMe ? sm.status : 'delivered',
          isEdited: sm.isEdited,
          isDeleted: sm.isDeleted,
          isSaved: sm.isSaved,
          disappearType: sm.disappearType,
          expiresAt: DateTime.tryParse(sm.expiresAt ?? ''),
          updatedAt: DateTime.tryParse(sm.updatedAt ?? ''),
          reaction: sm.chatReact,
          replyToId: sm.replyToId,
          msgType: sm.msgType ?? (isSmCall ? 'call' : null),
          callId: sm.callId,
          callType: sm.callType,
          callStatus: sm.callStatus,
          callDuration: sm.callDuration,
          isForwarded: sm.forwardedFlag('chat_key_${sm.chatHeadId}'),
        );

        final conversations =
            LocalChatStorage.instance.conversationsNotifier.value;
        final existing = conversations.cast<ChatConversation?>().firstWhere(
          (c) => c?.id == incomingChatId,
          orElse: () => null,
        );

        final peerName =
            existing != null &&
                !existing.name.startsWith('User #') &&
                !existing.name.startsWith('Chat #')
            ? existing.name
            : 'User #${sm.senderId}';

        await LocalChatStorage.instance.saveMessage(
          deviceId: incomingChatId,
          peerName: peerName,
          message: msg,
          markUnread: activeChatId != incomingChatId,
          clearTyping: true,
          peerUserId: isMe ? null : sm.senderId,
        );

        if (activeChatId == incomingChatId) {
          await LocalChatStorage.instance.markAsRead(incomingChatId);
        }

        if (!isMe && sm.chatHeadId > 0) {
          unawaited(ServerApiService.instance.markDeliveredREST(chatId: sm.chatHeadId));
          SocketChatService.instance.markDelivered(chatHeadId: sm.chatHeadId, messageId: sm.id);
        }

        // If thread is brand new or has placeholder name, resolve chat details in background
        if (existing == null ||
            existing.name.startsWith('User #') ||
            existing.name.startsWith('Chat #')) {
          unawaited(_resolveChatDetailsAndSync(sm.chatHeadId));
        }
      }),
    );

    // 2. Message edited
    _socketSubscriptions.add(
      SocketChatService.instance.onMessageEdited.listen((event) {
        if (generation == _socketGeneration) {
          unawaited(_handleEditedMessage(event));
        }
      }),
    );

    // 3. Message deleted
    _socketSubscriptions.add(
      SocketChatService.instance.onMessageDeleted.listen((event) {
        if (generation == _socketGeneration) {
          unawaited(_handleDeletedMessage(event));
        }
      }),
    );

    // 3b. Message Saved
    _socketSubscriptions.add(
      SocketChatService.instance.onMessageSaved.listen((event) async {
        if (generation != _socketGeneration) return;
        debugPrint('[SERVER CHAT] Socket message saved event: $event');
        final chatId =
            (event['chat_head_id'] ?? event['chatHeadId'] ?? event['chat_id'])
                ?.toString();
        final messageId =
            (event['message_id'] ?? event['messageId'] ?? event['id'])
                ?.toString();
        final isSaved =
            event['is_saved'] == true ||
            event['isSaved'] == true ||
            event['is_saved'] == 1;

        if (chatId != null && messageId != null) {
          final messages =
              await LocalChatStorage.instance.loadMessages(chatId);
          final index = messages.indexWhere((m) => m.id == messageId);
          if (index >= 0) {
            final updatedMsg = messages[index].copyWith(isSaved: isSaved);
            final conversations =
                LocalChatStorage.instance.conversationsNotifier.value;
            final existing =
                conversations.cast<ChatConversation?>().firstWhere(
                      (c) => c?.id == chatId,
                      orElse: () => null,
                    );
            await LocalChatStorage.instance.saveMessage(
              deviceId: chatId,
              peerName: existing?.name ?? 'Chat #$chatId',
              message: updatedMsg,
              markUnread: false,
            );
          }
        }
      }),
    );

    _socketSubscriptions.add(
      SocketChatService.instance.onMessageReaction.listen((event) {
        if (generation == _socketGeneration) {
          unawaited(_handleReactionEvent(event));
        }
      }),
    );

    // 4. Messages read
    _socketSubscriptions.add(
      SocketChatService.instance.onRead.listen((raw) async {
        if (generation != _socketGeneration) return;
        debugPrint('[SERVER CHAT] Socket messages read event: $raw');

        var data = raw;
        if (data['data'] is Map) {
          data = Map<String, dynamic>.from(data['data'] as Map);
        }

        final chatId = (data['chat_head_id'] ??
                data['chat_id'] ??
                data['chatHeadId'] ??
                data['chatId'])
            ?.toString();

        final rawReader = data['reader_id'] ??
            data['readerId'] ??
            data['read_by'] ??
            data['readBy'] ??
            data['by_user_id'] ??
            data['by_user'] ??
            data['byUser'] ??
            data['user_id'] ??
            data['userId'];

        final readerId = int.tryParse(rawReader?.toString() ?? '');
        final currentUserId = ServerApiService.instance.currentUserId ?? LocalChatStorage.instance.accountId;
        final conversations = LocalChatStorage.instance.conversationsNotifier.value;
        final convMatch = conversations.cast<ChatConversation?>().firstWhere(
          (c) => c?.id == chatId,
          orElse: () => null,
        );
        final peerUserId = convMatch?.peerUserId ?? (chatId != null ? int.tryParse(chatId) : null);

        if (chatId == null || chatId.isEmpty) return;

        // Ignore read events triggered by ourselves
        if (currentUserId != null && readerId == currentUserId) {
          debugPrint('[SERVER CHAT] Ignoring self-triggered read event (readerId=$readerId, currentUserId=$currentUserId)');
          return;
        }

        // Must be triggered by the peer
        if (peerUserId != null && readerId != null && readerId != peerUserId) {
          debugPrint('[SERVER CHAT] Ignoring read event not from peer (readerId=$readerId, peerUserId=$peerUserId)');
          return;
        }

        final rawReadAt = data['last_read_at'] ??
            data['lastReadAt'] ??
            data['read_at'] ??
            data['readAt'] ??
            data['seen_at'] ??
            data['seenAt'] ??
            data['updated_at'] ??
            data['updatedAt'];

        final lastReadAt = DateTime.tryParse(rawReadAt?.toString() ?? '');

        debugPrint('[SERVER CHAT] Processing peer read event for chatId=$chatId (readerId=$readerId, lastReadAt=$lastReadAt)');

        await LocalChatStorage.instance.markAllOutgoingMessagesAsRead(
          chatId,
          readThrough: lastReadAt,
        );
      }),
    );

    // 4b. Messages delivered
    _socketSubscriptions.add(
      SocketChatService.instance.onDelivered.listen((raw) async {
        if (generation != _socketGeneration) return;
        debugPrint('[SERVER CHAT] Socket messages delivered event: $raw');

        var data = raw;
        if (data['data'] is Map) {
          data = Map<String, dynamic>.from(data['data'] as Map);
        }

        final chatId =
            (data['chat_head_id'] ??
                    data['chat_id'] ??
                    data['chatHeadId'] ??
                    data['chatId'])
                ?.toString();
        if (chatId == null || chatId.isEmpty) return;

        final rawActor = data['delivered_by'] ??
            data['deliveredBy'] ??
            data['receiver_id'] ??
            data['receiverId'] ??
            data['user_id'] ??
            data['userId'];
        final actorId = int.tryParse(rawActor?.toString() ?? '');
        final currentUserId =
            ServerApiService.instance.currentUserId ?? LocalChatStorage.instance.accountId;
        if (currentUserId != null && actorId != null && actorId == currentUserId) {
          return;
        }

        final deliveredIds = <String>[];
        final singleId = (data['message_id'] ?? data['messageId'] ?? data['id'])?.toString();
        if (singleId != null && singleId.isNotEmpty) {
          deliveredIds.add(singleId);
        }
        final rawList = data['message_ids'] ?? data['messageIds'] ?? data['delivered'];
        if (rawList is List) {
          for (final item in rawList) {
            final s = item?.toString().trim();
            if (s != null && s.isNotEmpty) deliveredIds.add(s);
          }
        }

        final rawDeliveredAt = data['delivered_at'] ??
            data['deliveredAt'] ??
            data['updated_at'] ??
            data['updatedAt'];
        final deliveredAt = DateTime.tryParse(rawDeliveredAt?.toString() ?? '')?.toLocal();

        await LocalChatStorage.instance.markAllOutgoingMessagesAsDelivered(
          chatId,
          messageIds: deliveredIds.isEmpty ? null : deliveredIds,
          deliveredThrough: deliveredAt,
        );
      }),
    );

    _socketSubscriptions.add(
      SocketChatService.instance.onTyping.listen((event) {
        if (generation == _socketGeneration) {
          unawaited(_handleTypingEvent(event));
        }
      }),
    );
    _socketSubscriptions.add(
      SocketChatService.instance.onPresence.listen((event) {
        if (generation == _socketGeneration) {
          unawaited(_handlePresenceEvent(event));
        }
      }),
    );
  }

  /// Toggles profile visibility for a user (`POST /users/:userId/unshow-profile` or `/show-profile`).
  Future<bool> toggleProfileVisibility(String chatId, int userId, bool hide) async {
    final currentUserId = ServerApiService.instance.currentUserId;
    var targetUserId = userId;

    // Safety check: Ensure targetUserId is the OTHER user's ID, NOT our own currentUserId
    if (targetUserId == currentUserId || targetUserId <= 0) {
      final list = LocalChatStorage.instance.conversationsNotifier.value;
      final conv = list.firstWhere(
        (c) => c.id == chatId,
        orElse: () => ChatConversation(
          id: chatId,
          name: '',
          avatarUrl: '',
          lastMessage: '',
          lastMessageTime: '',
          messages: const [],
        ),
      );
      if (conv.peerUserId != null && conv.peerUserId! > 0 && conv.peerUserId != currentUserId) {
        targetUserId = conv.peerUserId!;
      } else if (!conv.isGroup) {
        final parsed = int.tryParse(chatId);
        if (parsed != null && parsed > 0 && parsed != currentUserId) {
          targetUserId = parsed;
        }
      }
    }

    if (targetUserId <= 0 || targetUserId == currentUserId) {
      debugPrint('[SERVER CHAT] Invalid targetUserId for hide profile: $targetUserId (currentUserId=$currentUserId)');
      return false;
    }

    debugPrint('[SERVER CHAT] Toggling profile visibility for peer $targetUserId (hide=$hide)');
    final success = hide
        ? await ServerApiService.instance.hideProfileFromUser(targetUserId)
        : await ServerApiService.instance.showProfileToUser(targetUserId);

    if (success) {
      final list = List<ChatConversation>.from(
        LocalChatStorage.instance.conversationsNotifier.value,
      );
      final idx = list.indexWhere((c) => c.id == chatId);
      if (idx >= 0) {
        list[idx] = list[idx].copyWith(isProfileHidden: hide);
        await LocalChatStorage.instance.replaceConversations(list);
      }
    }
    return success;
  }
}
