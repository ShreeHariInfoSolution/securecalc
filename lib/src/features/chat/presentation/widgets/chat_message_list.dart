import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../../core/config/shared_chat_theme.dart';
import '../../../../core/theme/app_theme.dart';
import '../../domain/entities/chat_conversation.dart';
import '../../domain/entities/chat_message.dart';
import '../../domain/services/chat_media_downloader.dart';
import '../../domain/services/server_api_service.dart';
import 'chat_bubble.dart';
import '../../../../core/widgets/typing_dots.dart';
import 'chat_typing_indicator.dart';
import 'swipe_to_reply.dart';

class ChatScrollViewportTracker {
  final Map<State, int> _mounted = <State, int>{};

  /// The mounted row states, keyed to their list index. Used to measure which
  /// row is actually visible at the top of the viewport (rows in the cache
  /// extent are mounted but off-screen).
  Map<State, int> get mounted => Map.unmodifiable(_mounted);

  /// Zero-allocation read-only iteration over mounted entries for scroll listeners.
  Iterable<MapEntry<State, int>> get entries => _mounted.entries;
  bool get isEmpty => _mounted.isEmpty;

  int? get minIndex {
    if (_mounted.isEmpty) return null;
    var minVal = _mounted.values.first;
    for (final v in _mounted.values) {
      if (v < minVal) minVal = v;
    }
    return minVal;
  }

  int? get maxIndex {
    if (_mounted.isEmpty) return null;
    var maxVal = _mounted.values.first;
    for (final v in _mounted.values) {
      if (v > maxVal) maxVal = v;
    }
    return maxVal;
  }

  void setIndex(State state, int index) => _mounted[state] = index;
  void remove(State state) => _mounted.remove(state);
}

class _IndexMountTracker extends StatefulWidget {
  final ChatScrollViewportTracker tracker;
  final int index;
  final Widget child;

  const _IndexMountTracker({
    super.key,
    required this.tracker,
    required this.index,
    required this.child,
  });

  @override
  State<_IndexMountTracker> createState() => _IndexMountTrackerState();
}

class _IndexMountTrackerState extends State<_IndexMountTracker> {
  @override
  void initState() {
    super.initState();
    widget.tracker.setIndex(this, widget.index);
  }

  @override
  void didUpdateWidget(covariant _IndexMountTracker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tracker != widget.tracker) {
      oldWidget.tracker.remove(this);
    }
    widget.tracker.setIndex(this, widget.index);
  }

  @override
  void dispose() {
    widget.tracker.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class ChatMessageList extends StatefulWidget {
  final List<ChatMessage> messages;
  final bool isLoadingMessages;
  final bool isLoadingMore;
  final bool isPeerTyping;
  final bool showJumpToLatest;
  final ValueListenable<bool>? showJumpToLatestListenable;
  final int newMessagesWhileAway;
  final String? historyError;
  final ScrollController scrollController;
  final ChatConversation conversation;
  final Map<int, String> groupMemberNames;
  final String chatName;
  final String chatAvatar;
  final Function(ChatMessage message, Offset pos, Size size, {bool reactionsOnly}) onShowMessageActions;
  final Function(ChatMessage)? onShowMessageInfo;
  final Function(ChatMessage) onBeginReply;
  final ValueChanged<ChatMessage>? onForwardMessage;
  final void Function(ChatMessage, String emoji)? onReactMessage;
  final Future<bool> Function(ChatMessage)? onToggleStarMessage;
  final ValueChanged<ChatMessage>? onDeleteMessage;
  final Function(int)? onTapReply;
  /// Lazily fetches a quoted message (old image etc.) so reply thumbnails
  /// resolve even when the target isn't in the loaded window.
  final Future<ChatMessage?> Function(int replyToId)? onResolveReplyTarget;
  final String? highlightedMessageId;
  final String? searchQuery;
  final Set<String> decryptingMessageIds;
  final VoidCallback onJumpToLatest;
  final VoidCallback onReloadMessages;
  final DateTime? sessionStartTime;
  final int initialUnreadCount;
  final bool isSelectionMode;
  final Set<String> selectedMessageIds;
  final Function(ChatMessage)? onToggleSelectMessage;
  final VoidCallback? onVoiceCallTap;
  final VoidCallback? onVideoCallTap;
  final Function(ChatMessage)? onFailedTap;
  final Function(ChatMessage)? onResendTap;
  final Function(ChatMessage)? onDiscardFailedTap;
  final String? Function(ChatMessage)? failedErrorBuilder;
  final double? topInset;
  final double? bottomInset;
  final String? scrollTargetId;
  final GlobalKey? scrollTargetKey;
  final ChatScrollViewportTracker? scrollViewportTracker;
  final String? hiddenMessageId;
  /// Owned by the chat page. Updated continuously with the date of the
  /// top-most visible message so a WhatsApp-style sticky date chip can follow
  /// the scroll. Null tolerates older screens that don't use the chip.
  final ValueNotifier<DateTime?>? pinnedDate;

  const ChatMessageList({
    super.key,
    required this.messages,
    this.hiddenMessageId,
    required this.isLoadingMessages,
    required this.isLoadingMore,
    required this.isPeerTyping,
    required this.showJumpToLatest,
    this.showJumpToLatestListenable,
    required this.newMessagesWhileAway,
    required this.historyError,
    required this.scrollController,
    required this.conversation,
    required this.groupMemberNames,
    required this.chatName,
    required this.chatAvatar,
    required this.onShowMessageActions,
    this.onShowMessageInfo,
    required this.onBeginReply,
    this.onForwardMessage,
    this.onReactMessage,
    this.onToggleStarMessage,
    this.onDeleteMessage,
    this.onTapReply,
    this.onResolveReplyTarget,
    this.highlightedMessageId,
    this.searchQuery,
    this.decryptingMessageIds = const <String>{},
    required this.onJumpToLatest,
    required this.onReloadMessages,
    this.sessionStartTime,
    this.initialUnreadCount = 0,
    this.isSelectionMode = false,
    this.selectedMessageIds = const <String>{},
    this.onToggleSelectMessage,
    this.onVoiceCallTap,
    this.onVideoCallTap,
    this.onFailedTap,
    this.onResendTap,
    this.onDiscardFailedTap,
    this.failedErrorBuilder,
    this.topInset,
    this.bottomInset,
    this.scrollTargetId,
    this.scrollTargetKey,
    this.scrollViewportTracker,
    this.pinnedDate,
  });

  @override
  State<ChatMessageList> createState() => _ChatMessageListState();
}

class _ChatMessageListState extends State<ChatMessageList> {
  final Set<String> _animateIds = <String>{};
  final Map<String, String> _keyAlias = <String, String>{}; // serverId -> localId

  String _keyOf(ChatMessage m) => _keyAlias[m.id] ?? m.id;

  // Track when we last emitted a pinned date so we don't spam the notifier.
  DateTime? _lastPinnedEmitted;
  double _lastPinnedScrollOffset = -1;
  int _lastPinnedScanMs = 0;
  bool _pinnedDateUpdateScheduled = false;
  List<ChatMessage>? _cachedMessagesRef;
  int _cachedMessagesLen = -1;
  Map<String, ChatMessage> _cachedMessagesById = const <String, ChatMessage>{};
  int _cachedLatestOutgoingIndex = -1;

  void _ensureMessageIndexCache() {
    if (identical(widget.messages, _cachedMessagesRef) &&
        widget.messages.length == _cachedMessagesLen) {
      return;
    }
    _cachedMessagesRef = widget.messages;
    _cachedMessagesLen = widget.messages.length;
    _cachedMessagesById = {
      for (final message in widget.messages) message.id: message,
    };
    var latest = -1;
    for (var i = widget.messages.length - 1; i >= 0; i--) {
      final m = widget.messages[i];
      if (m.senderId == 'user' && !m.isDeleted && !m.isSystemMessage) {
        latest = i;
        break;
      }
    }
    _cachedLatestOutgoingIndex = latest;
  }

  void _onScrollForPinnedDate() {
    if (widget.pinnedDate == null || widget.messages.isEmpty) return;
    if (!widget.scrollController.hasClients) return;
    final offset = widget.scrollController.position.pixels;
    if (_lastPinnedScrollOffset >= 0 &&
        (offset - _lastPinnedScrollOffset).abs() < 24.0) {
      return;
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastPinnedScanMs < 100) return;
    _lastPinnedScanMs = nowMs;
    _schedulePinnedDateUpdate();
  }

  void _schedulePinnedDateUpdate({bool force = false}) {
    if (widget.pinnedDate == null || widget.messages.isEmpty) return;
    if (force) _lastPinnedScrollOffset = -1;
    if (_pinnedDateUpdateScheduled) return;
    _pinnedDateUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pinnedDateUpdateScheduled = false;
      if (mounted) _updatePinnedDate();
    });
  }

  /// Pushes the date of the top-most *visible* message (WhatsApp-style sticky
  /// date) into the owned [ChatMessageList.pinnedDate] notifier. It measures the
  /// rows that actually intersect the viewport instead of trusting the mounted
  /// cache (which includes 400px of off-screen rows), so the header matches the
  /// messages the user is really looking at.
  void _updatePinnedDate() {
    final target = widget.pinnedDate;
    if (target == null || widget.messages.isEmpty) return;
    final tracker = widget.scrollViewportTracker;
    if (tracker == null || tracker.isEmpty) return;

    if (widget.scrollController.hasClients) {
      _lastPinnedScrollOffset = widget.scrollController.position.pixels;
    }

    // Resolve the ListView's viewport render box from any mounted row so we
    // only count rows that are actually on screen (rows in the cache extent are
    // mounted but off-screen and must be ignored).
    BuildContext? anchorCtx;
    for (final entry in tracker.entries) {
      if (entry.key.context.mounted) {
        anchorCtx = entry.key.context;
        break;
      }
    }
    if (anchorCtx == null) return;
    final scrollableState = Scrollable.maybeOf(anchorCtx);
    final scrollableRender = scrollableState?.context.findRenderObject();
    if (scrollableRender is! RenderBox || !scrollableRender.hasSize) return;
    final viewportTopGlobal = scrollableRender.localToGlobal(Offset.zero).dy;
    final viewportHeight = scrollableRender.size.height;

    int? topIndex;
    for (final entry in tracker.entries) {
      final ctx = entry.key.context;
      if (!ctx.mounted) continue;
      final ro = ctx.findRenderObject();
      if (ro is! RenderBox || !ro.hasSize) continue;
      final globalTop = ro.localToGlobal(Offset.zero).dy;
      final globalBottom = globalTop + ro.size.height;
      // Skip rows fully above the visible viewport.
      if (globalBottom <= viewportTopGlobal + 1) continue;
      // Skip rows fully below the visible viewport.
      if (globalTop >= viewportTopGlobal + viewportHeight - 1) continue;
      // Reverse list => smaller index is the older/topmost message.
      final index = entry.value;
      if (topIndex == null || index < topIndex) topIndex = index;
    }

    if (topIndex == null ||
        topIndex < 0 ||
        topIndex >= widget.messages.length) {
      return;
    }
    final date = widget.messages[topIndex].timestamp;
    final prev = _lastPinnedEmitted;
    if (prev == null || !BubbleGrouping.sameLocalDay(prev, date)) {
      _lastPinnedEmitted = date;
      target.value = date;
    }
  }

  @override
  void initState() {
    super.initState();
    widget.scrollController.addListener(_onScrollForPinnedDate);
    _schedulePinnedDateUpdate(force: true);
  }

  @override
  void dispose() {
    widget.scrollController.removeListener(_onScrollForPinnedDate);
    super.dispose();
  }

  bool _isLocalId(String id) =>
      id.startsWith('local_') || id.startsWith('fwd_') || id.startsWith('temp_');

  @override
  void didUpdateWidget(ChatMessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController.removeListener(_onScrollForPinnedDate);
      widget.scrollController.addListener(_onScrollForPinnedDate);
    }
    final oldMsgs = oldWidget.messages, newMsgs = widget.messages;
    final messagesChanged = oldMsgs.length != newMsgs.length ||
        (oldMsgs.isNotEmpty &&
            newMsgs.isNotEmpty &&
            (oldMsgs.first.id != newMsgs.first.id ||
                oldMsgs.last.id != newMsgs.last.id));
    if (messagesChanged ||
        oldWidget.scrollController != widget.scrollController) {
      // New messages / pagination changed the visible range — refresh the date.
      _schedulePinnedDateUpdate(force: true);
    }
    if (oldMsgs.isEmpty || newMsgs.isEmpty) return;

    final oldIds = {for (final m in oldMsgs) m.id};
    final newIds = {for (final m in newMsgs) m.id};
    // local rows that disappeared in this update = candidates for an id swap
    final removedLocals = oldMsgs
        .where((o) => _isLocalId(o.id) && !newIds.contains(o.id))
        .toList();

    for (final m in newMsgs) {
      if (oldIds.contains(m.id)) continue;

      final mClientId = m.clientId?.trim() ?? '';
      var i = -1;
      if (mClientId.isNotEmpty) {
        i = removedLocals.indexWhere(
          (o) =>
              o.senderId == m.senderId &&
              (o.id == mClientId || o.clientId?.trim() == mClientId),
        );
      }
      if (i < 0 && mClientId.isEmpty) {
        i = removedLocals.indexWhere((o) {
          if (o.senderId != m.senderId) return false;
          final oClientId = o.clientId?.trim() ?? '';
          if (oClientId.isNotEmpty && oClientId == m.id) return true;
          return (o.hasMedia && m.hasMedia)
              ? (o.fileName != null &&
                  o.fileName!.isNotEmpty &&
                  o.fileName == m.fileName)
              : (o.content.trim().isNotEmpty &&
                  o.content.trim() == m.content.trim());
        });
      }
      if (i >= 0) {
        final o = removedLocals.removeAt(i);
        _keyAlias[m.id] = _keyAlias[o.id] ?? o.id; // same key, no remount
        continue;
      }
      if (DateTime.now().difference(m.timestamp).inSeconds.abs() < 30) {
        _animateIds.add(m.id);
      }
    }
  }

  bool _isFirstUnreadPeerMessage(int targetIndex) {
    if (widget.initialUnreadCount <= 0 ||
        targetIndex < 0 ||
        targetIndex >= widget.messages.length) {
      return false;
    }
    final target = widget.messages[targetIndex];
    if (target.senderId == 'user' || target.isSystemMessage) return false;

    var peerCount = 0;
    for (int i = widget.messages.length - 1; i >= 0; i--) {
      final m = widget.messages[i];
      if (m.senderId != 'user' && !m.isSystemMessage) {
        peerCount++;
        if (peerCount == widget.initialUnreadCount) {
          return i == targetIndex;
        }
      }
    }
    for (int i = 0; i < widget.messages.length; i++) {
      final m = widget.messages[i];
      if (m.senderId != 'user' && !m.isSystemMessage) return i == targetIndex;
    }
    return false;
  }

  bool _isMediaMessage(ChatMessage msg) {
    if (msg.isDeleted || msg.isCallMessage) return false;
    final type = msg.type.toLowerCase().trim();
    final url = (msg.mediaUrl ?? '').toLowerCase().trim();
    final name = (msg.fileName ?? '').toLowerCase().trim();
    if (type == 'sticker' ||
        ChatMediaDownloader.isGif(type: type, name: name, url: url)) {
      return false;
    }

    final isImage = type.contains('image') ||
        type == 'photo' ||
        ['jpg', 'jpeg', 'png', 'webp', 'heic']
            .any((e) => url.contains('.$e') || name.endsWith('.$e'));
    final isVideo = type.contains('video') ||
        ['mp4', 'mov', 'avi', 'mkv', 'webm', 'm4v']
            .any((e) => url.contains('.$e') || name.endsWith('.$e'));
    return (isImage || isVideo) && url.isNotEmpty;
  }

  bool _hasCaption(ChatMessage msg) {
    final c = msg.content.trim();
    if (c.isEmpty) return false;
    final lower = c.toLowerCase();
    const generic = {
      '[attachment]', 'photo', 'video', 'sent a photo', 'sent a video',
      'sent an attachment', 'voice message', 'gif',
    };
    if (generic.contains(lower)) return false;
    final name = (msg.fileName ?? '').trim().toLowerCase();
    if (lower == name) return false;
    if (name.contains('.') &&
        lower == name.substring(0, name.lastIndexOf('.'))) {
      return false;
    }
    return true;
  }

  /// A message continues the previous album ONLY when both share the same
  /// persisted [bundleId] from a multi-select/forward batch, match sender and
  /// forwarded state, and this item has no individual caption of its own.
  bool _isGroupFollower(int i) {
    if (i <= 0) return false;
    final cur = widget.messages[i];
    final prev = widget.messages[i - 1];

    if (!_isMediaMessage(cur) || !_isMediaMessage(prev)) return false;
    if (cur.senderId != prev.senderId) return false;
    if (cur.isForwarded != prev.isForwarded) return false;

    final curBundle = cur.bundleId?.trim() ?? '';
    final prevBundle = prev.bundleId?.trim() ?? '';
    if (curBundle.isEmpty || curBundle != prevBundle) return false;

    // A message with its own individual caption starts its own bubble.
    if (_hasCaption(cur)) return false;

    return true;
  }

  /// null = normal bubble, empty = already rendered by its leader, else the album.
  List<ChatMessage>? _getGroupedMedia(int i) {
    final cur = widget.messages[i];
    if (!_isMediaMessage(cur)) return null;
    if (_isGroupFollower(i)) return const <ChatMessage>[];

    final grouped = <ChatMessage>[cur];
    var n = i + 1;
    while (n < widget.messages.length && _isGroupFollower(n)) {
      grouped.add(widget.messages[n]);
      n++;
    }
    return grouped.length > 1 ? grouped : null;
  }

  Widget _buildTopLoadingShimmer(bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14.0),
      alignment: Alignment.center,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2.0,
              valueColor: AlwaysStoppedAnimation<Color>(
                isDark ? Colors.white70 : AppTheme.primaryColor,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            'Loading older messages...',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: isDark ? Colors.white70 : AppTheme.subtitleGrey,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyHistory(bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              widget.historyError == null
                  ? Icons.chat_bubble_outline_rounded
                  : Icons.cloud_off_rounded,
              size: 42,
              color: AppTheme.subtitleGrey,
            ),
            const SizedBox(height: 12),
            Text(
              widget.historyError ?? 'No messages yet. Start the conversation.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.white70 : AppTheme.subtitleGrey,
              ),
            ),
            if (widget.historyError != null) ...[
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: widget.onReloadMessages,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Try again'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Adaptive date-pill colors derived from the active chat theme / wallpaper.
    final chatTheme = SharedChatThemes.active.read(widget.conversation.id);
    final datePillBg = TimeHeader.pillBackground(isDark, theme: chatTheme);
    final datePillFg = TimeHeader.pillForeground(isDark, theme: chatTheme);

    if (widget.isLoadingMessages && widget.messages.isEmpty) {
      return Center(
        child: Semantics(
          label: 'Loading messages',
          liveRegion: true,
          child: TweenAnimationBuilder<double>(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            tween: Tween(begin: .8, end: 1),
            builder: (_, scale, child) => Transform.scale(scale: scale, child: child),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: isDark ? AppTheme.darkBubbleOther : AppTheme.lightBubbleOther,
                borderRadius: const BorderRadius.all(Radius.circular(22))
                    .copyWith(bottomLeft: const Radius.circular(5)),
                boxShadow: const [BoxShadow(color: Color(0x18000000), blurRadius: 12, offset: Offset(0, 4))],
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
                child: MediaQuery.disableAnimationsOf(context)
                    ? const Icon(Icons.more_horiz_rounded)
                    : const TypingDots(dotSize: 7),
              ),
            ),
          ),
        ),
      );
    }

    if (widget.messages.isEmpty) {
      return _buildEmptyHistory(isDark);
    }

    _ensureMessageIndexCache();
    final messagesById = _cachedMessagesById;
    final latestOutgoingIndex = _cachedLatestOutgoingIndex;

    final topInset = widget.topInset ?? (MediaQuery.paddingOf(context).top + 68.0);
    final bottomInset = widget.bottomInset ?? (MediaQuery.paddingOf(context).bottom + 58.0);

    return Stack(
      children: [
        GestureDetector(
          onTap: () {
            if (!mounted) return;
            FocusManager.instance.primaryFocus?.unfocus();
          },
          behavior: HitTestBehavior.translucent,
          child: ListenableBuilder(
            listenable: Listenable.merge([
              AppPreferences.chatBubbleColorNotifier,
              AppPreferences.chatWallpaperNotifier,
              SharedChatThemes.active.listen(widget.conversation.id),
            ]),
            builder: (context, _) {
              return ListView.builder(
                controller: widget.scrollController,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                reverse: true,
                addAutomaticKeepAlives: false,
                addRepaintBoundaries: true,
                cacheExtent: 400.0,
                padding: EdgeInsets.fromLTRB(0, topInset, 0, bottomInset),
                itemCount: widget.messages.length +
                    (widget.isPeerTyping ? 1 : 0) +
                    (widget.isLoadingMore ? 1 : 0),
                itemBuilder: (context, index) {
              if (widget.isPeerTyping) {
                if (index == 0) {
                  return RepaintBoundary(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 6, top: 2),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ChatTypingIndicator(
                          key: const ValueKey('bottom_chat_typing_indicator'),
                          chatName: widget.chatName,
                          chatAvatar: widget.chatAvatar,
                        ),
                      ),
                    ),
                  );
                }
              }

              final adjustedIndex = widget.isPeerTyping ? index - 1 : index;

              if (adjustedIndex >= widget.messages.length) {
                return _buildTopLoadingShimmer(isDark);
              }

              final messageIndex = widget.messages.length - 1 - adjustedIndex;
              final msg = widget.messages[messageIndex];
              final msgKey = _keyOf(msg);

              final bool shouldAnimate =
                  !widget.isSelectionMode && _animateIds.contains(msg.id);
              if (shouldAnimate) {
                WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _animateIds.remove(msg.id),
                );
              }

              final groupedImages = _getGroupedMedia(messageIndex);
              if (groupedImages != null && groupedImages.isEmpty) {
                return const SizedBox.shrink();
              }

              final showUnreadBanner = _isFirstUnreadPeerMessage(messageIndex);
              final prevMsg = messageIndex > 0
                  ? widget.messages[messageIndex - 1]
                  : null;
              final showDateHeader = TimeHeader.shouldShow(
                prevMsg?.timestamp,
                msg.timestamp,
              );

              if (msg.isSystemMessage) {
                Widget sysPill = Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 6,
                  ),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.09)
                            : Colors.black.withValues(alpha: 0.055),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        msg.content.trim().isNotEmpty
                            ? msg.content.trim()
                            : 'Group update',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.secondaryText(isDark),
                        ),
                      ),
                    ),
                  ),
                );
                if (widget.scrollTargetId != null &&
                    msg.id == widget.scrollTargetId &&
                    widget.scrollTargetKey != null) {
                  sysPill = KeyedSubtree(
                    key: widget.scrollTargetKey,
                    child: sysPill,
                  );
                }
                return Column(
                  key: ValueKey(msgKey),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showDateHeader)
                      TimeHeader(
                        timestamp: msg.timestamp,
                        pillColor: datePillBg,
                        foregroundColor: datePillFg,
                      ),
                    sysPill,
                  ],
                );
              }

              final previousSender =
                  (prevMsg != null && !prevMsg.isSystemMessage)
                      ? prevMsg.senderId
                      : null;
              final showGroupSender =
                  widget.conversation.isGroup && msg.senderId != previousSender;
              final senderId = msg.senderId == 'user'
                  ? ServerApiService.instance.currentUserId
                  : int.tryParse(msg.senderId);
              final repliedMessage = msg.replyToId == null
                  ? null
                  : messagesById[msg.replyToId.toString()];

              final resolvedReplySender = repliedMessage != null
                  ? (repliedMessage.senderId == 'user'
                      ? 'You'
                      : widget.conversation.isGroup
                          ? (widget.groupMemberNames[
                                  int.tryParse(repliedMessage.senderId)] ??
                              'Member')
                          : widget.chatName)
                  : (msg.replySender != null &&
                          msg.replySender!.trim().isNotEmpty
                      ? msg.replySender
                      : (msg.replyToId != null ? 'Replied message' : null));

              final resolvedReplyText = repliedMessage != null
                  ? (repliedMessage.isDeleted
                      ? 'This message was deleted'
                      : repliedMessage.previewText)
                  : (msg.replyPreview != null &&
                          msg.replyPreview!.trim().isNotEmpty
                      ? msg.replyPreview
                      : (msg.replyToId != null
                          ? 'Tap to view original message'
                          : null));

              final matchesScrollTarget = widget.scrollTargetId != null &&
                  (msg.id == widget.scrollTargetId ||
                      (groupedImages?.any((g) => g.id == widget.scrollTargetId) ??
                          false));

              final matchesHighlight = widget.highlightedMessageId != null &&
                  (msg.id == widget.highlightedMessageId ||
                      (groupedImages?.any(
                              (g) => g.id == widget.highlightedMessageId) ??
                          false));

              final lastIdx = messageIndex + ((groupedImages?.length ?? 1) - 1);
              final groupPos = BubbleGrouping.positionForRange(
                widget.messages,
                messageIndex,
                lastIdx,
              );

              Widget bubbleContent = SwipeToReply(
                key: ValueKey('swipe_$msgKey'),
                enabled: int.tryParse(msg.id) != null,
                isMe: msg.senderId == 'user',
                onReply: () => widget.onBeginReply(msg),
                onInfo: widget.onShowMessageInfo != null
                    ? () => widget.onShowMessageInfo!(msg)
                    : null,
                child: Builder(
                  builder: (bubbleContext) {
                    return GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onDoubleTap: (int.tryParse(msg.id) != null && !widget.isSelectionMode)
                          ? () {
                              HapticFeedback.lightImpact();
                              final box = bubbleContext.findRenderObject() as RenderBox?;
                              final globalPos = box?.localToGlobal(Offset.zero) ?? Offset.zero;
                              final size = box?.size ?? const Size(240, 60);
                              widget.onShowMessageActions(msg, globalPos, size, reactionsOnly: true);
                            }
                          : null,
                      onLongPressStart: int.tryParse(msg.id) != null
                          ? (details) {
                              final box = bubbleContext.findRenderObject() as RenderBox?;
                              final globalPos = box?.localToGlobal(Offset.zero) ?? details.globalPosition;
                              final size = box?.size ?? const Size(240, 60);
                              widget.onShowMessageActions(msg, globalPos, size, reactionsOnly: false);
                            }
                          : null,
                      child: Builder(
                        builder: (_) {
                          final entry = BouncyMessageEntryAnimation(
                            key: ValueKey('anim_$msgKey'),
                            isMe: msg.senderId == 'user',
                            animate: shouldAnimate,
                            child: ChatBubble(
                              key: ValueKey('bubble_$msgKey'),
                              listenTheme: false,
                              id: msg.id,
                              sourceMessage: msg,
                              onReplyToMessage: widget.onBeginReply,
                              onForwardMessage: widget.onForwardMessage,
                              onReactMessage: widget.onReactMessage,
                              onToggleStarMessage: widget.onToggleStarMessage,
                              onDeleteMessage: widget.onDeleteMessage,
                              chatId: widget.conversation.id,
                              message: msg.content,
                              isMe: msg.senderId == 'user',
                              timestamp: msg.timestamp,
                              type: msg.type,
                              mediaUrl: msg.mediaUrl,
                              fileName: msg.fileName,
                              isRead: msg.isRead,
                              isDelivered: msg.isDelivered,
                              status: msg.status,
                              isEdited: msg.isEdited,
                              isDeleted: msg.isDeleted,
                              isSaved: msg.isSaved,
                              isDecrypting:
                              widget.decryptingMessageIds.contains(msg.id),
                              showDeliveryStatus: messageIndex ==
                                  latestOutgoingIndex ||
                                  (groupedImages != null &&
                                      latestOutgoingIndex >= 0 &&
                                      groupedImages.any((g) =>
                                      g.id ==
                                          widget.messages[latestOutgoingIndex]
                                              .id)),
                              showTail: groupPos.showTail,
                              groupPosition: groupPos,
                              groupedImages: groupedImages,
                              senderName: showGroupSender && senderId != null
                                  ? widget.groupMemberNames[senderId] ?? 'Member'
                                  : null,
                              replyToId: msg.replyToId,
                              repliedMessage: repliedMessage,
                              replySender: resolvedReplySender,
                              replyText: resolvedReplyText,
                              onTapReply: widget.onTapReply,
                              onResolveReplyTarget: widget.onResolveReplyTarget,
                              isHighlighted: matchesHighlight,
                              searchQuery: widget.searchQuery,
                              isForwarded: msg.isForwarded,
                              isSelectionMode: widget.isSelectionMode,
                              isSelected:
                              widget.selectedMessageIds.contains(msg.id),
                              onToggleSelect: () =>
                                  widget.onToggleSelectMessage?.call(msg),
                              onShowMessageActions: widget.onShowMessageActions,
                              reactions:
                              msg.reaction == null ? null : [msg.reaction!],
                              msgType: msg.msgType,
                              callId: msg.callId,
                              callType: msg.callType,
                              callStatus: msg.callStatus,
                              callDuration: msg.callDuration,
                              onVoiceCallTap: widget.onVoiceCallTap,
                              onVideoCallTap: widget.onVideoCallTap,
                              onFailedTap: () => widget.onFailedTap?.call(msg),
                              onResendTap: widget.onResendTap != null
                                  ? () => widget.onResendTap!(msg)
                                  : null,
                              onDiscardFailedTap: widget.onDiscardFailedTap != null
                                  ? () => widget.onDiscardFailedTap!(msg)
                                  : null,
                              failedErrorText: widget.failedErrorBuilder?.call(msg),
                            ),
                          );
                          return widget.hiddenMessageId == msg.id
                              ? Opacity(opacity: 0.0, child: entry)
                              : entry;
                        },
                      ),
                    );
                  },
                ),
              );

              if (matchesScrollTarget && widget.scrollTargetKey != null) {
                bubbleContent = KeyedSubtree(
                  key: widget.scrollTargetKey,
                  child: bubbleContent,
                );
              }

              final row = Column(
                key: ValueKey(msgKey),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showUnreadBanner)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF2C2C2E)
                                : const Color(0xFFE5E5EA),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            '${widget.initialUnreadCount} UNREAD MESSAGES',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: AppTheme.secondaryText(isDark),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (showDateHeader)
                    TimeHeader(
                      timestamp: msg.timestamp,
                      pillColor: datePillBg,
                      foregroundColor: datePillFg,
                    ),
                  bubbleContent,
                ],
              );

              return widget.scrollViewportTracker != null
                  ? _IndexMountTracker(
                      key: ValueKey('idx_$msgKey'),
                      tracker: widget.scrollViewportTracker!,
                      index: messageIndex,
                      child: row,
                    )
                  : row;
            },
          );
        },
      ),
    ),
        if (widget.showJumpToLatest)
          _buildJumpToLatestPositioned(context, isDark),
      ],
    );
  }

  Widget _buildJumpToLatestPositioned(BuildContext context, bool isDark) {
    final listenable = widget.showJumpToLatestListenable;
    final button = Positioned(
      right: 14,
      bottom: (widget.bottomInset ?? MediaQuery.paddingOf(context).bottom + 58.0) + 6,
      child: Material(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        elevation: 4,
        shape: const CircleBorder(),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            IconButton(
              onPressed: widget.onJumpToLatest,
              tooltip: 'Jump to latest',
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              color: AppTheme.primaryColor,
            ),
            if (widget.newMessagesWhileAway > 0)
              Positioned(
                right: -2,
                top: -2,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: const BoxDecoration(
                    color: AppTheme.primaryColor,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${widget.newMessagesWhileAway}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    if (listenable == null) return button;

    return ValueListenableBuilder<bool>(
      valueListenable: listenable,
      builder: (context, visible, child) => visible ? child! : const SizedBox.shrink(),
      child: button,
    );
  }
}