import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/utils/app_toast.dart';

import '../../domain/entities/chat_conversation.dart';
import '../../domain/entities/chat_message.dart';
import '../../domain/services/attachment_cache_service.dart';
import '../../domain/services/local_chat_storage.dart';
import '../../domain/services/server_api_service.dart';
import '../../domain/services/server_chat_manager.dart';
import 'chat_bubble.dart';
import 'chat_wallpaper_widget.dart';
import 'ios_liquid_glass_peek_menu.dart';
import 'locked_chat_pin_sheets.dart';
import 'sticker_picker_panel.dart';

/// iOS & Android Liquid Glass peek preview dialog on long-press in chat list.
class ChatPeekPreviewDialog extends StatefulWidget {
  final ChatConversation conversation;
  final VoidCallback onOpenChat;
  final bool isDuressMode;
  final Rect? originRect;
  final BuildContext? hostContext;

  const ChatPeekPreviewDialog({
    super.key,
    required this.conversation,
    required this.onOpenChat,
    this.originRect,
    this.hostContext,
    this.isDuressMode = false,
  });

  @override
  State<ChatPeekPreviewDialog> createState() => _ChatPeekPreviewDialogState();
}

class _ChatPeekPreviewDialogState extends State<ChatPeekPreviewDialog>
    with TickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );
  late final AnimationController _drag = AnimationController.unbounded(
    vsync: this,
  );

  static const _dismissDistance = 110.0;
  static const _spring = SpringDescription(mass: 1, stiffness: 420, damping: 30);

  bool _closing = false;
  bool _pastThreshold = false;

  List<ChatMessage> _last = const []; // newest first

  @override
  void initState() {
    super.initState();
    _enter.animateTo(1.0, curve: Curves.easeOutCubic);
    _loadMessages();
  }

  @override
  void dispose() {
    _enter.dispose();
    _drag.dispose();
    super.dispose();
  }

  Future<void> _loadMessages() async {
    if (widget.isDuressMode) {
      if (mounted) setState(() => _last = const []);
      return;
    }

    final id = widget.conversation.id;
    // 1. Load local cached messages first so preview shows immediately
    final localList = await LocalChatStorage.instance.loadMessages(id);
    if (mounted && localList.isNotEmpty) {
      final tail = localList.length > 14
          ? localList.sublist(localList.length - 14)
          : localList;
      setState(() => _last = tail.reversed.toList());
    }

    // 2. Fetch fresh messages from server for preview WITHOUT calling read API
    try {
      final fresh = await ServerChatManager.instance.loadMessages(id);
      if (!mounted) return;
      if (fresh.isNotEmpty) {
        final tail =
            fresh.length > 14 ? fresh.sublist(fresh.length - 14) : fresh;
        setState(() => _last = tail.reversed.toList());
      }
    } catch (_) {}
  }

  // ---------- Card Drag-to-Dismiss Gestures ----------
  void _onDragUpdate(DragUpdateDetails d) {
    if (_closing) return;
    final v = _drag.value;
    final resist = (v <= 0 && d.delta.dy < 0) ? 0.25 : 1.0;
    _drag.value = (v + d.delta.dy * resist).clamp(-24.0, 600.0);
    final past = _drag.value > _dismissDistance;
    if (past != _pastThreshold) {
      _pastThreshold = past;
      HapticFeedback.selectionClick();
    }
  }

  void _onDragEnd(DragEndDetails d) {
    if (_closing) return;
    final vy = d.velocity.pixelsPerSecond.dy;
    if (_drag.value > _dismissDistance || vy > 800) {
      _dismiss(slide: true);
    } else {
      _drag.animateWith(SpringSimulation(_spring, _drag.value, 0, vy));
    }
  }

  Future<void> _dismiss({bool slide = false}) async {
    if (_closing) return;
    setState(() => _closing = true);
    final h = MediaQuery.sizeOf(context).height;
    if (slide) {
      await _drag.animateTo(
        h * 0.5,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeInCubic,
      );
    } else {
      await _enter.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeIn,
      );
    }
    if (mounted) Navigator.of(context).pop();
  }

  /// Run a menu action after the exit animation so it feels smooth.
  Future<void> _act(FutureOr<void> Function() fn) async {
    await _dismiss();
    await fn();
  }

  bool _isMe(ChatMessage msg) {
    final currentUserIdStr = ServerApiService.instance.currentUserId?.toString();
    return msg.senderId == 'user' ||
        msg.senderId == 'me' ||
        (currentUserIdStr != null && msg.senderId == currentUserIdStr);
  }

  String _formatTime(DateTime date) {
    final local = date.toLocal();
    final hour24 = local.hour;
    final hour = hour24 > 12 ? hour24 - 12 : (hour24 == 0 ? 12 : hour24);
    final min = local.minute.toString().padLeft(2, '0');
    final period = hour24 >= 12 ? 'PM' : 'AM';
    return '$hour:$min $period';
  }

  String _formatDateLabel(DateTime date) {
    final local = date.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final msgDay = DateTime(local.year, local.month, local.day);
    final diff = today.difference(msgDay).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${weekdays[local.weekday - 1]}, ${local.day} ${months[local.month - 1]}';
  }

  bool _isSameDay(DateTime a, DateTime b) {
    final la = a.toLocal();
    final lb = b.toLocal();
    return la.year == lb.year && la.month == lb.month && la.day == lb.day;
  }

  String _resolveRemoteMediaUrl(String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    String cleanPath = path;
    if (path.contains('uploads/')) {
      cleanPath = 'uploads/${path.split('uploads/').last}';
    } else if (path.contains('files/')) {
      cleanPath = 'files/${path.split('files/').last}';
    } else {
      cleanPath = path.split(RegExp(r'[/\\]')).last;
    }
    final normalized = cleanPath.replaceFirst(RegExp(r'^/+'), '');
    final apiBase = ServerApiService.baseUrl.replaceFirst(RegExp(r'/+$'), '');
    final filePath = normalized.startsWith('api/files/')
        ? normalized.substring('api/files/'.length)
        : normalized.startsWith('files/')
            ? normalized.substring('files/'.length)
            : normalized;
    final encodedPath = filePath.split('/').map(Uri.encodeComponent).join('/');
    return '$apiBase/files/$encodedPath';
  }

  Widget _buildImageWidget(ChatMessage msg) {
    final url = msg.mediaUrl ?? '';
    if (url.isEmpty) return const SizedBox.shrink();

    Widget imgWidget;
    if (!url.startsWith('http://') &&
        !url.startsWith('https://') &&
        File(url).existsSync()) {
      imgWidget = Image.file(
        File(url),
        fit: BoxFit.cover,
        width: double.infinity,
        height: 120,
        cacheWidth: 400,
        cacheHeight: 300,
      );
    } else {
      final cached = AttachmentCacheService.instance.resolveLocalPathSync(url);
      if (cached != null && File(cached).existsSync()) {
        imgWidget = Image.file(
          File(cached),
          fit: BoxFit.cover,
          width: double.infinity,
          height: 120,
          cacheWidth: 400,
          cacheHeight: 300,
        );
      } else {
        final remoteUrl = _resolveRemoteMediaUrl(url);
        final token = ServerApiService.instance.authToken;
        imgWidget = Image.network(
          remoteUrl,
          fit: BoxFit.cover,
          width: double.infinity,
          height: 120,
          cacheWidth: 400,
          cacheHeight: 300,
          headers: token != null && token.isNotEmpty
              ? {'Authorization': 'Bearer $token'}
              : null,
          errorBuilder: (context, error, stackTrace) => Container(
            height: 90,
            color: Colors.black12,
            child: const Center(
              child: Icon(
                Icons.broken_image_rounded,
                color: Colors.grey,
                size: 26,
              ),
            ),
          ),
        );
      }
    }

    return ClipRRect(borderRadius: BorderRadius.circular(10), child: imgWidget);
  }

  Widget _previewCard(bool isDark, double w, double h) {
    final conv = widget.conversation;
    return Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.22),
            blurRadius: 32,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(
              color: Colors.white.withValues(alpha: isDark ? 0.16 : 0.78),
              width: 0.8,
            ),
            borderRadius: BorderRadius.circular(26),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Wallpaper and recent messages fill full card behind translucent header
              ChatWallpaperWidget(
                chatId: conv.id,
                isDark: isDark,
                backgroundUrl: conv.backgroundUrl,
              ),
              if (_last.isEmpty)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 48),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: (isDark ? Colors.black : Colors.white)
                            .withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        'No messages yet',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppTheme.secondaryText(isDark),
                        ),
                      ),
                    ),
                  ),
                )
              else
                ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (r) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black],
                    stops: [0.06, 0.20],
                  ).createShader(r),
                  child: ListView.builder(
                    reverse: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(8, 56, 8, 10),
                    itemCount: _last.length,
                    itemBuilder: (_, i) {
                      final m = _last[i];
                      final showTail =
                          i == 0 || _isMe(_last[i - 1]) != _isMe(m);
                      final showDateChip = i == _last.length - 1 ||
                          !_isSameDay(m.timestamp, _last[i + 1].timestamp);

                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (showDateChip)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.black.withValues(alpha: 0.42)
                                      : Colors.white.withValues(alpha: 0.78),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  _formatDateLabel(m.timestamp),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.85)
                                        : Colors.black87,
                                  ),
                                ),
                              ),
                            ),
                          _PeekBubble(
                            msg: m,
                            isMe: _isMe(m),
                            isDark: isDark,
                            showTail: showTail,
                            maxW: w * 0.74,
                            chatId: conv.id,
                            time: _formatTime(m.timestamp),
                            imageBuilder: _buildImageWidget,
                          ),
                        ],
                      );
                    },
                  ),
                ),

              // Frosted header bar floating at top of preview card
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 48,
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xCC222225)
                            : Colors.white.withValues(alpha: 0.80),
                        border: Border(
                          bottom: BorderSide(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.10)
                                : Colors.black.withValues(alpha: 0.08),
                            width: 0.5,
                          ),
                        ),
                      ),
                      child: Center(
                        child: Text(
                          conv.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                            color: AppTheme.primaryText(isDark),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<_MenuItem> _menuItems() {
    final c = widget.conversation;
    final me = ServerApiService.instance.currentUserId;
    final peer = c.peerUserId ?? (c.isGroup ? null : int.tryParse(c.id));
    final canTargetPeer = !c.isGroup && peer != null && peer > 0 && peer != me;

    return [
      _MenuItem(
        'unread',
        c.unreadCount > 0 ? 'Mark as read' : 'Mark as unread',
        c.unreadCount > 0
            ? CupertinoIcons.chat_bubble
            : CupertinoIcons.chat_bubble_text,
        c.unreadCount > 0 ? 'message' : 'message.badge',
        () => _act(() => LocalChatStorage.instance.toggleUnreadConversation(c.id)),
      ),
      _MenuItem(
        'pin',
        c.isPinned ? 'Unpin' : 'Pin',
        c.isPinned ? CupertinoIcons.pin_slash : CupertinoIcons.pin,
        c.isPinned ? 'pin.slash' : 'pin',
        () => _act(() => LocalChatStorage.instance.togglePinConversation(c.id)),
      ),
      _MenuItem(
        'archive',
        c.isArchived ? 'Unarchive' : 'Archive',
        CupertinoIcons.archivebox,
        'archivebox',
        () => _act(
          () => LocalChatStorage.instance.toggleArchiveConversation(c.id),
        ),
      ),
      _MenuItem(
        'mute',
        c.isMuted ? 'Unmute' : 'Mute',
        c.isMuted ? CupertinoIcons.bell : CupertinoIcons.bell_slash,
        c.isMuted ? 'bell' : 'bell.slash',
        () => _act(() => LocalChatStorage.instance.toggleMuteConversation(c.id)),
      ),
      _MenuItem(
        'lock',
        c.isLocked ? 'Unlock chat' : 'Lock chat',
        c.isLocked ? CupertinoIcons.lock_open : CupertinoIcons.lock,
        c.isLocked ? 'lock.open' : 'lock',
        () => _act(() async {
          final id = int.tryParse(c.id);
          if (id == null || id <= 0) return;
          final targetCtx = _dialogContext();
          if (targetCtx == null) return;
          if (c.isLocked) {
            await LockedChatPinFlow.unlockChatWithFlow(
              targetCtx,
              chatId: id,
              chatName: c.name,
            );
          } else {
            await LockedChatPinFlow.lockChatWithFlow(
              targetCtx,
              chatId: id,
              chatName: c.name,
            );
          }
        }),
      ),
      if (canTargetPeer)
        _MenuItem(
          'profile_visibility',
          c.isProfileHidden ? 'Show my profile' : 'Hide my profile',
          c.isProfileHidden ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
          c.isProfileHidden ? 'eye' : 'eye.slash',
          () => _act(() async {
            final hide = !c.isProfileHidden;
            final ok = await ServerChatManager.instance
                .toggleProfileVisibility(c.id, peer, hide);
            if (ok) {
              AppToast.show(
                hide ? 'Profile hidden from user' : 'Profile visible to user',
              );
            }
          }),
        ),
      if (canTargetPeer)
        _MenuItem(
          'block',
          c.isBlocked ? 'Unblock ${c.name}' : 'Block ${c.name}',
          c.isBlocked ? CupertinoIcons.lock_open : CupertinoIcons.nosign,
          c.isBlocked ? 'lock.open' : 'hand.raised.slash',
          () => _act(() => _confirmToggleBlock(peer, c.isBlocked)),
        ),
      _MenuItem(
        'clear',
        'Clear chat',
        CupertinoIcons.minus_circle,
        'minus.circle',
        () => _act(_confirmClear),
      ),
      _MenuItem(
        'delete',
        'Delete chat',
        CupertinoIcons.trash,
        'trash',
        () => _act(_confirmDelete),
        destructive: true,
      ),
    ];
  }

  BuildContext? _dialogContext() {
    if (widget.hostContext != null && widget.hostContext!.mounted) {
      return widget.hostContext!;
    }
    if (mounted) return context;
    return null;
  }

  Future<void> _confirmToggleBlock(int peerUserId, bool currentlyBlocked) async {
    final targetCtx = _dialogContext();
    if (targetCtx == null) return;

    if (currentlyBlocked) {
      final ok = await ServerChatManager.instance.unblockUser(peerUserId);
      AppToast.show(
        ok ? 'User unblocked' : 'Failed to unblock user',
        isError: !ok,
      );
      return;
    }

    final confirm = await showAdaptiveDialog<bool>(
      context: targetCtx,
      builder: (ctx) => AlertDialog.adaptive(
        title: Text('Block ${widget.conversation.name}?'),
        content: const Text(
          'Blocked contacts will no longer be able to call you or send you messages.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Block',
              style: TextStyle(color: Color(0xFFFF453A)),
            ),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    final ok = await ServerChatManager.instance.blockUser(peerUserId);
    AppToast.show(
      ok ? 'User blocked' : 'Failed to block user',
      isError: !ok,
    );
  }

  Future<void> _confirmClear() async {
    final targetCtx = _dialogContext();
    if (targetCtx == null) return;
    final ok = await showAdaptiveDialog<bool>(
      context: targetCtx,
      builder: (ctx) => AlertDialog.adaptive(
        title: const Text('Clear chat?'),
        content: Text(
          'Remove all messages in this chat with ${widget.conversation.name}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Clear',
              style: TextStyle(color: Color(0xFFFF453A)),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;

    final id = int.tryParse(widget.conversation.id);
    if (id != null && id > 0) {
      final cleared = await ServerApiService.instance.clearChatREST(id);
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
    AppToast.show('Chat cleared');
  }

  Future<void> _confirmDelete() async {
    final targetCtx = _dialogContext();
    if (targetCtx == null) return;
    final ok = await showAdaptiveDialog<bool>(
      context: targetCtx,
      builder: (ctx) => AlertDialog.adaptive(
        title: const Text('Delete chat?'),
        content: Text('Delete conversation with ${widget.conversation.name}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Delete',
              style: TextStyle(color: Color(0xFFFF453A)),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final id = int.tryParse(widget.conversation.id);
    if (id != null && id > 0) {
      await ServerApiService.instance.deleteChatREST(id, deleteChat: true);
    }
    await LocalChatStorage.instance.deleteConversation(widget.conversation.id);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final useNativeIosGlass =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

    final items = _menuItems();
    const rowH = 42.0;
    const menuPadV = 6.0;
    const gap = 12.0;
    final fullMenuH = items.length * rowH + menuPadV * 2;

    final topMargin = safe.top + 8.0;
    final bottomMargin = safe.bottom + 10.0;
    final available = math.max(320.0, size.height - topMargin - bottomMargin);

    final previewW = (size.width - 28.0).clamp(280.0, 430.0);
    final leftEdge = (size.width - previewW) / 2;

    final minPreviewH = (available * 0.28).clamp(160.0, 230.0);
    final maxPreviewH = (available * 0.56).clamp(220.0, 440.0);
    final maxMenuBudget = math.max(160.0, available - minPreviewH - gap);
    final menuH = math.min(fullMenuH, maxMenuBudget);
    final needsScroll = fullMenuH > menuH + 0.5;
    final previewH = (available - menuH - gap).clamp(minPreviewH, maxPreviewH);
    final menuW = (size.width * 0.72).clamp(245.0, 295.0);

    final extraSpace = math.max(0.0, available - (previewH + gap + menuH));
    final contentTop = topMargin + (extraSpace * 0.35).clamp(0.0, 120.0);

    // Origin offset relative to preview card's final center
    final originCenter =
        (widget.originRect != null && widget.originRect != Rect.zero)
            ? widget.originRect!.center
            : Offset(size.width / 2, size.height / 2);

    final fromOffset = originCenter -
        Offset(leftEdge + previewW / 2, contentTop + previewH / 2);

    final previewCard = RepaintBoundary(
      child: _previewCard(isDark, previewW, previewH),
    );

    final iosMenuItems = useNativeIosGlass
        ? items
            .map(
              (item) => IosLiquidGlassPeekMenuItem(
                id: item.id,
                title: item.label,
                sfSymbol: item.sfSymbol,
                isDestructive: item.destructive,
              ),
            )
            .toList()
        : const <IosLiquidGlassPeekMenuItem>[];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _dismiss();
      },
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Frosted Backdrop (blur & dim follow enter and drag)
            Positioned.fill(
              child: AnimatedBuilder(
                animation: Listenable.merge([_enter, _drag]),
                builder: (_, _) {
                  final k = _enter.value *
                      (1 - (_drag.value.clamp(0.0, 400.0) / 500.0))
                          .clamp(0.0, 1.0);
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _dismiss,
                    child: ClipRect(
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 22 * k, sigmaY: 22 * k),
                        child: ColoredBox(
                          color: Colors.black.withValues(
                            alpha: (isDark ? 0.44 : 0.28) * k,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            // 2. Preview Card (pops from chat row & supports drag-down-to-dismiss)
            AnimatedBuilder(
              animation: Listenable.merge([_enter, _drag]),
              child: previewCard,
              builder: (_, child) {
                final t = Curves.easeOutBack.transform(_enter.value);
                final d = _drag.value;
                final dragShrink =
                    (d.clamp(0.0, 600.0) / 900.0).clamp(0.0, 0.12);
                final entryScale = lerpDouble(0.35, 1.0, t)!;
                final scale = entryScale * (1 - dragShrink);

                final off = Offset.lerp(fromOffset, Offset.zero, t)! +
                    Offset(0, d);

                return Positioned(
                  top: contentTop,
                  left: leftEdge,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onVerticalDragUpdate: _onDragUpdate,
                    onVerticalDragEnd: _onDragEnd,
                    onTap: widget.onOpenChat,
                    child: Opacity(
                      opacity: (_enter.value *
                              (1 - (d.clamp(0.0, 400.0) / 420.0)))
                          .clamp(0.0, 1.0),
                      child: Transform.translate(
                        offset: off,
                        child: Transform.scale(
                          scale: scale,
                          alignment: Alignment.center,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),

            // 3. Action Menu (all items fit cleanly below card without scrolling)
            AnimatedBuilder(
              animation: Listenable.merge([_enter, _drag]),
              builder: (_, _) {
                final land = Curves.easeOut.transform(
                  ((_enter.value - 0.35) / 0.65).clamp(0.0, 1.0),
                );
                final dragFade = (1 - _drag.value.abs() / 60.0).clamp(0.0, 1.0);
                final m = land * dragFade;
                final menuTop = contentTop + previewH + gap;

                return Positioned(
                  top: menuTop,
                  left: leftEdge,
                  child: IgnorePointer(
                    ignoring: m < 0.85,
                    child: Transform.translate(
                      offset: Offset(
                        0,
                        useNativeIosGlass
                            ? _drag.value * 0.35
                            : _drag.value * 0.35 - (1 - m) * 12,
                      ),
                      child: useNativeIosGlass
                          ? IosLiquidGlassPeekMenu(
                              items: iosMenuItems,
                              width: menuW,
                              height: menuH,
                              rowHeight: rowH,
                              verticalPad: menuPadV,
                              isDark: isDark,
                              needsScroll: needsScroll,
                              dragFade: dragFade,
                              isClosing: _closing,
                              onItemSelected: (selectedId) {
                                for (final item in items) {
                                  if (item.id == selectedId) {
                                    item.onTap();
                                    break;
                                  }
                                }
                              },
                            )
                          : Opacity(
                              opacity: m,
                              child: Transform.scale(
                                scale: 0.92 + 0.08 * m,
                                alignment: Alignment.topLeft,
                                child: _AndroidPeekActionMenu(
                                  items: items,
                                  width: menuW,
                                  height: menuH,
                                  rowHeight: rowH,
                                  verticalPad: menuPadV,
                                  isDark: isDark,
                                  needsScroll: needsScroll,
                                ),
                              ),
                            ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _PeekBubble extends StatelessWidget {
  const _PeekBubble({
    required this.msg,
    required this.isMe,
    required this.isDark,
    required this.showTail,
    required this.maxW,
    required this.chatId,
    required this.time,
    required this.imageBuilder,
  });

  final ChatMessage msg;
  final bool isMe, isDark, showTail;
  final double maxW;
  final String chatId, time;
  final Widget Function(ChatMessage) imageBuilder;

  bool get _isLocation =>
      msg.type == 'location' ||
      msg.type == 'live_location' ||
      msg.msgType == 'location' ||
      msg.msgType == 'live_location' ||
      (msg.content.trim().startsWith('{') &&
          (msg.content.contains('"latitude"') ||
              msg.content.contains('"location_id"')));

  @override
  Widget build(BuildContext context) {
    final color = isMe
        ? AppPreferences.getChatBubbleColor(chatId: chatId)
        : AppTheme.receivedBubble(isDark);
    final fg = isMe ? Colors.white : (isDark ? Colors.white : Colors.black87);
    final fg2 =
        isMe ? Colors.white70 : (isDark ? Colors.white54 : Colors.black45);
    final tail = showTail ? 6.0 : 0.0;

    Widget body;
    if (_isLocation) {
      final live = msg.msgType == 'live_location' ||
          msg.type == 'live_location' ||
          msg.content.contains('"is_live":true') ||
          msg.content.contains('"isLive":true');
      body = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            live ? Icons.sensors_rounded : Icons.location_on_rounded,
            size: 18,
            color: live ? const Color(0xFFFF9500) : const Color(0xFFEA4335),
          ),
          const SizedBox(width: 6),
          Text(
            live ? 'Live location' : 'Location',
            style: TextStyle(fontSize: 14.5, color: fg),
          ),
        ],
      );
    } else if (msg.type.toLowerCase().contains('image') ||
        msg.type.toLowerCase() == 'photo' ||
        (msg.mediaUrl != null &&
            ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic'].any(
              (ext) => msg.mediaUrl!.toLowerCase().contains('.$ext'),
            ))) {
      body = SizedBox(
        width: maxW - 20,
        height: 120,
        child: imageBuilder(msg),
      );
    } else {
      body = EmojiText(
        msg.previewText.isNotEmpty ? msg.previewText : msg.content,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 14.5, height: 1.22, color: fg),
      );
    }

    final statusIcon = msg.isRead || msg.isDelivered
        ? Icons.done_all
        : Icons.done;
    final statusColor = msg.isRead ? const Color(0xFF53BDEB) : fg2;

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: showTail ? 8 : 2,
          left: isMe ? 0 : (showTail ? 0 : 6),
          right: isMe ? (showTail ? 0 : 6) : 0,
        ),
        child: CustomPaint(
          painter: IMessageBubblePainter(
            color: color,
            isOutgoing: isMe,
            showTail: showTail,
          ),
          child: Container(
            constraints: BoxConstraints(maxWidth: maxW),
            padding: EdgeInsets.fromLTRB(
              10 + (isMe ? 0 : tail),
              6,
              10 + (isMe ? tail : 0),
              5,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                body,
                const SizedBox(height: 1),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(time, style: TextStyle(fontSize: 10, color: fg2)),
                    if (isMe) ...[
                      const SizedBox(width: 3),
                      Icon(statusIcon, size: 12, color: statusColor),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuItem {
  const _MenuItem(
    this.id,
    this.label,
    this.icon,
    this.sfSymbol,
    this.onTap, {
    this.destructive = false,
  });
  final String id;
  final String label;
  final IconData icon;
  final String sfSymbol;
  final VoidCallback onTap;
  final bool destructive;
}

class _AndroidPeekActionMenu extends StatefulWidget {
  const _AndroidPeekActionMenu({
    required this.items,
    required this.width,
    required this.height,
    required this.rowHeight,
    required this.verticalPad,
    required this.isDark,
    required this.needsScroll,
  });

  final List<_MenuItem> items;
  final double width;
  final double height;
  final double rowHeight;
  final double verticalPad;
  final bool isDark;
  final bool needsScroll;

  @override
  State<_AndroidPeekActionMenu> createState() => _AndroidPeekActionMenuState();
}

class _AndroidPeekActionMenuState extends State<_AndroidPeekActionMenu> {
  int? _hoveredIndex;
  bool _trackingTouch = false;

  int? _indexAtOffset(Offset localPosition) {
    if (localPosition.dx < 0 || localPosition.dx > widget.width) {
      return null;
    }
    final y = localPosition.dy - widget.verticalPad;
    if (y < 0 || y >= widget.items.length * widget.rowHeight) {
      return null;
    }
    final idx = (y / widget.rowHeight).floor();
    if (idx < 0 || idx >= widget.items.length) return null;
    return idx;
  }

  void _onPointerDown(PointerDownEvent e) {
    if (widget.needsScroll) return;
    _trackingTouch = true;
    final idx = _indexAtOffset(e.localPosition);
    if (idx != _hoveredIndex) {
      setState(() => _hoveredIndex = idx);
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (widget.needsScroll || !_trackingTouch) return;
    final idx = _indexAtOffset(e.localPosition);
    if (idx != _hoveredIndex) {
      setState(() => _hoveredIndex = idx);
      if (idx != null) {
        HapticFeedback.selectionClick();
      }
    }
  }

  void _onPointerUp(PointerUpEvent e) {
    if (widget.needsScroll || !_trackingTouch) return;
    _trackingTouch = false;
    final idx = _indexAtOffset(e.localPosition);
    if (_hoveredIndex != null) {
      setState(() => _hoveredIndex = null);
    }
    if (idx != null && idx < widget.items.length) {
      HapticFeedback.selectionClick();
      widget.items[idx].onTap();
    }
  }

  void _onPointerCancel(PointerCancelEvent e) {
    if (!_trackingTouch) return;
    _trackingTouch = false;
    if (_hoveredIndex != null) {
      setState(() => _hoveredIndex = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(22);

    Widget content = widget.needsScroll
        ? ListView.builder(
            padding: EdgeInsets.symmetric(vertical: widget.verticalPad),
            physics: const ClampingScrollPhysics(),
            itemCount: widget.items.length,
            itemBuilder: (_, index) => _AndroidMenuRow(
              item: widget.items[index],
              rowHeight: widget.rowHeight,
              isDark: widget.isDark,
              enableTap: true,
              externalHighlighted: false,
            ),
          )
        : Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerCancel,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: widget.verticalPad),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(widget.items.length, (index) {
                  return _AndroidMenuRow(
                    item: widget.items[index],
                    rowHeight: widget.rowHeight,
                    isDark: widget.isDark,
                    enableTap: false,
                    externalHighlighted: _hoveredIndex == index,
                  );
                }),
              ),
            ),
          );

    return Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: widget.isDark ? 0.42 : 0.16),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              color: widget.isDark
                  ? const Color(0xEB222226)
                  : Colors.white.withValues(alpha: 0.93),
              border: Border.all(
                color: widget.isDark
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.black.withValues(alpha: 0.08),
                width: 0.8,
              ),
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

class _AndroidMenuRow extends StatefulWidget {
  const _AndroidMenuRow({
    required this.item,
    required this.rowHeight,
    required this.isDark,
    required this.enableTap,
    required this.externalHighlighted,
  });

  final _MenuItem item;
  final double rowHeight;
  final bool isDark;
  final bool enableTap;
  final bool externalHighlighted;

  @override
  State<_AndroidMenuRow> createState() => _AndroidMenuRowState();
}

class _AndroidMenuRowState extends State<_AndroidMenuRow> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.item.destructive
        ? const Color(0xFFFF453A)
        : (widget.isDark ? Colors.white : Colors.black87);
    final highlighted = widget.externalHighlighted || _down;

    final row = AnimatedContainer(
      duration: const Duration(milliseconds: 70),
      height: widget.rowHeight,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: highlighted
            ? (widget.isDark ? Colors.white : Colors.black)
                .withValues(alpha: 0.11)
            : Colors.transparent,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: Center(
              child: Icon(widget.item.icon, size: 19, color: c),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              widget.item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15.5,
                color: c,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );

    if (!widget.enableTap) {
      return row;
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: () {
        HapticFeedback.selectionClick();
        widget.item.onTap();
      },
      child: row,
    );
  }
}
