import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/utils/app_toast.dart';
import 'package:securecalc/src/core/widgets/app_bottom_sheet.dart';
import 'package:securecalc/src/core/widgets/shake_panic_wrapper.dart';
import 'package:securecalc/src/features/subscription/domain/services/ad_manager_service.dart';
import 'package:securecalc/src/features/subscription/domain/services/subscription_service.dart';
import 'package:securecalc/src/features/subscription/presentation/pages/pro_paywall_sheet.dart';
import 'package:securecalc/src/features/subscription/presentation/widgets/call_limit_dialog.dart';

import '../../domain/entities/chat_conversation.dart';
import '../../domain/entities/chat_message.dart';
import '../../domain/models/server_models.dart';
import '../../domain/services/attachment_cache_service.dart';
import '../../domain/services/attachment_upload_service.dart';
import '../../domain/services/delivery_ack_service.dart';
import '../../domain/services/outgoing_attachment_manager.dart';
import '../../domain/services/outgoing_message_queue_service.dart';
import '../../domain/utils/forward_marker.dart';
import '../../domain/services/call_service.dart';
import '../../domain/services/chat_audio_playback.dart';
import '../../domain/services/e2e_crypto_service.dart';
import '../../domain/services/local_chat_storage.dart';
import '../../domain/services/presence_store.dart';
import '../../domain/services/server_api_service.dart';
import '../../domain/services/server_chat_manager.dart';
import '../../domain/services/socket_chat_service.dart';
import '../widgets/chat_bubble.dart';
import '../widgets/chat_composer.dart';
import '../widgets/chat_media_viewer.dart';
import '../widgets/chat_detail_header.dart';
import '../widgets/chat_message_list.dart';
import '../widgets/emoji_picker_sheet.dart';
import '../widgets/message_actions_overlay.dart';
import '../widgets/gif_picker_panel.dart';
import '../widgets/sticker_picker_panel.dart';
import '../widgets/forward_chat_selection_dialog.dart';
import 'message_info_page.dart';
import '../widgets/chat_theme/chat_theme_models.dart';
import '../../../../core/config/shared_chat_theme.dart';
import '../widgets/chat_wallpaper_widget.dart';
import 'chat_info_page.dart';
import 'chat_media_gallery_page.dart';
import 'chat_wallpaper_page.dart';

class ChatDetailPage extends StatefulWidget {
  final ChatConversation conversation;
  final String? peerIp;
  final String? initialScrollMessageId;

  const ChatDetailPage({
    super.key,
    required this.conversation,
    this.peerIp,
    this.initialScrollMessageId,
  });

  @override
  State<ChatDetailPage> createState() => _ChatDetailPageState();
}

class _ChatDetailPageState extends State<ChatDetailPage>
    with WidgetsBindingObserver {
  final ChatMediaController _mediaCtl = ChatMediaController();
  final DateTime _sessionStartTime = DateTime.now();
  late List<ChatMessage> _messages;
  late String _chatName;
  late String _chatAvatar;
  bool _isLoadingMessages = true;
  bool _didPurgeSeenMessagesOnExit = false;
  int _historyLoadGeneration = 0;
  final Map<String, ChatMessage> _messagesReceivedWhileLoading = {};
  int _currentPage = 1;
  int _totalPages = 1;
  bool _hasMorePages = true;
  bool _isLoadingMore = false;
  bool _isSending = false;
  bool _isStartingCall = false;
  bool _isSelectionMode = false;
  final Set<String> _selectedMessageIds = <String>{};
  ChatMessage? _editingMessage;
  ChatMessage? _replyingMessage;
  String? _historyError;
  final TextEditingController _inputController = EmojiTextEditingController();
  final FocusNode _inputFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<double> _composerHeight = ValueNotifier<double>(58.0);
  String? _scrollTargetId;
  final GlobalKey _scrollTargetKey = GlobalKey();
  final GlobalKey _searchBannerKey = GlobalKey();
  final ChatScrollViewportTracker _scrollViewportTracker =
      ChatScrollViewportTracker();
  /// WhatsApp-style sticky date: updated by ChatMessageList to the date of the
  /// top-most visible message as the user scrolls through history.
  final ValueNotifier<DateTime?> _pinnedDate = ValueNotifier<DateTime?>(null);
  /// Auto-hides the sticky date chip after a pause in scrolling (WhatsApp-style).
  Timer? _pinnedDateHideTimer;
  final ValueNotifier<bool> _pinnedDateVisible = ValueNotifier<bool>(false);

  void _onStickyDateScrollStart() {
    _pinnedDateHideTimer?.cancel();
    if (_pinnedDate.value != null && !_pinnedDateVisible.value) {
      _pinnedDateVisible.value = true;
    }
  }

  void _onStickyDateScrollEnd() {
    if (_pinnedDate.value == null) return;
    if (!_pinnedDateVisible.value) {
      _pinnedDateVisible.value = true;
    }
    _pinnedDateHideTimer?.cancel();
    _pinnedDateHideTimer = Timer(const Duration(milliseconds: 3600), () {
      if (mounted && _pinnedDateVisible.value) {
        _pinnedDateVisible.value = false;
      }
    });
  }
  /// Reply-target cache: quoted messages that were not in the loaded window are
  /// fetched lazily so replies to old images show their thumbnail firmly.
  final Map<int, ChatMessage> _resolvedReplyTargets = {};
  final Set<int> _attemptedReplyTargets = {};
  int _scrollRequestGeneration = 0;
  String? _pendingScrollTargetId;
  bool _isJumpingToMessage = false;
  List<ChatMessage>? _lastAttachedMessages;
  Timer? _searchDebounceTimer;
  Timer? _metricsDebounceTimer;
  Timer? _pendingScrollClearTimer;
  Timer? _scrollSettleTimer;
  final Map<int, String> _groupMemberNames = {};
  final Set<String> _decryptingEditedMessageIds = <String>{};
  DateTime? _lastAttachmentTimestamp;
  StreamSubscription<OutgoingEvent>? _outSub;
  StreamSubscription<OutgoingMessageEvent>? _msgQueueSub;
  final ChatComposerController _composerCtl = ChatComposerController();
  Future<void> _gifQueueTail = Future.value();
  Future<void> _stagingTail = Future.value();
  static final Set<String> _pendingGifDownloads = <String>{};
  static final Set<String> _pendingAttachmentStaging = <String>{};
  int _textSeq = 0;
  final Map<String, String> _failedErrorsByLocalId = <String, String>{};
  DateTime? _lastQueueErrorToastAt;
  final ValueNotifier<bool> _showJumpToLatest = ValueNotifier<bool>(false);
  int _newMessagesWhileAway = 0;
  final ValueNotifier<bool> _isPeerTyping = ValueNotifier(false);
  final ValueNotifier<bool> _isPeerOnline = ValueNotifier(false);
  Timer? _peerTypingTimer;
  StreamSubscription<ServerMessageModel>? _messageSubscription;
  StreamSubscription<Map<String, dynamic>>? _typingSubscription;
  StreamSubscription<Map<String, dynamic>>? _presenceSubscription;
  StreamSubscription<Map<String, dynamic>>? _readSubscription;
  StreamSubscription<Map<String, dynamic>>? _deliveredSubscription;
  StreamSubscription<Map<String, dynamic>>? _editedSubscription;
  StreamSubscription<Map<String, dynamic>>? _deletedSubscription;
  StreamSubscription<Map<String, dynamic>>? _reactionSubscription;
  StreamSubscription<String>? _chatStorageUpdatedSub;
  StreamSubscription<void>? _socketReconnectedSub;
  StreamSubscription<Map<String, dynamic>>? _groupRemovedSub;
  StreamSubscription<Map<String, dynamic>>? _groupUpdatedSub;
  StreamSubscription<Map<String, dynamic>>? _groupMembersUpdatedSub;
  bool _hasActiveViewedSession = false;
  bool _didInitialJumpToMessage = false;

  String? _hiddenMsgId;
  bool _isActionsOverlayVisible = false;
  late int _disappearType;
  late final int _initialUnreadCount;
  late bool _isBlocked;

  final Map<String, String> _pendingLocalToRealIdMap = <String, String>{};
  final Set<String> _matchedLocalIds = <String>{};

  void _adjustRemainingLocalMessageTimestamps(DateTime baseTimestamp) {
    var bumpMs = 10;
    for (int i = 0; i < _messages.length; i++) {
      final msg = _messages[i];
      if ((msg.id.startsWith('local_') || msg.id.startsWith('temp_')) &&
          msg.senderId == 'user') {
        if (!msg.timestamp.isAfter(baseTimestamp)) {
          final newTs = baseTimestamp.add(Duration(milliseconds: bumpMs));
          bumpMs += 10;
          _messages[i] = msg.copyWith(timestamp: newTs);
        }
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _composerCtl.isPanelOpen.addListener(() {
      if (mounted) setState(() {});
    });
    _disappearType = widget.conversation.disappearType;
    _initialUnreadCount = widget.conversation.unreadCount;
    _isBlocked = widget.conversation.isBlocked;
    ServerChatManager.instance.activeChatId = widget.conversation.id;
    _chatName = widget.conversation.name;
    _chatAvatar = widget.conversation.avatarUrl;
    _isPeerOnline.value = widget.conversation.isOnline;
    _groupMemberNames.addAll(widget.conversation.memberNames);
    _scrollController.addListener(_handleScrollChanged);
    _messages = List.from(widget.conversation.messages);
    _mediaCtl
      ..chatId = widget.conversation.id
      ..chatName = _chatName
      ..onReply = _beginReply
      ..onForward = _forwardSingleMessage
      ..onReact = _reactSingleMessage
      ..onToggleStar = _toggleStarSingleMessage
      ..onDelete = _deleteSingleMessage
      ..hasMore = (() => _hasMorePages)
      ..onLoadOlder = _loadOlderMessages;
    unawaited(_warmAttachmentCache());
    unawaited(EmojiPickerSheet.ensureLoaded());
    if (widget.conversation.isGroup) unawaited(_loadGroupMemberNames());
    unawaited(_resolvePeerProfileIfNeeded());
    _loadInitialMessages();
    _outSub = OutgoingAttachmentManager.instance.events.listen(_onOutgoing);
    _msgQueueSub =
        OutgoingMessageQueueService.instance.events.listen(_onMessageQueueEvent);
    for (final q in OutgoingMessageQueueService.instance.itemsForChat(
      widget.conversation.id,
    )) {
      if (q.errorMessage != null && q.errorMessage!.isNotEmpty) {
        _failedErrorsByLocalId[q.localId] = q.errorMessage!;
      }
    }
    _messageSubscription = SocketChatService.instance.onNewMessage.listen(
      _handleIncomingMessage,
    );
    _typingSubscription = SocketChatService.instance.onTyping.listen(
      _handleTypingEvent,
    );
    _presenceSubscription = SocketChatService.instance.onPresence.listen(
      _handlePresenceEvent,
    );
    _readSubscription = SocketChatService.instance.onRead.listen(
      _handleReadEvent,
    );
    _deliveredSubscription = SocketChatService.instance.onDelivered.listen(
      _handleDeliveredEvent,
    );
    _editedSubscription = SocketChatService.instance.onMessageEdited.listen(
      _handleEditedMessage,
    );
    _deletedSubscription = SocketChatService.instance.onMessageDeleted.listen(
      _handleDeletedMessage,
    );
    _reactionSubscription = SocketChatService.instance.onMessageReaction.listen(
      _handleReactionMessage,
    );
    _chatStorageUpdatedSub = LocalChatStorage.instance.onChatUpdated.listen((
      updatedChatId,
    ) {
      if (updatedChatId == widget.conversation.id) {
        unawaited(_syncStatusUpdatesFromStorage());
      }
    });
    _socketReconnectedSub = SocketChatService.instance.onReconnected.listen((_) {
      if (mounted) {
        OutgoingMessageQueueService.instance.onConnectivityChanged(
          isLikelyOnline: true,
        );
        unawaited(_reloadMessages(silent: true));
        if (widget.conversation.isGroup) {
          unawaited(_syncChatDetails());
          unawaited(_loadGroupMemberNames());
        }
      }
    });
    _groupRemovedSub =
        ServerChatManager.instance.onGroupRemoved.listen((event) {
      final eventChatId =
          (event['chat_head_id'] ??
                  event['chatHeadId'] ??
                  event['chat_id'] ??
                  event['id'])
              ?.toString();
      if (!mounted || eventChatId != widget.conversation.id) return;
      AppToast.show('You are no longer a member of this group');
      Navigator.of(context).popUntil((route) => route.isFirst);
    });
    _groupUpdatedSub =
        ServerChatManager.instance.onGroupUpdated.listen((event) {
      final eventChatId =
          (event['chat_head_id'] ??
                  event['chatHeadId'] ??
                  event['chat_id'] ??
                  event['id'])
              ?.toString();
      if (!mounted || eventChatId != widget.conversation.id) return;
      final newName = (event['group_name'] ?? event['groupName'])?.toString();
      final hasAvatar = event.containsKey('group_avatar') ||
          event.containsKey('groupAvatar') ||
          event.containsKey('group_image') ||
          event.containsKey('groupImage') ||
          event['remove_avatar'] == true ||
          event['removeAvatar'] == true;
      final rawAvatar =
          (event['remove_avatar'] == true || event['removeAvatar'] == true)
          ? null
          : (event['group_avatar'] ??
                event['groupAvatar'] ??
                event['group_image'] ??
                event['groupImage']);
      final newAvatar = () {
        if (rawAvatar == null) return '';
        final s = rawAvatar.toString().trim();
        if (s.isEmpty) return '';
        final lower = s.toLowerCase();
        if (lower == 'null' || lower == 'undefined') return '';
        return s;
      }();
      if ((newName != null && newName.isNotEmpty) || hasAvatar) {
        setState(() {
          if (newName != null && newName.isNotEmpty) _chatName = newName;
          if (hasAvatar) _chatAvatar = newAvatar;
        });
      }
      unawaited(_syncChatDetails());
    });
    _groupMembersUpdatedSub =
        ServerChatManager.instance.onGroupMembersUpdated.listen((event) {
      final eventChatId =
          (event['chat_head_id'] ??
                  event['chatHeadId'] ??
                  event['chat_id'] ??
                  event['id'])
              ?.toString();
      if (!mounted || eventChatId != widget.conversation.id) return;
      unawaited(_loadGroupMemberNames());
      unawaited(_syncChatDetails());
    });
    CallService.instance.isCalculatorVisibleNotifier.addListener(
      _onCalculatorVisibilityChanged,
    );

    final savedDraft = LocalChatStorage.instance.getDraft(widget.conversation.id);
    if (savedDraft != null && savedDraft.isNotEmpty) {
      _inputController.text = savedDraft;
    }
    _inputController.addListener(_onInputTextChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _markChatRead();
      }
    });
  }

  void _onCalculatorVisibilityChanged() {
    if (!mounted) return;
    if (!CallService.instance.isCalculatorVisibleNotifier.value) {
      _didPurgeSeenMessagesOnExit = false;
      unawaited(_reloadMessages(silent: true));
      unawaited(_markChatRead());
    }
  }

  Future<void> _syncStatusUpdatesFromStorage() async {
    if (!mounted) return;
    try {
      final stored = await LocalChatStorage.instance.loadMessages(
        widget.conversation.id,
        chatDisappearType: _disappearType,
        keepReadSessionMessages: true,
      );
      if (!mounted || stored.isEmpty) return;

      final byId = <String, ChatMessage>{};
      final byClientId = <String, ChatMessage>{};
      for (final m in stored) {
        byId[m.id] = m;
        if (m.clientId != null && m.clientId!.isNotEmpty) {
          byClientId[m.clientId!] = m;
        }
      }

      var changed = false;
      final seenIds = <String>{};
      final next = <ChatMessage>[];
      for (final m in _messages) {
        final realId = _pendingLocalToRealIdMap[m.id] ?? m.id;
        final storedMatch = byId[realId] ??
            byId[m.id] ??
            (m.clientId != null ? byClientId[m.clientId!] : null) ??
            byClientId[m.id];
        if (storedMatch == null) {
          if (seenIds.add(m.id)) next.add(m);
          continue;
        }
        final merged = m.mergeOneWay(storedMatch);
        if (merged.id != m.id) {
          _pendingLocalToRealIdMap[m.id] = merged.id;
          _matchedLocalIds.add(m.id);
          _failedErrorsByLocalId.remove(m.id);
        }
        if (merged.id != m.id ||
            merged.timestamp != m.timestamp ||
            merged.mediaUrl != m.mediaUrl ||
            merged.bundleId != m.bundleId ||
            merged.isDelivered != m.isDelivered ||
            merged.isRead != m.isRead ||
            merged.status != m.status ||
            merged.allDelivered != m.allDelivered ||
            merged.deliveredAt != m.deliveredAt ||
            merged.readAt != m.readAt ||
            merged.reaction != m.reaction) {
          changed = true;
        }
        if (seenIds.add(merged.id)) {
          next.add(merged);
        } else {
          changed = true;
        }
      }

      if (changed && mounted) {
        next.sort(_compareChatMessages);
        setState(() => _messages = next);
      }
    } catch (_) {}
  }

  void _onInputTextChanged() {
    LocalChatStorage.instance.saveDraft(
      widget.conversation.id,
      _inputController.text,
    );
  }


  Future<void> _warmAttachmentCache() async {
    await Future.wait([
      AttachmentCacheService.instance.warmUp(),
      MediaMetaStore.instance.warmUp(),
    ]);
    // Rebuild once the persisted index is available so downloaded photo groups
    // are rendered immediately instead of being assembled again.
    if (mounted) setState(() {});
  }

  Future<List<ChatMessage>> _loadPlainCachedMessages() async {
    final cached = await LocalChatStorage.instance.loadMessages(
      widget.conversation.id,
      chatDisappearType: _disappearType,
      keepReadSessionMessages: true,
    );
    var changed = false;
    final plainCached = cached.map((message) {
      final encryptedText = message.content;
      if (!encryptedText.startsWith('ENC:v1:')) return message;
      final decryptedText = E2eCryptoService.instance.decryptText(
        encryptedText,
        'chat_key_${widget.conversation.id}',
      );
      changed = true;
      if (decryptedText == encryptedText) {
        return message.copyWith(content: '');
      }
      final extractedBundle = extractBundleMarker(decryptedText);
      final extractedAspect = extractMediaAspect(decryptedText);
      final isFwd = hasFwdMarker(decryptedText);
      return message.copyWith(
        content: stripMessageMarkers(decryptedText),
        bundleId: extractedBundle ?? message.bundleId,
        isForwarded: isFwd || message.isForwarded,
        mediaAspectRatio: extractedAspect ?? message.mediaAspectRatio,
      );
    }).toList();
    if (changed) {
      unawaited(
        LocalChatStorage.instance.cacheMessages(
          widget.conversation.id,
          plainCached,
          chatDisappearType: _disappearType,
          keepReadSessionMessages: true,
        ),
      );
    }
    return plainCached;
  }

  Future<void> _loadGroupMemberNames() async {
    final id = int.tryParse(widget.conversation.id);
    if (id == null) return;
    final details = await ServerApiService.instance.getChatDetails(id);
    if (!mounted || details == null) return;
    setState(() {
      for (final member in details.members) {
        _groupMemberNames[member.id] = member.name;
      }
    });
  }

  Future<void> _resolvePeerProfileIfNeeded() async {
    final chatId = int.tryParse(widget.conversation.id);
    if (chatId == null) return;

    final peerId = widget.conversation.isGroup ? null : widget.conversation.peerUserId;

    if (peerId != null && peerId > 0) {
      try {
        final user = await ServerApiService.instance.getUser(peerId);
        if (user != null && mounted) {
          _isPeerOnline.value = user.isOnline;
          String name = user.name;
          if (name.isEmpty || name == 'User' || name.startsWith('User #')) {
            if (user.phone?.isNotEmpty == true) {
              name = user.phone!;
            } else if (user.email?.isNotEmpty == true) {
              name = user.email!;
            }
          }
          final newName = (name.isNotEmpty && !name.startsWith('User #'))
              ? name
              : _chatName;
          final newAvatar = (user.avatar != null && user.avatar!.isNotEmpty)
              ? user.avatar!
              : _chatAvatar;
          setState(() {
            _chatName = newName;
            _chatAvatar = newAvatar;
          });
          await LocalChatStorage.instance.updatePeerProfile(
            deviceId: widget.conversation.id,
            displayName: newName,
            avatarUrl: user.avatar,
          );
        }
      } catch (_) {}
    }

    try {
      final details = await ServerApiService.instance.getChatDetails(chatId);
      if (details != null && mounted) {
        if (details.isGroup) {
          final groupName = (details.groupName?.trim().isNotEmpty == true)
              ? details.groupName!.trim()
              : _chatName;
          final groupAvatar = details.groupAvatar?.trim() ?? '';
          setState(() {
            _chatName = groupName;
            _chatAvatar = groupAvatar;
          });
          await LocalChatStorage.instance.updateConversation(
            widget.conversation.id,
            (cur) => cur.copyWith(
              name: groupName,
              avatarUrl: groupAvatar,
              isGroup: true,
            ),
          );
          return;
        }

        final currentUserId = ServerApiService.instance.currentUserId;
        final otherMembers = details.members
            .where((m) => m.id != currentUserId)
            .toList();
        final peer = otherMembers.isNotEmpty ? otherMembers.first : null;

        if (peer != null) {
          PresenceStore.instance.bindChatUser(widget.conversation.id, peer.id);

          final livePresence = PresenceStore.instance.getPresence(peer.id);
          final effectiveOnline = livePresence != null ? livePresence.isOnline : peer.isOnline;
          _isPeerOnline.value = effectiveOnline;

          final peerLastSeen = peer.lastSeenAt != null
              ? DateTime.tryParse(peer.lastSeenAt!)?.toLocal()
              : null;

          PresenceStore.instance.updatePresence({
            'user_id': peer.id,
            'is_online': peer.isOnline,
            'last_seen_at': peer.lastSeenAt,
            'last_seen_text': peer.lastSeenText ?? (peer.isOnline ? 'online' : null),
            'chat_head_id': widget.conversation.id,
          });

          unawaited(
            LocalChatStorage.instance.updateConversation(
              widget.conversation.id,
                  (c) => c.copyWith(
                peerUserId: peer.id,
                isOnline: effectiveOnline,
                lastSeenAt: peerLastSeen,
              ),
            ),
          );
        }

        final resolvedName =
            (peer?.name.isNotEmpty == true && !peer!.name.startsWith('User #')
            ? peer.name
            : (peer?.phone ?? peer?.email ?? _chatName));

        final resolvedAvatar = peer?.avatar ?? details.groupAvatar ?? '';

        final finalName =
        (resolvedName.isNotEmpty && !resolvedName.startsWith('User #'))
            ? resolvedName
            : _chatName;
        final finalAvatar = resolvedAvatar.isNotEmpty
            ? resolvedAvatar
            : _chatAvatar;

        setState(() {
          _chatName = finalName;
          _chatAvatar = finalAvatar;
        });

        await LocalChatStorage.instance.updatePeerProfile(
          deviceId: widget.conversation.id,
          displayName: finalName,
          avatarUrl: finalAvatar,
        );
      }
    } catch (_) {}
  }

  void _handleScrollChanged() {
    if (!_scrollController.hasClients) return;
    final show = _scrollController.position.pixels > 180;
    if (show != _showJumpToLatest.value) _showJumpToLatest.value = show;
    if (!show) _newMessagesWhileAway = 0;

    if (_scrollController.position.userScrollDirection != ScrollDirection.idle) {
      if (_inputFocusNode.hasFocus) _inputFocusNode.unfocus();
      _composerCtl.closePanels(); // animates the GIF panel down
    }

    // Trigger pagination when scrolling UP near top of chat history
    if (!_isJumpingToMessage &&
        _scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 250) {
      if (!_isLoadingMore && _hasMorePages && !_isLoadingMessages) {
        _loadOlderMessages();
      }
    }
  }

  String? _replySenderLabel(ChatMessage? target) {
    if (target == null) return null;
    if (target.senderId == 'user') return 'You';
    if (widget.conversation.isGroup) {
      return _groupMemberNames[int.tryParse(target.senderId)] ?? 'Member';
    }
    return _chatName;
  }

  String? _replyPreviewText(ChatMessage? target) {
    if (target == null) return null;
    return target.isDeleted ? 'This message was deleted' : target.previewText;
  }

  void _beginReply(ChatMessage message) {
    var target = message;
    if (int.tryParse(target.id) == null) {
      final mappedId = _pendingLocalToRealIdMap[target.id] ??
          OutgoingAttachmentManager.instance.realIdFor(target.id);
      if (mappedId != null && int.tryParse(mappedId) != null) {
        target = target.copyWith(id: mappedId);
      } else {
        AppToast.show('Please wait a moment for the message to send');
        return;
      }
    }
    HapticFeedback.selectionClick();
    setState(() {
      _editingMessage = null;
      _replyingMessage = target;
    });
    _inputFocusNode.requestFocus();
  }

  void _cancelReply() {
    setState(() => _replyingMessage = null);
  }

  int _compareChatMessages(ChatMessage a, ChatMessage b) {
    final timeCmp = a.timestamp.compareTo(b.timestamp);
    if (timeCmp != 0) return timeCmp;

    final intA = int.tryParse(a.id);
    final intB = int.tryParse(b.id);
    if (intA != null && intB != null) {
      return intA.compareTo(intB);
    }

    if (a.id.startsWith('temp_') || a.id.startsWith('local_')) {
      if (!b.id.startsWith('temp_') && !b.id.startsWith('local_')) {
        return 1;
      }
    } else if (b.id.startsWith('temp_') || b.id.startsWith('local_')) {
      return -1;
    }

    return a.id.compareTo(b.id);
  }

  void _onOutgoing(OutgoingEvent e) {
    if (!mounted || e.chatId != widget.conversation.id) return;
    switch (e.type) {
      case OutgoingEventType.sent:
        final real = e.message!;
        setState(() {
          _pendingLocalToRealIdMap[e.localId] = real.id;
          _matchedLocalIds.add(e.localId);
          _messages.removeWhere((m) => m.id == real.id && m.id != e.localId); // socket echo
          final i = _messages.indexWhere((m) => m.id == e.localId);
          if (i >= 0) {
            _messages[i] = real;
          } else {
            _messages.add(real);
          }
          _adjustRemainingLocalMessageTimestamps(real.timestamp);
          _messages.sort(_compareChatMessages);
        });
        break;
      case OutgoingEventType.failed:
        _setMessageStatus(e.localId, 'failed');
        break;
      case OutgoingEventType.retrying:
        _setMessageStatus(e.localId, 'sending');
        break;
      case OutgoingEventType.discarded:
        setState(() => _messages.removeWhere((m) => m.id == e.localId));
        break;
    }
  }

  void _onMessageQueueEvent(OutgoingMessageEvent e) {
    if (!mounted || e.chatId != widget.conversation.id) return;
    switch (e.type) {
      case OutgoingMessageEventType.queued:
        final msg = e.message;
        if (msg == null) return;
        if (_messages.any((m) => m.id == msg.id)) return;
        setState(() {
          _messages = [..._messages, msg]..sort(_compareChatMessages);
        });
        _scrollToBottom();
        break;
      case OutgoingMessageEventType.retrying:
        _failedErrorsByLocalId.remove(e.localId);
        _setMessageStatus(e.localId, 'sending');
        break;
      case OutgoingMessageEventType.sent:
        final real = e.message;
        if (real == null) return;
        _failedErrorsByLocalId.remove(e.localId);
        setState(() {
          _pendingLocalToRealIdMap[e.localId] = real.id;
          _matchedLocalIds.add(e.localId);
          _messages.removeWhere(
            (m) =>
                m.id == e.localId ||
                m.id == real.id ||
                _pendingLocalToRealIdMap[m.id] == real.id ||
                (m.clientId != null && m.clientId == e.localId),
          );
          _messages.add(real);
          _adjustRemainingLocalMessageTimestamps(real.timestamp);
          _messages.sort(_compareChatMessages);
        });
        break;
      case OutgoingMessageEventType.failed:
        if (e.errorMessage != null && e.errorMessage!.isNotEmpty) {
          _failedErrorsByLocalId[e.localId] = e.errorMessage!;
        }
        _setMessageStatus(e.localId, 'failed');
        final now = DateTime.now();
        if (_lastQueueErrorToastAt == null ||
            now.difference(_lastQueueErrorToastAt!).inSeconds >= 3) {
          _lastQueueErrorToastAt = now;
          final err = e.errorMessage ?? 'Message not sent.';
          AppToast.show(
            e.isNetworkError
                ? '$err. Queued to send when online.'
                : err,
            isError: true,
          );
        }
        break;
      case OutgoingMessageEventType.discarded:
        _failedErrorsByLocalId.remove(e.localId);
        setState(() => _messages.removeWhere((m) => m.id == e.localId));
        break;
    }
  }

  void _handleIncomingMessage(ServerMessageModel serverMessage) {
    if (!mounted ||
        serverMessage.chatHeadId.toString() != widget.conversation.id) {
      return;
    }
    final wasNearLatest =
        !_scrollController.hasClients ||
            _scrollController.position.pixels < 180;

    DateTime timestamp;
    try {
      timestamp = DateTime.parse(serverMessage.createdAt).toLocal();
    } catch (_) {
      timestamp = DateTime.now();
    }

    if (serverMessage.msgType == 'system') {
      final sysText = cleanMessageContentString(
        serverMessage.message?.isNotEmpty == true
            ? serverMessage.message
            : serverMessage.ciphertext,
      );
      if (sysText.trim().isEmpty) return;
      final incomingSys = ChatMessage(
        id: serverMessage.id.toString(),
        senderId: 'system',
        content: sysText,
        timestamp: timestamp,
        type: 'system',
        mediaUrl: null,
        fileName: null,
        isRead: true,
        isDelivered: true,
        status: 'sent',
        clientId: serverMessage.clientId,
        allDelivered: true,
        isEdited: false,
        isDeleted: serverMessage.isDeleted,
        isSaved: false,
        disappearType: serverMessage.disappearType,
        expiresAt: DateTime.tryParse(serverMessage.expiresAt ?? ''),
        updatedAt: DateTime.tryParse(serverMessage.updatedAt ?? ''),
        msgType: 'system',
      );
      if (_isLoadingMessages) {
        _messagesReceivedWhileLoading[incomingSys.id] = incomingSys;
      }
      if (!_messages.any((m) => m.id == incomingSys.id)) {
        setState(() {
          _messages.add(incomingSys);
          _messages.sort(_compareChatMessages);
        });
        if (wasNearLatest) _scrollToBottom();
      }
      return;
    }

    final currentUserId = ServerApiService.instance.currentUserId;

    if (serverMessage.senderId != currentUserId && serverMessage.chatHeadId > 0) {
      unawaited(
        DeliveryAckService.instance.ackDelivered(
          chatId: serverMessage.chatHeadId,
          messageId: serverMessage.id,
        ),
      );
    }
    final plaintext = serverMessage.decryptedContent(
      'chat_key_${serverMessage.chatHeadId}',
    );
    final isSmCall = serverMessage.msgType == 'call' ||
        serverMessage.callStatus != null ||
        serverMessage.callId != null;
    final smFileType = serverMessage.fileType?.toLowerCase().trim();
    final rawFilePath = serverMessage.filePath?.trim();
    final rawFileName = serverMessage.fileName?.trim();

    final rawMsgContent = serverMessage.isDeleted
        ? 'This message was deleted'
        : (plaintext.isEmpty ? (serverMessage.message ?? '') : plaintext);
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
      fileType: serverMessage.fileType,
      fileName: serverMessage.fileName,
      filePath: serverMessage.filePath,
    ) ??
        'application/octet-stream'))));

    final effectiveMediaUrl = isSmText || isSmCall
        ? null
        : ((rawFilePath != null && rawFilePath.isNotEmpty)
        ? rawFilePath
        : (isGifContent ? msgText : null));

    final myUserIdStr = currentUserId?.toString() ?? '';
    final isMine = (serverMessage.senderId.toString() == myUserIdStr) ||
        (serverMessage.senderId.toString() == 'user');
    final smAllDelivered = widget.conversation.isGroup
        ? (serverMessage.allDelivered ??
            (serverMessage.isRead || serverMessage.isDelivered))
        : (serverMessage.allDelivered ?? true);
    final smEffectiveDelivered = isMine
        ? (serverMessage.isRead ||
            (serverMessage.isDelivered && smAllDelivered))
        : true;
    final smEffectiveStatus = isMine
        ? (serverMessage.isRead
            ? 'read'
            : (smEffectiveDelivered ? 'delivered' : 'sent'))
        : 'read';

    final incoming = ChatMessage(
      id: serverMessage.id.toString(),
      senderId: isMine ? 'user' : serverMessage.senderId.toString(),
      content: msgContent,
      timestamp: timestamp,
      type: effectiveType,
      mediaUrl: effectiveMediaUrl,
      fileName: isSmText || isSmCall
          ? null
          : ((serverMessage.fileName != null &&
          serverMessage.fileName!.trim().isNotEmpty)
          ? serverMessage.fileName
          : null),
      isRead: isMine ? serverMessage.isRead : true,
      isDelivered: smEffectiveDelivered,
      status: smEffectiveStatus,
      deliveredAt: DateTime.tryParse(serverMessage.deliveredAt ?? '')?.toLocal(),
      readAt: DateTime.tryParse(serverMessage.readAt ?? '')?.toLocal(),
      clientId: serverMessage.clientId,
      allDelivered: smAllDelivered,
      isEdited: serverMessage.isEdited,
      isDeleted: serverMessage.isDeleted,
      reaction: serverMessage.chatReact,
      replyToId: serverMessage.replyToId,
      msgType: serverMessage.msgType ?? (isSmCall ? 'call' : null),
      callId: serverMessage.callId,
      callType: serverMessage.callType,
      callStatus: serverMessage.callStatus,
      callDuration: serverMessage.callDuration,
      isForwarded:
          serverMessage.forwardedFlag('chat_key_${serverMessage.chatHeadId}'),
      bundleId: serverMessage.bundleId('chat_key_${serverMessage.chatHeadId}'),
      mediaAspectRatio:
          serverMessage.mediaAspect('chat_key_${serverMessage.chatHeadId}'),
    );
    if (_isLoadingMessages) {
      _messagesReceivedWhileLoading[incoming.id] = incoming;
    }

    // Check if message is already present by ID or matches optimistic/existing local message
    final existingIndex = _messages.indexWhere(
          (message) {
        // 1. Exact ID match (both server IDs, or same local ID)
        if (message.id == incoming.id) return true;

        // 2. Check if this server message matches a mapped localMsgId
        if ((_pendingLocalToRealIdMap.containsKey(message.id) &&
            _pendingLocalToRealIdMap[message.id] == incoming.id) ||
            OutgoingAttachmentManager.instance.realIdFor(message.id) == incoming.id) {
          return true;
        }

        // 3. Match exact clientId before falling back to heuristics
        final incomingClientId = incoming.clientId?.trim() ?? '';
        if (incomingClientId.isNotEmpty &&
            (message.id == incomingClientId ||
                message.clientId == incomingClientId)) {
          return true;
        }

        // 4. Do NOT match confirmed server messages with different server IDs!
        final isMessageLocal = message.id.startsWith('local_') ||
            message.id.startsWith('fwd_') ||
            message.id.startsWith('temp_');
        if (!isMessageLocal) return false;

        if (_matchedLocalIds.contains(message.id)) return false;

        // If the server message carries an explicit clientId that didn't match
        // this pending local row, do not let it steal a different pending slot.
        if (incomingClientId.isNotEmpty) return false;

        // 5. Match pending local message sent by current user (legacy fallback)
        final isIncomingFromMe = incoming.senderId == 'user' ||
            incoming.senderId == myUserIdStr ||
            serverMessage.senderId.toString() == myUserIdStr;
        if (!isIncomingFromMe) return false;

        // Check if both are media attachments or document files
        final messageHasMedia = message.mediaUrl != null && message.mediaUrl!.isNotEmpty;
        final incomingHasMedia = incoming.mediaUrl != null && incoming.mediaUrl!.isNotEmpty;

        if (messageHasMedia || incomingHasMedia || message.type != 'text') {
          String nameOf(ChatMessage m) => (m.fileName?.trim().isNotEmpty == true
              ? m.fileName!
              : (m.mediaUrl ?? '').split('/').last.split('\\').last)
              .toLowerCase()
              .trim();
          final a = nameOf(message), b = nameOf(incoming);
          return a.isNotEmpty && a == b;   // never match media by time
        }

        final contentMatches = message.type == incoming.type &&
            message.content.trim() == incoming.content.trim();
        final timeDiff = incoming.timestamp.difference(message.timestamp).inSeconds.abs();
        return contentMatches && timeDiff <= 120;
      },
    );

    if (existingIndex >= 0) {
      final oldLocal = _messages[existingIndex].mediaUrl;
      if (incoming.mediaUrl != null &&
          oldLocal != null &&
          !oldLocal.startsWith('http') &&
          File(oldLocal).existsSync()) {
        AttachmentCacheService.instance.updateCache(incoming.mediaUrl!, oldLocal);
      }
      final oldLocalId = _messages[existingIndex].id;
      if (oldLocalId.startsWith('local_') || oldLocalId.startsWith('temp_')) {
        _matchedLocalIds.add(oldLocalId);
        _pendingLocalToRealIdMap[oldLocalId] = incoming.id;
      }
      final old = _messages[existingIndex];
      final mergedIncoming = old.mergeOneWay(incoming).copyWith(
        isForwarded: incoming.isForwarded || old.isForwarded,
        bundleId: incoming.bundleId ?? old.bundleId,
      );
      setState(() {
        _messages[existingIndex] = mergedIncoming;
        _adjustRemainingLocalMessageTimestamps(mergedIncoming.timestamp);
        _messages.sort(_compareChatMessages);
      });
      if (wasNearLatest || incoming.senderId == 'user') _scrollToBottom();
      return;
    }

    // Secondary check: remove any pending local message if incoming is duplicate
    final dupIndex = _messages.indexWhere(
          (m) => m.id == incoming.id || _pendingLocalToRealIdMap[m.id] == incoming.id,
    );
    if (dupIndex >= 0) {
      final old = _messages[dupIndex];
      final mergedIncoming = old.mergeOneWay(incoming).copyWith(
        isForwarded: incoming.isForwarded || old.isForwarded,
        bundleId: incoming.bundleId ?? old.bundleId,
      );
      setState(() {
        _messages[dupIndex] = mergedIncoming;
        _adjustRemainingLocalMessageTimestamps(mergedIncoming.timestamp);
        _messages.sort(_compareChatMessages);
      });
      if (wasNearLatest || incoming.senderId == 'user') _scrollToBottom();
      return;
    }

    _messages.removeWhere((m) => m.id == incoming.id || _pendingLocalToRealIdMap[m.id] == incoming.id);

    setState(() {
      _messages = [..._messages, incoming]..sort(_compareChatMessages);
      if (!wasNearLatest && incoming.senderId != 'user') {
        _newMessagesWhileAway++;
      }
    });
    if (incoming.senderId != 'user') {
      unawaited(_markChatRead());
    }
    if (wasNearLatest || incoming.senderId == 'user') _scrollToBottom();
  }

  void _handleTypingEvent(Map<String, dynamic> data) {
    if (!mounted) return;
    final event = data['data'] is Map
        ? Map<String, dynamic>.from(data['data'] as Map)
        : data;
    final eventChatId =
    (event['chat_head_id'] ??
        event['chat_id'] ??
        event['chatHeadId'] ??
        event['chatId'])
        ?.toString();
    if (eventChatId == widget.conversation.id) {
      final eventUserId = int.tryParse(
        (event['user_id'] ??
            event['userId'] ??
            event['sender_id'] ??
            event['senderId'])
            ?.toString() ??
            '',
      );
      if (eventUserId != null &&
          eventUserId == ServerApiService.instance.currentUserId) {
        return;
      }
      final rawTyping =
          event['is_typing'] ?? event['typing'] ?? event['isTyping'];
      final isTyping =
          rawTyping == true ||
              rawTyping == 1 ||
              rawTyping?.toString().toLowerCase() == 'true';
      _peerTypingTimer?.cancel();
      _isPeerTyping.value = isTyping;
      if (isTyping) {
        _peerTypingTimer = Timer(const Duration(seconds: 4), () {
          if (mounted) _isPeerTyping.value = false;
        });
        if (!_scrollController.hasClients ||
            _scrollController.position.pixels < 220) {
          _scrollToBottom();
        }
      }
    }
  }

  void _handlePresenceEvent(Map<String, dynamic> event) {
    if (!mounted) return;
    final data = event['data'] is Map
        ? Map<String, dynamic>.from(event['data'] as Map)
        : event;

    final userId = int.tryParse(
      (data['user_id'] ?? data['userId'] ?? data['id'])?.toString() ?? '',
    );

    final myUserId = ServerApiService.instance.currentUserId;
    if (myUserId != null && myUserId > 0 && userId != null && userId == myUserId) {
      // Ignore presence events for myself
      return;
    }

    final directPeerId = widget.conversation.peerUserId ??
        PresenceStore.instance.getUserIdForChat(widget.conversation.id) ??
        (widget.conversation.isGroup ? null : int.tryParse(widget.conversation.id));

    final chatHeadId =
    (data['chat_head_id'] ?? data['chat_id'] ?? data['chatHeadId'])
        ?.toString();

    final matchesChat =
        chatHeadId != null &&
            chatHeadId.isNotEmpty &&
            chatHeadId == widget.conversation.id;

    final matchesUser = userId != null &&
        ((directPeerId != null && userId == directPeerId) ||
            (!widget.conversation.isGroup && widget.conversation.id == userId.toString()));

    if (!matchesChat && !matchesUser) {
      return;
    }

    final online = data['is_online'] ?? data['online'] ?? data['status'];
    if (online != null) {
      final isOnline =
          online == true ||
              online == 1 ||
              online.toString().toLowerCase() == 'online' ||
              online.toString().toLowerCase() == 'true';

      _isPeerOnline.value = isOnline;

      final rawLastSeen =
          data['last_seen_at'] ?? data['lastSeenAt'] ?? data['updated_at'];
      final parsedLastSeen = rawLastSeen != null
          ? DateTime.tryParse(rawLastSeen.toString())?.toLocal()
          : null;

      unawaited(
        LocalChatStorage.instance.updateConversation(
          widget.conversation.id,
              (c) => c.copyWith(
            isOnline: isOnline,
            lastSeenAt:
            isOnline
                ? null
                : (parsedLastSeen ?? (c.isOnline ? DateTime.now() : (c.lastSeenAt ?? DateTime.now()))),
          ),
        ),
      );
    }
  }

  void _handleReadEvent(Map<String, dynamic> raw) {
    if (!mounted) return;
    debugPrint('[CHAT DETAIL] Socket messages read event: $raw');

    var data = raw;
    if (data['data'] is Map) {
      data = Map<String, dynamic>.from(data['data'] as Map);
    }

    final eventChatId = (data['chat_head_id'] ??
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
    final peerUserId = widget.conversation.isGroup
        ? null
        : (widget.conversation.peerUserId ??
            PresenceStore.instance.getUserIdForChat(widget.conversation.id) ??
            int.tryParse(widget.conversation.id));

    if (eventChatId != widget.conversation.id) return;

    // Ignore read events triggered by ourselves
    if (currentUserId != null && readerId == currentUserId) {
      debugPrint('[CHAT DETAIL] Ignoring self-triggered read event (readerId=$readerId, currentUserId=$currentUserId)');
      return;
    }

    // Must be triggered by the peer in 1-to-1 chats
    if (peerUserId != null && readerId != null && readerId != peerUserId) {
      debugPrint('[CHAT DETAIL] Ignoring read event not from peer (readerId=$readerId, peerUserId=$peerUserId)');
      return;
    }

    // In group chats, wait until all recipients have read when backend provides `all_read`
    final rawAllRead = data['all_read'] ?? data['allRead'];
    if (widget.conversation.isGroup && rawAllRead == false) {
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

    final readIds = <String>{};
    final targetMsgId =
        (data['message_id'] ?? data['messageId'] ?? data['id'])?.toString();
    if (targetMsgId != null && targetMsgId.isNotEmpty) {
      readIds.add(targetMsgId);
    }
    final rawList = data['message_ids'] ?? data['messageIds'];
    if (rawList is List) {
      for (final item in rawList) {
        final s = item?.toString().trim();
        if (s != null && s.isNotEmpty) readIds.add(s);
      }
    }

    DateTime? cutoff;
    if (rawReadAt != null) {
      final parsed = DateTime.tryParse(rawReadAt.toString());
      if (parsed != null) {
        cutoff = parsed.toLocal();
      }
    }
    if (cutoff == null && readIds.isEmpty) {
      for (final m in _messages) {
        final isLocalOnly = m.id.startsWith('local_') || m.id.startsWith('temp_');
        if (m.senderId == 'user' && !isLocalOnly) {
          if (cutoff == null || m.timestamp.isAfter(cutoff)) {
            cutoff = m.timestamp;
          }
        }
      }
      if (cutoff == null) return;
    }

    var changed = false;
    final updatedMessages = _messages.map((message) {
      if (message.senderId == 'user') {
        final lowerStatus = message.status.toLowerCase().trim();
        if (lowerStatus == 'sending' ||
            lowerStatus == 'failed' ||
            message.id.startsWith('local_') ||
            message.id.startsWith('temp_')) {
          return message;
        }
        final realId = _pendingLocalToRealIdMap[message.id] ?? message.id;
        final matchesSpecificId = readIds.isNotEmpty &&
            (readIds.contains(message.id) ||
                readIds.contains(realId) ||
                (message.clientId != null && readIds.contains(message.clientId)));
        final isBeforeCutoff =
            cutoff != null && !message.timestamp.isAfter(cutoff);

        final shouldMarkRead = matchesSpecificId ||
            (readIds.isEmpty && isBeforeCutoff);

        if (shouldMarkRead &&
            (!message.isRead ||
                !message.isDelivered ||
                message.status.toLowerCase() != 'read')) {
          changed = true;
          return message.copyWith(
            isRead: true,
            isDelivered: true,
            allDelivered: true,
            status: 'read',
            deliveredAt: message.deliveredAt ?? cutoff,
            readAt: cutoff ?? message.readAt,
          );
        }
      }
      return message;
    }).toList();

    if (!changed) return;

    setState(() => _messages = updatedMessages);
    unawaited(
      LocalChatStorage.instance.cacheMessages(
        widget.conversation.id,
        updatedMessages,
        chatDisappearType: _disappearType,
        keepReadSessionMessages: true,
      ),
    );
  }

  void _handleDeliveredEvent(Map<String, dynamic> raw) {
    if (!mounted) return;
    var data = raw;
    if (data['data'] is Map) {
      data = Map<String, dynamic>.from(data['data'] as Map);
    }

    final eventChatId =
        (data['chat_head_id'] ??
                data['chat_id'] ??
                data['chatHeadId'] ??
                data['chatId'])
            ?.toString();
    if (eventChatId != widget.conversation.id) return;

    final rawActor = data['delivered_by'] ??
        data['deliveredBy'] ??
        data['receiver_id'] ??
        data['receiverId'] ??
        data['user_id'] ??
        data['userId'];
    final actorId = int.tryParse(rawActor?.toString() ?? '');
    final currentUserId = ServerApiService.instance.currentUserId;
    if (currentUserId != null && actorId != null && actorId == currentUserId) {
      return;
    }

    // In group chats, ignore partial delivery until all recipients have received it
    final rawAllDelivered = data['all_delivered'] ?? data['allDelivered'];
    if (widget.conversation.isGroup && rawAllDelivered == false) {
      return;
    }

    final deliveredIds = <String>{};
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
    final cutoff = DateTime.tryParse(rawDeliveredAt?.toString() ?? '')?.toLocal();

    if (deliveredIds.isEmpty && cutoff == null) {
      return;
    }

    var changed = false;
    final updatedMessages = _messages.map((message) {
      if (message.senderId == 'user' && !message.isDelivered && !message.isRead) {
        final lowerStatus = message.status.toLowerCase().trim();
        if (lowerStatus == 'sending' ||
            lowerStatus == 'failed' ||
            message.id.startsWith('local_') ||
            message.id.startsWith('temp_')) {
          return message;
        }
        final realId = _pendingLocalToRealIdMap[message.id] ?? message.id;
        final matchesId = deliveredIds.isNotEmpty &&
            (deliveredIds.contains(message.id) ||
                deliveredIds.contains(realId) ||
                (message.clientId != null &&
                    deliveredIds.contains(message.clientId)));
        final isBeforeCutoff =
            deliveredIds.isEmpty &&
            cutoff != null &&
            !message.timestamp.isAfter(cutoff);
        if (matchesId || isBeforeCutoff) {
          changed = true;
          return message.copyWith(
            isDelivered: true,
            allDelivered: true,
            status: 'delivered',
            deliveredAt: cutoff ?? message.deliveredAt,
          );
        }
      }
      return message;
    }).toList();

    if (!changed) return;

    setState(() => _messages = updatedMessages);
    unawaited(
      LocalChatStorage.instance.cacheMessages(
        widget.conversation.id,
        updatedMessages,
        chatDisappearType: _disappearType,
        keepReadSessionMessages: true,
      ),
    );
  }

  void _onTypingChanged(bool isTyping) {
    final numericId = int.tryParse(widget.conversation.id);
    if (numericId == null) return;

    SocketChatService.instance.sendTyping(
      chatHeadId: numericId,
      isTyping: isTyping,
    );
  }

  Future<void> _markChatRead() async {
    if (!mounted) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      return;
    }
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      return;
    }
    if (CallService.instance.isCalculatorVisibleNotifier.value) {
      return;
    }

    _hasActiveViewedSession = true;
    _didPurgeSeenMessagesOnExit = false;

    await ServerChatManager.instance.markChatRead(widget.conversation.id);

    // Mark unread messages as read in memory without purging immediately during active viewing session
    if (mounted) {
      bool changed = false;
      final updatedMessages = <ChatMessage>[];
      for (final m in _messages) {
        if (m.senderId != 'user' && !m.isRead) {
          updatedMessages.add(m.copyWith(isRead: true));
          changed = true;
        } else {
          updatedMessages.add(m);
        }
      }
      if (changed) {
        setState(() {
          _messages = updatedMessages;
        });
      }
    }
  }

  Future<void> _reloadMessages({bool silent = false}) async {
    final generation = ++_historyLoadGeneration;
    if (mounted && !silent) {
      setState(() {
        _isLoadingMessages = true;
        _historyError = null;
      });
    }

    try {
      final res = await ServerChatManager.instance.loadMessagesPage(
        widget.conversation.id,
        page: 1,
        limit: 20,
        chatDisappearType: _disappearType,
        keepReadSessionMessages: true,
      );

      if (!mounted || generation != _historyLoadGeneration) return;

      final filtered = res.messages
          .where(
            (m) => !isMessageExpired(
          m,
          chatDisappearType: _disappearType,
          keepReadSessionMessages: true,
        ),
      )
          .toList();

      final confirmedServerIds = filtered.map((m) => m.id).toSet();
      final confirmedClientIds =
          filtered.map((m) => m.clientId).whereType<String>().toSet();
      final filteredLocalMessages = _messages.where((m) {
        if (!m.id.startsWith('local_') && !m.id.startsWith('temp_')) return false;
        if (_matchedLocalIds.contains(m.id)) return false;
        if (confirmedClientIds.contains(m.id)) return false;
        if (_pendingLocalToRealIdMap.containsKey(m.id)) {
          final realId = _pendingLocalToRealIdMap[m.id];
          if (confirmedServerIds.contains(realId)) return false;
        }
        if (OutgoingAttachmentManager.instance.realIdFor(m.id) != null) return false;
        return true;
      }).toList();

      final mergedById = <String, ChatMessage>{
        for (final m in _messages)
          if (confirmedServerIds.contains(m.id)) m.id: m,
        for (final m in filteredLocalMessages) m.id: m,
      };
      for (final message in filtered) {
        final prev = mergedById[message.id];
        if (prev != null) {
          final oneWay = prev.mergeOneWay(message);
          mergedById[message.id] = (prev.isForwarded)
              ? oneWay.copyWith(isForwarded: true)
              : oneWay;
        } else {
          mergedById[message.id] = message;
        }
      }
      mergedById.addAll(_messagesReceivedWhileLoading);
      final merged =
      mergedById.values
          .where(
            (m) => !isMessageExpired(
          m,
          chatDisappearType: _disappearType,
          keepReadSessionMessages: true,
        ),
      )
          .toList()
        ..sort(_compareChatMessages);

      setState(() {
        _messages = merged;
        _currentPage = res.page;
        _totalPages = res.totalPages;
        _hasMorePages = res.hasMore;
        _historyError = null;
        _isLoadingMessages = false;
      });
      _recoverOrphanedUploads();
      _messagesReceivedWhileLoading.clear();
      if (!silent) {
        _scrollToBottom();
      }
      unawaited(_markChatRead());
    } catch (error) {
      debugPrint('[CHAT] Failed to load server history: $error');
      final cached = await _loadPlainCachedMessages();
      if (mounted && generation == _historyLoadGeneration) {
        setState(() {
          if (!silent || _messages.isEmpty) {
            _messages = cached;
          }
          _isLoadingMessages = false;
        });
      }
    }
  }

  Future<void> _loadOlderMessages() async {
    if (_isLoadingMore || !_hasMorePages) return;

    setState(() => _isLoadingMore = true);

    try {
      final nextPage = _currentPage + 1;
      final res = await ServerChatManager.instance.loadMessagesPage(
        widget.conversation.id,
        page: nextPage,
        limit: 20,
        chatDisappearType: _disappearType,
        keepReadSessionMessages: true,
      );

      if (mounted) {
        debugPrint('[LOAD OLDER] server page=${res.page} got=${res.messages.length} '
            'hasMore=${res.hasMore} ids=${res.messages.map((m) => m.id).take(6).toList()}');
        final existingById = {for (final m in _messages) m.id: m};
        for (final m in res.messages) {
          final prev = existingById[m.id];
          existingById[m.id] = prev != null ? prev.mergeOneWay(m) : m;
        }
        final merged = existingById.values.toList()..sort(_compareChatMessages);

        setState(() {
          _messages = merged;
          _currentPage = res.page;
          _totalPages = res.totalPages;
          _hasMorePages = res.hasMore;
          _isLoadingMore = false;
        });
      }
    } catch (e) {
      debugPrint(
        '[CHAT] Error loading older messages page ${_currentPage + 1}: $e',
      );
      if (mounted) {
        setState(() => _isLoadingMore = false);
      }
    }
  }

  Future<void> _loadInitialMessages() async {
    final cached = await _loadPlainCachedMessages();
    if (!mounted) return;
    final validCached = cached
        .where(
          (m) => !isMessageExpired(
        m,
        chatDisappearType: _disappearType,
        keepReadSessionMessages: true,
      ),
    )
        .toList();
    if (validCached.isNotEmpty) {
      final byId = {for (final message in validCached) message.id: message};
      byId.addAll(_messagesReceivedWhileLoading);
      final messages =
      byId.values
          .where(
            (m) => !isMessageExpired(
          m,
          chatDisappearType: _disappearType,
          keepReadSessionMessages: true,
        ),
      )
          .toList()
        ..sort(_compareChatMessages);
      setState(() {
        _messages = messages;
        _isLoadingMessages = false;
        _historyError = null;
      });
      _recoverOrphanedUploads();
      _messagesReceivedWhileLoading.clear();
      _scrollToInitialPosition();
    } else {
      setState(() {
        _isLoadingMessages = true;
      });
    }

    // Always call server API to fetch latest updated message list when entering chat screen
    await _reloadMessages();
    if (!_didInitialJumpToMessage &&
        widget.initialScrollMessageId != null &&
        widget.initialScrollMessageId!.isNotEmpty &&
        mounted) {
      _didInitialJumpToMessage = true;
      unawaited(_scrollToMessageId(widget.initialScrollMessageId!));
    }
    unawaited(_syncChatDetails());
  }

  int get _firstUnreadMessageIndex {
    if (_initialUnreadCount <= 0) return -1;
    var peerCount = 0;
    for (int i = _messages.length - 1; i >= 0; i--) {
      if (_messages[i].senderId != 'user' && !_messages[i].isSystemMessage) {
        peerCount++;
        if (peerCount == _initialUnreadCount) {
          return i;
        }
      }
    }
    for (int i = 0; i < _messages.length; i++) {
      if (_messages[i].senderId != 'user' && !_messages[i].isSystemMessage) {
        return i;
      }
    }
    return -1;
  }

  void _scrollToInitialPosition() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final targetIndex = _firstUnreadMessageIndex;
      if (targetIndex >= 0) {
        final reversedIndex = (_messages.length - 1) - targetIndex;
        final viewportHeight = _scrollController.position.viewportDimension;
        final targetOffset =
            (reversedIndex * 78.0) - (viewportHeight / 2) + 50.0;
        final clamped = targetOffset.clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        );
        _scrollController.jumpTo(clamped);
      } else {
        _scrollController.jumpTo(0);
      }
    });
  }

  Future<void> _syncChatDetails() async {
    final chatId = int.tryParse(widget.conversation.id);
    if (chatId == null) return;
    try {
      final details = await ServerApiService.instance.getChatDetails(chatId);
      if (details != null && mounted) {
        setState(() {
          _disappearType = details.disappearType;
          if (details.isGroup) {
            if (details.groupName != null && details.groupName!.isNotEmpty) {
              _chatName = details.groupName!;
            }
            _chatAvatar = details.groupAvatar ?? '';
            for (final m in details.members) {
              _groupMemberNames[m.id] = m.name;
            }
          }
        });
        if (details.isGroup) {
          unawaited(
            LocalChatStorage.instance.updateConversation(
              widget.conversation.id,
              (cur) => cur.copyWith(
                name: (details.groupName?.isNotEmpty == true)
                    ? details.groupName!
                    : cur.name,
                avatarUrl: details.groupAvatar ?? '',
                description: details.description,
                joinMode: details.joinMode,
                myRole: details.myRole,
                isCreator: details.isCreator,
                pendingRequestsCount: details.pendingRequestsCount,
                disappearType: details.disappearType,
                memberNames: details.members.isNotEmpty
                    ? {for (final m in details.members) m.id: m.name}
                    : cur.memberNames,
              ),
            ),
          );
        }
      }
    } catch (_) {}
  }

  Future<void> _showCachedMessages() async {
    final cached = await _loadPlainCachedMessages();
    if (!mounted) return;

    final byId = {for (final m in _messages) m.id: m};
    for (final c in cached) {
      // skip stale optimistic rows that were already resolved
      if (_matchedLocalIds.contains(c.id) ||
          _pendingLocalToRealIdMap.containsKey(c.id)) {
        continue;
      }
      // in-memory copy always wins (it has the newest status)
      byId.putIfAbsent(c.id, () => c);
    }
    final merged = byId.values.toList()..sort(_compareChatMessages);
    setState(() => _messages = merged);
    _scrollToBottom();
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
    final eventChatId =
    (data['chat_head_id'] ??
        data['chat_id'] ??
        data['chatHeadId'] ??
        data['chatId'] ??
        event['chat_head_id'] ??
        event['chat_id'])
        ?.toString();
    final rawValue = data['ciphertext'] ?? data['content'] ?? data['message'];
    final encryptedText = rawValue is String ? rawValue : null;
    if (messageId == null || encryptedText == null || !mounted) return;
    if (eventChatId != null && eventChatId != widget.conversation.id) return;

    final index = _messages.indexWhere((message) => message.id == messageId);
    if (index < 0) return;

    final current = _messages[index];
    final needsDecryption = encryptedText.startsWith('ENC:v1:');
    final showLoading =
        needsDecryption &&
            (current.content.trim().isEmpty ||
                current.content.startsWith('ENC:v1:'));
    if (showLoading) {
      setState(() => _decryptingEditedMessageIds.add(messageId));
      // Yield one frame so an empty bubble has a clear loading state while the
      // crypto work is resolved. Existing text stays visible during an edit.
      await Future<void>.delayed(const Duration(milliseconds: 16));
      if (!mounted) return;
    }

    final decryptedText = E2eCryptoService.instance.decryptText(
      encryptedText,
      'chat_key_${widget.conversation.id}',
    );
    // decryptText intentionally returns its input if decryption fails. Never
    // put that encrypted fallback into a visible or cached chat message.
    final hasValidPlaintext =
        !needsDecryption || decryptedText != encryptedText;
    final resolvedText = hasValidPlaintext ? decryptedText : current.content;

    final refreshedIndex = _messages.indexWhere(
          (message) => message.id == messageId,
    );
    if (refreshedIndex < 0) {
      if (showLoading && mounted) {
        setState(() => _decryptingEditedMessageIds.remove(messageId));
      }
      return;
    }
    final updated = _messages[refreshedIndex].copyWith(
      content: resolvedText,
      isEdited: true,
    );
    setState(() {
      _messages[refreshedIndex] = updated;
      _decryptingEditedMessageIds.remove(messageId);
    });
    await LocalChatStorage.instance.saveMessage(
      deviceId: widget.conversation.id,
      peerName: _chatName,
      message: updated,
      markUnread: false,
      peerUserId: widget.conversation.peerUserId,
    );
  }

  void _handleDeletedMessage(Map<String, dynamic> event) {
    var data = event;
    if (event['data'] is Map) {
      data = Map<String, dynamic>.from(event['data'] as Map);
    }
    if (data['message'] is Map) {
      data = Map<String, dynamic>.from(data['message'] as Map);
    }
    final messageId = (data['id'] ?? data['message_id'] ?? data['messageId'])?.toString();
    if (messageId == null || !mounted) return;

    final rawDeleteType = data['type'] ?? data['delete_type'];
    final deleteType = rawDeleteType is int
        ? rawDeleteType
        : int.tryParse(rawDeleteType?.toString() ?? '2') ?? 2;

    final index = _messages.indexWhere((message) => message.id == messageId);
    if (index < 0) return;

    if (deleteType == 2) {
      // Delete for me
      setState(() {
        _messages.removeAt(index);
        if (_editingMessage?.id == messageId) _editingMessage = null;
      });
      unawaited(
        LocalChatStorage.instance.deleteLocalMessage(
          widget.conversation.id,
          messageId,
        ),
      );
      return;
    }

    // Delete for everyone (deleteType == 1)
    final updated = _messages[index].copyWith(
      content: 'This message was deleted',
      isDeleted: true,
    );
    setState(() {
      _messages[index] = updated;
    });
    unawaited(
      LocalChatStorage.instance.saveMessage(
        deviceId: widget.conversation.id,
        peerName: _chatName,
        message: updated,
        markUnread: false,
        peerUserId: widget.conversation.peerUserId,
      ),
    );
  }

  void _handleReactionMessage(Map<String, dynamic> event) {
    var data = event;
    if (event['data'] is Map) {
      data = Map<String, dynamic>.from(event['data'] as Map);
    }
    if (data['message'] is Map) {
      data = Map<String, dynamic>.from(data['message'] as Map);
    }
    final rawId = (data['id'] ?? data['message_id'])?.toString();
    if (rawId == null || !mounted) return;
    final hasReactionField =
        data.containsKey('chat_react') || data.containsKey('reaction');
    if (!hasReactionField) return;
    final reaction = normalizeChatReaction(
      data['chat_react'] ?? data['reaction'],
    );
    final index = _messages.indexWhere(
      (message) =>
          message.id == rawId || _pendingLocalToRealIdMap[message.id] == rawId,
    );
    if (index < 0) return;
    final updated = _messages[index].copyWith(
      reaction: reaction,
      clearReaction: reaction == null,
    );
    setState(() {
      _messages[index] = updated;
    });
    unawaited(
      LocalChatStorage.instance.saveMessage(
        deviceId: widget.conversation.id,
        peerName: _chatName,
        message: updated,
        markUnread: false,
        peerUserId: widget.conversation.peerUserId,
      ),
    );
  }

  bool _isImageMsg(ChatMessage msg) {
    if (msg.isDeleted) return false;
    final type = msg.type.toLowerCase();
    if (type.startsWith('image/') || type == 'image') return true;
    if (msg.mediaUrl != null && msg.mediaUrl!.isNotEmpty) {
      final ext = msg.mediaUrl!.split('.').last.split('?').first.toLowerCase();
      if (['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic'].contains(ext) ||
          msg.previewText == 'Photo') {
        return true;
      }
    }
    return false;
  }

  Future<void> _shareMessage(ChatMessage message) async {
    try {
      final mediaUrl = message.mediaUrl;
      if (mediaUrl != null && mediaUrl.isNotEmpty) {
        AppToast.show('Preparing files for sharing...');

        final grouped = <ChatMessage>[];
        final msgIndex = _messages.indexWhere((m) => m.id == message.id);
        if (msgIndex != -1 && _isImageMsg(message)) {
          int start = msgIndex;
          while (start > 0 &&
              _isImageMsg(_messages[start - 1]) &&
              _messages[start - 1].senderId == message.senderId &&
              message.timestamp
                  .difference(_messages[start - 1].timestamp)
                  .inMinutes
                  .abs() <=
                  15) {
            start--;
          }
          int end = msgIndex;
          while (end < _messages.length - 1 &&
              _isImageMsg(_messages[end + 1]) &&
              _messages[end + 1].senderId == message.senderId &&
              _messages[end]
                  .timestamp
                  .difference(_messages[end + 1].timestamp)
                  .inMinutes
                  .abs() <=
                  15) {
            end++;
          }

          for (int i = start; i <= end; i++) {
            grouped.add(_messages[i]);
          }
        }

        final shareFiles = <XFile>[];
        final targets = grouped.isNotEmpty ? grouped : [message];

        for (final targetMsg in targets) {
          final localPath = await _downloadOrResolveFile(targetMsg);
          if (localPath != null && await File(localPath).exists()) {
            shareFiles.add(XFile(localPath));
          }
        }

        if (shareFiles.isNotEmpty) {
          final caption =
          message.content.isNotEmpty &&
              message.content != 'Sent a photo' &&
              message.content != 'Sent an attachment'
              ? message.content
              : null;
          await SharePlus.instance.share(
            ShareParams(files: shareFiles, text: caption),
          );
          return;
        }
      }

      if (message.content.isNotEmpty) {
        AppToast.show('Sharing message...');
        await SharePlus.instance.share(ShareParams(text: message.content));
      }
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage('Could not share message: $e'), isError: true);
    }
  }

  Future<String?> _downloadOrResolveFile(ChatMessage message) async {
    final mediaUrl = message.mediaUrl;
    if (mediaUrl == null || mediaUrl.isEmpty) return null;

    final file = File(mediaUrl);
    if (!mediaUrl.startsWith('http://') &&
        !mediaUrl.startsWith('https://') &&
        file.existsSync()) {
      return file.path;
    }

    final documents = await getApplicationDocumentsDirectory();
    final filename = message.fileName?.isNotEmpty == true
        ? message.fileName!
        : (Uri.tryParse(mediaUrl)?.pathSegments.last ?? 'attachment');
    final safeName = filename.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final cachedFile = File(
      '${documents.path}${Platform.pathSeparator}chat_attachments${Platform.pathSeparator}${message.timestamp.millisecondsSinceEpoch}_$safeName',
    );

    if (cachedFile.existsSync()) {
      if (cachedFile.lengthSync() > 16) {
        return cachedFile.path;
      } else {
        try {
          cachedFile.deleteSync();
        } catch (_) {}
      }
    }

    try {
      String downloadUrl = mediaUrl;
      if (!downloadUrl.startsWith('http://') &&
          !downloadUrl.startsWith('https://')) {
        String cleanPath = mediaUrl;
        if (RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(mediaUrl) ||
            RegExp(r'^/(?:data|storage|private|var|tmp|Users)/')
                .hasMatch(mediaUrl)) {
          if (mediaUrl.contains('uploads/')) {
            cleanPath = 'uploads/${mediaUrl.split('uploads/').last}';
          } else if (mediaUrl.contains('files/')) {
            cleanPath = 'files/${mediaUrl.split('files/').last}';
          } else {
            cleanPath = message.fileName?.trim().isNotEmpty == true
                ? message.fileName!
                : mediaUrl.split(RegExp(r'[/\\]')).last;
          }
        }
        final normalized = cleanPath.replaceFirst(RegExp(r'^/+'), '');
        final apiBase = ServerApiService.baseUrl.replaceFirst(
          RegExp(r'/+$'),
          '',
        );
        final filePath = normalized.startsWith('api/files/')
            ? normalized.substring('api/files/'.length)
            : normalized.startsWith('files/')
            ? normalized.substring('files/'.length)
            : normalized;
        final encodedPath = filePath
            .split('/')
            .map(Uri.encodeComponent)
            .join('/');
        downloadUrl = '$apiBase/files/$encodedPath';
      }

      final headers = ServerApiService.instance.authToken == null
          ? <String, String>{}
          : {'Authorization': 'Bearer ${ServerApiService.instance.authToken}'};

      final response = await http.get(Uri.parse(downloadUrl), headers: headers);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        var bytes = response.bodyBytes;
        final secretKey = 'chat_key_${widget.conversation.id}';
        final decrypted = E2eCryptoService.instance.decryptFileBytes(
          bytes,
          secretKey,
        );
        if (decrypted.length > 16) {
          bytes = decrypted;
        }
        await cachedFile.parent.create(recursive: true);
        await cachedFile.writeAsBytes(bytes, flush: true);
        return cachedFile.path;
      }
    } catch (_) {}

    return null;
  }

  void _enterSelectionMode(ChatMessage msg) {
    setState(() {
      _isSelectionMode = true;
      _selectedMessageIds.clear();
      _selectedMessageIds.add(msg.id);
    });
  }

  void _toggleSelectMessage(ChatMessage msg) {
    setState(() {
      if (_selectedMessageIds.contains(msg.id)) {
        _selectedMessageIds.remove(msg.id);
        if (_selectedMessageIds.isEmpty) {
          _isSelectionMode = false;
        }
      } else {
        _selectedMessageIds.add(msg.id);
      }
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _isSelectionMode = false;
      _selectedMessageIds.clear();
    });
  }

  void _openForwardDialog() {
    final selectedMsgs =
        _messages.where((m) => _selectedMessageIds.contains(m.id)).toList();
    if (selectedMsgs.isEmpty) return;

    ForwardChatSelectionDialog.show(
      context,
      selectedMessages: selectedMsgs,
      sourceChatId: widget.conversation.id,
    ).then((_) {
      if (mounted) _exitSelectionMode();
    });
  }

  void _forwardSingleMessage(ChatMessage msg) {
    ForwardChatSelectionDialog.show(
      context,
      selectedMessages: [msg],
      sourceChatId: widget.conversation.id,
    );
  }

  void _reactSingleMessage(ChatMessage msg, String emoji) {
    _reactToMessage(msg, emoji);
  }

  Future<bool> _toggleStarSingleMessage(ChatMessage msg) async {
    final nextSaved = !msg.isSaved;
    await _toggleSaveMessage(msg);
    return nextSaved;
  }

  void _deleteSingleMessage(ChatMessage msg) {
    _deleteMessage(msg);
  }

  ChatThemeChromeColors _resolveChrome(bool isDark) {
    return ChatThemeChromeColors.resolve(
      chatId: widget.conversation.id,
      backgroundUrl: widget.conversation.backgroundUrl,
      isDark: isDark,
    );
  }

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  static const _weekdays = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
  ];

  /// WhatsApp-style sticky label: Today / Yesterday / weekday name / day+month
  /// / day+month+year.
  String _compactDateLabel(DateTime ts) {
    final local = ts.toLocal();
    final now = DateTime.now();
    final day = DateTime(local.year, local.month, local.day);
    final today = DateTime(now.year, now.month, now.day);

    if (day == today) return 'Today';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';

    final diffDays = today.difference(day).inDays;
    // Within the current calendar week -> show the weekday name.
    if (diffDays > 1 && diffDays < 7) {
      return _weekdays[local.weekday - 1];
    }

    final month = _months[local.month - 1];
    if (local.year == now.year) return '${local.day} $month';
    return '${local.day} $month ${local.year}';
  }

  Widget _buildStickyDateChip(bool isDark, DateTime date) {
    final chatTheme = SharedChatThemes.active.read(widget.conversation.id);
    final pill = TimeHeader.pillBackground(isDark, theme: chatTheme);
    final fg = TimeHeader.pillForeground(isDark, theme: chatTheme);
    return Center(
      // Key the chip on the label so AnimatedSwitcher slides the previous date
      // out (upwards + fade) while the new date slides in — WhatsApp-style.
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        reverseDuration: const Duration(milliseconds: 200),
        transitionBuilder: (child, animation) {
          final slide = Tween<Offset>(
            begin: const Offset(0, 0.55),
            end: Offset.zero,
          ).animate(
            CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
          );
          final fade = CurvedAnimation(
            parent: animation,
            curve: Curves.easeInOut,
          );
          return FadeTransition(
            opacity: fade,
            child: SlideTransition(position: slide, child: child),
          );
        },
        layoutBuilder: (currentChild, previousChildren) {
          // Stack outgoing chip behind so the new one slides over the old.
          return Stack(
            alignment: Alignment.center,
            children: [
              ...previousChildren,
              ?currentChild,
            ],
          );
        },
        child: Container(
          key: ValueKey(_compactDateLabel(date)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: pill,
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.14),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Text(
            _compactDateLabel(date),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionHeader(bool isDark) {
    final topPadding = MediaQuery.paddingOf(context).top;
    final count = _selectedMessageIds.length;
    final selectableCount = _messages.where((m) => !m.isSystemMessage).length;
    final allSelected = count > 0 && count == selectableCount;
    final chrome = _resolveChrome(isDark);
    final useDark = chrome.useDarkChrome;

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          padding: EdgeInsets.fromLTRB(16, topPadding + 10, 16, 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0.0, 0.55, 1.0],
              colors: chrome.androidHeaderGradient,
            ),
            border: Border(
              bottom: BorderSide(
                color: chrome.headerBorderColor,
                width: 0.8,
              ),
            ),
          ),
          child: Row(
            children: [
              GlassButton(
                width: 36,
                height: 36,
                radius: 18,
                isDark: useDark,
                tintColor: chrome.glassButtonTint,
                borderColor: chrome.glassButtonBorder,
                onTap: _exitSelectionMode,
                child: Center(
                  child: Icon(
                    CupertinoIcons.xmark,
                    size: 18,
                    color: chrome.headerForeground,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Text(
                '$count Selected',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: chrome.headerForeground,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: () {
                  setState(() {
                    if (allSelected) {
                      _selectedMessageIds.clear();
                    } else {
                      _selectedMessageIds.addAll(
                        _messages
                            .where((m) => !m.isSystemMessage)
                            .map((m) => m.id),
                      );
                    }
                  });
                },
                child: Text(
                  allSelected ? 'Deselect All' : 'Select All',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: chrome.readableAccent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionBottomBar(bool isDark) {
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final count = _selectedMessageIds.length;
    final hasSelection = count > 0;
    final chrome = _resolveChrome(isDark);
    final useDark = chrome.useDarkChrome;
    final redColor = useDark ? const Color(0xFFFF453A) : const Color(0xFFFF3B30);
    final disabledColor = useDark ? Colors.white30 : Colors.black26;

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            math.max(12.0, bottomPadding + 6.0),
          ),
          decoration: BoxDecoration(
            color: chrome.barSurfaceColor,
            border: Border(
              top: BorderSide(
                color: chrome.headerBorderColor,
                width: 0.8,
              ),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 10,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Delete Button (Left - WhatsApp iOS Style)
              InkWell(
                onTap: hasSelection ? _deleteSelectedMessages : null,
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.trash,
                        size: 20,
                        color: hasSelection ? redColor : disabledColor,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        count > 0 ? 'Delete ($count)' : 'Delete',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: hasSelection ? redColor : disabledColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Forward Button (Right - WhatsApp iOS Style)
              InkWell(
                onTap: hasSelection ? _openForwardDialog : null,
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.shortcut_rounded,
                        size: 20,
                        color: hasSelection
                            ? chrome.readableAccent
                            : disabledColor,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Forward',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: hasSelection
                              ? chrome.readableAccent
                              : disabledColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overlayBubble(ChatMessage message, bool isMine) {
    final replied = message.replyToId == null
        ? null
        : _messages.cast<ChatMessage?>().firstWhere(
              (m) => m?.id == message.replyToId.toString(),
              orElse: () => null,
            );
    return ChatBubble(
      id: message.id,
      sourceMessage: message,
      chatId: widget.conversation.id,
      message: message.content,
      isMe: isMine,
      timestamp: message.timestamp,
      type: message.type,
      mediaUrl: message.mediaUrl,
      fileName: message.fileName,
      isRead: message.isRead,
      isDelivered: message.isDelivered,
      status: message.status,
      isEdited: message.isEdited,
      isDeleted: message.isDeleted,
      isSaved: message.isSaved,
      callId: message.callId,
      callType: message.callType,
      callStatus: message.callStatus,
      callDuration: message.callDuration,
      msgType: message.msgType,
      onVoiceCallTap: _startVoiceCall,
      onVideoCallTap: _startVideoCall,
      senderName: !isMine && widget.conversation.isGroup
          ? _groupMemberNames[int.tryParse(message.senderId)]
          : null,
      replyToId: message.replyToId,
      repliedMessage: replied,
      replySender: _replySenderLabel(replied) ??
          message.replySender ??
          (message.replyToId != null ? 'Replied message' : null),
      replyText: _replyPreviewText(replied) ??
          message.replyPreview ??
          (message.replyToId != null ? 'Tap to view original message' : null),
      onResolveReplyTarget: _resolveReplyTarget,
      isForwarded: message.isForwarded,
      reactions: message.reaction == null ? null : [message.reaction!],
      enableHero: false,
    );
  }

  Future<void> _showMessageActions(
    ChatMessage message,
    Offset pos,
    Size size, {
    bool reactionsOnly = false,
  }) async {
    final resolvedId = _pendingLocalToRealIdMap[message.id] ??
        OutgoingAttachmentManager.instance.realIdFor(message.id) ??
        message.id;
    final resolvedMessage =
        resolvedId != message.id ? message.copyWith(id: resolvedId) : message;

    if (resolvedMessage.isDeleted) {
      _enterSelectionMode(resolvedMessage);
      _deleteSelectedMessages();
      return;
    }

    final screenW = MediaQuery.sizeOf(context).width;
    final isMine = resolvedMessage.senderId == 'user';
    final messageId = int.tryParse(resolvedMessage.id);

    // grid tiles report a small rect -> use a full-width row instead
    var rect = pos & size;
    if (rect.width < screenW * 0.9) {
      rect = Rect.fromLTWH(0, rect.top, screenW, rect.height);
    }

    final isCall = resolvedMessage.type == 'call' ||
        resolvedMessage.callStatus != null ||
        resolvedMessage.callId != null ||
        resolvedMessage.msgType == 'call';
    final callVideo = (resolvedMessage.callType ?? '').toLowerCase() == 'video';
    final canEdit = isMine &&
        messageId != null &&
        resolvedMessage.type == 'text' &&
        DateTime.now().difference(resolvedMessage.timestamp).inMinutes < 15;
    final canDelete = messageId != null;

    final items = reactionsOnly
        ? const <MessageMenuItem>[]
        : <MessageMenuItem>[
            if (isCall)
              MessageMenuItem(
                id: 'call_back',
                icon: callVideo ? Icons.videocam_rounded : Icons.phone_rounded,
                sfSymbol: callVideo ? 'video' : 'phone',
                label: callVideo ? 'Video Call Back' : 'Call Back',
                color: const Color(0xFF34C759),
                onTap: callVideo ? _startVideoCall : _startVoiceCall,
              ),
            MessageMenuItem(
              id: 'reply',
              icon: Icons.reply_rounded,
              sfSymbol: 'arrowshape.turn.up.left',
              label: 'Reply',
              onTap: () => _beginReply(resolvedMessage),
            ),
            MessageMenuItem(
              id: 'forward',
              icon: Icons.shortcut_rounded,
              sfSymbol: 'arrowshape.turn.up.right',
              label: 'Forward',
              onTap: () => _enterSelectionMode(resolvedMessage),
            ),
            MessageMenuItem(
              id: 'copy',
              icon: Icons.copy_rounded,
              sfSymbol: 'doc.on.doc',
              label: 'Copy',
              onTap: () {
                Clipboard.setData(
                  ClipboardData(text: resolvedMessage.content),
                );
                AppToast.show('Message copied');
              },
            ),
            MessageMenuItem(
              id: 'share',
              icon: Icons.share_rounded,
              sfSymbol: 'square.and.arrow.up',
              label: 'Share',
              onTap: () => _shareMessage(resolvedMessage),
            ),
            MessageMenuItem(
              id: 'info',
              icon: Icons.info_outline_rounded,
              sfSymbol: 'info.circle',
              label: 'Info',
              onTap: () => _showMessageInfo(resolvedMessage),
            ),
            MessageMenuItem(
              id: 'star',
              icon: resolvedMessage.reaction == 'star'
                  ? Icons.star_rounded
                  : Icons.star_outline_rounded,
              sfSymbol:
                  resolvedMessage.reaction == 'star' ? 'star.slash' : 'star',
              label: resolvedMessage.reaction == 'star' ? 'Unstar' : 'Star',
              color: resolvedMessage.reaction == 'star' ? Colors.amber : null,
              onTap: () => _reactToMessage(
                resolvedMessage,
                resolvedMessage.reaction == 'star' ? '' : 'star',
              ),
            ),
            MessageMenuItem(
              id: 'save',
              icon: resolvedMessage.isSaved
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
              sfSymbol:
                  resolvedMessage.isSaved ? 'bookmark.slash' : 'bookmark',
              label: resolvedMessage.isSaved ? 'Unsave Message' : 'Save Message',
              color: resolvedMessage.isSaved ? AppTheme.primaryColor : null,
              onTap: () => _toggleSaveMessage(resolvedMessage),
            ),
            if (canEdit)
              MessageMenuItem(
                id: 'edit',
                icon: Icons.edit_outlined,
                sfSymbol: 'pencil',
                label: 'Edit',
                onTap: () => _beginEditingMessage(resolvedMessage),
              ),
            if (canDelete)
              MessageMenuItem(
                id: 'delete',
                icon: Icons.delete_outline_rounded,
                sfSymbol: 'trash',
                label: 'Delete',
                color: Colors.redAccent,
                dividerBefore: true,
                onTap: () {
                  _enterSelectionMode(resolvedMessage);
                  _deleteSelectedMessages();
                },
              ),
          ];

    final currentReaction =
        (resolvedMessage.reaction == null || resolvedMessage.reaction == 'star')
            ? null
            : normalizeEmojiText(resolvedMessage.reaction!);

    if (!EmojiPickerSheet.isLoaded) {
      await EmojiPickerSheet.ensureLoaded();
      if (!mounted) return;
    }

    setState(() {
      _hiddenMsgId = message.id; // hide the original bubble
      _isActionsOverlayVisible = true; // hide floating header/banners/composer under overlay
    });
    try {
      await MessageActionsOverlay.show(
        context,
        bubbleRect: rect,
        bubble: _overlayBubble(resolvedMessage, isMine),
        isMine: isMine,
        canReact: messageId != null || widget.conversation.id.startsWith('local_'),
        emojis: EmojiPickerSheet.getQuickReactions(),
        currentReaction: currentReaction,
        items: items,
        onReact: (e) => _reactToMessage(resolvedMessage, e),
        onMoreReactions: () => _showMoreReactions(resolvedMessage),
      );
    } finally {
      if (mounted) {
        setState(() {
          _hiddenMsgId = null;
          _isActionsOverlayVisible = false;
        });
      }
    }
  }

  Future<void> _showMoreReactions(ChatMessage message) async {
    final current = (message.reaction == null || message.reaction == 'star')
        ? null
        : normalizeEmojiText(message.reaction!);
    final picked = await EmojiPickerSheet.show(
      context,
      currentReaction: current,
      recordUsage: false,
    );
    if (picked != null && mounted) {
      unawaited(_reactToMessage(message, picked));
    }
  }

  void _showMessageInfo(ChatMessage message) {
    final conv =
        LocalChatStorage.instance.getConversationSync(widget.conversation.id) ??
            widget.conversation;
    MessageInfoPage.open(
      context,
      message: message,
      conversation: conv,
    );
  }

  Future<void> _reactToMessage(ChatMessage message, String emoji) async {
    final resolvedId = _pendingLocalToRealIdMap[message.id] ??
        OutgoingAttachmentManager.instance.realIdFor(message.id) ??
        message.id;
    final trimmed = emoji.trim();
    final cleanEmoji = trimmed.isEmpty
        ? ''
        : (trimmed == 'star' ? 'star' : normalizeEmojiText(trimmed));
    final newReaction = cleanEmoji.isEmpty ? null : cleanEmoji;

    final messageId = int.tryParse(resolvedId);
    final isLocalChat = widget.conversation.id.startsWith('local_');
    if (messageId == null && !isLocalChat) {
      if (mounted) {
        AppToast.show('Still sending message… try again in a moment');
      }
      return;
    }

    final idx = _messages.indexWhere(
      (item) =>
          item.id == resolvedId ||
          item.id == message.id ||
          _pendingLocalToRealIdMap[item.id] == resolvedId,
    );
    final previousMsg = idx >= 0 ? _messages[idx] : message;
    final updated = previousMsg.copyWith(
      id: resolvedId,
      reaction: newReaction,
      clearReaction: newReaction == null,
    );

    if (mounted) {
      setState(() {
        if (idx >= 0) {
          _messages[idx] = updated;
        }
      });
    }
    unawaited(
      LocalChatStorage.instance.saveMessage(
        deviceId: widget.conversation.id,
        peerName: _chatName,
        message: updated,
        markUnread: false,
        peerUserId: widget.conversation.peerUserId,
      ),
    );
    if (newReaction != null && newReaction != 'star') {
      unawaited(EmojiPickerSheet.recordRecent(newReaction));
    }

    if (messageId == null) return;

    final saved = await ServerApiService.instance.reactMessageREST(
      messageId: messageId,
      chatReact: cleanEmoji,
    );
    if (saved) {
      SocketChatService.instance.reactMessage(
        messageId: messageId,
        chatReact: cleanEmoji,
      );
      return;
    }

    if (!isLocalChat) {
      if (mounted) {
        setState(() {
          final currentIdx =
              _messages.indexWhere((item) => item.id == updated.id);
          if (currentIdx >= 0 &&
              _messages[currentIdx].reaction == updated.reaction) {
            _messages[currentIdx] = previousMsg;
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Reaction could not be saved.')),
        );
      }
      await LocalChatStorage.instance.saveMessage(
        deviceId: widget.conversation.id,
        peerName: _chatName,
        message: previousMsg,
        markUnread: false,
        peerUserId: widget.conversation.peerUserId,
      );
    }
  }

  static const Map<int, String> _disappearingLabels = {
    0: 'off',
    1: '24 hours',
    2: '1 week',
    3: 'after read',
  };

  Future<void> _toggleSaveMessage(ChatMessage message) async {
    final messageId = int.tryParse(message.id);
    final chatId = int.tryParse(widget.conversation.id);
    if (messageId == null || chatId == null) return;

    final newIsSaved = !message.isSaved;
    final updatedMessage = message.copyWith(isSaved: newIsSaved);

    // Optimistic update in UI state
    setState(() {
      final index = _messages.indexWhere((m) => m.id == message.id);
      if (index >= 0) {
        _messages[index] = updatedMessage;
      }
    });

    // Save directly to local storage
    await LocalChatStorage.instance.saveMessage(
      deviceId: widget.conversation.id,
      peerName: widget.conversation.name,
      message: updatedMessage,
      markUnread: false,
    );

    final success = await ServerApiService.instance.saveMessageREST(
      chatId: chatId,
      messageId: messageId,
      isSaved: newIsSaved,
    );

    if (!success && mounted) {
      // Revert if API failed
      final reverted = message.copyWith(isSaved: !newIsSaved);
      setState(() {
        final index = _messages.indexWhere((m) => m.id == message.id);
        if (index >= 0) {
          _messages[index] = reverted;
        }
      });
      await LocalChatStorage.instance.saveMessage(
        deviceId: widget.conversation.id,
        peerName: widget.conversation.name,
        message: reverted,
        markUnread: false,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update save status.')),
      );
    } else {
      await LocalChatStorage.instance.cacheMessages(
        widget.conversation.id,
        _messages,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(newIsSaved ? 'Message saved' : 'Message unsaved'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _changeDisappearingType(int newType) async {
    final chatId = int.tryParse(widget.conversation.id);
    if (chatId == null) return;

    final result = await ServerApiService.instance.setDisappearingMessagesREST(
      chatId: chatId,
      disappearType: newType,
    );

    if (result != null && mounted) {
      final label = _disappearingLabels[newType] ?? 'off';
      setState(() {
        _disappearType = newType;
        _messages.removeWhere(
              (m) => isMessageExpired(
            m,
            chatDisappearType: newType,
            keepReadSessionMessages: true,
          ),
        );
      });
      await LocalChatStorage.instance.updateConversation(
        widget.conversation.id,
            (current) => current.copyWith(disappearType: newType),
      );
      await LocalChatStorage.instance.cacheMessages(
        widget.conversation.id,
        _messages,
        chatDisappearType: newType,
        keepReadSessionMessages: true,
      );
      if (mounted) {
        AppToast.show('Disappearing messages set to $label');
      }
    }
  }

  Future<void> _unblockCurrentPeer() async {
    final peerUserId = widget.conversation.peerUserId ?? int.tryParse(widget.conversation.id);
    if (peerUserId == null || peerUserId <= 0) return;

    final success = await ServerChatManager.instance.unblockUser(peerUserId);
    if (mounted) {
      if (success) {
        setState(() {
          _isBlocked = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('User unblocked.')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to unblock user.')),
        );
      }
    }
  }

  Future<void> _blockCurrentPeer() async {
    final peerUserId = widget.conversation.peerUserId ?? int.tryParse(widget.conversation.id);
    if (peerUserId == null || peerUserId <= 0) return;

    final confirm = await AppBottomSheet.showConfirm(
      context,
      title: 'Block User',
      message:
          'Are you sure you want to block $_chatName? They will not be able to send you messages.',
      confirmLabel: 'Block',
      icon: CupertinoIcons.hand_raised_fill,
      tone: AppSheetTone.destructive,
    );

    if (confirm != true) return;

    final success = await ServerChatManager.instance.blockUser(peerUserId);
    if (mounted) {
      if (success) {
        setState(() {
          _isBlocked = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('User blocked.')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to block user.')),
        );
      }
    }
  }

  Future<void> _confirmClearChat() async {
    final confirm = await AppBottomSheet.showConfirm(
      context,
      title: 'Clear chat?',
      message:
          'Remove all messages in this chat with $_chatName? This action cannot be undone.',
      confirmLabel: 'Clear chat',
      icon: CupertinoIcons.trash_fill,
      tone: AppSheetTone.destructive,
    );

    if (confirm != true) return;

    final chatId = int.tryParse(widget.conversation.id);
    if (chatId != null && chatId > 0) {
      final cleared = await ServerApiService.instance.clearChatREST(chatId);
      if (!cleared) {
        AppToast.show(
          'Could not clear this chat. Please try again.',
          isError: true,
        );
        return;
      }
    }
    await LocalChatStorage.instance.clearChatMessages(widget.conversation.id);
    await LocalChatStorage.instance.updateConversation(
      widget.conversation.id,
      (conv) => conv.copyWith(
        lastMessage: 'No messages yet',
        lastMessageTime: '',
        unreadCount: 0,
        messages: const [],
      ),
    );
    if (mounted) {
      setState(() {
        _messages = [];
      });
      AppToast.show('Chat cleared');
    }
  }

  Widget _buildBlockedBanner(bool isDark) {
    final chrome = _resolveChrome(isDark);
    final useDark = chrome.useDarkChrome;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            MediaQuery.paddingOf(context).bottom + 12,
          ),
          decoration: BoxDecoration(
            color: chrome.barSurfaceColor,
            border: Border(
              top: BorderSide(
                color: chrome.headerBorderColor,
                width: 0.8,
              ),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.1),
                blurRadius: 10,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'You have blocked this user.',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: useDark ? Colors.white60 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: _confirmClearChat,
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          height: 44,
                          decoration: BoxDecoration(
                            color: Colors.redAccent.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Colors.redAccent.withValues(alpha: 0.3),
                            ),
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.delete_sweep_outlined,
                                size: 18,
                                color: Colors.redAccent,
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Clear Chat',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.redAccent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: InkWell(
                        onTap: _unblockCurrentPeer,
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          height: 44,
                          decoration: BoxDecoration(
                            color: chrome.bubbleColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: chrome.readableAccent.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.lock_open_rounded,
                                size: 18,
                                color: chrome.readableAccent,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Unblock',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: chrome.readableAccent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showDisappearingMessagesPicker() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Text(
                  'Disappearing Messages',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  'When enabled, new messages sent in this chat will disappear after the selected duration.',
                  style: TextStyle(fontSize: 13, color: AppTheme.subtitleGrey),
                ),
              ),
              const SizedBox(height: 12),
              ..._disappearingLabels.entries.map((entry) {
                final typeKey = entry.key;
                final labelText = entry.value;
                final isSelected = _disappearType == typeKey;

                return ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  leading: Icon(
                    typeKey == 0
                        ? Icons.timer_off_outlined
                        : Icons.timer_outlined,
                    color: isSelected
                        ? AppTheme.primaryColor
                        : AppTheme.subtitleGrey,
                  ),
                  title: Text(
                    labelText,
                    style: TextStyle(
                      fontWeight: isSelected
                          ? FontWeight.bold
                          : FontWeight.normal,
                      color: isSelected ? AppTheme.primaryColor : null,
                    ),
                  ),
                  trailing: isSelected
                      ? const Icon(
                    Icons.check_circle_rounded,
                    color: AppTheme.primaryColor,
                  )
                      : null,
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _changeDisappearingType(typeKey);
                  },
                );
              }),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Future<int?> _showDeleteMessagesBottomSheet({
    required int count,
    required bool canDeleteForEveryone,
  }) async {
    return showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;

        final sheetBg = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);
        final cardBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
        final textColor = isDark ? Colors.white : Colors.black;
        final redColor = isDark ? const Color(0xFFFF453A) : const Color(0xFFFF3B30);
        final closeBg = isDark ? const Color(0xFF3A3A3C) : const Color(0xFFE5E5EA);
        final closeIconColor = isDark ? Colors.white : Colors.black87;
        final dividerColor = isDark ? const Color(0xFF38383A) : const Color(0xFFE5E5EA);

        final titleText = 'Delete $count ${count == 1 ? 'message' : 'messages'}?';

        return Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            math.max(20.0, MediaQuery.paddingOf(ctx).bottom + 16.0),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  Center(
                    child: Text(
                      titleText,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: textColor,
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: GestureDetector(
                      onTap: () => Navigator.pop(ctx, null),
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: closeBg,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: closeIconColor,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Container(
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (canDeleteForEveryone) ...[
                      InkWell(
                        onTap: () => Navigator.pop(ctx, 1),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(16),
                        ),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            vertical: 16,
                            horizontal: 20,
                          ),
                          child: Text(
                            'Delete for Everyone',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: redColor,
                            ),
                          ),
                        ),
                      ),
                      Divider(height: 1, thickness: 0.5, color: dividerColor),
                    ],
                    InkWell(
                      onTap: () => Navigator.pop(ctx, 2),
                      borderRadius: BorderRadius.circular(
                        canDeleteForEveryone ? 0 : 16,
                      ).copyWith(
                        bottomLeft: const Radius.circular(16),
                        bottomRight: const Radius.circular(16),
                      ),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          vertical: 16,
                          horizontal: 20,
                        ),
                        child: Text(
                          'Delete for Me',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: redColor,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _deleteSelectedMessages() async {
    final selectedMsgs = _messages
        .where((m) => _selectedMessageIds.contains(m.id))
        .toList();
    if (selectedMsgs.isEmpty) return;

    final now = DateTime.now();
    final cutoff = now.subtract(const Duration(minutes: 15));
    final canDeleteForEveryone = selectedMsgs.every((m) {
      final messageId = int.tryParse(m.id);
      final isMine = m.senderId == 'user';
      final msgTime = m.timestamp.toLocal();
      final isRecent =
          msgTime.isAfter(cutoff) || now.difference(msgTime).inMinutes.abs() <= 15;
      final isSeen = m.isRead ||
          m.status.toLowerCase().trim() == 'read' ||
          m.messageStatus == MessageStatus.read;
      return messageId != null && isMine && isRecent && !isSeen && !m.isDeleted;
    });

    final deleteType = await _showDeleteMessagesBottomSheet(
      count: selectedMsgs.length,
      canDeleteForEveryone: canDeleteForEveryone,
    );

    if (deleteType == null || !mounted) {
      if (mounted) _exitSelectionMode();
      return;
    }

    final deviceId = widget.conversation.id;

    if (deleteType == 1) {
      // Delete for Everyone (type = 1)
      for (final msg in selectedMsgs) {
        final messageId = int.tryParse(msg.id);
        if (messageId == null) continue;

        final deleted = await ServerApiService.instance.deleteMessageREST(
          messageId,
          type: 1,
        );
        if (deleted) {
          SocketChatService.instance.deleteMessage(messageId: messageId, type: 1);
          final updated = msg.copyWith(
            content: 'This message was deleted',
            isDeleted: true,
          );
          if (mounted) {
            setState(() {
              final index = _messages.indexWhere((item) => item.id == msg.id);
              if (index >= 0) _messages[index] = updated;
              if (_editingMessage?.id == msg.id) _editingMessage = null;
            });
          }
          await LocalChatStorage.instance.saveMessage(
            deviceId: deviceId,
            peerName: _chatName,
            message: updated,
            markUnread: false,
            peerUserId: widget.conversation.peerUserId,
          );
        }
      }
    } else if (deleteType == 2) {
      // Delete for Me (type = 2)
      for (final msg in selectedMsgs) {
        final messageId = int.tryParse(msg.id);
        if (messageId != null) {
          unawaited(
            ServerApiService.instance.deleteMessageREST(messageId, type: 2),
          );
          SocketChatService.instance.deleteMessage(messageId: messageId, type: 2);
          await LocalChatStorage.instance.deleteLocalMessage(
            deviceId,
            msg.id,
          );
        }
      }
      if (mounted) {
        setState(() {
          _messages.removeWhere((item) => _selectedMessageIds.contains(item.id));
          if (_editingMessage != null &&
              _selectedMessageIds.contains(_editingMessage!.id)) {
            _editingMessage = null;
          }
        });
      }
    }

    if (mounted) _exitSelectionMode();
  }

  Future<void> _deleteMessage(ChatMessage message) async {
    _enterSelectionMode(message);
    await _deleteSelectedMessages();
  }

  void _beginEditingMessage(ChatMessage message) {
    setState(() {
      _editingMessage = message;
      _replyingMessage = null;
      _inputController.text = message.content;
      _inputController.selection = TextSelection.collapsed(
        offset: _inputController.text.length,
      );
    });
    _inputFocusNode.requestFocus();
  }

  void _cancelEditingMessage() {
    setState(() {
      _editingMessage = null;
      _inputController.clear();
    });
  }

  Future<void> _saveEditedMessage() async {
    final message = _editingMessage;
    if (message == null || _isSending) return;
    final messageId = int.tryParse(message.id);
    if (messageId == null) return;
    final rawText = _inputController.text.trim();
    if (rawText.isEmpty) {
      _cancelEditingMessage();
      return;
    }
    final text = normalizeChatMessageText(rawText);
    if (text == message.content) {
      _cancelEditingMessage();
      return;
    }

    setState(() => _isSending = true);
    final encryptedText = E2eCryptoService.instance.encryptText(
      encodeMessageMarkers(
        text,
        forwarded: message.isForwarded,
        bundleId: message.bundleId,
      ),
      'chat_key_${widget.conversation.id}',
    );
    final saved = await ServerApiService.instance.editMessageREST(
      messageId: messageId,
      message: encryptedText,
    );
    if (!mounted) return;
    setState(() => _isSending = false);
    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Message could not be edited.')),
      );
      return;
    }

    final updated = message.copyWith(content: text, isEdited: true);
    setState(() {
      final index = _messages.indexWhere((item) => item.id == message.id);
      if (index >= 0) _messages[index] = updated;
      _editingMessage = null;
      _inputController.clear();
    });
    await LocalChatStorage.instance.saveMessage(
      deviceId: widget.conversation.id,
      peerName: _chatName,
      message: updated,
      markUnread: false,
    );
  }

  Future<void> _sendMessage() async {
    if (_editingMessage != null) {
      if (!_isSending) await _saveEditedMessage();
      return;
    }
    final rawText = _inputController.text.trim();
    if (rawText.isEmpty) {
      _inputController.clear();
      return;
    }
    final text = normalizeChatMessageText(rawText);

    // Capture everything NOW; the input is cleared synchronously so rapid
    // taps can never double-send.
    final replyTarget = _replyingMessage;
    final replyToId =
        replyTarget == null ? null : int.tryParse(replyTarget.id);

    var ts = DateTime.now();
    if (_messages.isNotEmpty) {
      final latest = _messages
          .map((m) => m.timestamp)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      if (!ts.isAfter(latest)) ts = latest.add(const Duration(milliseconds: 10));
    }

    final localId = 'local_${DateTime.now().microsecondsSinceEpoch}_${_textSeq++}';
    final optimistic = ChatMessage(
      id: localId,
      senderId: 'user',
      content: text,
      timestamp: ts,
      type: 'text',
      status: 'sending', // bubble shows the clock icon until REST confirms
      isRead: false,
      clientId: localId,
      replyToId: replyToId,
      replySender: _replySenderLabel(replyTarget),
      replyPreview: _replyPreviewText(replyTarget),
    );

    _inputController.clear();
    unawaited(LocalChatStorage.instance.clearDraft(widget.conversation.id));
    setState(() {
      _messages = [..._messages, optimistic];
      _replyingMessage = null; // clear the reply bar immediately
    });
    _scrollToBottom();

    final numericId = int.tryParse(widget.conversation.id);
    if (numericId != null) {
      SocketChatService.instance.sendTyping(chatHeadId: numericId, isTyping: false);
    }

    unawaited(
      OutgoingMessageQueueService.instance.enqueueAndSend(
        chatId: widget.conversation.id,
        peerName: _chatName,
        peerUserId: widget.conversation.peerUserId,
        text: text,
        fileType: 'text',
        replyToId: replyToId,
        localTimestamp: ts,
        localId: localId,
      ),
    );
  }

  bool _isAttachmentJobMessage(ChatMessage m) {
    if (OutgoingMessageQueueService.instance
        .itemsForChat(widget.conversation.id)
        .any((q) => q.localId == m.id)) {
      return false;
    }
    return m.id.startsWith('local_upload_') ||
        (m.hasMedia && m.type != 'sticker' && m.type != 'image/gif');
  }

  String? _failedErrorForMessage(ChatMessage m) {
    if (m.status.toLowerCase().trim() != 'failed') return null;
    if (_isAttachmentJobMessage(m)) {
      final err =
          AttachmentUploadService.instance.getProgressNotifier(m.id).value.error;
      if (err != null && err.trim().isNotEmpty) return err;
    }
    return _failedErrorsByLocalId[m.id] ??
        OutgoingMessageQueueService.instance.errorForMessage(m.id);
  }

  void _showFailedActions(ChatMessage m) {
    if (_isAttachmentJobMessage(m)) return;
    HapticFeedback.selectionClick();
    final err = _failedErrorForMessage(m);
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(err != null && err.isNotEmpty ? err : 'Message not sent'),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(ctx);
              _retryFailedMessage(m);
            },
            child: const Text('Resend'),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.pop(ctx);
              _discardFailedMessage(m);
            },
            child: const Text('Delete'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
      ),
    );
  }

  void _retryFailedMessage(ChatMessage m) {
    if (_isAttachmentJobMessage(m)) {
      OutgoingAttachmentManager.instance.retry(m.id);
      return;
    }
    if (m.status.toLowerCase().trim() != 'failed') return;
    _failedErrorsByLocalId.remove(m.id);
    _setMessageStatus(m.id, 'sending');
    unawaited(
      OutgoingMessageQueueService.instance.retryFromMessage(
        chatId: widget.conversation.id,
        peerName: _chatName,
        peerUserId: widget.conversation.peerUserId,
        message: m,
      ),
    );
  }

  void _discardFailedMessage(ChatMessage m) {
    _failedErrorsByLocalId.remove(m.id);
    if (_isAttachmentJobMessage(m)) {
      unawaited(OutgoingAttachmentManager.instance.discard(m.id));
      return;
    }
    setState(() => _messages.removeWhere((item) => item.id == m.id));
    unawaited(OutgoingMessageQueueService.instance.discard(m.id));
  }

  Future<File> _stageForUpload(File src, {int? seq}) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}${Platform.pathSeparator}chat_attachments');
    if (!await dir.exists()) await dir.create(recursive: true);
    final safe = src.path.split(RegExp(r'[/\\]')).last.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final suffix = seq ?? _textSeq++;
    return src.copy(
      '${dir.path}${Platform.pathSeparator}out_${DateTime.now().microsecondsSinceEpoch}_${suffix}_$safe',
    );
  }

  Future<void> _uploadAndSendAttachment({
    required File file,
    required String fileName,
    required String fileType,
    String? caption,
    bool isHd = false,
    String? bundleId,
  }) async {
    try {
      final chatId = widget.conversation.id;
      final peerName = _chatName;
      final peerUserId = widget.conversation.peerUserId;
      var sendFileName = fileName;

      final isMedia = fileType.startsWith('image/') || fileType.startsWith('video/');
      if (isHd && isMedia && !sendFileName.startsWith('hd_')) {
        sendFileName = 'hd_$sendFileName';
      }

      final secretKey = 'chat_key_$chatId';
      final seq = _textSeq++;
      final localMsgId =
          'local_upload_${DateTime.now().microsecondsSinceEpoch}_$seq';

      final messageText = (caption != null && caption.trim().isNotEmpty)
          ? caption.trim()
          : (fileType.startsWith('image/')
              ? 'Photo'
              : fileType.startsWith('video/')
                  ? 'Video'
                  : fileType.startsWith('audio/')
                      ? 'Voice message'
                      : sendFileName);

      final replyTarget = _replyingMessage;
      final replyId = replyTarget == null
          ? null
          : int.tryParse(replyTarget.id);

      final localTimestamp = _nextLocalTimestamp();
      _lastAttachmentTimestamp = localTimestamp;

      // Create optimistic pending message immediately before any disk copy
      final localMsg = ChatMessage(
        id: localMsgId,
        senderId: 'user',
        content: messageText,
        timestamp: localTimestamp,
        type: fileType,
        mediaUrl: file.path,
        fileName: sendFileName,
        status: 'sending',
        isRead: false,
        isDelivered: false,
        clientId: localMsgId,
        replyToId: replyId,
        replySender: _replySenderLabel(replyTarget),
        replyPreview: _replyPreviewText(replyTarget),
        bundleId: bundleId,
      );

      _pendingAttachmentStaging.add(localMsgId);

      if (mounted) {
        setState(() {
          _messages.add(localMsg);
          _messages.sort(_compareChatMessages);
          _replyingMessage = null;
          _isSending = false;
        });
        _scrollToBottom();
      }

      // Ensure system picker active state is reset
      AppPreferences.isPickerActive = false;

      // Persist immediately so leaving chat mid-copy never loses the optimistic bubble
      final initialSave = LocalChatStorage.instance.saveMessage(
        deviceId: chatId,
        peerName: peerName,
        message: localMsg,
        peerUserId: peerUserId,
      );

      final stageFuture = _stagingTail.then((_) async {
        try {
          await initialSave;
          if (AttachmentUploadService.instance.isCancelled(localMsgId)) {
            await LocalChatStorage.instance.deleteLocalMessage(
              chatId,
              localMsgId,
            );
            return;
          }

          final staged = await _stageForUpload(file, seq: seq);
          if (AttachmentUploadService.instance.isCancelled(localMsgId)) {
            try {
              await staged.delete();
            } catch (_) {}
            await LocalChatStorage.instance.deleteLocalMessage(
              chatId,
              localMsgId,
            );
            return;
          }

          final stagedMsg = localMsg.copyWith(mediaUrl: staged.path);
          await LocalChatStorage.instance.saveMessage(
            deviceId: chatId,
            peerName: peerName,
            message: stagedMsg,
            peerUserId: peerUserId,
          );

          if (mounted) {
            final idx = _messages.indexWhere((m) => m.id == localMsgId);
            if (idx >= 0) {
              setState(() {
                _messages[idx] = _messages[idx].copyWith(mediaUrl: staged.path);
              });
            }
          }

          OutgoingAttachmentManager.instance.enqueue(OutgoingJob(
            localId: localMsgId,
            chatId: chatId,
            peerName: peerName,
            peerUserId: peerUserId,
            file: staged,
            fileName: sendFileName,
            fileType: fileType,
            messageText: messageText,
            secretKey: secretKey,
            localTimestamp: localTimestamp,
            replyToId: replyId,
            isHd: isHd,
            bundleId: bundleId,
          ));
        } catch (error) {
          debugPrint('[ATTACHMENT STAGING ERROR] $error');
          AttachmentUploadService.instance.markFailed(
            localMsgId,
            'Unable to prepare file',
          );
          await LocalChatStorage.instance.updateLocalMessageStatus(
            chatId,
            localMsgId,
            'failed',
          );
          if (mounted) {
            _setMessageStatus(localMsgId, 'failed');
            AppToast.show(
              AppToast.userFriendlyMessage('Unable to queue attachment: $error'),
              isError: true,
            );
          }
        } finally {
          _pendingAttachmentStaging.remove(localMsgId);
        }
      });
      _stagingTail = stageFuture.catchError((_) {});
      await stageFuture;
    } catch (error) {
      debugPrint('[ATTACHMENT DISPATCH ERROR] $error');
      if (mounted) {
        AppToast.show(
          AppToast.userFriendlyMessage('Unable to queue attachment: $error'),
          isError: true,
        );
      }
    }
  }

  void _setMessageStatus(String id, String status) {
    if (!mounted) return;
    final i = _messages.indexWhere((m) => m.id == id);
    if (i < 0) return;
    setState(() => _messages[i] = _messages[i].copyWith(status: status));
  }

  void _recoverOrphanedUploads() {
    final mgr = OutgoingAttachmentManager.instance;
    // finished in the background while this page was closed -> drop the stale local row
    _messages.removeWhere((m) =>
        m.id.startsWith('local_upload_') && mgr.realIdFor(m.id) != null);

    for (final m in List<ChatMessage>.of(_messages)) {
      if (!m.id.startsWith('local_upload_')) continue;
      if (mgr.isActive(m.id)) continue;          // still uploading: leave it alone
      if (_pendingGifDownloads.contains(m.id)) continue; // GIF still downloading
      if (_pendingAttachmentStaging.contains(m.id)) continue; // staging copy in flight
      if (OutgoingMessageQueueService.instance
          .itemsForChat(widget.conversation.id)
          .any((q) => q.localId == m.id)) {
        continue; // fallback GIF/message owned by OutgoingMessageQueueService
      }
      final path = m.mediaUrl;
      mgr.adopt(OutgoingJob(
        localId: m.id,
        chatId: widget.conversation.id,
        peerName: _chatName,
        peerUserId: widget.conversation.peerUserId,
        file: File(path ?? ''),
        fileName: m.fileName ?? (path ?? '').split(RegExp(r'[/\\]')).last,
        fileType: m.type,
        messageText: m.content,
        secretKey: 'chat_key_${widget.conversation.id}',
        localTimestamp: m.timestamp,
        replyToId: m.replyToId,
        bundleId: m.bundleId,
      ));
      _setMessageStatus(m.id, 'failed');
    }
  }

  DateTime _nextLocalTimestamp() {
    var ts = DateTime.now();
    if (_messages.isNotEmpty) {
      final latest = _messages
          .map((m) => m.timestamp)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      if (!ts.isAfter(latest)) ts = latest.add(const Duration(milliseconds: 10));
    }
    if (_lastAttachmentTimestamp != null &&
        !ts.isAfter(_lastAttachmentTimestamp!)) {
      ts = _lastAttachmentTimestamp!.add(const Duration(milliseconds: 10));
    }
    return ts;
  }

  Future<void> _sendSticker(StickerItem sticker) async {
    final ts = _nextLocalTimestamp();
    _lastAttachmentTimestamp = ts;
    final replyTarget = _replyingMessage;
    final replyId =
        replyTarget == null ? null : int.tryParse(replyTarget.id);
    final localId = 'local_${DateTime.now().microsecondsSinceEpoch}_${_textSeq++}';
    final optimistic = ChatMessage(
      id: localId,
      senderId: 'user',
      content: sticker.id,
      timestamp: ts,
      type: 'sticker',
      mediaUrl: sticker.id,
      status: 'sending',
      isRead: false,
      clientId: localId,
      replyToId: replyId,
      replySender: _replySenderLabel(replyTarget),
      replyPreview: _replyPreviewText(replyTarget),
    );
    if (mounted) {
      setState(() {
        _messages = [..._messages, optimistic];
        _replyingMessage = null;
      });
      _scrollToBottom();
    }
    unawaited(
      OutgoingMessageQueueService.instance.enqueueAndSend(
        chatId: widget.conversation.id,
        peerName: _chatName,
        peerUserId: widget.conversation.peerUserId,
        text: sticker.id,
        fileType: 'sticker',
        filePath: sticker.id,
        replyToId: replyId,
        localTimestamp: ts,
        localId: localId,
      ),
    );
  }

  void _sendGif(GifItem gif) {
    final chatId = widget.conversation.id;
    final peerName = _chatName;
    final peerUserId = widget.conversation.peerUserId;
    final secretKey = 'chat_key_$chatId';
    final replyTarget = _replyingMessage;
    final replyId =
        replyTarget == null ? null : int.tryParse(replyTarget.id);
    final ts = _nextLocalTimestamp();
    _lastAttachmentTimestamp = ts;
    final safeId = gif.id.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final fileName = 'gif_${safeId}_${ts.microsecondsSinceEpoch}.gif';
    final localId =
        'local_upload_${DateTime.now().microsecondsSinceEpoch}_${_textSeq++}';

    final optimistic = ChatMessage(
      id: localId,
      senderId: 'user',
      content: 'GIF',
      timestamp: ts,
      type: 'image/gif',
      mediaUrl: gif.gifUrl,
      fileName: fileName,
      status: 'sending',
      isRead: false,
      isDelivered: false,
      clientId: localId,
      replyToId: replyId,
      replySender: _replySenderLabel(replyTarget),
      replyPreview: _replyPreviewText(replyTarget),
    );

    _pendingGifDownloads.add(localId);

    if (mounted) {
      setState(() {
        _messages = [..._messages, optimistic]..sort(_compareChatMessages);
        _replyingMessage = null;
      });
      _scrollToBottom();
    }

    // Persist immediately so leaving chat mid-send preserves the optimistic bubble
    final initialSave = LocalChatStorage.instance.saveMessage(
      deviceId: chatId,
      peerName: peerName,
      message: optimistic,
      clearTyping: true,
      peerUserId: peerUserId,
    );

    _gifQueueTail = _gifQueueTail
        .then((_) async {
          await initialSave;
          await _processGifSend(
            gif: gif,
            optimistic: optimistic,
            chatId: chatId,
            peerName: peerName,
            peerUserId: peerUserId,
            secretKey: secretKey,
          );
        })
        .catchError((e) => debugPrint('[GIF QUEUE] $e'));
  }

  Future<void> _processGifSend({
    required GifItem gif,
    required ChatMessage optimistic,
    required String chatId,
    required String peerName,
    required int? peerUserId,
    required String secretKey,
  }) async {
    try {
      final online =
          await OutgoingMessageQueueService.instance.checkReachability();
      if (online) {
        try {
          final docsDir = await getApplicationDocumentsDirectory();
          final dir = Directory(
            '${docsDir.path}${Platform.pathSeparator}chat_attachments',
          );
          if (!await dir.exists()) await dir.create(recursive: true);
          final name = optimistic.fileName ??
              'gif_${DateTime.now().microsecondsSinceEpoch}.gif';
          final file = File('${dir.path}${Platform.pathSeparator}$name');

          final res = await http
              .get(Uri.parse(gif.gifUrl))
              .timeout(const Duration(seconds: 8));
          if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
            await file.writeAsBytes(res.bodyBytes);
            AttachmentCacheService.instance.updateCache(gif.gifUrl, file.path);

            final localFileMsg = optimistic.copyWith(mediaUrl: file.path);
            await LocalChatStorage.instance.saveMessage(
              deviceId: chatId,
              peerName: peerName,
              message: localFileMsg,
              peerUserId: peerUserId,
            );

            if (mounted) {
              final idx = _messages.indexWhere((m) => m.id == optimistic.id);
              if (idx >= 0) {
                setState(() {
                  _messages[idx] = _messages[idx].copyWith(mediaUrl: file.path);
                });
              }
            }

            OutgoingAttachmentManager.instance.enqueue(
              OutgoingJob(
                localId: optimistic.id,
                chatId: chatId,
                peerName: peerName,
                peerUserId: peerUserId,
                file: file,
                fileName: name,
                fileType: 'image/gif',
                messageText: 'GIF',
                secretKey: secretKey,
                localTimestamp: optimistic.timestamp,
                replyToId: optimistic.replyToId,
              ),
            );
            return;
          }
        } catch (e) {
          debugPrint('[SEND GIF FILE ERROR] $e');
        }
      }

      // Fallback or offline: queue the GIF URL via OutgoingMessageQueueService
      await OutgoingMessageQueueService.instance.enqueueAndSend(
        chatId: chatId,
        peerName: peerName,
        peerUserId: peerUserId,
        text: gif.gifUrl,
        fileType: 'image/gif',
        filePath: gif.gifUrl,
        replyToId: optimistic.replyToId,
        localTimestamp: optimistic.timestamp,
        localId: optimistic.id,
      );
    } finally {
      _pendingGifDownloads.remove(optimistic.id);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _handleCallStartError(Object e) {
    if (!mounted) return;
    if (e is CallException && e.isQuotaExceeded) {
      CallLimitDialog.show(
        context,
        serverMessage: e.message,
        onUpgradeTap: () => ProPaywallSheet.show(context),
      );
    } else if (e is CallException && e.isCalleeQuotaExceeded) {
      AppToast.show(e.message, isError: true);
    } else {
      AppToast.show(AppToast.userFriendlyMessage('$e'), isError: true);
    }
  }

  void _startVoiceCall() {
    unawaited(_startCallWithAdGate(CallType.voice));
  }

  void _startVideoCall() {
    unawaited(_startCallWithAdGate(CallType.video));
  }

  Future<void> _startCallWithAdGate(CallType type) async {
    if (_isStartingCall) return;
    final chatId = int.tryParse(widget.conversation.id);
    if (chatId == null) return;

    if (CallService.instance.state != CallState.idle) {
      AppToast.show('You are already in a call', isError: true);
      return;
    }

    final sub = SubscriptionService.instance;
    if (!sub.isPro && sub.remainingCallSeconds == 0) {
      unawaited(
        CallLimitDialog.show(
          context,
          serverMessage: 'Your 15-minute free call limit has been reached.',
          onUpgradeTap: () => ProPaywallSheet.show(context),
        ),
      );
      return;
    }

    _isStartingCall = true;
    try {
      final adResult = await AdManagerService.instance.showRewardedBeforeCall();
      if (adResult != PreCallAdResult.proceed) {
        if (mounted) {
          AppToast.show('Watch the full ad to start your call.', isError: true);
        }
        return;
      }
      if (CallService.instance.state != CallState.idle ||
          CallService.instance.isCalculatorVisibleNotifier.value) {
        return;
      }
      await CallService.instance.startCall(
        chatHeadId: chatId,
        type: type,
        name: _chatName,
        avatar: _chatAvatar,
        peerUserId: widget.conversation.peerUserId,
      );
    } catch (e) {
      _handleCallStartError(e);
    } finally {
      _isStartingCall = false;
    }
  }

  Future<void> _openChatInfo() async {
    final result = await Navigator.of(context).push<dynamic>(
      MaterialPageRoute(
        builder: (_) => ChatInfoPage(conversation: widget.conversation),
      ),
    );
    if (!mounted) return;
    await _syncChatDetails();
    await _showCachedMessages();
    if (result == 'left_group') {
      if (mounted) {
        Navigator.of(context).pop();
      }
      return;
    } else if (result == true) {
      setState(() {
        _historyLoadGeneration++;
        _isLoadingMessages = false;
        _historyError = null;
        _messages.clear();
        _messagesReceivedWhileLoading.clear();
      });
      AppToast.show('Chat cleared.');
    } else if (result is String) {
      final msgId = int.tryParse(result);
      if (msgId != null) {
        _scrollToMessage(msgId);
      }
    }
  }

  Future<void> _openMediaGallery() async {
    final chatId = int.tryParse(widget.conversation.id);
    if (chatId == null || chatId <= 0) {
      AppToast.show('Media gallery is unavailable for this chat.', isError: true);
      return;
    }

    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ChatMediaGalleryPage(
          chatId: chatId,
          title: _chatName,
        ),
      ),
    );
    if (!mounted || result == null) return;
    final msgId = int.tryParse(result);
    if (msgId != null) {
      _scrollToMessage(msgId);
    }
  }

  void _openChatTheme(ChatConversation? liveConv) {
    ChatWallpaperPage.open(
      context,
      conversation: liveConv ?? widget.conversation,
    ).then((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _toggleMuteCurrentChat() async {
    await LocalChatStorage.instance.toggleMuteConversation(widget.conversation.id);
    if (!mounted) return;
    final muted = LocalChatStorage.instance.conversationsNotifier.value
            .cast<ChatConversation?>()
            .firstWhere(
              (c) => c?.id == widget.conversation.id,
              orElse: () => null,
            )
            ?.isMuted ??
        false;
    AppToast.show(muted ? 'Notifications muted' : 'Notifications unmuted');
  }

  void _jumpToLatest() {
    _newMessagesWhileAway = 0;
    _scrollToBottom();
  }

  double get _topInset {
    final safeTop = MediaQuery.paddingOf(context).top;
    const headerHeight = 56.0;
    if (!_isSearchingMessages) {
      return safeTop + headerHeight + 12.0;
    }
    final bannerBox =
        _searchBannerKey.currentContext?.findRenderObject() as RenderBox?;
    if (bannerBox != null && bannerBox.hasSize) {
      return safeTop + 62.0 + bannerBox.size.height + 8.0;
    }
    return safeTop + headerHeight + 56.0 + 12.0;
  }

  double get _bottomInset {
    final kb = MediaQuery.viewInsetsOf(context).bottom;
    final composerSpace =
        _composerCtl.bottomSpace.value ?? _composerHeight.value;
    final baseBottom = math.max(composerSpace, kb > 0 ? kb + 62.0 : 0.0);
    return baseBottom + 8.0;
  }

  String? _highlightedMessageId;
  Timer? _highlightTimer;

  String? get _effectiveHighlightedMessageId {
    if (_isSearchingMessages &&
        _searchResults.isNotEmpty &&
        _currentSearchIndex >= 0 &&
        _currentSearchIndex < _searchResults.length) {
      return _searchResults[_currentSearchIndex].id;
    }
    return _highlightedMessageId;
  }

  double _computeCenterAlignment(double childHeight) {
    final V = _scrollController.position.viewportDimension;
    final T = _topInset;
    final B = _bottomInset;
    final visibleArea = (V - T - B).clamp(0.0, V);
    final denom = V - childHeight;
    if (denom.abs() < 1.0) return 0.5;

    if (childHeight >= visibleArea) {
      if (childHeight >= V) return 1.0;
      return ((V - T - childHeight) / denom).clamp(0.0, 1.0);
    }
    return ((V + B - T - childHeight) / (2 * denom)).clamp(0.0, 1.0);
  }

  Future<void> _centerScrollTarget({
    Duration duration = const Duration(milliseconds: 240),
  }) async {
    final ctx = _scrollTargetKey.currentContext;
    if (ctx == null || !_scrollController.hasClients) return;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final alignment = _computeCenterAlignment(box.size.height);
    await Scrollable.ensureVisible(
      ctx,
      alignment: alignment,
      duration: duration,
      curve: Curves.easeOutCubic,
    );
  }

  void _scrollToMessage(int replyToId) =>
      _scrollToMessageId(replyToId.toString());

  /// Lazily fetches a quoted (replied-to) message that isn't yet in the loaded
  /// window so reply bubbles can display its thumbnail & preview text.
  /// Intentionally NEVER mutates [_messages], so old quoted images never get
  /// stranded at the end of the chat timeline or cause scroll jumps.
  Future<ChatMessage?> _resolveReplyTarget(int replyToId) async {
    final targetId = replyToId.toString();
    final cached = _resolvedReplyTargets[replyToId];
    if (cached != null) return cached;

    final local = _messages.cast<ChatMessage?>().firstWhere(
          (m) => m?.id == targetId,
          orElse: () => null,
        );
    if (local != null) {
      _resolvedReplyTargets[replyToId] = local;
      return local;
    }
    if (_attemptedReplyTargets.contains(replyToId)) {
      return null;
    }
    _attemptedReplyTargets.add(replyToId);

    try {
      final fetched = await ServerChatManager.instance.getMessage(
        widget.conversation.id,
        messageId: replyToId,
        chatDisappearType: _disappearType,
      );
      if (mounted && fetched != null) {
        _resolvedReplyTargets[replyToId] = fetched;
        return fetched;
      }
    } catch (e) {
      debugPrint('[REPLY RESOLVE] getMessage error: $e');
    }
    return null;
  }

  double _estimateMessageExtent(ChatMessage m, {ChatMessage? prev}) {
    final bundleId = m.bundleId?.trim();
    if (bundleId != null &&
        bundleId.isNotEmpty &&
        prev?.bundleId?.trim() == bundleId &&
        (m.type == 'image' || m.type == 'video' || m.type == 'gif')) {
      return 0.0;
    }
    if (m.senderId == 'system' || m.msgType == 'system') {
      return 40.0;
    }
    final replyExtra = m.replyToId != null ? 46.0 : 0.0;
    switch (m.type) {
      case 'image':
      case 'video':
      case 'gif':
        return 265.0 + replyExtra;
      case 'location':
      case 'live_location':
        return 210.0 + replyExtra;
      case 'sticker':
        return 150.0 + replyExtra;
      case 'audio':
        return 76.0 + replyExtra;
      case 'file':
      case 'document':
        return 88.0 + replyExtra;
      case 'call':
        return 68.0;
      default:
        final lineExtra = ((m.content.length / 42).floor() * 19.0).clamp(0.0, 120.0);
        return 62.0 + lineExtra + replyExtra;
    }
  }

  double _estimateRangeExtent(int fromInclusive, int toExclusive) {
    final start = fromInclusive.clamp(0, _messages.length);
    final end = toExclusive.clamp(0, _messages.length);
    if (end <= start) return 0.0;
    var sum = 0.0;
    for (var i = start; i < end; i++) {
      final prev = i > 0 ? _messages[i - 1] : null;
      sum += _estimateMessageExtent(_messages[i], prev: prev);
    }
    return sum;
  }

  double _scrollTargetDriftPx() {
    final ctx = _scrollTargetKey.currentContext;
    if (ctx == null || !_scrollController.hasClients) return 0.0;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return 0.0;
    final scrollBox =
        _scrollController.position.context.notificationContext?.findRenderObject()
            as RenderBox?;
    if (scrollBox == null || !scrollBox.hasSize) return 0.0;
    final targetTop = box.localToGlobal(Offset.zero, ancestor: scrollBox).dy;
    final targetCenter = targetTop + box.size.height / 2;
    final visibleCenter =
        _topInset + ((_scrollController.position.viewportDimension - _topInset - _bottomInset) / 2);
    return (targetCenter - visibleCenter).abs();
  }

  Future<void> _scrollToMessageId(String targetId) async {
    debugPrint('[REPLY TAP] _scrollToMessageId target=$targetId '
        'loadedCount=${_messages.length} hasMorePages=$_hasMorePages '
        'page=$_currentPage inMemory=${_messages.any((m) => m.id == targetId)}');
    final reqGen = ++_scrollRequestGeneration;
    _scrollSettleTimer?.cancel();
    _metricsDebounceTimer?.cancel();
    _pendingScrollClearTimer?.cancel();
    _isJumpingToMessage = true;
    Timer? findingToastTimer;

    try {
      List<ChatMessage>? pendingMerged;
      int? newPage;
      int? newTotalPages;
      bool? newHasMore;

      // 1. If not in the contiguous loaded window, fetch in parallel batches
      // using the SAME limit (20) as normal scroll pagination so pagination stays
      // exact and disk persistence happens asynchronously after the jump starts.
      if (!_messages.any((m) => m.id == targetId)) {
        final targetInt = int.tryParse(targetId) ?? 0;
        if (targetInt <= 0) {
          AppToast.show('Original message not found in history.');
          return;
        }
        findingToastTimer = Timer(const Duration(milliseconds: 220), () {
          if (mounted && reqGen == _scrollRequestGeneration) {
            AppToast.show('Finding message…');
          }
        });

        // Wait if normal pagination is already mid-flight to avoid duplicate pages.
        while (_isLoadingMore && mounted && reqGen == _scrollRequestGeneration) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        if (!mounted || reqGen != _scrollRequestGeneration) return;

        if (!_messages.any((m) => m.id == targetId) && _hasMorePages) {
          final startPage = _currentPage < 1 ? 1 : _currentPage + 1;
          try {
            final res = await ServerChatManager.instance.loadMessagesThroughMessage(
              widget.conversation.id,
              messageId: targetInt,
              startPage: startPage,
              limit: 20,
              chatDisappearType: _disappearType,
              knownTotalPages: _totalPages > 0 ? _totalPages : null,
              persistAtEnd: false,
            );
            if (!mounted || reqGen != _scrollRequestGeneration) return;
            if (res.messages.isNotEmpty) {
              final existingById = {for (final m in _messages) m.id: m};
              for (final m in res.messages) {
                final prev = existingById[m.id];
                existingById[m.id] = prev != null ? prev.mergeOneWay(m) : m;
              }
              pendingMerged = existingById.values.toList()
                ..sort(_compareChatMessages);
              newPage = res.page;
              newTotalPages = res.totalPages;
              newHasMore = res.hasMore;
            }
          } catch (e) {
            debugPrint('[REPLY TAP] loadMessagesThroughMessage error: $e');
          }
        }
      }

      findingToastTimer?.cancel();
      if (!mounted || reqGen != _scrollRequestGeneration) return;

      final lookupList = pendingMerged ?? _messages;
      final index = lookupList.indexWhere((m) => m.id == targetId);
      debugPrint('[REPLY TAP] final lookup index=$index totalLoaded=${lookupList.length}');
      if (index < 0) {
        if (pendingMerged != null) {
          final mergedToSave = pendingMerged;
          setState(() {
            _messages = mergedToSave;
            _currentPage = newPage!;
            _totalPages = newTotalPages!;
            _hasMorePages = newHasMore!;
          });
          unawaited(
            LocalChatStorage.instance.cacheMessages(
              widget.conversation.id,
              mergedToSave,
              chatDisappearType: _disappearType,
              keepReadSessionMessages: true,
            ),
          );
        }
        AppToast.show('Original message not found in history.');
        return;
      }
      if (!_scrollController.hasClients) return;

      // 2. Apply loaded messages + attach target key + highlight in ONE rebuild
      _highlightTimer?.cancel();
      setState(() {
        if (pendingMerged != null) {
          _messages = pendingMerged;
          _currentPage = newPage!;
          _totalPages = newTotalPages!;
          _hasMorePages = newHasMore!;
        }
        _scrollTargetId = targetId;
        _highlightedMessageId = targetId;
        _pendingScrollTargetId = targetId;
      });
      if (pendingMerged != null) {
        final mergedToSave = pendingMerged;
        unawaited(
          LocalChatStorage.instance.cacheMessages(
            widget.conversation.id,
            mergedToSave,
            chatDisappearType: _disappearType,
            keepReadSessionMessages: true,
          ),
        );
      }
      _highlightTimer = Timer(const Duration(milliseconds: 2200), () {
        if (mounted && reqGen == _scrollRequestGeneration) {
          setState(() {
            _highlightedMessageId = null;
            if (!_isSearchingMessages && _scrollTargetId == targetId) {
              _scrollTargetId = null;
            }
          });
        }
      });

      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || reqGen != _scrollRequestGeneration || !_scrollController.hasClients) {
        return;
      }

      // 3. Skip coarse jump if target is already mounted in or near the viewport
      if (_scrollTargetKey.currentContext == null) {
        final V = _scrollController.position.viewportDimension;
        final T = _topInset;
        final B = _bottomInset;
        final visibleArea = math.max(0.0, V - T - B);
        final maxScrollInitial = _scrollController.position.maxScrollExtent;

        final prevForTarget = index > 0 ? _messages[index - 1] : null;
        final targetOffset = index <= 2
            ? maxScrollInitial
            : ((_estimateRangeExtent(index + 1, _messages.length) +
                        _estimateMessageExtent(_messages[index], prev: prevForTarget) * 0.5) -
                    (visibleArea / 2))
                .clamp(0.0, maxScrollInitial);
        _scrollController.jumpTo(targetOffset);

        // 4. Fast adaptive seek using estimated message heights (typically 1-3 frames)
        int attempts = 0;
        int lastDir = 0;
        double damping = 1.0;
        while (_scrollTargetKey.currentContext == null && attempts < 36) {
          attempts++;
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted || reqGen != _scrollRequestGeneration || !_scrollController.hasClients) {
            return;
          }
          if (_scrollTargetKey.currentContext != null) break;

          final currentOffset = _scrollController.offset;
          final maxScroll = _scrollController.position.maxScrollExtent;
          final minIdx = _scrollViewportTracker.minIndex;
          final maxIdx = _scrollViewportTracker.maxIndex;
          final viewportStep = math.max(160.0, V * 0.75);

          double nextOffset = currentOffset;
          int dir = 0;
          if (minIdx != null && index < minIdx) {
            dir = 1;
            if (lastDir == -dir) damping *= 0.65;
            if (index <= 2) {
              nextOffset = maxScroll;
            } else {
              final est = _estimateRangeExtent(index, minIdx);
              final step = math.max(viewportStep, est * damping);
              nextOffset = (currentOffset + step).clamp(0.0, maxScroll);
            }
          } else if (maxIdx != null && index > maxIdx) {
            dir = -1;
            if (lastDir == -dir) damping *= 0.65;
            final est = _estimateRangeExtent(maxIdx + 1, index + 1);
            final step = math.max(viewportStep, est * damping);
            nextOffset = (currentOffset - step).clamp(0.0, maxScroll);
          } else {
            break;
          }
          lastDir = dir;

          if ((nextOffset - currentOffset).abs() < 1.0) break;
          _scrollController.jumpTo(nextOffset);
        }
      }

      // 5. Smooth animate to exact centered position using current viewport insets
      if (_scrollTargetKey.currentContext != null) {
        await _centerScrollTarget(duration: const Duration(milliseconds: 220));
        if (!mounted || reqGen != _scrollRequestGeneration) return;

        // 6. Lightweight drift check after async image sizing; only animates if > 6px off.
        _scrollSettleTimer?.cancel();
        _scrollSettleTimer = Timer(const Duration(milliseconds: 120), () {
          if (!mounted || reqGen != _scrollRequestGeneration) {
            return;
          }
          if (_scrollTargetKey.currentContext != null &&
              _scrollTargetDriftPx() > 6.0) {
            unawaited(
              _centerScrollTarget(duration: const Duration(milliseconds: 100))
                  .whenComplete(() {
                if (reqGen == _scrollRequestGeneration) {
                  _isJumpingToMessage = false;
                  _pendingScrollTargetId = null;
                }
              }),
            );
          } else {
            _isJumpingToMessage = false;
            _pendingScrollTargetId = null;
          }
        });
        return;
      }
      _isJumpingToMessage = false;
      _pendingScrollTargetId = null;
    } catch (_) {
      if (reqGen == _scrollRequestGeneration) {
        _isJumpingToMessage = false;
        _pendingScrollTargetId = null;
      }
      rethrow;
    } finally {
      findingToastTimer?.cancel();
    }
  }

  bool _isSearchingMessages = false;
  final TextEditingController _messageSearchController =
  TextEditingController();
  final FocusNode _messageSearchFocusNode = FocusNode();
  List<ChatMessage> _searchResults = [];
  int _currentSearchIndex = -1;
  int _searchGeneration = 0;

  void _toggleMessageSearch() {
    setState(() {
      _isSearchingMessages = !_isSearchingMessages;
      if (!_isSearchingMessages) {
        _searchGeneration++;
        _searchDebounceTimer?.cancel();
        _pendingScrollTargetId = null;
        _messageSearchController.clear();
        _searchResults = [];
        _currentSearchIndex = -1;
        _messageSearchFocusNode.unfocus();
      } else {
        _messageSearchFocusNode.requestFocus();
      }
    });
  }

  void _onSearchQueryChanged(String query) {
    _searchDebounceTimer?.cancel();
    _searchDebounceTimer = Timer(const Duration(milliseconds: 300), () {
      _performSearch(query);
    });
  }

  Future<void> _performSearch(String query) async {
    final generation = ++_searchGeneration;
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      setState(() {
        _searchResults = [];
        _currentSearchIndex = -1;
      });
      return;
    }

    final cached = await _loadPlainCachedMessages();
    if (!mounted || generation != _searchGeneration) return;

    final allMessagesById = <String, ChatMessage>{
      for (final message in cached) message.id: message,
      for (final message in _messages) message.id: message,
    };
    final allMessages = allMessagesById.values.toList()
      ..sort(_compareChatMessages);
    final results = allMessages.where((m) {
      if (m.isDeleted) return false;

      final type = m.type.toLowerCase();
      if (type.startsWith('image') ||
          type.startsWith('video') ||
          type.startsWith('audio') ||
          (m.mediaUrl != null && m.mediaUrl!.isNotEmpty)) {
        return false;
      }

      final text = m.content.trim();
      if (text.isEmpty ||
          text == '[Attachment]' ||
          text == 'Photo' ||
          text == 'Video') {
        return false;
      }

      return text.toLowerCase().contains(q);
    }).toList();

    // Reverse results so index 0 is the newest match (WhatsApp style)
    results.sort((a, b) => b.timestamp.compareTo(a.timestamp));

    setState(() {
      _searchResults = results;
      if (results.isNotEmpty) {
        _currentSearchIndex = 0;
        _messages = allMessages;
      } else {
        _currentSearchIndex = -1;
      }
    });
    if (results.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && generation == _searchGeneration) {
          _scrollToMessageId(results.first.id);
        }
      });
    }
  }

  void _navigateSearchResult(int direction) {
    if (_searchResults.isEmpty) return;
    int nextIndex = _currentSearchIndex + direction;
    if (nextIndex < 0) nextIndex = _searchResults.length - 1;
    if (nextIndex >= _searchResults.length) nextIndex = 0;

    setState(() {
      _currentSearchIndex = nextIndex;
    });
    _scrollToMessageId(_searchResults[nextIndex].id);
  }

  Widget _buildInChatSearchBanner(bool isDark) {
    final chrome = _resolveChrome(isDark);
    final useDark = chrome.useDarkChrome;
    final mutedFg =
        useDark ? const Color(0xFFEBEBF5).withValues(alpha: 0.72) : AppTheme.secondaryText(false);
    return TextFieldTapRegion(
      key: _searchBannerKey,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: chrome.barSurfaceColor,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: chrome.glassButtonBorder,
                width: 0.8,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: useDark ? 0.3 : 0.06),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              children: [
                Icon(
                  CupertinoIcons.search,
                  size: 18,
                  color: chrome.readableAccent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _messageSearchController,
                    focusNode: _messageSearchFocusNode,
                    onChanged: _onSearchQueryChanged,
                    onTapOutside: (_) => _messageSearchFocusNode.unfocus(),
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.search,
                    keyboardType: TextInputType.text,
                    onSubmitted: (_) => _messageSearchFocusNode.unfocus(),
                    autocorrect: true,
                    enableSuggestions: true,
                    cursorColor: chrome.readableAccent,
                    style: TextStyle(
                      fontSize: 15,
                      color: chrome.headerForeground,
                      letterSpacing: -0.2,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Search in chat…',
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                      hintStyle: TextStyle(
                        color: mutedFg,
                        fontSize: 15,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                ),
                if (_messageSearchController.text.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: _searchResults.isEmpty
                          ? (useDark ? Colors.white12 : Colors.black12)
                          : chrome.bubbleColor,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _searchResults.isEmpty
                          ? '0 matches'
                          : '${_currentSearchIndex + 1} of ${_searchResults.length}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: _searchResults.isEmpty
                            ? mutedFg
                            : chrome.bubbleForeground,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  GestureDetector(
                    onTap: _searchResults.isEmpty
                        ? null
                        : () => _navigateSearchResult(1),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Icon(
                        CupertinoIcons.chevron_up,
                        size: 18,
                        color: _searchResults.isEmpty
                            ? mutedFg.withValues(alpha: 0.4)
                            : chrome.readableAccent,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: _searchResults.isEmpty
                        ? null
                        : () => _navigateSearchResult(-1),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Icon(
                        CupertinoIcons.chevron_down,
                        size: 18,
                        color: _searchResults.isEmpty
                            ? mutedFg.withValues(alpha: 0.4)
                            : chrome.readableAccent,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 4),
                GestureDetector(
                  onTap: _toggleMessageSearch,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(
                      CupertinoIcons.xmark_circle_fill,
                      size: 18,
                      color: mutedFg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }

  Future<void> _purgeSeenMessagesOnExit() async {
    if (_didPurgeSeenMessagesOnExit) return;
    _didPurgeSeenMessagesOnExit = true;
    // 1. Send markChatRead API call to server only if the user actually viewed this chat while active
    if (_hasActiveViewedSession &&
        !CallService.instance.isCalculatorVisibleNotifier.value) {
      try {
        await ServerChatManager.instance.markChatRead(widget.conversation.id);
      } catch (e) {
        debugPrint('[CHAT] Error marking chat read on exit: $e');
      }
    }

    // 2. Mark unread messages as read in memory and filter out expired messages
    final type = _disappearType;
    final updatedMessages = <ChatMessage>[];
    for (final m in _messages) {
      final updated = m.senderId != 'user' && !m.isRead
          ? m.copyWith(isRead: true)
          : m;
      if (!isMessageExpired(
        updated,
        chatDisappearType: type,
        keepReadSessionMessages: false,
      )) {
        updatedMessages.add(updated);
      }
    }

    _messages = updatedMessages;

    // 3. Cache updated active messages to local storage and update conversation unread count
    try {
      final mgr = OutgoingAttachmentManager.instance;
      final stored = await LocalChatStorage.instance
          .loadMessages(widget.conversation.id, keepReadSessionMessages: true);
      final byId = {for (final m in stored) m.id: m};
      for (final m in _messages) {
        if (m.id.startsWith('local_upload_') && mgr.realIdFor(m.id) != null) continue;
        byId[m.id] = m;
      }
      final merged = byId.values.toList()..sort((a, b) => a.timestamp.compareTo(b.timestamp));
      await LocalChatStorage.instance.cacheMessages(
        widget.conversation.id,
        merged,
      );
      await LocalChatStorage.instance.updateConversation(
        widget.conversation.id,
            (conv) => conv.copyWith(
          unreadCount: _hasActiveViewedSession ? 0 : conv.unreadCount,
          messages: merged,
          lastMessage: merged.isNotEmpty
              ? merged.last.previewText
              : 'No messages yet',
        ),
      );
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _didPurgeSeenMessagesOnExit = false;
      if (!CallService.instance.isCalculatorVisibleNotifier.value) {
        unawaited(_reloadMessages(silent: true));
        unawaited(_markChatRead());
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_purgeSeenMessagesOnExit());
    }
  }

  String? get _activeScrollTargetId {
    if (_isSearchingMessages &&
        _searchResults.isNotEmpty &&
        _currentSearchIndex >= 0 &&
        _currentSearchIndex < _searchResults.length) {
      return _searchResults[_currentSearchIndex].id;
    }
    return _pendingScrollTargetId;
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    final targetId = _activeScrollTargetId;
    if (targetId != null) {
      _metricsDebounceTimer?.cancel();
      _metricsDebounceTimer = Timer(const Duration(milliseconds: 110), () {
        if (mounted) {
          final currentTarget = _activeScrollTargetId;
          if (currentTarget != null) {
            unawaited(_recenterPendingScrollTarget(currentTarget));
          }
        }
      });
      if (!_isSearchingMessages) {
        _pendingScrollClearTimer?.cancel();
        _pendingScrollClearTimer = Timer(const Duration(milliseconds: 450), () {
          if (mounted && !_isSearchingMessages) {
            _pendingScrollTargetId = null;
          }
        });
      }
    }
  }

  Future<void> _recenterPendingScrollTarget(String targetId) async {
    if (!mounted || !_scrollController.hasClients) return;
    if (_scrollTargetId != targetId) {
      setState(() {
        _scrollTargetId = targetId;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    await _centerScrollTarget(duration: const Duration(milliseconds: 180));
  }

  @override
  void dispose() {
    ChatAudioPlayback.instance.stop();
    WidgetsBinding.instance.removeObserver(this);
    CallService.instance.isCalculatorVisibleNotifier.removeListener(
      _onCalculatorVisibilityChanged,
    );
    _searchDebounceTimer?.cancel();
    _metricsDebounceTimer?.cancel();
    _pendingScrollClearTimer?.cancel();
    _scrollSettleTimer?.cancel();
    _composerHeight.dispose();
    _inputController.removeListener(_onInputTextChanged);
    LocalChatStorage.instance.saveDraft(
      widget.conversation.id,
      _inputController.text,
    );
    _purgeSeenMessagesOnExit();
    _messageSearchController.dispose();
    _messageSearchFocusNode.dispose();
    _highlightTimer?.cancel();
    if (ServerChatManager.instance.activeChatId == widget.conversation.id) {
      ServerChatManager.instance.activeChatId = null;
    }
    _outSub?.cancel();
    _msgQueueSub?.cancel();
    _messageSubscription?.cancel();
    _typingSubscription?.cancel();
    _presenceSubscription?.cancel();
    _readSubscription?.cancel();
    _deliveredSubscription?.cancel();
    _editedSubscription?.cancel();
    _deletedSubscription?.cancel();
    _reactionSubscription?.cancel();
    _chatStorageUpdatedSub?.cancel();
    _socketReconnectedSub?.cancel();
    _groupRemovedSub?.cancel();
    _groupUpdatedSub?.cancel();
    _groupMembersUpdatedSub?.cancel();
    _peerTypingTimer?.cancel();
    _inputController.dispose();
    _inputFocusNode.dispose();
    _scrollController.dispose();
    _isPeerOnline.dispose();
    _isPeerTyping.dispose();
    _mediaCtl.dispose();
    _pinnedDateHideTimer?.cancel();
    _pinnedDate.dispose();
    _pinnedDateVisible.dispose();
    _showJumpToLatest.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    _mediaCtl.chatName = _chatName;
    if (!identical(_lastAttachedMessages, _messages)) {
      _lastAttachedMessages = _messages;
      _mediaCtl.attach(_messages);
    }

    return PopScope(
      canPop: !_composerCtl.isPanelOpen.value,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          _composerCtl.closePanels();
          return;
        }
        FocusManager.instance.primaryFocus?.unfocus();
        SystemChannels.textInput.invokeMethod('TextInput.hide');
        _purgeSeenMessagesOnExit();
        unawaited(AdManagerService.instance.maybeShowInterstitialOnBreak());
      },

      child: ChatMediaScope(
        controller: _mediaCtl,
        child: ShakePanicWrapper(
          child: Scaffold(
          resizeToAvoidBottomInset: false,
          backgroundColor: AppTheme.chatCanvas(isDark),
          body: ListenableBuilder(
            listenable: Listenable.merge([
              AppPreferences.chatWallpaperNotifier,
              SharedChatThemes.active.listen(widget.conversation.id),
            ]),
            builder: (context, _) {
              return ValueListenableBuilder<int>(
                valueListenable: AppPreferences.chatBubbleColorNotifier,
                builder: (context, _, __) {
                  return ValueListenableBuilder<List<ChatConversation>>(
                    valueListenable: LocalChatStorage.instance.conversationsNotifier,
                    builder: (context, conversations, _) {
                      final liveConv = conversations.cast<ChatConversation?>().firstWhere(
                            (c) => c?.id == widget.conversation.id,
                        orElse: () => null,
                      );
                      return Stack(
                        children: [
                          // Background Wallpaper Layer
                          Positioned.fill(
                            child: ChatWallpaperWidget(
                              chatId: widget.conversation.id,
                              isDark: isDark,
                              backgroundUrl: (liveConv ?? widget.conversation).backgroundUrl,
                            ),
                          ),
                          // Messages List (paints full screen behind header and composer)
                          Positioned.fill(
                            child: ValueListenableBuilder<bool>(
                              valueListenable: _isPeerTyping,
                              builder: (context, isTyping, _) {
                                return ListenableBuilder(
                                  listenable: Listenable.merge([_composerHeight, _composerCtl.bottomSpace]),
                                  builder: (context, _) {
                                    return NotificationListener<ScrollNotification>(
                                      onNotification: (notification) {
                                        if (notification.depth == 0 &&
                                            notification.metrics.axis == Axis.vertical) {
                                          if (notification is ScrollStartNotification) {
                                            if (notification.dragDetails != null) {
                                              _scrollRequestGeneration++;
                                              _scrollSettleTimer?.cancel();
                                              _metricsDebounceTimer?.cancel();
                                              _pendingScrollClearTimer?.cancel();
                                              _isJumpingToMessage = false;
                                              _pendingScrollTargetId = null;
                                              if (!_isSearchingMessages) {
                                                _scrollTargetId = null;
                                              }
                                            }
                                            // Show the sticky date while scrolling and
                                            // cancel any pending auto-hide timer.
                                            _onStickyDateScrollStart();
                                          } else if (notification is ScrollEndNotification) {
                                            _onStickyDateScrollEnd();
                                          }
                                        }
                                        return false;
                                      },
                                      child: ChatMessageList(
                                        messages: _messages,
                                        hiddenMessageId: _hiddenMsgId,
                                        isLoadingMessages: _isLoadingMessages,
                                        isLoadingMore: _isLoadingMore,
                                        isPeerTyping: isTyping,
                                        showJumpToLatest: !_isActionsOverlayVisible,
                                        showJumpToLatestListenable: _showJumpToLatest,
                                        newMessagesWhileAway: _newMessagesWhileAway,
                                        historyError: _historyError,
                                        scrollController: _scrollController,
                                        conversation: widget.conversation,
                                        groupMemberNames: _groupMemberNames,
                                        chatName: _chatName,
                                        chatAvatar: _chatAvatar,
                                        onShowMessageActions: _showMessageActions,
                                        onShowMessageInfo: _showMessageInfo,
                                        onBeginReply: _beginReply,
                                        onForwardMessage: _forwardSingleMessage,
                                        onReactMessage: _reactSingleMessage,
                                        onToggleStarMessage: _toggleStarSingleMessage,
                                        onDeleteMessage: _deleteSingleMessage,
                                        onTapReply: _scrollToMessage,
                                        onResolveReplyTarget: _resolveReplyTarget,
                                        highlightedMessageId: _effectiveHighlightedMessageId,
                                        searchQuery: _isSearchingMessages
                                            ? _messageSearchController.text.trim()
                                            : null,
                                        decryptingMessageIds: _decryptingEditedMessageIds,
                                        onJumpToLatest: _jumpToLatest,
                                        onReloadMessages: _reloadMessages,
                                        sessionStartTime: _sessionStartTime,
                                        initialUnreadCount: _initialUnreadCount,
                                        isSelectionMode: _isSelectionMode,
                                        selectedMessageIds: _selectedMessageIds,
                                        onToggleSelectMessage: _toggleSelectMessage,
                                        onVoiceCallTap: _startVoiceCall,
                                        onVideoCallTap: _startVideoCall,
                                        onFailedTap: _showFailedActions,
                                        onResendTap: _retryFailedMessage,
                                        onDiscardFailedTap: _discardFailedMessage,
                                        failedErrorBuilder: _failedErrorForMessage,
                                        topInset: _topInset,
                                        bottomInset: _bottomInset,
                                        scrollTargetId: _scrollTargetId,
                                        scrollTargetKey: _scrollTargetKey,
                                        scrollViewportTracker: _scrollViewportTracker,
                                        pinnedDate: _pinnedDate,
                                      ),
                                    );
                                  },
                                );
                              },
                            ),
                          ),

                          // Floating Frosted Header / Selection Header
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: Visibility.maintain(
                              visible: !_isActionsOverlayVisible,
                              child: _isSelectionMode
                                  ? _buildSelectionHeader(isDark)
                                  : ChatDetailHeader(
                                conversation: widget.conversation,
                                chatName: _chatName,
                                chatAvatar: _chatAvatar,
                                isPeerOnline: _isPeerOnline,
                                isPeerTyping: _isPeerTyping,
                                isBlocked: _isBlocked || (liveConv?.isBlocked == true),
                                onBlockTap: _blockCurrentPeer,
                                onUnblockTap: _unblockCurrentPeer,
                                onOpenChatInfo: _openChatInfo,
                                onSearchMessages: _toggleMessageSearch,
                                onVoiceCallTap: _startVoiceCall,
                                onVideoCallTap: _startVideoCall,
                                onOpenMediaGallery: _openMediaGallery,
                                onOpenChatTheme: !_isBlocked && (liveConv ?? widget.conversation).canEditTheme
                                    ? () => _openChatTheme(liveConv)
                                    : null,
                                onDisappearingMessages:
                                    _showDisappearingMessagesPicker,
                                onToggleMute: _toggleMuteCurrentChat,
                                onClearChat: _confirmClearChat,
                              ),
                            ),
                          ),

                          // WhatsApp-style sticky date chip pinned under the
                          // header, following the top-most visible message.
                          Positioned(
                            top: MediaQuery.paddingOf(context).top + 64.0,
                            left: 12,
                            right: 12,
                            child: RepaintBoundary(
                              child: ValueListenableBuilder<bool>(
                                valueListenable: _pinnedDateVisible,
                                builder: (context, pinnedVisible, child) {
                                  final showChip = !_isActionsOverlayVisible &&
                                      !_isSelectionMode &&
                                      pinnedVisible;
                                  return AnimatedOpacity(
                                    opacity: showChip ? 1.0 : 0.0,
                                    duration: const Duration(milliseconds: 220),
                                    curve: Curves.easeInOut,
                                    child: IgnorePointer(
                                      ignoring: !showChip,
                                      child: child,
                                    ),
                                  );
                                },
                                child: ValueListenableBuilder<DateTime?>(
                                  valueListenable: _pinnedDate,
                                  builder: (context, date, _) {
                                    if (date == null) {
                                      return const SizedBox.shrink();
                                    }
                                    // Show the current date (incl. "Today" when
                                    // at the latest) with a slide/fade transition
                                    // on date change, like WhatsApp.
                                    return _buildStickyDateChip(isDark, date);
                                  },
                                ),
                              ),
                            ),
                          ),

                          if (!_isSearchingMessages)
                            Positioned(
                              top: MediaQuery.paddingOf(context).top + 64.0,
                              left: 12,
                              right: 12,
                              child: Visibility.maintain(
                                visible: !_isActionsOverlayVisible,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                children: [
                                  ValueListenableBuilder<bool>(
                                    valueListenable: OutgoingMessageQueueService
                                        .instance.isOnlineNotifier,
                                    builder: (context, isOnline, _) {
                                      final failedCount = _messages
                                          .where(
                                            (m) =>
                                                m.senderId == 'user' &&
                                                m.status.toLowerCase() == 'failed',
                                          )
                                          .length;
                                      if (isOnline && failedCount == 0) {
                                        return const SizedBox.shrink();
                                      }
                                      final title = !isOnline
                                          ? (failedCount > 0
                                              ? 'No internet · $failedCount message${failedCount > 1 ? 's' : ''} queued'
                                              : 'No internet connection')
                                          : '$failedCount message${failedCount > 1 ? 's' : ''} not sent';
                                      return Padding(
                                        padding: const EdgeInsets.only(bottom: 6),
                                        child: Center(
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFF453A)
                                                  .withValues(alpha: isDark ? 0.90 : 0.92),
                                              borderRadius:
                                                  BorderRadius.circular(18),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.16),
                                                  blurRadius: 8,
                                                  offset: const Offset(0, 2),
                                                ),
                                              ],
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  !isOnline
                                                      ? Icons.wifi_off_rounded
                                                      : Icons
                                                          .error_outline_rounded,
                                                  size: 14,
                                                  color: Colors.white,
                                                ),
                                                const SizedBox(width: 6),
                                                Flexible(
                                                  child: Text(
                                                    title,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: Colors.white,
                                                    ),
                                                  ),
                                                ),
                                                if (failedCount > 0) ...[
                                                  const SizedBox(width: 8),
                                                  GestureDetector(
                                                    onTap: () {
                                                      for (final m
                                                          in List<ChatMessage>.of(
                                                        _messages,
                                                      )) {
                                                        if (m.senderId ==
                                                                'user' &&
                                                            m.status
                                                                    .toLowerCase() ==
                                                                'failed') {
                                                          _retryFailedMessage(m);
                                                        }
                                                      }
                                                    },
                                                    child: Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                        horizontal: 8,
                                                        vertical: 2.5,
                                                      ),
                                                      decoration: BoxDecoration(
                                                        color: Colors.white
                                                            .withValues(
                                                                alpha: 0.22),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(10),
                                                      ),
                                                      child: const Text(
                                                        'Resend',
                                                        style: TextStyle(
                                                          fontSize: 11.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: Colors.white,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                  if (_disappearType != 0)
                                    Builder(
                                      builder: (context) {
                                        final chrome = _resolveChrome(isDark);
                                        return Center(
                                          child: GestureDetector(
                                            onTap:
                                                _showDisappearingMessagesPicker,
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 12,
                                                vertical: 5,
                                              ),
                                              decoration: BoxDecoration(
                                                color: chrome.barSurfaceColor,
                                                borderRadius:
                                                    BorderRadius.circular(16),
                                                border: Border.all(
                                                  color:
                                                      chrome.glassButtonBorder,
                                                  width: 0.8,
                                                ),
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: Colors.black
                                                        .withValues(alpha: 0.1),
                                                    blurRadius: 6,
                                                    offset: const Offset(0, 2),
                                                  ),
                                                ],
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    CupertinoIcons.timer,
                                                    size: 13,
                                                    color:
                                                        chrome.readableAccent,
                                                  ),
                                                  const SizedBox(width: 5),
                                                  Text(
                                                    'Disappearing messages: ${_disappearingLabels[_disappearType] ?? ''}',
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: chrome
                                                          .headerForeground,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ),

                          if (_isSearchingMessages)
                            Positioned(
                              top: MediaQuery.paddingOf(context).top + 62.0,
                              left: 12,
                              right: 12,
                              child: Visibility.maintain(
                                visible: !_isActionsOverlayVisible,
                                child: _buildInChatSearchBanner(isDark),
                              ),
                            ),

                          // Bottom Input Bar Composer / Selection Action Bar
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Visibility.maintain(
                              visible: !_isActionsOverlayVisible,
                              child: _MeasureSize(
                                onChange: (size) {
                                  if (_composerHeight.value != size.height) {
                                    _composerHeight.value = size.height;
                                  }
                                },
                                child: _isSelectionMode
                                    ? _buildSelectionBottomBar(isDark)
                                    : ((_isBlocked || (liveConv?.isBlocked == true))
                                    ? _buildBlockedBanner(isDark)
                                    : ChatComposer(
                                  inputController: _inputController,
                                  inputFocusNode: _inputFocusNode,
                                  editingMessage: _editingMessage,
                                  replyingMessage: _replyingMessage,
                                  conversation: widget.conversation.copyWith(
                                    disappearType: _disappearType,
                                  ),
                                  chatName: _chatName,
                                  groupMemberNames: _groupMemberNames,
                                  isSending: _isSending,
                                  onCancelEditing: _cancelEditingMessage,
                                  onCancelReply: _cancelReply,
                                  onTypingChanged: _onTypingChanged,
                                  onSendText: _sendMessage,
                                  onSendAttachment: _uploadAndSendAttachment,
                                  onSendSticker: _sendSticker,
                                  onSendGif: _sendGif,
                                  onDisappearingTap: _showDisappearingMessagesPicker,
                                  controller: _composerCtl,
                                )),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ),
      ),
    );
  }
}

typedef _OnWidgetSizeChange = void Function(Size size);

class _MeasureSize extends SingleChildRenderObjectWidget {
  final _OnWidgetSizeChange onChange;

  const _MeasureSize({
    required this.onChange,
    required super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderMeasureSize(onChange);
  }

  @override
  void updateRenderObject(
      BuildContext context, covariant _RenderMeasureSize renderObject) {
    renderObject.onChange = onChange;
  }
}

class _RenderMeasureSize extends RenderProxyBox {
  _OnWidgetSizeChange onChange;
  Size? _oldSize;

  _RenderMeasureSize(this.onChange);

  @override
  void performLayout() {
    super.performLayout();
    final newSize = size;
    if (_oldSize != newSize) {
      _oldSize = newSize;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        onChange(newSize);
      });
    }
  }
}
