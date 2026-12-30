import 'dart:async';
import 'dart:convert';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../entities/chat_conversation.dart';
import '../entities/chat_message.dart';
import '../models/server_models.dart';
import '../utils/forward_marker.dart';
import 'bot_assistant_service.dart';
import 'presence_store.dart';

/// Local persistent storage manager for P2P messages and conversations.
class LocalChatStorage {
  LocalChatStorage._internal();
  static final LocalChatStorage instance = LocalChatStorage._internal();

  static const String _baseConversationsKey = 'PREF_P2P_CONVERSATIONS';

  final ValueNotifier<List<ChatConversation>> conversationsNotifier =
      ValueNotifier<List<ChatConversation>>([]);

  final StreamController<String> _chatUpdatedController =
      StreamController<String>.broadcast();

  /// Emits `chatId` whenever stored messages or delivery/read statuses change.
  Stream<String> get onChatUpdated => _chatUpdatedController.stream;

  void _emitChatUpdated(String chatId) {
    if (chatId.isNotEmpty && !_chatUpdatedController.isClosed) {
      _chatUpdatedController.add(chatId);
    }
  }

  SharedPreferences? _prefs;
  int? _accountId;
  int _accountEpoch = 0;
  final Map<String, Future<void>> _chatLocks = <String, Future<void>>{};

  Future<T> _withChatLock<T>(String deviceId, Future<T> Function() action) {
    final prev = _chatLocks[deviceId] ?? Future<void>.value();
    final result = prev.catchError((_) {}).then((_) => action());
    final marker = result.then<void>((_) {}, onError: (_) {});
    _chatLocks[deviceId] = marker;
    marker.whenComplete(() {
      if (identical(_chatLocks[deviceId], marker)) {
        _chatLocks.remove(deviceId);
      }
    });
    return result;
  }

  int? get accountId => _accountId;

  String _accountKey(String key) =>
      _accountId == null ? key : 'PREF_CHAT_ACCOUNT_${_accountId}_$key';

  String get _keyConversations => _accountKey(_baseConversationsKey);
  String _messageKey(String chatId) => _accountKey('PREF_MSG_$chatId');
  String _historyKey(String chatId) =>
      _accountKey('PREF_HISTORY_CACHED_$chatId');
  String _draftKey(String chatId) => _accountKey('PREF_DRAFT_$chatId');
  String _clearedAtKey(String chatId) => _accountKey('PREF_CLEARED_AT_$chatId');

  int? getClearedAt(String chatId) {
    if (_prefs == null || chatId.isEmpty) return null;
    return _prefs!.getInt(_clearedAtKey(chatId));
  }

  Future<void> setClearedAt(String chatId, {DateTime? time}) async {
    _prefs ??= await SharedPreferences.getInstance();
    if (chatId.isEmpty) return;
    final timestamp = (time ?? DateTime.now()).millisecondsSinceEpoch;
    await _prefs!.setInt(_clearedAtKey(chatId), timestamp);
  }

  Future<void> clearClearedAt(String chatId) async {
    _prefs ??= await SharedPreferences.getInstance();
    if (chatId.isEmpty) return;
    await _prefs!.remove(_clearedAtKey(chatId));
    await markHistoryIncomplete(chatId);
  }

  String? getDraft(String chatId) {
    if (_prefs == null || chatId.isEmpty) return null;
    return _prefs!.getString(_draftKey(chatId));
  }

  Future<void> saveDraft(String chatId, String text) async {
    if (_prefs == null || chatId.isEmpty) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      await _prefs!.remove(_draftKey(chatId));
    } else {
      await _prefs!.setString(_draftKey(chatId), text);
    }
  }

  Future<void> clearDraft(String chatId) async {
    if (_prefs == null || chatId.isEmpty) return;
    await _prefs!.remove(_draftKey(chatId));
  }

  void setAccountId(int? accountId) {
    if (_accountId == accountId) return;
    _accountId = accountId;
    _accountEpoch++;
    conversationsNotifier.value = const [];
    if (accountId != null) {
      unawaited(loadConversations());
    }
  }

  void _setConversationsNotifier(List<ChatConversation> list) {
    final accountId = _accountId;
    final unmodifiableList = List<ChatConversation>.unmodifiable(list);
    void publish() {
      if (_accountId == accountId) {
        conversationsNotifier.value = unmodifiableList;
      }
    }

    final binding = WidgetsBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) => publish());
      // addPostFrameCallback alone does not request a frame. Live socket
      // events often arrive while the app is idle, so request the frame that
      // delivers the notifier update when we had to defer it during layout.
      binding.ensureVisualUpdate();
    } else {
      // Publish immediately for socket/API updates while idle. This ensures a
      // typing or message event refreshes ValueListenableBuilder without
      // waiting for an unrelated rebuild or a later API response.
      publish();
    }
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    await loadConversations();
  }

  /// Clears account chat data without touching app settings or device identity.
  Future<void> clearChats() async {
    _prefs ??= await SharedPreferences.getInstance();
    final messageKeys = _prefs!
        .getKeys()
        .where(
          (key) =>
              key.startsWith('PREF_MSG_') ||
              key.startsWith('PREF_HISTORY_CACHED_') ||
              key.startsWith('PREF_CHAT_ACCOUNT_') ||
              key == _baseConversationsKey,
        )
        .toList();
    for (final key in messageKeys) {
      await _prefs!.remove(key);
    }
    await _prefs!.remove(_keyConversations);
    // Clear synchronously so a newly logged-in account cannot render the old
    // notifier value for the remainder of the current frame.
    conversationsNotifier.value = const [];
  }

  Future<List<ChatConversation>> loadConversations() async {
    final epoch = _accountEpoch;
    final conversationsKey = _keyConversations;
    _prefs ??= await SharedPreferences.getInstance();
    if (epoch != _accountEpoch) return [];
    final jsonStr = _prefs?.getString(conversationsKey);

    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final List<dynamic> jsonList = jsonDecode(jsonStr);
        final conversations = <ChatConversation>[];

        for (final item in jsonList) {
          final map = item as Map<String, dynamic>;
          final deviceId = map['id'] as String;
          final name = map['name'] as String;
          final rawAvatar = (map['avatarUrl'] as String?)?.trim() ?? '';
          final avatarUrl =
              (rawAvatar.toLowerCase() == 'null' ||
                  rawAvatar.toLowerCase() == 'undefined')
              ? ''
              : rawAvatar;
          final isPinned = (map['isPinned'] as bool?) ?? false;
          final isMuted = (map['isMuted'] as bool?) ?? false;
          final isArchived = (map['isArchived'] as bool?) ?? false;

          final messages = await loadMessages(deviceId);
          final lastMsg = messages.isNotEmpty
              ? messages.last.content
              : (map['lastMessage'] as String? ?? 'No messages yet');
          final lastTimeStr =
              map['lastMessageTimeStr'] as String? ??
              (messages.isNotEmpty
                  ? _formatTime(messages.last.timestamp)
                  : 'Just now');

          conversations.add(
            ChatConversation(
              id: deviceId,
              name: name,
              avatarUrl: avatarUrl,
              lastMessage: lastMsg,
              lastMessageTime: lastTimeStr,
              lastActivityAt: map['lastActivityAt'] is int
                  ? DateTime.fromMillisecondsSinceEpoch(
                      map['lastActivityAt'] as int,
                    )
                  : DateTime.tryParse(map['lastActivityAt']?.toString() ?? ''),
              unreadCount: (map['unreadCount'] as int?) ?? 0,
              // Presence and typing are socket-only transient states. Do not
              // restore stale values from a previous app session.
              isOnline: false,
              lastSeenAt: map['lastSeenAt'] is int
                  ? DateTime.fromMillisecondsSinceEpoch(
                      map['lastSeenAt'] as int,
                    )
                  : DateTime.tryParse(map['lastSeenAt']?.toString() ?? ''),
              isTyping: false,
              peerUserId: map['peerUserId'] as int?,
              isGroup: map['isGroup'] as bool? ?? false,
              memberNames: ((map['memberNames'] as Map?) ?? const {}).map(
                (key, value) => MapEntry(
                  int.tryParse(key.toString()) ?? -1,
                  value.toString(),
                ),
              )..remove(-1),
              isPinned: isPinned,
              isMuted: isMuted,
              isArchived: isArchived,
              isProfileHidden: map['isProfileHidden'] as bool? ?? false,
              isLocked: map['isLocked'] as bool? ?? false,
              disappearType: (map['disappearType'] as int?) ?? 0,
              backgroundUrl: map['backgroundUrl'] as String?,
              lastOutgoingDeliveredAt: map['lastOutgoingDeliveredAt'] is int
                  ? DateTime.fromMillisecondsSinceEpoch(
                      map['lastOutgoingDeliveredAt'] as int,
                    )
                  : DateTime.tryParse(
                      map['lastOutgoingDeliveredAt']?.toString() ?? '',
                    ),
              lastOutgoingReadAt: map['lastOutgoingReadAt'] is int
                  ? DateTime.fromMillisecondsSinceEpoch(
                      map['lastOutgoingReadAt'] as int,
                    )
                  : DateTime.tryParse(
                      map['lastOutgoingReadAt']?.toString() ?? '',
                    ),
              hasUndeliveredIncoming:
                  (map['hasUndeliveredIncoming'] as bool?) ?? false,
              lastMessageSenderId: map['lastMessageSenderId'] as int?,
              lastMessageIsMe: (map['lastMessageIsMe'] as bool?) ?? false,
              lastMessageIsDelivered:
                  map['lastMessageIsDelivered'] as bool?,
              lastMessageIsRead: map['lastMessageIsRead'] as bool?,
              description: map['description'] as String?,
              joinMode: (map['joinMode'] as String?) ?? 'anyone',
              myRole: map['myRole'] as String?,
              isCreator: (map['isCreator'] as bool?) ?? false,
              pendingRequestsCount:
                  (map['pendingRequestsCount'] as int?) ?? 0,
              messages: messages,
            ),
          );
        }

        if (epoch != _accountEpoch) return [];
        sortConversationsByTime(conversations);
        _setConversationsNotifier(conversations);
        return conversations;
      } catch (_) {}
    }

    if (epoch == _accountEpoch) {
      _setConversationsNotifier([]);
      return [];
    }
    return [];
  }

  void sortConversationsByTime(List<ChatConversation> list) {
    list.sort((a, b) {
      if (a.isPinned != b.isPinned) {
        return a.isPinned ? -1 : 1;
      }
      final timeA = a.lastActivityAt ??
          (a.messages.isNotEmpty
              ? a.messages.last.timestamp
              : DateTime.fromMillisecondsSinceEpoch(0));
      final timeB = b.lastActivityAt ??
          (b.messages.isNotEmpty
              ? b.messages.last.timestamp
              : DateTime.fromMillisecondsSinceEpoch(0));
      return timeB.compareTo(timeA);
    });
  }

  Future<List<ChatConversation>> _currentConversations() async {
    final current = conversationsNotifier.value;
    if (current.isNotEmpty) return List<ChatConversation>.from(current);
    return loadConversations();
  }

  /// Replaces the cached conversation list with the latest server snapshot.
  Future<void> replaceConversations(
    List<ChatConversation> conversations,
  ) async {
    final epoch = _accountEpoch;
    final conversationsKey = _keyConversations;
    _prefs ??= await SharedPreferences.getInstance();
    if (epoch != _accountEpoch) return;

    final newList = List<ChatConversation>.from(conversations);

    // Preserve local bot conversation if it exists
    final existingBot = getConversationSync(BotAssistantService.botId);
    if (existingBot != null && newList.indexWhere((c) => c.id == BotAssistantService.botId) < 0) {
      newList.add(existingBot);
    }

    sortConversationsByTime(newList);

    for (final c in newList) {
      if (!c.isGroup) {
        final pId = c.peerUserId ?? int.tryParse(c.id);
        if (pId != null && pId > 0) {
          PresenceStore.instance.bindChatUser(c.id, pId);
        }
      }
    }
    final snapshot = List<ChatConversation>.unmodifiable(newList);
    conversationsNotifier.value = snapshot;
    final jsonList = snapshot
        .map(
          (c) => {
            'id': c.id,
            'name': c.name,
            'avatarUrl': c.avatarUrl,
            'lastMessage': c.lastMessage,
            'lastMessageTimeStr': c.lastMessageTime,
            'lastActivityAt': c.lastActivityAt?.millisecondsSinceEpoch,
            'unreadCount': c.unreadCount,
            'isPinned': c.isPinned,
            'isMuted': c.isMuted,
            'isArchived': c.isArchived,
            'isProfileHidden': c.isProfileHidden,
            'isLocked': c.isLocked,
            'disappearType': c.disappearType,
            'isOnline': c.isOnline,
            'lastSeenAt': c.lastSeenAt?.millisecondsSinceEpoch,
            'isTyping': c.isTyping,
            'peerUserId': c.peerUserId,
            'isGroup': c.isGroup,
            'backgroundUrl': c.backgroundUrl,
            'lastOutgoingDeliveredAt':
                c.lastOutgoingDeliveredAt?.millisecondsSinceEpoch,
            'lastOutgoingReadAt': c.lastOutgoingReadAt?.millisecondsSinceEpoch,
            'hasUndeliveredIncoming': c.hasUndeliveredIncoming,
            'lastMessageSenderId': c.lastMessageSenderId,
            'lastMessageIsMe': c.lastMessageIsMe,
            'lastMessageIsDelivered': c.lastMessageIsDelivered,
            'lastMessageIsRead': c.lastMessageIsRead,
            'description': c.description,
            'joinMode': c.joinMode,
            'myRole': c.myRole,
            'isCreator': c.isCreator,
            'pendingRequestsCount': c.pendingRequestsCount,
            'memberNames': c.memberNames.map(
              (key, value) => MapEntry('$key', value),
            ),
          },
        )
        .toList();
    await _prefs!.setString(conversationsKey, jsonEncode(jsonList));
  }

  Future<void> updateConversation(
    String deviceId,
    ChatConversation Function(ChatConversation current) update,
  ) async {
    final epoch = _accountEpoch;
    _prefs ??= await SharedPreferences.getInstance();
    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere(
      (conversation) => conversation.id == deviceId,
    );
    if (index < 0) return;
    conversations[index] = update(conversations[index]);
    _persistConversations(conversations);
  }

  Future<List<ChatMessage>> loadMessages(
    String deviceId, {
    int chatDisappearType = 0,
    bool keepReadSessionMessages = false,
  }) async {
    final epoch = _accountEpoch;
    final key = _messageKey(deviceId);
    _prefs ??= await SharedPreferences.getInstance();
    if (epoch != _accountEpoch) return [];
    final jsonStr = _prefs?.getString(key);

    if (jsonStr == null || jsonStr.isEmpty) return [];

    try {
      final clearedAtMs = getClearedAt(deviceId);
      final List<dynamic> jsonList = jsonDecode(jsonStr);
      final List<ChatMessage> list = [];
      for (final item in jsonList) {
        final m = item as Map<String, dynamic>;
        final timestampMs = m['timestamp'] as int;

        if (clearedAtMs != null && timestampMs <= clearedAtMs) {
          // Skip messages that were created on or before the chat was cleared/deleted
          continue;
        }

        final rawContent = m['content'] as String? ?? '';
        final extractedBundle = extractBundleMarker(rawContent);
        final extractedAspect = extractMediaAspect(rawContent);
        final cleanContent = stripFwdMarker(cleanMessageContentString(rawContent));

        final msg = ChatMessage(
          id: m['id'] as String,
          senderId: m['senderId'] as String,
          content: cleanContent,
          timestamp: DateTime.fromMillisecondsSinceEpoch(timestampMs),
          type: (m['type'] as String?) ?? 'text',
          mediaUrl: m['mediaUrl'] as String?,
          fileName: m['fileName'] as String?,
          isRead: (m['isRead'] as bool?) ?? false,
          isDelivered:
              (m['isDelivered'] as bool?) ?? ((m['isRead'] as bool?) ?? false),
          status: (m['status'] as String?) ??
              ((m['isRead'] as bool? ?? false)
                  ? 'read'
                  : ((m['isDelivered'] as bool? ?? false)
                      ? 'delivered'
                      : 'sent')),
          deliveredAt: m['deliveredAt'] != null
              ? DateTime.tryParse(m['deliveredAt'].toString())
              : null,
          readAt: m['readAt'] != null
              ? DateTime.tryParse(m['readAt'].toString())
              : null,
          clientId: m['clientId'] as String?,
          allDelivered: (m['allDelivered'] as bool?) ?? true,
          isEdited: (m['isEdited'] as bool?) ?? false,
          isDeleted: (m['isDeleted'] as bool?) ?? false,
          isSaved: (m['isSaved'] as bool?) ?? false,
          isForwarded: (m['isForwarded'] as bool?) ?? false,
          disappearType: (m['disappearType'] as int?) ?? 0,
          expiresAt: m['expiresAt'] != null
              ? DateTime.tryParse(m['expiresAt'].toString())
              : null,
          updatedAt: m['updatedAt'] != null
              ? DateTime.tryParse(m['updatedAt'].toString())
              : null,
          reaction: normalizeChatReaction(m['reaction']),
          replyToId: int.tryParse(m['replyToId']?.toString() ?? ''),
          replySender: m['replySender'] as String?,
          replyPreview: m['replyPreview'] as String?,
          msgType: m['msgType'] as String?,
          callId: m['callId'] as int?,
          callType: m['callType'] as String?,
          callStatus: m['callStatus'] as String?,
          callDuration: m['callDuration'] as int?,
          bundleId: (m['bundleId'] as String?) ?? extractedBundle,
          mediaAspectRatio: (m['mediaAspectRatio'] as num?)?.toDouble() ?? extractedAspect,
        );
        if (!isMessageExpired(
          msg,
          chatDisappearType: chatDisappearType,
          keepReadSessionMessages: keepReadSessionMessages,
        )) {
          list.add(msg);
        }
      }
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<void> cacheMessages(
    String deviceId,
    List<ChatMessage> messages, {
    int chatDisappearType = 0,
    bool keepReadSessionMessages = false,
  }) {
    return _withChatLock(
      deviceId,
      () => _cacheMessagesLocked(
        deviceId,
        messages,
        chatDisappearType: chatDisappearType,
        keepReadSessionMessages: keepReadSessionMessages,
      ),
    );
  }

  Future<void> _cacheMessagesLocked(
    String deviceId,
    List<ChatMessage> messages, {
    int chatDisappearType = 0,
    bool keepReadSessionMessages = false,
  }) async {
    final epoch = _accountEpoch;
    final messageKey = _messageKey(deviceId);
    final historyKey = _historyKey(deviceId);
    _prefs ??= await SharedPreferences.getInstance();
    if (epoch != _accountEpoch) return;
    final jsonList = messages
        .where(
          (message) => !isMessageExpired(
            message,
            chatDisappearType: chatDisappearType,
            keepReadSessionMessages: keepReadSessionMessages,
          ),
        )
        .map((message) => message.toStorageJson())
        .toList();
    await _prefs?.setString(messageKey, jsonEncode(jsonList));
    if (epoch != _accountEpoch) return;
    await _prefs?.setBool(historyKey, true);
    _emitChatUpdated(deviceId);
  }

  Future<bool> hasCompleteHistory(String deviceId) async {
    final epoch = _accountEpoch;
    final key = _historyKey(deviceId);
    _prefs ??= await SharedPreferences.getInstance();
    if (epoch != _accountEpoch) return false;
    return _prefs?.getBool(key) ?? false;
  }

  Future<void> markHistoryIncomplete(String deviceId) async {
    final epoch = _accountEpoch;
    final key = _historyKey(deviceId);
    _prefs ??= await SharedPreferences.getInstance();
    if (epoch != _accountEpoch) return;
    await _prefs?.setBool(key, false);
  }

  Future<void> updatePeerProfile({
    required String deviceId,
    required String displayName,
    String? avatarUrl,
  }) async {
    final epoch = _accountEpoch;
    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere((c) => c.id == deviceId);

    if (index >= 0) {
      final existing = conversations[index];
      if (existing.isGroup) return;
      final cleanIncoming = avatarUrl?.trim() ?? '';
      final isNullSentinel =
          cleanIncoming.toLowerCase() == 'null' ||
          cleanIncoming.toLowerCase() == 'undefined';
      final newAvatar =
          (cleanIncoming.isNotEmpty && !isNullSentinel)
              ? cleanIncoming
              : existing.avatarUrl;

      if (existing.name != displayName || existing.avatarUrl != newAvatar) {
        conversations[index] = existing.copyWith(
          name: displayName,
          avatarUrl: newAvatar,
        );
        _persistConversations(conversations);
      }
    }
  }

  Future<void> saveMessage({
    required String deviceId,
    required String peerName,
    required ChatMessage message,
    bool markUnread = true,
    bool clearTyping = false,
    int? peerUserId,
  }) {
    return _withChatLock(deviceId, () async {
      final epoch = _accountEpoch;
      _prefs ??= await SharedPreferences.getInstance();
      if (epoch != _accountEpoch) return;

      final clearedAtMs = getClearedAt(deviceId);
      if (clearedAtMs != null && message.timestamp.millisecondsSinceEpoch <= clearedAtMs) {
        // Do not save old messages that were sent before/at the time the chat was deleted/cleared
        return;
      }

      // 1. Save Message
      final messages = await loadMessages(deviceId);
      if (epoch != _accountEpoch) return;
    bool isPendingLocalId(String id) =>
        id.startsWith('local_') ||
        id.startsWith('fwd_') ||
        id.startsWith('temp_');
    final incomingIsLocal = isPendingLocalId(message.id);
    final incomingClientId = message.clientId?.trim() ?? '';

    final existingIdx = messages.indexWhere((m) {
      if (m.id == message.id) return true;
      final existingClientId = m.clientId?.trim() ?? '';
      if (incomingClientId.isNotEmpty &&
          (m.id == incomingClientId || existingClientId == incomingClientId)) {
        return true;
      }
      if (existingClientId.isNotEmpty && existingClientId == message.id) {
        return true;
      }

      // A new outgoing pending message must never merge with an existing row
      // unless its id or clientId matched above.
      if (incomingIsLocal) return false;

      // Only reconcile a server-confirmed message against a pending local row.
      if (!isPendingLocalId(m.id)) return false;

      // If the confirmed message carried an explicit clientId that did not match
      // this pending row, never steal another message's pending slot.
      if (incomingClientId.isNotEmpty) return false;

      final isMediaMsg = m.hasMedia ||
          message.hasMedia ||
          m.type == 'image/gif' ||
          message.type == 'image/gif';

      if (isMediaMsg) {
        final sameSender = m.senderId == message.senderId ||
            (m.senderId == 'user' && message.senderId == 'user');
        final sameFileName = m.fileName != null &&
            message.fileName != null &&
            m.fileName!.isNotEmpty &&
            m.fileName == message.fileName;
        final sameUrl = m.mediaUrl != null &&
            m.mediaUrl!.isNotEmpty &&
            m.mediaUrl == message.mediaUrl;
        final closeTime =
            m.timestamp.difference(message.timestamp).inSeconds.abs() <= 120;

        return sameSender && (sameUrl || (sameFileName && closeTime));
      }

      return m.senderId == message.senderId &&
          m.type == message.type &&
          m.content.trim() == message.content.trim() &&
          m.timestamp.difference(message.timestamp).inSeconds.abs() <= 3;
    });
    final isNewMessage = existingIdx < 0;
    if (existingIdx >= 0) {
      final existing = messages[existingIdx];
      final hasMediaPayload =
          (message.mediaUrl != null && message.mediaUrl!.trim().isNotEmpty) ||
          (message.fileName != null && message.fileName!.trim().isNotEmpty);
      final isTextMsg = message.type == 'text' ||
          (message.type == 'text/plain' && !hasMediaPayload);
      final merged = existing.mergeOneWay(message);
      messages[existingIdx] = isTextMsg
          ? merged.copyWith(mediaUrl: null)
          : merged;
    } else {
      var toAdd = message;
      if (toAdd.replyToId != null &&
          (toAdd.replyPreview == null || toAdd.replyPreview!.isEmpty)) {
        final target = messages.cast<ChatMessage?>().firstWhere(
              (m) => m?.id == toAdd.replyToId.toString(),
              orElse: () => null,
            );
        if (target != null) {
          toAdd = toAdd.copyWith(
            replySender: toAdd.replySender ??
                (target.senderId == 'user' ? 'You' : peerName),
            replyPreview: target.isDeleted
                ? 'This message was deleted'
                : target.previewText,
          );
        }
      }
      messages.add(toAdd);
    }
    messages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final latestMessage = messages.last;

    final msgJsonList = messages.map((m) => m.toStorageJson()).toList();

    await _prefs?.setString(_messageKey(deviceId), jsonEncode(msgJsonList));
    if (epoch != _accountEpoch) return;

    // 2. Update Conversation List (Move to top)
    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere((c) => c.id == deviceId);

    final isIncoming =
        message.senderId != 'user' && !message.isSystemMessage;
    final latestIsUser =
        latestMessage.senderId == 'user' && !latestMessage.isSystemMessage;

    if (index >= 0) {
      final existing = conversations[index];
      final updated = existing.copyWith(
        name: peerName.startsWith('User #') || peerName.startsWith('Chat #')
            ? existing.name
            : peerName,
        peerUserId: peerUserId,
        lastMessage: latestMessage.previewText.isNotEmpty
            ? latestMessage.previewText
            : '[Attachment]',
        lastMessageTime: _formatTime(latestMessage.timestamp),
        lastActivityAt: latestMessage.timestamp,
        lastMessageIsMe: latestIsUser,
        lastMessageIsDelivered: latestIsUser
            ? (latestMessage.isDelivered && latestMessage.allDelivered)
            : (latestMessage.isSystemMessage
                ? null
                : existing.lastMessageIsDelivered),
        lastMessageIsRead: latestIsUser
            ? latestMessage.isRead
            : (latestMessage.isSystemMessage
                ? null
                : existing.lastMessageIsRead),
        unreadCount: isIncoming
            ? (markUnread && isNewMessage
                  ? existing.unreadCount + 1
                  : existing.unreadCount)
            : (message.isSystemMessage ? existing.unreadCount : 0),
        isTyping: clearTyping ? false : existing.isTyping,
        messages: messages,
      );
      conversations.removeAt(index);
      conversations.insert(0, updated);
    } else {
      conversations.insert(
        0,
        ChatConversation(
          id: deviceId,
          name: peerName,
          avatarUrl: '',
          lastMessage: latestMessage.previewText.isNotEmpty
              ? latestMessage.previewText
              : '[Attachment]',
          lastMessageTime: _formatTime(latestMessage.timestamp),
          lastActivityAt: latestMessage.timestamp,
          unreadCount: isIncoming && markUnread ? 1 : 0,
          peerUserId: peerUserId,
          isPinned: false,
          lastMessageIsMe: latestIsUser,
          lastMessageIsDelivered: latestIsUser
              ? (latestMessage.isDelivered && latestMessage.allDelivered)
              : null,
          lastMessageIsRead: latestIsUser ? latestMessage.isRead : null,
          messages: messages,
        ),
      );
    }

    _persistConversations(conversations);
    _emitChatUpdated(deviceId);
    });
  }

  Future<void> markAllOutgoingMessagesAsDelivered(
    String deviceId, {
    List<String>? messageIds,
    DateTime? deliveredThrough,
    DateTime? deliveredAt,
  }) {
    return _withChatLock(deviceId, () async {
      final epoch = _accountEpoch;
      final messageKey = _messageKey(deviceId);
      _prefs ??= await SharedPreferences.getInstance();
    if (epoch != _accountEpoch) return;
    final messages = await loadMessages(deviceId);
    if (epoch != _accountEpoch) return;
    var updated = false;

    final idSet =
        messageIds?.where((id) => id.isNotEmpty).toSet() ?? const <String>{};

    // Spec: Apply `messages_delivered` by exact `message_ids` when supplied so
    // late events never touch newer messages; only use `deliveredThrough`
    // watermark for `GET /api/chats` (`last_outgoing_delivered_at`) catch-up.
    if (idSet.isEmpty && deliveredThrough == null) {
      return;
    }

    DateTime? maxMatchedTs;
    for (var i = 0; i < messages.length; i++) {
      final msg = messages[i];
      if (msg.senderId != 'user') continue;
      final lowerStatus = msg.status.toLowerCase().trim();
      if (lowerStatus == 'sending' ||
          lowerStatus == 'failed' ||
          msg.id.startsWith('local_')) {
        continue;
      }

      final shouldMark = idSet.isNotEmpty
          ? (idSet.contains(msg.id) ||
              (msg.clientId != null && idSet.contains(msg.clientId)))
          : (deliveredThrough != null && !msg.timestamp.isAfter(deliveredThrough));

      if (!shouldMark) continue;

      if (maxMatchedTs == null || msg.timestamp.isAfter(maxMatchedTs)) {
        maxMatchedTs = msg.timestamp;
      }

      if (!msg.isDelivered || !msg.allDelivered) {
        messages[i] = msg.copyWith(
          isDelivered: true,
          allDelivered: true,
          deliveredAt: msg.deliveredAt ?? deliveredAt ?? deliveredThrough,
          status: 'delivered',
        );
        updated = true;
      }
    }

    final effectiveWatermark = deliveredThrough ?? maxMatchedTs;

    if (updated) {
      final msgJsonList = messages.map((m) => m.toStorageJson()).toList();
      await _prefs?.setString(messageKey, jsonEncode(msgJsonList));
      if (epoch != _accountEpoch) return;
    }

    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere((item) => item.id == deviceId);
    if (index >= 0) {
      final conv = conversations[index];
      final prevWatermark = conv.lastOutgoingDeliveredAt;
      final nextWatermark = (effectiveWatermark != null &&
              (prevWatermark == null ||
                  effectiveWatermark.isAfter(prevWatermark)))
          ? effectiveWatermark
          : prevWatermark;
      final latestOut = messages.lastWhere(
        (m) => m.senderId == 'user',
        orElse: () => ChatMessage(
          id: '',
          senderId: '',
          content: '',
          timestamp: DateTime.fromMillisecondsSinceEpoch(0),
        ),
      );
      final latestOutDelivered = latestOut.id.isNotEmpty
          ? (latestOut.isDelivered && latestOut.allDelivered)
          : conv.lastMessageIsDelivered;
      if (updated ||
          nextWatermark != prevWatermark ||
          latestOutDelivered != conv.lastMessageIsDelivered) {
        conversations[index] = conv.copyWith(
          messages: updated ? messages : conv.messages,
          lastOutgoingDeliveredAt: nextWatermark,
          lastMessageIsDelivered:
              conv.lastMessageIsMe ? latestOutDelivered : conv.lastMessageIsDelivered,
        );
        _persistConversations(conversations);
      }
    }

    if (updated) {
      _emitChatUpdated(deviceId);
    }
    });
  }

  Future<void> markAllOutgoingMessagesAsRead(
    String deviceId, {
    DateTime? readThrough,
    List<String>? messageIds,
  }) {
    return _withChatLock(deviceId, () async {
      final epoch = _accountEpoch;
      final messageKey = _messageKey(deviceId);
      _prefs ??= await SharedPreferences.getInstance();
    if (epoch != _accountEpoch) return;
    final messages = await loadMessages(deviceId);
    if (epoch != _accountEpoch) return;
    var updated = false;

    final idSet =
        messageIds?.where((id) => id.isNotEmpty).toSet() ?? const <String>{};

    DateTime? cutoff = readThrough;
    if (cutoff == null && idSet.isEmpty) {
      // Avoid DateTime.now() clock skew: fallback only to the latest confirmed
      // server outgoing message already in cache.
      for (final m in messages) {
        final lower = m.status.toLowerCase().trim();
        if (m.senderId == 'user' &&
            lower != 'sending' &&
            lower != 'failed' &&
            !m.id.startsWith('local_')) {
          if (cutoff == null || m.timestamp.isAfter(cutoff)) {
            cutoff = m.timestamp;
          }
        }
      }
    }

    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (m.senderId != 'user') continue;
      final lower = m.status.toLowerCase().trim();
      if (lower == 'sending' ||
          lower == 'failed' ||
          m.id.startsWith('local_')) {
        continue;
      }

      final matchesId = idSet.isNotEmpty &&
          (idSet.contains(m.id) ||
              (m.clientId != null && idSet.contains(m.clientId)));
      final matchesCutoff =
          cutoff != null && !m.timestamp.isAfter(cutoff);

      if ((matchesId || (idSet.isEmpty && matchesCutoff)) &&
          (!m.isRead || !m.isDelivered || !m.allDelivered)) {
        messages[i] = m.copyWith(
          isRead: true,
          isDelivered: true,
          allDelivered: true,
          deliveredAt: m.deliveredAt ?? cutoff,
          readAt: m.readAt ?? cutoff,
          status: 'read',
        );
        updated = true;
      }
    }

    if (updated) {
      final msgJsonList = messages.map((m) => m.toStorageJson()).toList();
      await _prefs?.setString(messageKey, jsonEncode(msgJsonList));
      if (epoch != _accountEpoch) return;
    }

    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere((item) => item.id == deviceId);
    if (index >= 0) {
      final conv = conversations[index];
      final prevReadWatermark = conv.lastOutgoingReadAt;
      final nextReadWatermark = (cutoff != null &&
              (prevReadWatermark == null || cutoff.isAfter(prevReadWatermark)))
          ? cutoff
          : prevReadWatermark;
      final prevDelivWatermark = conv.lastOutgoingDeliveredAt;
      final nextDelivWatermark = (cutoff != null &&
              (prevDelivWatermark == null ||
                  cutoff.isAfter(prevDelivWatermark)))
          ? cutoff
          : prevDelivWatermark;

      final latestOut = messages.lastWhere(
        (m) => m.senderId == 'user',
        orElse: () => ChatMessage(
          id: '',
          senderId: '',
          content: '',
          timestamp: DateTime.fromMillisecondsSinceEpoch(0),
        ),
      );
      final latestOutRead =
          latestOut.id.isNotEmpty ? latestOut.isRead : conv.lastMessageIsRead;
      final latestOutDeliv = latestOut.id.isNotEmpty
          ? (latestOut.isDelivered && latestOut.allDelivered)
          : conv.lastMessageIsDelivered;

      if (updated ||
          nextReadWatermark != prevReadWatermark ||
          latestOutRead != conv.lastMessageIsRead) {
        conversations[index] = conv.copyWith(
          messages: updated ? messages : conv.messages,
          lastOutgoingReadAt: nextReadWatermark,
          lastOutgoingDeliveredAt: nextDelivWatermark,
          lastMessageIsRead:
              conv.lastMessageIsMe ? latestOutRead : conv.lastMessageIsRead,
          lastMessageIsDelivered:
              conv.lastMessageIsMe ? latestOutDeliv : conv.lastMessageIsDelivered,
        );
        _persistConversations(conversations);
      }
    }

    if (updated) {
      _emitChatUpdated(deviceId);
    }
    });
  }

  ChatConversation? getConversationSync(String chatId) {
    for (final c in conversationsNotifier.value) {
      if (c.id == chatId) return c;
    }
    return null;
  }

  Future<void> markAsRead(String deviceId) async {
    final epoch = _accountEpoch;
    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere((c) => c.id == deviceId);
    if (index >= 0) {
      final existing = conversations[index];
      conversations[index] = existing.copyWith(unreadCount: 0);
      _persistConversations(conversations);
    }
  }

  Future<void> togglePinConversation(String chatId) async {
    final epoch = _accountEpoch;
    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere((c) => c.id == chatId);
    if (index >= 0) {
      final existing = conversations[index];
      conversations[index] = existing.copyWith(isPinned: !existing.isPinned);
      _persistConversations(conversations);
    }
  }

  Future<void> toggleMuteConversation(String chatId) async {
    final epoch = _accountEpoch;
    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere((c) => c.id == chatId);
    if (index >= 0) {
      final existing = conversations[index];
      conversations[index] = existing.copyWith(isMuted: !existing.isMuted);
      _persistConversations(conversations);
    }
  }

  Future<void> toggleUnreadConversation(String chatId) async {
    final epoch = _accountEpoch;
    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere((c) => c.id == chatId);
    if (index >= 0) {
      final existing = conversations[index];
      final newCount = existing.unreadCount > 0 ? 0 : 1;
      conversations[index] = existing.copyWith(unreadCount: newCount);
      _persistConversations(conversations);
    }
  }

  Future<void> toggleArchiveConversation(String chatId) async {
    final epoch = _accountEpoch;
    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere((c) => c.id == chatId);
    if (index >= 0) {
      final existing = conversations[index];
      conversations[index] = existing.copyWith(
        isArchived: !existing.isArchived,
      );
      _persistConversations(conversations);
    }
  }

  Future<void> setConversationArchived(String chatId, bool archived) async {
    final epoch = _accountEpoch;
    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere((c) => c.id == chatId);
    if (index >= 0) {
      final existing = conversations[index];
      if (existing.isArchived == archived) return;
      conversations[index] = existing.copyWith(isArchived: archived);
      _persistConversations(conversations);
    }
  }

  Future<void> markAllAsRead() async {
    final epoch = _accountEpoch;
    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final updated = conversations
        .map((c) => c.copyWith(unreadCount: 0))
        .toList();
    _persistConversations(updated);
  }

  Future<void> deleteConversation(String chatId) async {
    final epoch = _accountEpoch;
    _prefs ??= await SharedPreferences.getInstance();
    if (epoch != _accountEpoch) return;

    await _prefs?.remove(_messageKey(chatId));
    await _prefs?.remove(_historyKey(chatId));
    await _prefs?.remove(_draftKey(chatId));
    await setClearedAt(chatId);

    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    conversations.removeWhere((c) => c.id == chatId);
    _persistConversations(conversations);
  }

  Future<void> clearChatMessages(String chatId) async {
    final epoch = _accountEpoch;
    _prefs ??= await SharedPreferences.getInstance();
    if (epoch != _accountEpoch) return;

    await _prefs?.remove(_messageKey(chatId));
    await _prefs?.remove(_historyKey(chatId));
    await _prefs?.remove(_draftKey(chatId));
    await setClearedAt(chatId);

    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere((c) => c.id == chatId);
    if (index >= 0) {
      conversations[index] = conversations[index].copyWith(
        messages: const [],
        lastMessage: '',
        unreadCount: 0,
      );
      _persistConversations(conversations);
    }
  }

  Future<void> deleteLocalMessage(String deviceId, String messageId) {
    return _withChatLock(deviceId, () async {
      final epoch = _accountEpoch;
      _prefs ??= await SharedPreferences.getInstance();
      if (epoch != _accountEpoch) return;

      final cached = await loadMessages(deviceId);
      cached.removeWhere((m) => m.id == messageId);
      await _cacheMessagesLocked(deviceId, cached);

      final conversations = await _currentConversations();
      if (epoch != _accountEpoch) return;
      final index = conversations.indexWhere((c) => c.id == deviceId);
      if (index >= 0) {
        final existing = conversations[index];
        final latestMessage = cached.isNotEmpty ? cached.last : null;
        if (latestMessage != null) {
          conversations[index] = existing.copyWith(
            messages: cached,
            lastMessage: latestMessage.previewText.isNotEmpty
                ? latestMessage.previewText
                : 'Message',
            lastActivityAt: latestMessage.timestamp,
            lastMessageIsMe: latestMessage.senderId == 'user',
            lastMessageIsDelivered: latestMessage.senderId == 'user'
                ? (latestMessage.isDelivered && latestMessage.allDelivered)
                : existing.lastMessageIsDelivered,
            lastMessageIsRead: latestMessage.senderId == 'user'
                ? latestMessage.isRead
                : existing.lastMessageIsRead,
          );
        } else {
          conversations[index] = existing.copyWith(
            messages: cached,
            lastMessage: '',
          );
        }
        _persistConversations(conversations);
      }
    });
  }

  Future<void> updateLocalMessageStatus(
    String deviceId,
    String messageId,
    String status,
  ) {
    return _withChatLock(deviceId, () async {
      final epoch = _accountEpoch;
      _prefs ??= await SharedPreferences.getInstance();
      if (epoch != _accountEpoch || deviceId.isEmpty || messageId.isEmpty) return;

      final messages = await loadMessages(deviceId);
      if (epoch != _accountEpoch) return;

      final idx = messages.indexWhere(
        (m) => m.id == messageId || m.clientId == messageId,
      );
      if (idx < 0) return;

      final current = messages[idx];
      final updated = current.copyWith(status: status);
      if (updated.status == current.status) return;
      messages[idx] = updated;

      final msgJsonList = messages.map((m) => m.toStorageJson()).toList();
      await _prefs?.setString(_messageKey(deviceId), jsonEncode(msgJsonList));
      if (epoch != _accountEpoch) return;

      final conversations = await _currentConversations();
      if (epoch != _accountEpoch) return;
      final convIndex = conversations.indexWhere((c) => c.id == deviceId);
      if (convIndex >= 0) {
        final conv = conversations[convIndex];
        final latestMessage = messages.isNotEmpty ? messages.last : null;
        conversations[convIndex] = conv.copyWith(
          messages: messages,
          lastMessageIsMe: latestMessage != null
              ? latestMessage.senderId == 'user'
              : conv.lastMessageIsMe,
          lastMessageIsDelivered: latestMessage != null && latestMessage.senderId == 'user'
              ? (latestMessage.isDelivered && latestMessage.allDelivered)
              : conv.lastMessageIsDelivered,
          lastMessageIsRead: latestMessage != null && latestMessage.senderId == 'user'
              ? latestMessage.isRead
              : conv.lastMessageIsRead,
        );
        _persistConversations(conversations);
      }
      _emitChatUpdated(deviceId);
    });
  }

  Future<void> createOrGetConversation({
    required String deviceId,
    required String displayName,
    String? avatarUrl,
    int? peerUserId,
    bool isGroup = false,
    String? description,
    String joinMode = 'anyone',
    String? myRole,
    bool isCreator = false,
    int pendingRequestsCount = 0,
    Map<int, String> memberNames = const {},
  }) async {
    final epoch = _accountEpoch;
    final conversations = await _currentConversations();
    if (epoch != _accountEpoch) return;
    final index = conversations.indexWhere((c) => c.id == deviceId);

    final rawAvatar = avatarUrl?.trim() ?? '';
    final avatar =
        (rawAvatar.isEmpty ||
            rawAvatar.toLowerCase() == 'null' ||
            rawAvatar.toLowerCase() == 'undefined')
        ? ''
        : rawAvatar;

    if (index < 0) {
      conversations.insert(
        0,
        ChatConversation(
          id: deviceId,
          name: displayName,
          avatarUrl: avatar,
          lastMessage: isGroup ? 'Tap to start chatting' : 'Tap to start secret thread',
          lastMessageTime: 'Just now',
          lastActivityAt: DateTime.now(),
          unreadCount: 0,
          peerUserId: peerUserId,
          isGroup: isGroup,
          description: description,
          joinMode: joinMode,
          myRole: myRole,
          isCreator: isCreator,
          pendingRequestsCount: pendingRequestsCount,
          memberNames: memberNames,
          isPinned: false,
          messages: [],
        ),
      );
      _persistConversations(conversations);
    } else {
      final existing = conversations[index];
      final changed = (avatar.isNotEmpty && existing.avatarUrl != avatar) ||
          existing.name != displayName ||
          existing.peerUserId != peerUserId ||
          (isGroup && !existing.isGroup) ||
          (isGroup && description != null && existing.description != description) ||
          (isGroup && existing.joinMode != joinMode) ||
          (isGroup && myRole != null && existing.myRole != myRole) ||
          (isGroup && existing.isCreator != isCreator) ||
          (isGroup && memberNames.isNotEmpty);
      if (changed) {
        conversations[index] = existing.copyWith(
          name: displayName,
          avatarUrl: avatar.isNotEmpty ? avatar : existing.avatarUrl,
          peerUserId: peerUserId ?? existing.peerUserId,
          isGroup: isGroup || existing.isGroup,
          description: description ?? existing.description,
          joinMode: isGroup ? joinMode : existing.joinMode,
          myRole: myRole ?? existing.myRole,
          isCreator: isGroup ? isCreator : existing.isCreator,
          pendingRequestsCount: isGroup ? pendingRequestsCount : existing.pendingRequestsCount,
          memberNames: memberNames.isNotEmpty ? memberNames : existing.memberNames,
        );
        _persistConversations(conversations);
      }
    }
  }

  void _persistConversations(List<ChatConversation> list) {
    final epoch = _accountEpoch;
    final key = _keyConversations;
    sortConversationsByTime(list);
    _setConversationsNotifier(list);

    final jsonList = list.map((c) {
      return {
        'id': c.id,
        'name': c.name,
        'avatarUrl': c.avatarUrl,
        'lastMessage': c.lastMessage,
        'lastMessageTimeStr': c.lastMessageTime,
        'lastActivityAt': c.lastActivityAt?.millisecondsSinceEpoch,
        'unreadCount': c.unreadCount,
        'isPinned': c.isPinned,
        'isMuted': c.isMuted,
        'isArchived': c.isArchived,
        'isProfileHidden': c.isProfileHidden,
        'isLocked': c.isLocked,
        'disappearType': c.disappearType,
        'isOnline': c.isOnline,
        'lastSeenAt': c.lastSeenAt?.millisecondsSinceEpoch,
        'isTyping': c.isTyping,
        'peerUserId': c.peerUserId,
        'isGroup': c.isGroup,
        'backgroundUrl': c.backgroundUrl,
        'lastOutgoingDeliveredAt':
            c.lastOutgoingDeliveredAt?.millisecondsSinceEpoch,
        'lastOutgoingReadAt': c.lastOutgoingReadAt?.millisecondsSinceEpoch,
        'hasUndeliveredIncoming': c.hasUndeliveredIncoming,
        'lastMessageSenderId': c.lastMessageSenderId,
        'lastMessageIsMe': c.lastMessageIsMe,
        'lastMessageIsDelivered': c.lastMessageIsDelivered,
        'lastMessageIsRead': c.lastMessageIsRead,
        'description': c.description,
        'joinMode': c.joinMode,
        'myRole': c.myRole,
        'isCreator': c.isCreator,
        'pendingRequestsCount': c.pendingRequestsCount,
        'memberNames': c.memberNames.map(
          (key, value) => MapEntry('$key', value),
        ),
      };
    }).toList();

    if (epoch == _accountEpoch) {
      _prefs?.setString(key, jsonEncode(jsonList));
    }
  }

  String _formatTime(DateTime time) {
    final now = DateTime.now();
    if (now.day == time.day &&
        now.month == time.month &&
        now.year == time.year) {
      final hour = time.hour > 12
          ? time.hour - 12
          : (time.hour == 0 ? 12 : time.hour);
      final min = time.minute.toString().padLeft(2, '0');
      final period = time.hour >= 12 ? 'PM' : 'AM';
      return '$hour:$min $period';
    }
    return '${time.month}/${time.day}';
  }
}
