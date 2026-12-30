import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../../core/config/shared_chat_theme.dart';
import '../../../../core/widgets/ios_avatar.dart';
import '../../domain/entities/chat_conversation.dart';
import '../../domain/services/attachment_cache_service.dart';
import '../../domain/services/local_chat_storage.dart';
import '../../domain/services/presence_store.dart';
import '../../domain/services/server_api_service.dart';
import 'chat_theme/chat_theme_models.dart';
import 'ios_liquid_glass_chat_header.dart';

class GlassMenuItem {
  final IconData icon;
  final String title;
  final Color? iconColor;
  final VoidCallback onTap;

  GlassMenuItem({
    required this.icon,
    required this.title,
    this.iconColor,
    required this.onTap,
  });
}

void showGlassDropdownMenu({
  required BuildContext context,
  required Offset offset,
  required List<GlassMenuItem> items,
  bool isDark = false,
}) {
  HapticFeedback.lightImpact();
  final screenSize = MediaQuery.of(context).size;
  final top = (offset.dy + 10).clamp(0.0, screenSize.height - 140);
  final right = (screenSize.width - offset.dx - 10).clamp(10.0, screenSize.width - 220);

  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'GlassMenu',
    barrierColor: Colors.black.withValues(alpha: 0.22),
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (dialogContext, anim1, anim2) {
      return Stack(
        children: [
          Positioned(
            top: top,
            right: right,
            child: Material(
              color: Colors.transparent,
              type: MaterialType.transparency,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 25, sigmaY: 25),
                  child: Container(
                    width: 210,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xF21C1C1E)
                          : Colors.white.withValues(alpha: 0.90),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.22)
                            : Colors.black.withValues(alpha: 0.12),
                        width: 0.8,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.28),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(items.length, (index) {
                        final item = items[index];
                        final isLast = index == items.length - 1;
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            InkWell(
                              onTap: () {
                                Navigator.of(dialogContext).pop();
                                item.onTap();
                              },
                              borderRadius: BorderRadius.vertical(
                                top: index == 0 ? const Radius.circular(20) : Radius.zero,
                                bottom: isLast ? const Radius.circular(20) : Radius.zero,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 14,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      item.icon,
                                      size: 20,
                                      color: item.iconColor ??
                                          (isDark ? Colors.white : Colors.black87),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Text(
                                        item.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: isDark ? Colors.white : Colors.black87,
                                          decoration: TextDecoration.none,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (!isLast)
                              Divider(
                                height: 1,
                                thickness: 0.5,
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.12)
                                    : Colors.black.withValues(alpha: 0.08),
                              ),
                          ],
                        );
                      }),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
    transitionBuilder: (context, anim1, anim2, child) {
      return FadeTransition(
        opacity: CurvedAnimation(parent: anim1, curve: Curves.easeOut),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.88, end: 1.0).animate(
            CurvedAnimation(parent: anim1, curve: Curves.easeOutCubic),
          ),
          alignment: Alignment.topRight,
          child: child,
        ),
      );
    },
  );
}

class ChatDetailHeader extends StatelessWidget {
  final ChatConversation conversation;
  final String chatName;
  final String chatAvatar;
  final ValueNotifier<bool> isPeerOnline;
  final ValueNotifier<bool> isPeerTyping;
  final VoidCallback onOpenChatInfo;
  final VoidCallback? onSearchMessages;
  final VoidCallback? onCallTap;
  final VoidCallback? onVoiceCallTap;
  final VoidCallback? onVideoCallTap;
  final bool isBlocked;
  final VoidCallback? onBlockTap;
  final VoidCallback? onUnblockTap;
  final VoidCallback? onOpenMediaGallery;
  final VoidCallback? onOpenChatTheme;
  final VoidCallback? onDisappearingMessages;
  final VoidCallback? onToggleMute;
  final VoidCallback? onClearChat;

  const ChatDetailHeader({
    super.key,
    required this.conversation,
    required this.chatName,
    required this.chatAvatar,
    required this.isPeerOnline,
    required this.isPeerTyping,
    required this.onOpenChatInfo,
    this.onSearchMessages,
    this.onCallTap,
    this.onVoiceCallTap,
    this.onVideoCallTap,
    this.isBlocked = false,
    this.onBlockTap,
    this.onUnblockTap,
    this.onOpenMediaGallery,
    this.onOpenChatTheme,
    this.onDisappearingMessages,
    this.onToggleMute,
    this.onClearChat,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topPadding = MediaQuery.paddingOf(context).top;

    return AnimatedBuilder(
      animation: Listenable.merge([
        AppPreferences.chatWallpaperNotifier,
        AppPreferences.chatBubbleColorNotifier,
        SharedChatThemes.active.listen(conversation.id),
      ]),
      builder: (context, _) => _buildThemed(context, isDark, topPadding),
    );
  }

  Widget _buildThemed(BuildContext context, bool isDark, double topPadding) {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return ValueListenableBuilder<List<ChatConversation>>(
        valueListenable: LocalChatStorage.instance.conversationsNotifier,
        builder: (context, conversations, _) {
          final liveConv = conversations.cast<ChatConversation?>().firstWhere(
                (c) => c?.id == conversation.id,
                orElse: () => null,
              );

          final chrome = ChatThemeChromeColors.resolve(
            chatId: conversation.id,
            backgroundUrl: liveConv?.backgroundUrl ?? conversation.backgroundUrl,
            isDark: isDark,
          );

          final displayChatName =
              (liveConv != null &&
                      liveConv.name.isNotEmpty &&
                      !liveConv.name.startsWith('User #') &&
                      !liveConv.name.startsWith('Chat #'))
                  ? liveConv.name
                  : (chatName.isNotEmpty ? chatName : conversation.name);

          final isGroup = liveConv?.isGroup ?? conversation.isGroup;
          final displayChatAvatar = isGroup
              ? (liveConv != null ? liveConv.avatarUrl : chatAvatar)
              : ((liveConv != null && liveConv.avatarUrl.isNotEmpty)
                    ? liveConv.avatarUrl
                    : (chatAvatar.isNotEmpty
                          ? chatAvatar
                          : conversation.avatarUrl));

          final resolvedAvatar = resolveAvatarUrl(displayChatAvatar);
          final cachedOrResolvedAvatar = resolvedAvatar != null
              ? (AttachmentCacheService.instance
                      .resolveLocalPathSync(resolvedAvatar) ??
                  resolvedAvatar)
              : displayChatAvatar;

          final isCurrentChatLocked =
              (liveConv?.isLocked == true) || conversation.isLocked;

          final unreadOtherChats = isCurrentChatLocked
              ? 0
              : conversations
                  .where((c) => !c.isLocked && c.id != conversation.id)
                  .fold<int>(0, (sum, c) => sum + c.unreadCount);

          final effectiveBlocked = liveConv?.isBlocked ?? isBlocked;
          final effectiveMuted = liveConv?.isMuted ?? conversation.isMuted;

          final menuItems = <IosLiquidGlassChatHeaderMenuItem>[
            if (onSearchMessages != null)
              const IosLiquidGlassChatHeaderMenuItem(
                id: 'search',
                title: 'Search',
                sfSymbol: 'magnifyingglass',
              ),
            IosLiquidGlassChatHeaderMenuItem(
              id: 'info',
              title: conversation.isGroup ? 'Group info' : 'Contact info',
              sfSymbol: 'info.circle',
            ),
            if (onOpenMediaGallery != null)
              const IosLiquidGlassChatHeaderMenuItem(
                id: 'media',
                title: 'Media, links and docs',
                sfSymbol: 'photo.on.rectangle',
              ),
            if (onOpenChatTheme != null)
              const IosLiquidGlassChatHeaderMenuItem(
                id: 'theme',
                title: 'Chat theme',
                sfSymbol: 'paintpalette',
              ),
            // if (onDisappearingMessages != null &&
            //     (!((liveConv?.isGroup ?? conversation.isGroup)) ||
            //         (liveConv?.isGroupAdmin ?? conversation.isGroupAdmin)))
            //   const IosLiquidGlassChatHeaderMenuItem(
            //     id: 'disappearing',
            //     title: 'Disappearing messages',
            //     sfSymbol: 'timer',
            //   ),
            if (onToggleMute != null)
              IosLiquidGlassChatHeaderMenuItem(
                id: 'mute',
                title: effectiveMuted ? 'Unmute' : 'Mute',
                sfSymbol: effectiveMuted ? 'bell' : 'bell.slash',
              ),
            if (!conversation.isGroup &&
                (effectiveBlocked ? onUnblockTap != null : onBlockTap != null))
              IosLiquidGlassChatHeaderMenuItem(
                id: 'block',
                title: effectiveBlocked ? 'Unblock user' : 'Block user',
                sfSymbol: effectiveBlocked ? 'lock.open' : 'hand.raised.slash',
                isDestructive: !effectiveBlocked,
              ),
            if (onClearChat != null)
              const IosLiquidGlassChatHeaderMenuItem(
                id: 'clear_chat',
                title: 'Clear chat',
                sfSymbol: 'minus.circle',
                isDestructive: true,
              ),
          ];

          final showCalls = !conversation.isGroup &&
              (onVoiceCallTap != null ||
                  onVideoCallTap != null ||
                  onCallTap != null);
          final showVideo =
              showCalls && (onVideoCallTap != null || onCallTap != null);
          final showVoice =
              showCalls && (onVoiceCallTap != null || onCallTap != null);

          return ValueListenableBuilder<bool>(
            valueListenable: isPeerTyping,
            builder: (context, typing, _) {
              return ValueListenableBuilder<Map<int, PresenceState>>(
                valueListenable: PresenceStore.instance.presenceNotifier,
                builder: (context, presenceMap, _) {
                  return ValueListenableBuilder<bool>(
                    valueListenable: isPeerOnline,
                    builder: (context, online, _) {
                      final presence =
                          PresenceStore.instance.getPresenceForChat(
                        peerUserId:
                            liveConv?.peerUserId ?? conversation.peerUserId,
                        chatId: liveConv?.id ?? conversation.id,
                        isGroup: liveConv?.isGroup ?? conversation.isGroup,
                      );

                      final bool isOnline = presence != null
                          ? presence.isOnline
                          : (liveConv?.isOnline ?? online);

                      final String statusText;
                      final String statusKind;

                      if (typing) {
                        statusText = 'typing...';
                        statusKind = 'typing';
                      } else if (isOnline) {
                        statusText =
                            presence?.lastSeenText?.trim().isNotEmpty == true
                                ? presence!.lastSeenText!.trim()
                                : 'online';
                        statusKind = 'online';
                      } else {
                        if (presence != null &&
                            presence.formattedLastSeen().isNotEmpty) {
                          statusText = presence.formattedLastSeen();
                        } else {
                          final savedLastSeenAt =
                              liveConv?.lastSeenAt ?? conversation.lastSeenAt;
                          statusText = formatLastSeenTime(savedLastSeenAt);
                        }
                        statusKind = statusText.isEmpty ? 'none' : 'offline';
                      }

                      return IosLiquidGlassChatHeader(
                        chatName: displayChatName,
                        avatarPath: cachedOrResolvedAvatar,
                        authToken: ServerApiService.instance.authToken,
                        statusText: statusText,
                        statusKind: statusKind,
                        unreadCount: unreadOtherChats,
                        isDark: isDark,
                        themeChrome: chrome,
                        showVideoCall: showVideo,
                        showVoiceCall: showVoice,
                        topInset: topPadding,
                        menuItems: menuItems,
                        onBackTap: () {
                          HapticFeedback.lightImpact();
                          Navigator.pop(context);
                        },
                        onVideoCallTap: onVideoCallTap ?? onCallTap,
                        onVoiceCallTap: onVoiceCallTap ?? onCallTap,
                        onMenuAction: (actionId) {
                          switch (actionId) {
                            case 'search':
                              onSearchMessages?.call();
                              break;
                            case 'info':
                              onOpenChatInfo();
                              break;
                            case 'media':
                              onOpenMediaGallery?.call();
                              break;
                            case 'theme':
                              onOpenChatTheme?.call();
                              break;
                            // case 'disappearing':
                            //   onDisappearingMessages?.call();
                            //   break;
                            case 'mute':
                              onToggleMute?.call();
                              break;
                            case 'block':
                              (effectiveBlocked ? onUnblockTap : onBlockTap)
                                  ?.call();
                              break;
                            case 'clear_chat':
                              onClearChat?.call();
                              break;
                          }
                        },
                      );
                    },
                  );
                },
              );
            },
          );
        },
      );
    }

    return ValueListenableBuilder<List<ChatConversation>>(
      valueListenable: LocalChatStorage.instance.conversationsNotifier,
      builder: (context, conversations, _) {
        final liveConv = conversations.cast<ChatConversation?>().firstWhere(
          (c) => c?.id == conversation.id,
          orElse: () => null,
        );

        final displayChatName =
            (liveConv != null &&
                liveConv.name.isNotEmpty &&
                !liveConv.name.startsWith('User #') &&
                !liveConv.name.startsWith('Chat #'))
            ? liveConv.name
            : (chatName.isNotEmpty ? chatName : conversation.name);

        final isGroup = liveConv?.isGroup ?? conversation.isGroup;
        final displayChatAvatar = isGroup
            ? (liveConv != null ? liveConv.avatarUrl : chatAvatar)
            : ((liveConv != null && liveConv.avatarUrl.isNotEmpty)
                  ? liveConv.avatarUrl
                  : (chatAvatar.isNotEmpty
                        ? chatAvatar
                        : conversation.avatarUrl));

        final isCurrentChatLocked =
            (liveConv?.isLocked == true) || conversation.isLocked;

        final unreadTotal = isCurrentChatLocked
            ? 0
            : conversations
                .where((c) => !c.isLocked)
                .fold<int>(0, (sum, c) => sum + c.unreadCount);

        final chrome = ChatThemeChromeColors.resolve(
          chatId: conversation.id,
          backgroundUrl: liveConv?.backgroundUrl ?? conversation.backgroundUrl,
          isDark: isDark,
        );
        final useDark = chrome.useDarkChrome;

        return ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.only(
                top: topPadding + 6,
                bottom: 8,
                left: 10,
                right: 10,
              ),
              decoration: BoxDecoration(
                color: Colors.transparent,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.0, 0.50, 1.0],
                  colors: chrome.androidHeaderGradient,
                ),
                border: Border(
                  bottom: BorderSide(
                    color: chrome.headerBorderColor,
                    width: 0.8,
                  ),
                ),
                boxShadow: [
                  BoxShadow(
                    color: useDark
                        ? Colors.black.withValues(alpha: 0.25)
                        : Colors.black.withValues(alpha: 0.04),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Row(
                children: [
                  // 1. Back Button (<)
                  GlassButton(
                    height: 40,
                    radius: 20,
                    isDark: useDark,
                    tintColor: chrome.glassButtonTint,
                    borderColor: chrome.glassButtonBorder,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      Navigator.pop(context);
                    },
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: unreadTotal > 0 ? 8 : 10,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.chevron_left_rounded,
                            size: 28,
                            color: chrome.headerForeground,
                          ),
                          if (unreadTotal > 0) ...[
                            const SizedBox(width: 2),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: chrome.bubbleColor,
                                shape: BoxShape.circle,
                              ),
                              child: Text(
                                '$unreadTotal',
                                style: TextStyle(
                                  color: chrome.bubbleForeground,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),

                  // 2. Avatar Profile Pic + Name + Online/Offline Status (Clickable)
                  Expanded(
                    child: GestureDetector(
                      onTap: onOpenChatInfo,
                      behavior: HitTestBehavior.opaque,
                      child: Row(
                        children: [
                          ValueListenableBuilder<Map<int, PresenceState>>(
                            valueListenable: PresenceStore.instance.presenceNotifier,
                            builder: (context, presenceMap, _) {
                              return ValueListenableBuilder<bool>(
                                valueListenable: isPeerOnline,
                                builder: (context, online, _) {
                                  final peerId = isGroup
                                      ? null
                                      : (liveConv?.peerUserId ??
                                          conversation.peerUserId ??
                                          int.tryParse(conversation.id));
                                  final presence = isGroup
                                      ? null
                                      : PresenceStore.instance.getPresence(peerId);
                                  final isOnline = isGroup
                                      ? false
                                      : (presence != null
                                          ? presence.isOnline
                                          : (liveConv?.isOnline ?? online));

                                  return IosAvatar(
                                    name: displayChatName,
                                    imagePath: displayChatAvatar,
                                    isOnline: isOnline,
                                    size: 42,
                                    showOnline: !isGroup,
                                    isGroup: isGroup,
                                  );
                                },
                              );
                            },
                          ),

                          const SizedBox(width: 10),

                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  displayChatName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    height: 1.15,
                                    fontWeight: FontWeight.w700,
                                    color: chrome.headerForeground,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                ValueListenableBuilder<bool>(
                                  valueListenable: isPeerTyping,
                                  builder: (context, typing, _) {
                                    return ValueListenableBuilder<Map<int, PresenceState>>(
                                      valueListenable: PresenceStore.instance.presenceNotifier,
                                      builder: (context, presenceMap, _) {
                                        return ValueListenableBuilder<bool>(
                                          valueListenable: isPeerOnline,
                                          builder: (context, online, _) {
                                            final presence = PresenceStore.instance.getPresenceForChat(
                                              peerUserId: liveConv?.peerUserId ?? conversation.peerUserId,
                                              chatId: liveConv?.id ?? conversation.id,
                                              isGroup: liveConv?.isGroup ?? conversation.isGroup,
                                            );

                                            final String statusText;
                                            final Color textColor;
                                            final Color dotColor;

                                            final isOnline = presence != null ? presence.isOnline : (liveConv?.isOnline ?? online);

                                            if (typing) {
                                              statusText = 'typing...';
                                              textColor = chrome.readableAccent;
                                              dotColor = chrome.readableAccent;
                                            } else if (isOnline) {
                                              statusText = presence?.lastSeenText?.trim().isNotEmpty == true
                                                  ? presence!.lastSeenText!.trim()
                                                  : 'online';
                                              textColor = const Color(0xFF34C759);
                                              dotColor = const Color(0xFF34C759);
                                            } else {
                                              if (presence != null && presence.formattedLastSeen().isNotEmpty) {
                                                statusText = presence.formattedLastSeen();
                                              } else {
                                                final savedLastSeenAt = liveConv?.lastSeenAt ?? conversation.lastSeenAt;
                                                statusText = formatLastSeenTime(savedLastSeenAt);
                                              }
                                              textColor = chrome.headerSecondaryForeground;
                                              dotColor = useDark
                                                  ? Colors.grey.shade400
                                                  : Colors.grey.shade600;
                                            }

                                            return Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Container(
                                                  width: 7,
                                                  height: 7,
                                                  decoration: BoxDecoration(
                                                    color: dotColor,
                                                    shape: BoxShape.circle,
                                                  ),
                                                ),
                                                const SizedBox(width: 5),
                                                Expanded(
                                                  child: AutoScrollingText(
                                                    text: statusText,
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w600,
                                                      color: textColor,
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
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(width: 6),

                  // 3. Right Action Buttons: Call Dropdown Button + Details Dropdown Button
                  if (!conversation.isGroup &&
                      (onVoiceCallTap != null || onVideoCallTap != null || onCallTap != null)) ...[
                    Builder(
                      builder: (btnContext) {
                        return GlassButton(
                          width: 38,
                          height: 38,
                          radius: 19,
                          isDark: useDark,
                          tintColor: chrome.glassButtonTint,
                          borderColor: chrome.glassButtonBorder,
                          onTap: () {
                            final box = btnContext.findRenderObject() as RenderBox?;
                            final pos = box?.localToGlobal(Offset.zero) ?? const Offset(200, 100);
                            final size = box?.size ?? const Size(38, 38);
                            showGlassDropdownMenu(
                              context: context,
                              offset: Offset(pos.dx + size.width / 2, pos.dy + size.height),
                              isDark: useDark,
                              items: [
                                GlassMenuItem(
                                  icon: CupertinoIcons.phone_fill,
                                  title: 'Voice Call',
                                  iconColor: const Color(0xFF34C759),
                                  onTap: () => (onVoiceCallTap ?? onCallTap)?.call(),
                                ),
                                GlassMenuItem(
                                  icon: CupertinoIcons.videocam_fill,
                                  title: 'Video Call',
                                  iconColor: chrome.readableAccent,
                                  onTap: () => onVideoCallTap?.call(),
                                ),
                              ],
                            );
                          },
                          child: Center(
                            child: Icon(
                              CupertinoIcons.phone_fill,
                              size: 18,
                              color: chrome.headerForeground,
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 6),
                  ],

                  Builder(
                    builder: (btnContext) {
                      return GlassButton(
                        width: 38,
                        height: 38,
                        radius: 19,
                        isDark: useDark,
                        tintColor: chrome.glassButtonTint,
                        borderColor: chrome.glassButtonBorder,
                        onTap: () {
                          final box = btnContext.findRenderObject() as RenderBox?;
                          final pos = box?.localToGlobal(Offset.zero) ?? const Offset(300, 100);
                          final size = box?.size ?? const Size(38, 38);
                          showGlassDropdownMenu(
                            context: context,
                            offset: Offset(pos.dx + size.width / 2, pos.dy + size.height),
                            isDark: useDark,
                            items: [
                              if (onSearchMessages != null)
                                GlassMenuItem(
                                  icon: CupertinoIcons.search,
                                  title: 'Search Messages',
                                  onTap: () => onSearchMessages?.call(),
                                ),
                              GlassMenuItem(
                                icon: CupertinoIcons.info,
                                title: 'Chat Details',
                                onTap: () => onOpenChatInfo(),
                              ),
                              if (onOpenChatTheme != null)
                                GlassMenuItem(
                                  icon: CupertinoIcons.paintbrush_fill,
                                  title: 'Chat Theme',
                                  iconColor: chrome.readableAccent,
                                  onTap: () => onOpenChatTheme?.call(),
                                ),
                              if (!conversation.isGroup)
                                GlassMenuItem(
                                  icon: (liveConv?.isBlocked ?? isBlocked)
                                      ? CupertinoIcons.lock_open
                                      : CupertinoIcons.slash_circle,
                                  title: (liveConv?.isBlocked ?? isBlocked)
                                      ? 'Unblock User'
                                      : 'Block User',
                                  iconColor: (liveConv?.isBlocked ?? isBlocked)
                                      ? chrome.readableAccent
                                      : const Color(0xFFFF3B30),
                                  onTap: () => ((liveConv?.isBlocked ?? isBlocked)
                                          ? onUnblockTap
                                          : onBlockTap)
                                      ?.call(),
                                ),
                              if (onClearChat != null)
                                GlassMenuItem(
                                  icon: CupertinoIcons.minus_circle,
                                  title: 'Clear Chat',
                                  iconColor: const Color(0xFFFF3B30),
                                  onTap: () => onClearChat?.call(),
                                ),
                            ],
                          );
                        },
                        child: Center(
                          child: Icon(
                            CupertinoIcons.ellipsis,
                            size: 19,
                            color: chrome.headerForeground,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class GlassSurface extends StatelessWidget {
  final double radius;
  final Widget? child;
  final bool isDark;
  final Color? tintColor;
  final Color? borderColor;

  const GlassSurface({
    super.key,
    required this.radius,
    this.child,
    this.isDark = false,
    this.tintColor,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          decoration: BoxDecoration(
            color: tintColor ??
                (isDark
                    ? Colors.white.withValues(alpha: 0.12)
                    : Colors.white.withValues(alpha: 0.62)),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: borderColor ??
                  (isDark
                      ? Colors.white.withValues(alpha: 0.22)
                      : Colors.white.withValues(alpha: 0.85)),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: isDark
                    ? Colors.black.withValues(alpha: 0.25)
                    : Colors.black.withValues(alpha: 0.06),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

class GlassButton extends StatelessWidget {
  final double? width;
  final double? height;
  final double radius;
  final Widget child;
  final bool isDark;
  final Color? tintColor;
  final Color? borderColor;
  final VoidCallback? onTap;

  const GlassButton({
    super.key,
    this.width,
    this.height,
    required this.radius,
    required this.child,
    this.isDark = false,
    this.tintColor,
    this.borderColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: width,
        height: height,
        child: GlassSurface(
          radius: radius,
          isDark: isDark,
          tintColor: tintColor,
          borderColor: borderColor,
          child: child,
        ),
      ),
    );
  }
}

/// A widget that automatically scrolls text horizontally if it overflows its constrained width.
class AutoScrollingText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final Duration pauseDuration;

  const AutoScrollingText({
    super.key,
    required this.text,
    required this.style,
    this.pauseDuration = const Duration(milliseconds: 1500),
  });

  @override
  State<AutoScrollingText> createState() => _AutoScrollingTextState();
}

class _AutoScrollingTextState extends State<AutoScrollingText> {
  final ScrollController _scrollController = ScrollController();
  bool _isLooping = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _startScrollLoop());
  }

  @override
  void didUpdateWidget(covariant AutoScrollingText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _resetAndScroll();
    }
  }

  void _resetAndScroll() {
    if (_disposed) return;
    _isLooping = false;
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0.0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _startScrollLoop());
  }

  Future<void> _startScrollLoop() async {
    if (_disposed || _isLooping || !mounted) return;
    _isLooping = true;

    while (mounted && !_disposed) {
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted || _disposed || !_scrollController.hasClients) break;

      final maxScroll = _scrollController.position.maxScrollExtent;
      if (maxScroll <= 0) {
        _isLooping = false;
        return;
      }

      // 1. Initial pause at the start
      await Future.delayed(widget.pauseDuration);
      if (!mounted || _disposed || !_scrollController.hasClients) break;

      // 2. Smoothly scroll to the end
      final duration = Duration(
        milliseconds: (maxScroll * 40).clamp(1500, 8000).toInt(),
      );
      await _scrollController.animateTo(
        maxScroll,
        duration: duration,
        curve: Curves.easeInOut,
      );
      if (!mounted || _disposed || !_scrollController.hasClients) break;

      // 3. Pause at the end
      await Future.delayed(widget.pauseDuration);
      if (!mounted || _disposed || !_scrollController.hasClients) break;

      // 4. Smoothly scroll back to the start
      await _scrollController.animateTo(
        0.0,
        duration: duration,
        curve: Curves.easeInOut,
      );
    }

    _isLooping = false;
  }

  @override
  void dispose() {
    _disposed = true;
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _scrollController,
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Text(
        widget.text,
        style: widget.style,
        maxLines: 1,
        softWrap: false,
      ),
    );
  }
}
