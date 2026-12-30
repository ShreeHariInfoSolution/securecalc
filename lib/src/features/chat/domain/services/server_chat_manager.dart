import 'dart:async';
import '../../../../core/config/shared_chat_theme.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../../core/network/network_exceptions.dart';
import '../entities/chat_conversation.dart';
import '../entities/chat_message.dart';
import '../models/server_models.dart';
import '../utils/chat_link_parser.dart';
import '../utils/forward_marker.dart';
import 'delivery_ack_service.dart';
import 'e2e_crypto_service.dart';
import 'local_chat_storage.dart';
import 'outgoing_attachment_manager.dart';
import 'outgoing_message_queue_service.dart';
import 'presence_store.dart';
import 'server_api_service.dart';
import 'socket_chat_service.dart';

class SendMessageResult {
  final ChatMessage? message;
  final String? error;
  final bool isOffline;
  final bool isTimeout;
  final int? statusCode;

  const SendMessageResult({
    this.message,
    this.error,
    this.isOffline = false,
    this.isTimeout = false,
    this.statusCode,
  });
}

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

  /// In-memory verified Locked Chat PIN for the current unlocked session.
  /// Never persisted to disk; cleared on logout or when app goes to background.
  String? _sessionLockPin;
  String? get sessionLockPin => _sessionLockPin;
  bool get hasSessionLockPin =>
      _sessionLockPin != null && _sessionLockPin!.isNotEmpty;

  void setSessionLockPin(String pin) {
    _sessionLockPin = pin;
  }

  void clearSessionLockPin() {
    _sessionLockPin = null;
  }

  int _socketGeneration = 0;

  final List<StreamSubscription> _socketSubscriptions = [];
  final Map<String, Timer> _typingTimers = {};
  final Set<String> _typingChatIds = {};
  final Map<String, int> _lastAckedMessageIdByChat = {};

  final _groupRemovedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupUpdatedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupMembersUpdatedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupRoleUpdatedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupJoinRequestController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupJoinRequestReviewedController =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get onGroupRemoved =>
      _groupRemovedController.stream;
  Stream<Map<String, dynamic>> get onGroupUpdated =>
      _groupUpdatedController.stream;
  Stream<Map<String, dynamic>> get onGroupMembersUpdated =>
      _groupMembersUpdatedController.stream;
  Stream<Map<String, dynamic>> get onGroupRoleUpdated =>
      _groupRoleUpdatedController.stream;
  Stream<Map<String, dynamic>> get onGroupJoinRequest =>
      _groupJoinRequestController.stream;
  Stream<Map<String, dynamic>> get onGroupJoinRequestReviewed =>
      _groupJoinRequestReviewedController.stream;

  /// Ends the active account session, clears local chat cache, profile preferences, and media attachments.
  Future<void> logout() async {
    _socketGeneration++;
    clearSessionLockPin();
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
    await OutgoingMessageQueueService.instance.clearForLogout();
    await OutgoingAttachmentManager.instance.clearForLogout();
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
      unawaited(
        OutgoingMessageQueueService.instance.initForAccount(
          ServerApiService.instance.currentUserId,
        ),
      );
      unawaited(
        OutgoingAttachmentManager.instance.initForAccount(
          ServerApiService.instance.currentUserId,
        ),
      );
      await syncChats();
    }
  }

  final Set<int> _resolvingPeerIds = {};

  Future<void> _resolvePeerProfile(int userId, int chatId) async {
    final existingLocal = LocalChatStorage.instance.conversationsNotifier.value
        .cast<ChatConversation?>()
        .firstWhere((c) => c?.id == chatId.toString(), orElse: () => null);
    if (existingLocal?.isGroup == true) return;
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
  DateTime? _lastRestDeliverySyncAt;
  Future<int>? _restDeliverySyncInFlight;

  /// Pure-HTTP delivery catch-up (`GET /chats` -> `POST /chats/delivered`).
  /// Never touches `SocketChatService`, so locked Calculator sessions remain
  /// strictly Offline while still flipping sender ticks to delivered (`✓✓`).
  Future<int> syncDeliveryReceiptsRestOnly({
    Duration minInterval = const Duration(seconds: 10),
    Future<ServerChatListPageModel> Function()? fetchChatsOverride,
    Future<bool> Function(int chatId, int? messageId)? ackOverride,
  }) async {
    final token = ServerApiService.instance.authToken;
    if (fetchChatsOverride == null && (token == null || token.isEmpty)) {
      return 0;
    }

    final inFlight = _restDeliverySyncInFlight;
    if (inFlight != null) return inFlight;

    final now = DateTime.now();
    final last = _lastRestDeliverySyncAt;
    if (fetchChatsOverride == null &&
        last != null &&
        now.difference(last) < minInterval) {
      return 0;
    }

    Future<int> run() async {
      try {
        final pageRes = await (fetchChatsOverride?.call() ??
            ServerApiService.instance.getChatsPage(page: 1, limit: 30));
        _lastRestDeliverySyncAt = DateTime.now();
        final currentUserId = pageRes.viewerId > 0
            ? pageRes.viewerId
            : ServerApiService.instance.currentUserId;

        var ackCount = 0;
        for (final sc in pageRes.chats) {
          if (sc.id <= 0) continue;
          final chatIdStr = sc.id.toString();
          final isIncomingLastMsg = sc.lastMessageId != null &&
              sc.lastMessageSenderId != null &&
              currentUserId != null &&
              sc.lastMessageSenderId != currentUserId;
          final isLastPendingDelivery = isIncomingLastMsg &&
              (sc.lastMessageIsDelivered == false ||
                  (sc.lastMessageIsDelivered == null &&
                      sc.lastMessageIsRead != true &&
                      sc.lastMessageStatus?.toLowerCase().trim() == 'sent'));
          final hasPendingIncomingDelivery = sc.hasUndeliveredIncoming ||
              sc.unreadCount > 0 ||
              isLastPendingDelivery;
          if (!hasPendingIncomingDelivery) continue;

          final targetMsgId =
              isIncomingLastMsg && !sc.hasUndeliveredIncoming ? sc.lastMessageId : null;
          final ackMarker = sc.lastMessageId ?? -1;
          if (sc.hasUndeliveredIncoming ||
              _lastAckedMessageIdByChat[chatIdStr] != ackMarker) {
            _lastAckedMessageIdByChat[chatIdStr] = ackMarker;
            final ok = await (ackOverride != null
                ? ackOverride(sc.id, targetMsgId)
                : DeliveryAckService.instance.ackDelivered(
                    chatId: sc.id,
                    messageId: targetMsgId,
                    force: sc.hasUndeliveredIncoming,
                  ));
            if (ok) ackCount++;
          }
        }
        return ackCount;
      } catch (e) {
        debugPrint('[SERVER CHAT MANAGER] syncDeliveryReceiptsRestOnly error: $e');
        return 0;
      }
    }

    final future = run();
    _restDeliverySyncInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_restDeliverySyncInFlight, future)) {
        _restDeliverySyncInFlight = null;
      }
    }
  }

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
    bool fetchedLockedChats = false;
    final activeLockPin = _sessionLockPin;
    if (activeLockPin != null && activeLockPin.isNotEmpty) {
      try {
        final lockedPage = await ServerApiService.instance.getLockedChats(
          pin: activeLockPin,
          limit: 100,
        );
        fetchedLockedChats = !lockedPage.hasMore;
        for (final lc in lockedPage.chats) {
          lockedChatIds.add(lc.id.toString());
          if (!allServerChats.any((sc) => sc.id == lc.id)) {
            allServerChats.add(lc);
          }
        }
      } on ApiException catch (e) {
        if (e.statusCode == 401 || e.statusCode == 403 || e.statusCode == 429) {
          clearSessionLockPin();
        }
      } catch (_) {}
    }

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

      // Reconcile chat-level watermarks from GET /api/chats across ALL outgoing messages
      // (even when the peer already replied so last_message is no longer ours).
      final serverDeliveredWatermark =
          DateTime.tryParse(sc.lastOutgoingDeliveredAt ?? '')?.toLocal() ??
              ((sc.lastMessageSenderId == currentUserId &&
                      sc.lastMessageIsDelivered == true)
                  ? serverLastMsgTime
                  : null);
      final serverReadWatermark =
          DateTime.tryParse(sc.lastOutgoingReadAt ?? '')?.toLocal() ??
              ((sc.lastMessageSenderId == currentUserId &&
                      sc.lastMessageIsRead == true)
                  ? serverLastMsgTime
                  : null);

      if (serverReadWatermark != null) {
        for (var i = 0; i < cachedMessages.length; i++) {
          final m = cachedMessages[i];
          if (m.senderId == 'user' &&
              m.status.toLowerCase() != 'sending' &&
              m.status.toLowerCase() != 'queued' &&
              m.status.toLowerCase() != 'failed' &&
              !m.id.startsWith('local_') &&
              !m.timestamp.isAfter(serverReadWatermark) &&
              (!m.isRead || !m.isDelivered || !m.allDelivered)) {
            cachedMessages[i] = m.copyWith(
              isRead: true,
              isDelivered: true,
              allDelivered: true,
              readAt: m.readAt ?? serverReadWatermark,
              deliveredAt: m.deliveredAt ?? serverDeliveredWatermark ?? serverReadWatermark,
              status: 'read',
            );
          }
        }
        unawaited(
          LocalChatStorage.instance.markAllOutgoingMessagesAsRead(
            chatIdStr,
            readThrough: serverReadWatermark,
          ),
        );
      } else if (serverDeliveredWatermark != null) {
        for (var i = 0; i < cachedMessages.length; i++) {
          final m = cachedMessages[i];
          if (m.senderId == 'user' &&
              (!m.isDelivered || !m.allDelivered) &&
              !m.isRead &&
              m.status.toLowerCase() != 'sending' &&
              m.status.toLowerCase() != 'queued' &&
              m.status.toLowerCase() != 'failed' &&
              !m.id.startsWith('local_') &&
              !m.timestamp.isAfter(serverDeliveredWatermark)) {
            cachedMessages[i] = m.copyWith(
              isDelivered: true,
              allDelivered: true,
              deliveredAt: m.deliveredAt ?? serverDeliveredWatermark,
              status: 'delivered',
            );
          }
        }
        unawaited(
          LocalChatStorage.instance.markAllOutgoingMessagesAsDelivered(
            chatIdStr,
            deliveredThrough: serverDeliveredWatermark,
          ),
        );
      }

      // Recipient catch-up: ACK any chat with undelivered incoming messages
      final isIncomingLastMsg = sc.lastMessageId != null &&
          sc.lastMessageSenderId != null &&
          currentUserId != null &&
          sc.lastMessageSenderId != currentUserId;
      final isLastPendingDelivery = isIncomingLastMsg &&
          (sc.lastMessageIsDelivered == false ||
              (sc.lastMessageIsDelivered == null &&
                  sc.lastMessageIsRead != true &&
                  sc.lastMessageStatus?.toLowerCase().trim() == 'sent'));
      final hasPendingIncomingDelivery = sc.hasUndeliveredIncoming ||
          sc.unreadCount > 0 ||
          isLastPendingDelivery;
      if (sc.id > 0 && hasPendingIncomingDelivery) {
        final targetMsgId =
            isIncomingLastMsg && !sc.hasUndeliveredIncoming ? sc.lastMessageId : null;
        final ackMarker = sc.lastMessageId ?? -1;
        if (sc.hasUndeliveredIncoming || _lastAckedMessageIdByChat[chatIdStr] != ackMarker) {
          _lastAckedMessageIdByChat[chatIdStr] = ackMarker;
          unawaited(
            DeliveryAckService.instance.ackDelivered(
              chatId: sc.id,
              messageId: targetMsgId,
              force: sc.hasUndeliveredIncoming,
            ),
          );
          SocketChatService.instance.markDelivered(
            chatHeadId: sc.id,
            messageId: targetMsgId,
          );
        }
      }
      final otherMembers = sc.isGroup
          ? const <UserModel>[]
          : sc.members
              .where((member) => member.id != currentUserId)
              .toList();
      final peer = sc.isGroup
          ? null
          : (otherMembers.isNotEmpty
              ? otherMembers.first
              : (sc.members.isNotEmpty ? sc.members.first : null));

      // Determine peer display name: PRESERVE valid non-generic name from local if API gives generic
      String peerDisplayName = peer?.name ?? '';
      final isApiPeerGeneric =
          peerDisplayName.trim().isEmpty ||
          peerDisplayName == 'User' ||
          peerDisplayName.startsWith('User #');

      if (!sc.isGroup && isApiPeerGeneric && liveLocal != null) {
        final localName = liveLocal.name;
        if (localName.isNotEmpty &&
            !localName.startsWith('User #') &&
            !localName.startsWith('Chat #') &&
            localName != 'User') {
          peerDisplayName = localName;
        }
      }

      if (!sc.isGroup &&
          (peerDisplayName.trim().isEmpty || peerDisplayName == 'User')) {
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
      if (!sc.isGroup &&
          peer != null &&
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

      String sanitizeAvatar(String? raw) {
        if (raw == null) return '';
        final t = raw.trim();
        if (t.isEmpty) return '';
        final l = t.toLowerCase();
        if (l == 'null' || l == 'undefined') return '';
        return t;
      }

      final avatar = sc.isGroup
          ? sanitizeAvatar(sc.groupAvatar)
          : (sanitizeAvatar(peer?.avatar).isNotEmpty
                ? sanitizeAvatar(peer?.avatar)
                : (sanitizeAvatar(liveLocal?.avatarUrl).isNotEmpty
                      ? sanitizeAvatar(liveLocal?.avatarUrl)
                      : sanitizeAvatar(sc.groupAvatar)));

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
      final bool isApiSystemLastMsg = sc.lastMessageMsgType == 'system';
      String lastMsgText;
      if (isLocalStateNewer &&
          liveLocal != null &&
          liveLocal.lastMessage.isNotEmpty) {
        lastMsgText = liveLocal.lastMessage;
      } else if (isApiSystemLastMsg) {
        lastMsgText = cleanMessageContentString(
          sc.lastMessage ?? sc.lastMessageCiphertext ?? '',
        );
        if (lastMsgText.isEmpty) lastMsgText = 'Group update';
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
      final livePresence = (!sc.isGroup && peer != null)
          ? PresenceStore.instance.getPresence(peer.id)
          : null;

      if (!sc.isGroup && peer != null && livePresence == null) {
        PresenceStore.instance.updatePresence({
          'user_id': peer.id,
          'is_online': peer.isOnline,
          'last_seen_at': peer.lastSeenAt,
          'last_seen_text': peer.lastSeenText ?? (peer.isOnline ? 'online' : null),
          'chat_head_id': chatIdStr,
        });
      }

      final isOnline = sc.isGroup
          ? false
          : (livePresence != null
                ? livePresence.isOnline
                : (peer?.isOnline == true || (liveLocal?.isOnline ?? false)));
      final peerLastSeen = (!sc.isGroup && peer?.lastSeenAt != null)
          ? DateTime.tryParse(peer!.lastSeenAt!)?.toLocal()
          : null;
      final lastSeenAt = sc.isGroup ? null : (peerLastSeen ?? liveLocal?.lastSeenAt);

      final isTyping =
          _typingChatIds.contains(chatIdStr) || (liveLocal?.isTyping ?? false);
      final isPinned = liveLocal?.isPinned ?? false;
      final isMuted = liveLocal?.isMuted ?? false;
      final isArchived = liveLocal?.isArchived ?? false;
      final isProfileHidden = sc.isGroup
          ? false
          : (liveLocal != null
                ? liveLocal.isProfileHidden
                : (peer != null ? !peer.profileVisible : false));
      final isLocked = lockedChatIds.contains(chatIdStr) || sc.isLocked;

      final bool lastMsgIsSystem = isLocalStateNewer && newestCachedMessage != null
          ? newestCachedMessage.isSystemMessage
          : isApiSystemLastMsg;

      final bool lastMsgIsMe = lastMsgIsSystem
          ? false
          : (isLocalStateNewer && newestCachedMessage != null
              ? newestCachedMessage.senderId == 'user'
              : (sc.lastMessageSenderId != null &&
                  currentUserId != null &&
                  sc.lastMessageSenderId == currentUserId));

      final bool? lastMsgIsRead = lastMsgIsMe
          ? ((isLocalStateNewer && newestCachedMessage != null)
              ? newestCachedMessage.isRead
              : (sc.lastMessageIsRead == true ||
                  (serverReadWatermark != null &&
                      serverLastMsgTime != null &&
                      !serverLastMsgTime.isAfter(serverReadWatermark))))
          : (lastMsgIsSystem ? null : sc.lastMessageIsRead);

      final bool? lastMsgIsDelivered = lastMsgIsMe
          ? ((lastMsgIsRead == true) ||
              ((isLocalStateNewer && newestCachedMessage != null)
                  ? (newestCachedMessage.isDelivered &&
                      newestCachedMessage.allDelivered)
                  : (sc.lastMessageIsDelivered == true ||
                      (serverDeliveredWatermark != null &&
                          serverLastMsgTime != null &&
                          !serverLastMsgTime.isAfter(
                            serverDeliveredWatermark,
                          )))))
          : (lastMsgIsSystem ? null : sc.lastMessageIsDelivered);

      final prevDelivWatermark = liveLocal?.lastOutgoingDeliveredAt;
      final mergedDelivWatermark = (serverDeliveredWatermark != null &&
              (prevDelivWatermark == null ||
                  serverDeliveredWatermark.isAfter(prevDelivWatermark)))
          ? serverDeliveredWatermark
          : prevDelivWatermark;

      final prevReadWatermark = liveLocal?.lastOutgoingReadAt;
      final mergedReadWatermark = (serverReadWatermark != null &&
              (prevReadWatermark == null ||
                  serverReadWatermark.isAfter(prevReadWatermark)))
          ? serverReadWatermark
          : prevReadWatermark;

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
        memberNames: sc.members.isNotEmpty
            ? {for (final member in sc.members) member.id: member.name}
            : (liveLocal?.memberNames ?? const {}),
        isPinned: isPinned,
        isMuted: isMuted,
        isArchived: isArchived,
        isBlocked: sc.isBlocked,
        isProfileHidden: isProfileHidden,
        isLocked: isLocked,
        backgroundUrl: sc.sharedTheme.fields.containsKey('background_url')
            ? sc.sharedTheme.backgroundUrl
            : sc.backgroundUrl ?? liveLocal?.backgroundUrl,
        lastOutgoingDeliveredAt: mergedDelivWatermark,
        lastOutgoingReadAt: mergedReadWatermark,
        hasUndeliveredIncoming: sc.hasUndeliveredIncoming,
        lastMessageSenderId: sc.lastMessageSenderId,
        lastMessageIsMe: lastMsgIsMe,
        lastMessageIsDelivered: lastMsgIsDelivered,
        lastMessageIsRead: lastMsgIsRead,
        description: sc.description ?? liveLocal?.description,
        joinMode: sc.joinMode.isNotEmpty
            ? sc.joinMode
            : (liveLocal?.joinMode ?? 'anyone'),
        myRole: sc.myRole ?? liveLocal?.myRole,
        isCreator: sc.isCreator || (liveLocal?.isCreator ?? false),
        pendingRequestsCount: sc.pendingRequestsCount > 0
            ? sc.pendingRequestsCount
            : (liveLocal?.pendingRequestsCount ?? 0),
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
        c.id: fetchedLockedChats
            ? c.copyWith(isLocked: lockedChatIds.contains(c.id))
            : c,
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
    OutgoingMessageQueueService.instance.onConnectivityChanged(isLikelyOnline: true);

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
    bool persistToCache = true,
    List<ChatMessage>? cachedMessagesOverride,
    bool rethrowOnError = false,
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

      final cachedMessages = cachedMessagesOverride ??
          await LocalChatStorage.instance.loadMessages(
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
        final targetChatId = sm.chatHeadId > 0 ? sm.chatHeadId : numericId;

        DateTime ts;
        try {
          ts = DateTime.parse(sm.createdAt).toLocal();
        } catch (_) {
          ts = DateTime.tryParse(sm.updatedAt ?? '')?.toLocal() ??
              cachedById[sm.id.toString()]?.timestamp ??
              DateTime.now();
        }

        if (clearedAtMs != null && ts.millisecondsSinceEpoch <= clearedAtMs) {
          continue;
        }

        if (sm.msgType == 'system') {
          final sysText = cleanMessageContentString(
            sm.message?.isNotEmpty == true ? sm.message : sm.ciphertext,
          );
          final sysMsg = ChatMessage(
            id: sm.id.toString(),
            senderId: 'system',
            content: sysText,
            timestamp: ts,
            type: 'system',
            mediaUrl: null,
            fileName: null,
            isRead: true,
            isDelivered: true,
            status: 'sent',
            clientId: sm.clientId,
            allDelivered: true,
            isEdited: false,
            isDeleted: sm.isDeleted,
            isSaved: false,
            disappearType: sm.disappearType,
            expiresAt: DateTime.tryParse(sm.expiresAt ?? ''),
            updatedAt: DateTime.tryParse(sm.updatedAt ?? ''),
            msgType: 'system',
          );
          if (!isMessageExpired(
            sysMsg,
            chatDisappearType: chatDisappearType,
            keepReadSessionMessages: keepReadSessionMessages,
          )) {
            messages.add(sysMsg);
          }
          continue;
        }

        final isMe = currentUserId != null && sm.senderId == currentUserId;
        final plaintext = sm.decryptedContent('chat_key_$targetChatId');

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

        final conv = LocalChatStorage.instance.getConversationSync(chatId);
        final isGroupChat = conv?.isGroup ?? false;
        final smAllDelivered = isGroupChat
            ? (sm.allDelivered ?? (sm.isRead || sm.isDelivered))
            : (sm.allDelivered ?? true);
        final smEffectiveDelivered = isMe
            ? (sm.isRead || (sm.isDelivered && smAllDelivered))
            : true;
        final smEffectiveStatus = isMe
            ? (sm.isRead
                ? 'read'
                : (smEffectiveDelivered ? 'delivered' : 'sent'))
            : ((cachedMessage?.isRead ?? sm.isRead) ? 'read' : sm.status);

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
          isDelivered: smEffectiveDelivered,
          status: smEffectiveStatus,
          deliveredAt: DateTime.tryParse(sm.deliveredAt ?? '')?.toLocal(),
          readAt: DateTime.tryParse(sm.readAt ?? '')?.toLocal(),
          clientId: sm.clientId ?? cachedMessage?.clientId,
          allDelivered: smAllDelivered,
          isEdited: sm.isEdited,
          isDeleted: sm.isDeleted,
          isSaved: sm.isSaved,
          disappearType: sm.disappearType,
          expiresAt: DateTime.tryParse(sm.expiresAt ?? ''),
          updatedAt: DateTime.tryParse(sm.updatedAt ?? ''),
          reaction: sm.chatReact,
          replyToId: sm.replyToId ?? cachedMessage?.replyToId,
          replySender: cachedMessage?.replySender,
          replyPreview: cachedMessage?.replyPreview,
          msgType: sm.msgType ?? (isSmCall ? 'call' : null),
          callId: sm.callId,
          callType: sm.callType,
          callStatus: sm.callStatus,
          callDuration: sm.callDuration,
          isForwarded: sm.forwardedFlag('chat_key_$targetChatId') ||
              (cachedMessage?.isForwarded ?? false),
          bundleId:
              sm.bundleId('chat_key_$targetChatId') ?? cachedMessage?.bundleId,
          mediaAspectRatio: sm.mediaAspect('chat_key_$targetChatId') ??
              cachedMessage?.mediaAspectRatio,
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

      // Catch-up ACK only when page 1 actually contains undelivered incoming messages
      if (page == 1 && numericId > 0) {
        final hasUndelivered = pageRes.messages.any(
          (sm) =>
              sm.msgType != 'system' &&
              currentUserId != null &&
              sm.senderId != currentUserId &&
              !sm.isDelivered &&
              !sm.isRead,
        );
        if (hasUndelivered) {
          unawaited(DeliveryAckService.instance.ackDelivered(chatId: numericId));
          SocketChatService.instance.markDelivered(chatHeadId: numericId);
        }
      }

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
        ChatMessage? removedLocal;
        final msgClientId = message.clientId?.trim() ?? '';
        if (msgClientId.isNotEmpty) {
          final matchingKeys = mergedById.entries
              .where(
                (entry) =>
                    entry.key == msgClientId ||
                    ((entry.value.id.startsWith('local_') ||
                            entry.value.id.startsWith('fwd_') ||
                            entry.value.id.startsWith('temp_')) &&
                        entry.value.clientId == msgClientId),
              )
              .map((entry) => entry.key)
              .toList();
          for (final key in matchingKeys) {
            removedLocal ??= mergedById.remove(key);
          }
        }
        final existing = mergedById[message.id] ?? removedLocal;
        mergedById[message.id] =
            existing != null ? existing.mergeOneWay(message) : message;
      }
      if (persistToCache) {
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

        // Enrich replies with a persisted preview snapshot while the target is in memory
        final senderLabel = LocalChatStorage.instance.getConversationSync(chatId)?.name;
        for (var i = 0; i < mergedAll.length; i++) {
          final m = mergedAll[i];
          if (m.replyToId != null &&
              (m.replyPreview == null || m.replyPreview!.isEmpty)) {
            final target = mergedById[m.replyToId.toString()];
            if (target != null) {
              final enriched = m.copyWith(
                replySender: m.replySender ??
                    (target.senderId == 'user'
                        ? 'You'
                        : (senderLabel != null && senderLabel.isNotEmpty
                            ? senderLabel
                            : null)),
                replyPreview: target.isDeleted
                    ? 'This message was deleted'
                    : target.previewText,
              );
              mergedAll[i] = enriched;
              mergedById[m.id] = enriched;
            }
          }
        }

        await LocalChatStorage.instance.cacheMessages(
          chatId,
          mergedAll,
          chatDisappearType: chatDisappearType,
          keepReadSessionMessages: keepReadSessionMessages,
        );
      }

      final returnedMessages = messages
          .map((m) => mergedById[m.id] ?? m)
          .toList()
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

      return PaginatedMessagesResult(
        messages: returnedMessages,
        page: pageRes.page,
        totalPages: pageRes.totalPages,
        total: pageRes.total,
        hasMore: pageRes.hasMore,
      );
    } catch (e) {
      debugPrint('[ServerChatManager] Page $page load failed for $chatId: $e');
      if (rethrowOnError) rethrow;
      final cached = cachedMessagesOverride ??
          await LocalChatStorage.instance.loadMessages(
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

  /// Fetches a single message by ID even if it's deep in history. Because the
  /// backend has no dedicated `GET /messages/:id`, this pages through history
  /// independently (its own counter/limit/loop) so a reply to an old image can
  /// always resolve its original message without depending on the shared, raced
  /// `_isLoadingMore`/`_currentPage` page state used for normal scrolling.
  Future<ChatMessage?> getMessage(
    String chatId, {
    required int messageId,
    int chatDisappearType = 0,
  }) async {
    final targetId = messageId.toString();
    final cachedMessages = await LocalChatStorage.instance.loadMessages(
      chatId,
      chatDisappearType: chatDisappearType,
      keepReadSessionMessages: true,
    );

    // Page 1 first (most recent) — cheap common case for "tag from the top".
    PaginatedMessagesResult result;
    try {
      result = await loadMessagesPage(
        chatId,
        page: 1,
        limit: 50,
        chatDisappearType: chatDisappearType,
        keepReadSessionMessages: true,
        persistToCache: false,
        cachedMessagesOverride: cachedMessages,
        rethrowOnError: true,
      );
    } catch (e) {
      debugPrint('[ChatManager] getMessage page 1 error: $e');
      return null;
    }
    for (final m in result.messages) {
      if (m.id == targetId) return m;
    }

    // Page forward in parallel batches through older history (newest-first).
    const batchSize = 4;
    var page = result.page;
    var totalPages = result.totalPages;
    var hasMore = result.hasMore;
    var guard = 0;

    while (hasMore && guard < 80) {
      final start = page + 1;
      final remainingByTotal =
          totalPages >= start ? (totalPages - start + 1) : batchSize;
      final count = remainingByTotal.clamp(1, batchSize).clamp(1, 80 - guard);
      final batchResults = await Future.wait(
        List.generate(count, (i) async {
          final p = start + i;
          try {
            return await loadMessagesPage(
              chatId,
              page: p,
              limit: 50,
              chatDisappearType: chatDisappearType,
              keepReadSessionMessages: true,
              persistToCache: false,
              cachedMessagesOverride: cachedMessages,
              rethrowOnError: true,
            );
          } catch (e) {
            debugPrint('[ChatManager] getMessage page $p error: $e');
            return null;
          }
        }),
      );
      guard += count;

      for (final res in batchResults) {
        if (res == null) return null;
        for (final m in res.messages) {
          if (m.id == targetId) return m;
        }
        page = res.page;
        if (res.totalPages > totalPages) totalPages = res.totalPages;
        hasMore = res.hasMore;
        if (!hasMore || res.messages.isEmpty) return null;
      }
    }
    return null;
  }

  /// Loads contiguous pages from [startPage] (same [limit] as normal scroll
  /// pagination) until [messageId] is found or history ends, fetching in
  /// parallel batches with a single cache read so jumping to an older reply
  /// never creates sparse gaps or stalls on sequential round-trips.
  Future<({
    List<ChatMessage> messages,
    int page,
    int totalPages,
    bool hasMore,
    bool found,
  })> loadMessagesThroughMessage(
    String chatId, {
    required int messageId,
    int startPage = 1,
    int limit = 20,
    int chatDisappearType = 0,
    int maxPages = 40,
    int batchSize = 5,
    int? knownTotalPages,
    bool persistAtEnd = true,
  }) async {
    final targetId = messageId.toString();
    final collected = <ChatMessage>[];
    final cachedMessages = await LocalChatStorage.instance.loadMessages(
      chatId,
      chatDisappearType: chatDisappearType,
      keepReadSessionMessages: true,
    );
    var nextPage = startPage < 1 ? 1 : startPage;
    var lastPage = nextPage > 1 ? nextPage - 1 : 0;
    var totalPages =
        (knownTotalPages != null && knownTotalPages >= nextPage)
            ? knownTotalPages
            : 0;
    var hasMore = true;
    var found = false;
    var loaded = 0;
    final safeBatchSize = batchSize.clamp(1, 8);

    while (hasMore && loaded < maxPages) {
      final remainingCap = maxPages - loaded;
      final remainingByTotal =
          totalPages >= nextPage ? (totalPages - nextPage + 1) : safeBatchSize;
      final count = remainingByTotal
          .clamp(1, safeBatchSize)
          .clamp(1, remainingCap);

      final batchResults = await Future.wait(
        List.generate(count, (i) async {
          final p = nextPage + i;
          try {
            return await loadMessagesPage(
              chatId,
              page: p,
              limit: limit,
              chatDisappearType: chatDisappearType,
              keepReadSessionMessages: true,
              persistToCache: false,
              cachedMessagesOverride: cachedMessages,
              rethrowOnError: true,
            );
          } catch (e) {
            debugPrint('[ServerChatManager] Batch page $p load failed for $chatId: $e');
            return null;
          }
        }),
      );
      loaded += count;

      var stopBatch = false;
      for (final res in batchResults) {
        if (res == null) {
          stopBatch = true;
          break;
        }
        collected.addAll(res.messages);
        lastPage = res.page;
        if (res.totalPages > totalPages) {
          totalPages = res.totalPages;
        }
        hasMore = res.hasMore;
        if (res.messages.any((m) => m.id == targetId)) {
          found = true;
          stopBatch = true;
          break;
        }
        if (!hasMore || res.messages.isEmpty) {
          stopBatch = true;
          break;
        }
      }

      if (stopBatch) break;
      nextPage = lastPage + 1;
    }

    if (persistAtEnd && collected.isNotEmpty) {
      final mergedById = {for (final m in cachedMessages) m.id: m};
      for (final m in collected) {
        final prev = mergedById[m.id];
        mergedById[m.id] = prev != null ? prev.mergeOneWay(m) : m;
      }
      final mergedAll = mergedById.values.toList()
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
      await LocalChatStorage.instance.cacheMessages(
        chatId,
        mergedAll,
        chatDisappearType: chatDisappearType,
        keepReadSessionMessages: true,
      );
    }

    return (
      messages: collected,
      page: lastPage < 1 ? 1 : lastPage,
      totalPages: totalPages < lastPage ? lastPage : totalPages,
      hasMore: hasMore,
      found: found,
    );
  }

  /// Sends a new message via REST API and returns a detailed result.
  /// Never marks a message as confirmed `sent` without a server response.
  Future<SendMessageResult> sendMessageDetailed({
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
    String? clientId,
    String? bundleId,
  }) async {
    final requestUserId = ServerApiService.instance.currentUserId;
    final requestToken = ServerApiService.instance.authToken;
    final numericId = int.tryParse(chatId) ?? 0;
    if (numericId <= 0) {
      return const SendMessageResult(
        error: 'Invalid chat ID.',
        statusCode: 400,
      );
    }

    final effectiveClientId = (clientId != null && clientId.isNotEmpty)
        ? clientId
        : 'local_${DateTime.now().millisecondsSinceEpoch}';

    final chatKey = 'chat_key_$chatId';
    final encryptedText = E2eCryptoService.instance.encryptText(
      encodeMessageMarkers(text, forwarded: forwarded, bundleId: bundleId),
      chatKey,
    );

    final skipLinkExtraction = fileType == 'location' ||
        fileType == 'live_location' ||
        fileType == 'sticker' ||
        fileType == 'image/gif' ||
        fileType == 'gif';
    final linksPayload = skipLinkExtraction
        ? null
        : ChatLinkParser.buildEncryptedLinksPayload(
            text,
            chatKey,
            encryptFn: (u, k) => E2eCryptoService.instance.encryptText(u, k),
          );

    late final ServerMessageModel serverMessage;
    try {
      serverMessage = await ServerApiService.instance.sendMessageREST(
        chatId: numericId,
        message: encryptedText,
        file: file,
        filePath: filePath,
        fileName: fileName,
        fileType: fileType,
        replyToId: replyToId,
        clientId: effectiveClientId,
        links: (linksPayload != null && linksPayload.isNotEmpty)
            ? linksPayload
            : null,
      );
    } on TimeoutException {
      return const SendMessageResult(
        error: 'Connection timed out. Please try again.',
        isTimeout: true,
      );
    } on SocketException {
      return const SendMessageResult(
        error: 'No internet connection.',
        isOffline: true,
      );
    } on http.ClientException catch (e) {
      final msg = e.message.toLowerCase();
      final isNet = msg.contains('lookup') ||
          msg.contains('socket') ||
          msg.contains('connection') ||
          msg.contains('network');
      return SendMessageResult(
        error: isNet ? 'No internet connection.' : e.message,
        isOffline: isNet,
      );
    } on NetworkException catch (e) {
      final lower = e.message.toLowerCase();
      final isTimeout = lower.contains('timed out') || lower.contains('timeout');
      return SendMessageResult(
        error: e.message,
        isOffline: !isTimeout,
        isTimeout: isTimeout,
      );
    } on ApiException catch (e) {
      return SendMessageResult(
        error: e.message,
        statusCode: e.statusCode,
      );
    } catch (e) {
      debugPrint('[SERVER CHAT] Send Message REST Error: $e');
      final lower = e.toString().toLowerCase();
      final isTimeout = lower.contains('timeout') || lower.contains('timed out');
      final isOffline = lower.contains('socketexception') ||
          lower.contains('failed host lookup') ||
          lower.contains('network');
      return SendMessageResult(
        error: isOffline
            ? 'No internet connection.'
            : (isTimeout ? 'Connection timed out.' : 'Message not sent.'),
        isOffline: isOffline,
        isTimeout: isTimeout,
      );
    }

    final timestamp =
        DateTime.tryParse(serverMessage.createdAt)?.toLocal() ?? DateTime.now();

    if (requestUserId != ServerApiService.instance.currentUserId ||
        requestToken != ServerApiService.instance.authToken) {
      return const SendMessageResult(error: 'Session changed.');
    }

    final conv = LocalChatStorage.instance.getConversationSync(chatId);
    final isGroupChat = conv?.isGroup ?? false;
    final smAllDelivered = isGroupChat
        ? (serverMessage.allDelivered ??
            (serverMessage.isRead || serverMessage.isDelivered))
        : (serverMessage.allDelivered ?? true);
    final effectiveIsRead = serverMessage.isRead;
    final effectiveIsDelivered =
        effectiveIsRead || (serverMessage.isDelivered && smAllDelivered);

    final msg = ChatMessage(
      id: serverMessage.id.toString(),
      senderId: 'user',
      content: text,
      timestamp: timestamp,
      type: fileType ?? (filePath != null ? 'image' : 'text'),
      mediaUrl: (serverMessage.filePath != null &&
              serverMessage.filePath!.trim().isNotEmpty)
          ? serverMessage.filePath
          : filePath,
      fileName: serverMessage.fileName ?? fileName,
      isRead: effectiveIsRead,
      isDelivered: effectiveIsDelivered,
      status: effectiveIsRead
          ? 'read'
          : (effectiveIsDelivered ? 'delivered' : 'sent'),
      deliveredAt:
          DateTime.tryParse(serverMessage.deliveredAt ?? '')?.toLocal(),
      readAt: DateTime.tryParse(serverMessage.readAt ?? '')?.toLocal(),
      clientId: serverMessage.clientId ?? effectiveClientId,
      allDelivered: smAllDelivered,
      isEdited: serverMessage.isEdited,
      replyToId: serverMessage.replyToId ?? replyToId,
      isForwarded: forwarded,
      bundleId: serverMessage.bundleId(chatKey) ?? bundleId,
      mediaAspectRatio: serverMessage.mediaAspect(chatKey),
    );

    await LocalChatStorage.instance.saveMessage(
      deviceId: chatId,
      peerName: peerName,
      message: msg,
      clearTyping: true,
      peerUserId: peerUserId,
    );

    unawaited(syncChats());

    return SendMessageResult(message: msg);
  }

  /// Sends a new message via REST API and returns the confirmed [ChatMessage] or null.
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
    String? clientId,
    String? bundleId,
  }) async {
    final res = await sendMessageDetailed(
      chatId: chatId,
      peerName: peerName,
      text: text,
      file: file,
      filePath: filePath,
      fileName: fileName,
      fileType: fileType,
      peerUserId: peerUserId,
      replyToId: replyToId,
      forwarded: forwarded,
      clientId: clientId,
      bundleId: bundleId,
    );
    return res.message;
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

  /// Locks a chat by ID using [pin] and updates local conversation state immediately.
  Future<bool> lockChat(int chatId, {String pin = ''}) async {
    final success = await ServerApiService.instance.lockChat(chatId, pin: pin);
    if (!success) return false;
    if (pin.isNotEmpty) _sessionLockPin = pin;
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
    return true;
  }

  /// Unlocks a chat by ID using [pin] and updates local conversation state immediately.
  Future<bool> unlockChat(int chatId, {required String pin}) async {
    final success =
        await ServerApiService.instance.unlockChat(chatId, pin: pin);
    if (!success) return false;
    _sessionLockPin = pin;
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
    return true;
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

        if (details.isGroup) {
          final groupName = (details.groupName?.trim().isNotEmpty == true)
              ? details.groupName!.trim()
              : 'Group chat';
          final rawGroupAvatar = details.groupAvatar?.trim() ?? '';
          final groupAvatar =
              (rawGroupAvatar.toLowerCase() == 'null' ||
                  rawGroupAvatar.toLowerCase() == 'undefined')
              ? ''
              : rawGroupAvatar;
          await LocalChatStorage.instance.updateConversation(
            chatIdStr,
            (cur) => cur.copyWith(
              name: groupName,
              avatarUrl: groupAvatar,
              isGroup: true,
            ),
          );
        } else {
          final name = peer?.name ?? 'User #$chatId';
          final avatar = peer?.avatar ?? details.groupAvatar ?? '';

          await LocalChatStorage.instance.updatePeerProfile(
            deviceId: chatIdStr,
            displayName: name,
            avatarUrl: avatar,
          );
        }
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
    final hasReactionField =
        data.containsKey('chat_react') || data.containsKey('reaction');
    final reaction = normalizeChatReaction(
      data['chat_react'] ?? data['reaction'],
    );
    if (messageId == null || chatId == null || !hasReactionField) return;

    final messages = await LocalChatStorage.instance.loadMessages(chatId);
    final index = messages.indexWhere((message) => message.id == messageId);
    if (index < 0) return;
    await LocalChatStorage.instance.saveMessage(
      deviceId: chatId,
      peerName: 'Chat #$chatId',
      message: messages[index].copyWith(
        reaction: reaction,
        clearReaction: reaction == null,
      ),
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
          debugPrint('[SERVER CHAT] Socket reconnected — syncing chats & flushing outgoing queue.');
          OutgoingMessageQueueService.instance.onConnectivityChanged(
            isLikelyOnline: true,
          );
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
        final isSmSystem = sm.msgType == 'system';

        if (isSmSystem) {
          final sysText = cleanMessageContentString(
            sm.message?.isNotEmpty == true ? sm.message : sm.ciphertext,
          );
          if (sm.id <= 0 || sysText.trim().isEmpty) return;

          final sysMsg = ChatMessage(
            id: sm.id.toString(),
            senderId: 'system',
            content: sysText,
            timestamp:
                DateTime.tryParse(sm.createdAt)?.toLocal() ?? DateTime.now(),
            type: 'system',
            mediaUrl: null,
            fileName: null,
            isRead: true,
            isDelivered: true,
            status: 'sent',
            clientId: sm.clientId,
            allDelivered: true,
            isEdited: false,
            isDeleted: sm.isDeleted,
            isSaved: false,
            disappearType: sm.disappearType,
            expiresAt: DateTime.tryParse(sm.expiresAt ?? ''),
            updatedAt: DateTime.tryParse(sm.updatedAt ?? ''),
            msgType: 'system',
          );

          final conversations =
              LocalChatStorage.instance.conversationsNotifier.value;
          final existing = conversations.cast<ChatConversation?>().firstWhere(
            (c) => c?.id == incomingChatId,
            orElse: () => null,
          );
          final peerName = existing?.name ?? 'Group chat';
          await LocalChatStorage.instance.saveMessage(
            deviceId: incomingChatId,
            peerName: peerName,
            message: sysMsg,
            markUnread: false,
            clearTyping: true,
          );
          if (existing == null) {
            unawaited(_resolveChatDetailsAndSync(sm.chatHeadId));
          }
          return;
        }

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

        final existingConv = LocalChatStorage.instance.getConversationSync(
          incomingChatId,
        );
        final isGroupChat = existingConv?.isGroup ?? false;
        final smAllDelivered = isGroupChat
            ? (sm.allDelivered ?? (sm.isRead || sm.isDelivered))
            : (sm.allDelivered ?? true);
        final smEffectiveDelivered = isMe
            ? (sm.isRead || (sm.isDelivered && smAllDelivered))
            : true;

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
          isDelivered: smEffectiveDelivered,
          status: isMe
              ? (sm.isRead
                  ? 'read'
                  : (smEffectiveDelivered ? 'delivered' : 'sent'))
              : 'delivered',
          deliveredAt: DateTime.tryParse(sm.deliveredAt ?? '')?.toLocal(),
          readAt: DateTime.tryParse(sm.readAt ?? '')?.toLocal(),
          clientId: sm.clientId,
          allDelivered: smAllDelivered,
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
          bundleId: sm.bundleId('chat_key_${sm.chatHeadId}'),
          mediaAspectRatio: sm.mediaAspect('chat_key_${sm.chatHeadId}'),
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
          unawaited(
            DeliveryAckService.instance.ackDelivered(
              chatId: sm.chatHeadId,
              messageId: sm.id,
            ),
          );
          SocketChatService.instance.markDelivered(
            chatHeadId: sm.chatHeadId,
            messageId: sm.id,
          );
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
        final currentUserId =
            ServerApiService.instance.currentUserId ??
            LocalChatStorage.instance.accountId;
        final conversations =
            LocalChatStorage.instance.conversationsNotifier.value;
        final convMatch = conversations.cast<ChatConversation?>().firstWhere(
          (c) => c?.id == chatId,
          orElse: () => null,
        );
        // Never treat group chatId as a 1:1 peerUserId!
        final peerUserId = (convMatch?.isGroup ?? false)
            ? null
            : (convMatch?.peerUserId ??
                (chatId != null ? int.tryParse(chatId) : null));

        if (chatId == null || chatId.isEmpty) return;

        // Ignore read events triggered by ourselves
        if (currentUserId != null && readerId == currentUserId) {
          debugPrint('[SERVER CHAT] Ignoring self-triggered read event (readerId=$readerId, currentUserId=$currentUserId)');
          return;
        }

        // For 1:1 chats, verify event came from the peer
        if (peerUserId != null && readerId != null && readerId != peerUserId) {
          debugPrint('[SERVER CHAT] Ignoring read event not from peer (readerId=$readerId, peerUserId=$peerUserId)');
          return;
        }

        // For group chats, respect explicit `all_read: false`
        final rawAllRead = data['all_read'] ?? data['allRead'];
        final bool allReadExplicitFalse =
            rawAllRead == false ||
            rawAllRead == 0 ||
            rawAllRead == 'false' ||
            rawAllRead == '0';
        if ((convMatch?.isGroup ?? false) && allReadExplicitFalse) {
          debugPrint('[SERVER CHAT] Group read event has all_read=false; waiting for all members.');
          return;
        }

        final readIds = <String>[];
        final singleReadId =
            (data['message_id'] ?? data['messageId'] ?? data['id'])?.toString();
        if (singleReadId != null && singleReadId.isNotEmpty) {
          readIds.add(singleReadId);
        }
        final rawReadList = data['message_ids'] ?? data['messageIds'];
        if (rawReadList is List) {
          for (final item in rawReadList) {
            final s = item?.toString().trim();
            if (s != null && s.isNotEmpty) readIds.add(s);
          }
        }

        final rawReadAt = data['last_read_at'] ??
            data['lastReadAt'] ??
            data['read_at'] ??
            data['readAt'] ??
            data['seen_at'] ??
            data['seenAt'] ??
            data['updated_at'] ??
            data['updatedAt'];

        final lastReadAt =
            DateTime.tryParse(rawReadAt?.toString() ?? '')?.toLocal();

        debugPrint('[SERVER CHAT] Processing peer read event for chatId=$chatId (readerId=$readerId, lastReadAt=$lastReadAt, ids=$readIds)');

        await LocalChatStorage.instance.markAllOutgoingMessagesAsRead(
          chatId,
          readThrough: lastReadAt,
          messageIds: readIds.isEmpty ? null : readIds,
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
            ServerApiService.instance.currentUserId ??
            LocalChatStorage.instance.accountId;
        if (currentUserId != null && actorId != null && actorId == currentUserId) {
          return;
        }

        final convMatch = LocalChatStorage.instance.getConversationSync(chatId);
        final rawAllDelivered =
            data['all_delivered'] ?? data['allDelivered'];
        final bool allDeliveredExplicitFalse =
            rawAllDelivered == false ||
            rawAllDelivered == 0 ||
            rawAllDelivered == 'false' ||
            rawAllDelivered == '0';
        if ((convMatch?.isGroup ?? false) && allDeliveredExplicitFalse) {
          debugPrint('[SERVER CHAT] Group delivered event has all_delivered=false; keeping single tick.');
          return;
        }

        final deliveredIds = <String>[];
        final singleId =
            (data['message_id'] ?? data['messageId'] ?? data['id'])?.toString();
        if (singleId != null && singleId.isNotEmpty) {
          deliveredIds.add(singleId);
        }
        final rawList =
            data['message_ids'] ?? data['messageIds'] ?? data['delivered'];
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
        final deliveredAt =
            DateTime.tryParse(rawDeliveredAt?.toString() ?? '')?.toLocal();

        await LocalChatStorage.instance.markAllOutgoingMessagesAsDelivered(
          chatId,
          messageIds: deliveredIds.isEmpty ? null : deliveredIds,
          deliveredThrough: deliveredIds.isEmpty ? deliveredAt : null,
          deliveredAt: deliveredAt,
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

    // 5. Group lifecycle & real-time events
    String? extractChatId(Map<String, dynamic> event) =>
        (event['chat_head_id'] ??
                event['chatHeadId'] ??
                event['chat_id'] ??
                event['id'])
            ?.toString();

    Future<void> handleChatAdded(Map<String, dynamic> event) async {
      if (generation != _socketGeneration) return;
      final chatId = extractChatId(event);
      if (chatId != null && chatId.isNotEmpty) {
        await LocalChatStorage.instance.clearClearedAt(chatId);
      }
      unawaited(syncChats());
    }

    _socketSubscriptions.add(
      SocketChatService.instance.onChatCreated.listen(handleChatAdded),
    );
    _socketSubscriptions.add(
      SocketChatService.instance.onGroupCreated.listen(handleChatAdded),
    );
    _socketSubscriptions.add(
      SocketChatService.instance.onGroupAdded.listen(handleChatAdded),
    );

    _socketSubscriptions.add(
      SocketChatService.instance.onGroupUpdated.listen((event) async {
        if (generation != _socketGeneration) return;
        final chatId = extractChatId(event);
        if (chatId != null && chatId.isNotEmpty) {
          final hasAvatarField = event.containsKey('group_avatar') ||
              event.containsKey('groupAvatar') ||
              event.containsKey('group_image') ||
              event.containsKey('groupImage') ||
              event['remove_avatar'] == true ||
              event['removeAvatar'] == true;
          final rawEventAvatar =
              (event['remove_avatar'] == true || event['removeAvatar'] == true)
              ? null
              : (event['group_avatar'] ??
                    event['groupAvatar'] ??
                    event['group_image'] ??
                    event['groupImage']);
          final cleanEventAvatar = () {
            if (rawEventAvatar == null) return '';
            final s = rawEventAvatar.toString().trim();
            if (s.isEmpty) return '';
            final lower = s.toLowerCase();
            if (lower == 'null' || lower == 'undefined') return '';
            return s;
          }();
          final newGroupName =
              (event['group_name'] ?? event['groupName'])?.toString().trim();
          await LocalChatStorage.instance.updateConversation(chatId, (cur) {
            return cur.copyWith(
              name: (newGroupName != null &&
                      newGroupName.isNotEmpty &&
                      newGroupName.toLowerCase() != 'null')
                  ? newGroupName
                  : cur.name,
              avatarUrl: hasAvatarField ? cleanEventAvatar : cur.avatarUrl,
              description: event.containsKey('description')
                  ? event['description']?.toString()
                  : cur.description,
              joinMode: (event['join_mode'] ?? event['joinMode'])?.toString() ??
                  cur.joinMode,
            );
          });
        }
        _groupUpdatedController.add(event);
        if (event['action'] != null) {
          unawaited(syncChats());
        }
      }),
    );

    _socketSubscriptions.add(
      SocketChatService.instance.onChatUpdated.listen((event) {
        if (generation != _socketGeneration) return;
        final changeType = event['change_type'] ?? event['changeType'] ?? event['type'];
        if (changeType == 'theme' || event.containsKey('bubble_color') || event.containsKey('bubbleColor')) {
          SharedChatThemes.active.applyEvent(event);
          if (changeType == 'theme') return;
        }
        _groupUpdatedController.add(event);
        unawaited(syncChats());
      }),
    );

    _socketSubscriptions.add(
      SocketChatService.instance.onGroupMembersUpdated.listen((event) {
        if (generation != _socketGeneration) return;
        _groupMembersUpdatedController.add(event);
        unawaited(syncChats());
      }),
    );

    _socketSubscriptions.add(
      SocketChatService.instance.onGroupRoleUpdated.listen((event) async {
        if (generation != _socketGeneration) return;
        final chatId = extractChatId(event);
        final targetUserId =
            int.tryParse((event['user_id'] ?? event['userId'])?.toString() ?? '');
        final newRole = event['role']?.toString();
        final myId = ServerApiService.instance.currentUserId;
        if (chatId != null &&
            targetUserId != null &&
            myId != null &&
            targetUserId == myId &&
            newRole != null) {
          await LocalChatStorage.instance.updateConversation(
            chatId,
            (cur) => cur.copyWith(myRole: newRole),
          );
        }
        _groupRoleUpdatedController.add(event);
      }),
    );

    _socketSubscriptions.add(
      SocketChatService.instance.onGroupJoinRequest.listen((event) async {
        if (generation != _socketGeneration) return;
        final chatId = extractChatId(event);
        final pendingCount = int.tryParse(
          (event['pending_requests_count'] ?? event['pendingRequestsCount'])
                  ?.toString() ??
              '',
        );
        if (chatId != null && chatId.isNotEmpty) {
          await LocalChatStorage.instance.updateConversation(
            chatId,
            (cur) => cur.copyWith(
              pendingRequestsCount:
                  pendingCount ?? (cur.pendingRequestsCount + 1),
            ),
          );
        }
        _groupJoinRequestController.add(event);
      }),
    );

    _socketSubscriptions.add(
      SocketChatService.instance.onGroupJoinRequestReviewed.listen((event) async {
        if (generation != _socketGeneration) return;
        final chatId = extractChatId(event);
        final pendingCount = int.tryParse(
          (event['pending_requests_count'] ?? event['pendingRequestsCount'])
                  ?.toString() ??
              '',
        );
        if (chatId != null && chatId.isNotEmpty && pendingCount != null) {
          await LocalChatStorage.instance.updateConversation(
            chatId,
            (cur) => cur.copyWith(pendingRequestsCount: pendingCount),
          );
        }
        final status = event['status']?.toString();
        final userId =
            int.tryParse((event['user_id'] ?? event['userId'])?.toString() ?? '');
        if (status == 'approved' &&
            userId != null &&
            userId == ServerApiService.instance.currentUserId) {
          if (chatId != null) {
            await LocalChatStorage.instance.clearClearedAt(chatId);
          }
          unawaited(syncChats());
        }
        _groupJoinRequestReviewedController.add(event);
      }),
    );

    _socketSubscriptions.add(
      SocketChatService.instance.onGroupRemoved.listen((event) async {
        if (generation != _socketGeneration) return;
        final chatId = extractChatId(event);
        if (chatId != null && chatId.isNotEmpty) {
          await LocalChatStorage.instance.deleteConversation(chatId);
        }
        _groupRemovedController.add(event);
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

  /// Returns only the current user's own 1:1 chat contacts (never the global
  /// server user directory), deduplicated by peer user ID.
  Future<List<UserModel>> getMyContactUsers({
    Set<int> excludeIds = const {},
  }) async {
    final currentUserId = ServerApiService.instance.currentUserId;
    var convs = LocalChatStorage.instance.conversationsNotifier.value;
    if (convs.isEmpty) {
      convs = await LocalChatStorage.instance.loadConversations();
    }
    final hasAnyDirectPeer = convs.any(
      (c) => !c.isGroup && c.peerUserId != null && c.peerUserId! > 0,
    );
    if (!hasAnyDirectPeer) {
      try {
        convs = await syncChats();
      } catch (_) {
        // Keep whatever local conversations are available when offline.
      }
    }

    final seenIds = <int>{};
    final contacts = <UserModel>[];
    for (final c in convs) {
      if (c.isGroup || c.isLocked || c.isBlocked) continue;
      final peerId = c.peerUserId;
      if (peerId == null || peerId <= 0) continue;
      if (peerId == currentUserId || excludeIds.contains(peerId)) continue;
      if (!seenIds.add(peerId)) continue;
      final displayName = c.name.trim().isNotEmpty ? c.name.trim() : 'User $peerId';
      contacts.add(
        UserModel(
          id: peerId,
          name: displayName,
          avatar: c.avatarUrl.isNotEmpty ? c.avatarUrl : null,
          isOnline: c.isOnline,
        ),
      );
    }
    return contacts;
  }
}
