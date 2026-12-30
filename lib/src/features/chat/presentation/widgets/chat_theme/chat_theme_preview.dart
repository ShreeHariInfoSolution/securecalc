import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../../../core/theme/app_theme.dart';
import '../../../../../core/widgets/ios_avatar.dart';
import '../bubble/bubble_grouping.dart';
import '../bubble/bubble_surface.dart';
import 'chat_theme_models.dart';

/// Live interactive chat preview rendered over the selected wallpaper and
/// tinted in real time by [bubbleColor].
class ChatThemeLivePreview extends StatelessWidget {
  final String chatName;
  final String? avatarPath;
  final Color bubbleColor;
  final String wallpaperType;
  final bool isDark;
  final bool isIos;
  final double bottomClearance;
  final double topClearance;

  const ChatThemeLivePreview({
    super.key,
    required this.chatName,
    this.avatarPath,
    required this.bubbleColor,
    this.wallpaperType = 'default',
    required this.isDark,
    required this.isIos,
    required this.bottomClearance,
    required this.topClearance,
  });

  @override
  Widget build(BuildContext context) {
    final chrome = ChatThemeChromeColors.resolve(
      wallpaperTypeOverride: wallpaperType,
      bubbleColorOverride: bubbleColor,
      isDark: isDark,
    );
    final outgoingFg = chrome.bubbleForeground;
    final incomingBg = AppTheme.receivedBubble(isDark);
    final incomingFg = isDark ? Colors.white : const Color(0xFF111114);
    final incomingMuted = isDark ? Colors.white60 : Colors.black54;
    final outgoingMuted = outgoingFg.withValues(alpha: 0.78);

    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availableH =
              (constraints.maxHeight - topClearance - bottomClearance)
                  .clamp(0.0, double.infinity);
          final compact = availableH < 280;
          final showComposer = availableH >= 240;
          final showHeader = availableH >= 195;

          return Padding(
            padding: EdgeInsets.fromLTRB(
              14,
              topClearance + 6,
              14,
              bottomClearance + 10,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (showHeader)
                  isIos
                      ? _IosPreviewHeader(
                          chatName: chatName,
                          avatarPath: avatarPath,
                          chrome: chrome,
                        )
                      : _AndroidPreviewHeader(
                          chatName: chatName,
                          avatarPath: avatarPath,
                          chrome: chrome,
                        )
                else
                  const SizedBox.shrink(),

                Flexible(
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    reverse: true,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!compact) ...[
                          _DatePill(chrome: chrome, isIos: isIos),
                          const SizedBox(height: 10),
                        ],
                        // Incoming message
                        Align(
                          alignment: Alignment.centerLeft,
                          child: BubbleSurface(
                            isOutgoing: false,
                            showTail: true,
                            position: BubbleGroupPosition.single,
                            color: incomingBg,
                            constraints: BoxConstraints(
                              maxWidth: constraints.maxWidth * 0.74,
                            ),
                            padding: const EdgeInsets.fromLTRB(13, 8, 13, 7),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'This theme & color look super clean!',
                                  style: TextStyle(
                                    fontSize: compact ? 13 : 14,
                                    height: 1.25,
                                    color: incomingFg,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '10:42 AM',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: incomingMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(height: compact ? 6 : 8),
                        // Outgoing first grouped bubble (no tail)
                        if (!compact) ...[
                          Align(
                            alignment: Alignment.centerRight,
                            child: BubbleSurface(
                              isOutgoing: true,
                              showTail: false,
                              position: BubbleGroupPosition.first,
                              color: bubbleColor,
                              constraints: BoxConstraints(
                                maxWidth: constraints.maxWidth * 0.74,
                              ),
                              padding: const EdgeInsets.fromLTRB(13, 8, 13, 7),
                              child: Text(
                                'Picked a fresh color for this chat',
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.25,
                                  color: outgoingFg,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                        ],
                        // Outgoing last grouped bubble (with tail & ticks)
                        Align(
                          alignment: Alignment.centerRight,
                          child: BubbleSurface(
                            isOutgoing: true,
                            showTail: true,
                            position: compact
                                ? BubbleGroupPosition.single
                                : BubbleGroupPosition.last,
                            color: bubbleColor,
                            constraints: BoxConstraints(
                              maxWidth: constraints.maxWidth * 0.74,
                            ),
                            padding: const EdgeInsets.fromLTRB(13, 8, 13, 7),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Flexible(
                                  child: Text(
                                    'End-to-end encrypted 🔐',
                                    style: TextStyle(
                                      fontSize: compact ? 13 : 14,
                                      height: 1.25,
                                      color: outgoingFg,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '10:43 AM',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: outgoingMuted,
                                      ),
                                    ),
                                    const SizedBox(width: 3),
                                    const Icon(
                                      Icons.done_all_rounded,
                                      size: 13.5,
                                      color: Color(0xFF53BDEB),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                if (showComposer) ...[
                  const SizedBox(height: 8),
                  isIos
                      ? _IosPreviewComposer(chrome: chrome)
                      : _AndroidPreviewComposer(chrome: chrome),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _DatePill extends StatelessWidget {
  final ChatThemeChromeColors chrome;
  final bool isIos;

  const _DatePill({required this.chrome, required this.isIos});

  @override
  Widget build(BuildContext context) {
    final useDark = chrome.useDarkChrome;
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: chrome.barSurfaceColor,
        borderRadius: BorderRadius.circular(14),
        border: isIos
            ? Border.all(
                color: chrome.glassButtonBorder,
                width: 0.6,
              )
            : null,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Text(
        'Today',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: useDark ? Colors.white.withValues(alpha: 0.88) : Colors.black87,
        ),
      ),
    );

    if (!isIos) return pill;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: pill,
      ),
    );
  }
}

class _IosPreviewHeader extends StatelessWidget {
  final String chatName;
  final String? avatarPath;
  final ChatThemeChromeColors chrome;

  const _IosPreviewHeader({
    required this.chatName,
    this.avatarPath,
    required this.chrome,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                chrome.iosHeaderGlassTint.withValues(alpha: 0.80),
                chrome.iosHeaderGlassTint.withValues(alpha: 0.62),
              ],
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: chrome.glassButtonBorder,
              width: 0.8,
            ),
          ),
          child: Row(
            children: [
              IosAvatar(
                name: chatName,
                imagePath: avatarPath,
                size: 32,
                showOnline: true,
                isOnline: true,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      chatName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: chrome.headerForeground,
                      ),
                    ),
                    const Text(
                      'online',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.onlineGreen,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                CupertinoIcons.video_camera_solid,
                size: 18,
                color: chrome.headerSecondaryForeground,
              ),
              const SizedBox(width: 12),
              Icon(
                CupertinoIcons.phone_fill,
                size: 16,
                color: chrome.headerSecondaryForeground,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AndroidPreviewHeader extends StatelessWidget {
  final String chatName;
  final String? avatarPath;
  final ChatThemeChromeColors chrome;

  const _AndroidPreviewHeader({
    required this.chatName,
    this.avatarPath,
    required this.chrome,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                chrome.androidHeaderGradient.first,
                chrome.androidHeaderGradient[1],
              ],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: chrome.headerBorderColor,
              width: 0.7,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            children: [
              IosAvatar(
                name: chatName,
                imagePath: avatarPath,
                size: 32,
                showOnline: true,
                isOnline: true,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      chatName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: chrome.headerForeground,
                      ),
                    ),
                    Text(
                      'Online',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: chrome.useDarkChrome
                            ? Colors.greenAccent
                            : Colors.green.shade700,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.videocam_rounded,
                size: 18,
                color: chrome.headerSecondaryForeground,
              ),
              const SizedBox(width: 12),
              Icon(
                Icons.call_rounded,
                size: 17,
                color: chrome.headerSecondaryForeground,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IosPreviewComposer extends StatelessWidget {
  final ChatThemeChromeColors chrome;

  const _IosPreviewComposer({required this.chrome});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        ClipOval(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: chrome.iosComposerGlassTint.withValues(alpha: 0.78),
                border: Border.all(
                  color: chrome.glassButtonBorder,
                  width: 0.7,
                ),
              ),
              child: Icon(
                CupertinoIcons.plus,
                size: 17,
                color: chrome.composerForeground,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: chrome.iosComposerGlassTint.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: chrome.glassButtonBorder,
                    width: 0.7,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Message',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: chrome.composerHintForeground,
                        ),
                      ),
                    ),
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: chrome.bubbleColor,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        CupertinoIcons.arrow_up,
                        size: 14,
                        color: chrome.bubbleForeground,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AndroidPreviewComposer extends StatelessWidget {
  final ChatThemeChromeColors chrome;

  const _AndroidPreviewComposer({required this.chrome});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: chrome.composerPillGradient,
                  ),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: chrome.glassButtonBorder,
                    width: 0.7,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.emoji_emotions_outlined,
                      size: 18,
                      color: chrome.composerSecondaryForeground,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Type a message...',
                        style: TextStyle(
                          fontSize: 13,
                          color: chrome.composerHintForeground,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.attach_file_rounded,
                      size: 18,
                      color: chrome.composerSecondaryForeground,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [chrome.sendGradientTop, chrome.bubbleColor],
            ),
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.send_rounded,
            size: 18,
            color: chrome.bubbleForeground,
          ),
        ),
      ],
    );
  }
}
