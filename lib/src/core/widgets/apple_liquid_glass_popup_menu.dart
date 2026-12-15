import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';
import 'package:securecalc/src/features/chat/domain/services/attachment_cache_service.dart';

enum AppleGlassMenuAlignment { auto, left, right }

class AppleGlassMenuHeader {
  final String title;
  final String? subtitle;
  final String? avatarPath;
  final String? authToken;

  const AppleGlassMenuHeader({
    required this.title,
    this.subtitle,
    this.avatarPath,
    this.authToken,
  });

  Map<String, dynamic> toMap({String? resolvedAvatarPath}) {
    return <String, dynamic>{
      'title': title,
      if (subtitle != null && subtitle!.trim().isNotEmpty)
        'subtitle': subtitle!.trim(),
      if ((resolvedAvatarPath ?? avatarPath)?.trim().isNotEmpty == true)
        'avatarPath': (resolvedAvatarPath ?? avatarPath)!.trim(),
      if (authToken != null && authToken!.trim().isNotEmpty)
        'authToken': authToken!.trim(),
    };
  }
}

class AppleGlassMenuItem {
  final String id;
  final String title;
  final String? subtitle;
  final String sfSymbol;
  final IconData icon;
  final Color? iconColor;
  final bool iconBadge;
  final String? badge;
  final bool isSelected;
  final bool isCheckable;
  final bool isDestructive;
  final bool isEnabled;
  final bool isMuted;
  final bool showChevron;
  final bool dividerBefore;

  const AppleGlassMenuItem({
    required this.id,
    required this.title,
    this.subtitle,
    required this.sfSymbol,
    required this.icon,
    this.iconColor,
    this.iconBadge = false,
    this.badge,
    this.isSelected = false,
    this.isCheckable = false,
    this.isDestructive = false,
    this.isEnabled = true,
    this.isMuted = false,
    this.showChevron = false,
    this.dividerBefore = false,
  });

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'title': title,
      if (subtitle != null && subtitle!.trim().isNotEmpty)
        'subtitle': subtitle!.trim(),
      'sfSymbol': sfSymbol,
      if (iconColor != null) 'iconColor': iconColor!.toARGB32(),
      if (iconBadge) 'iconBadge': true,
      if (badge != null && badge!.trim().isNotEmpty) 'badge': badge!.trim(),
      'isSelected': isSelected,
      'isCheckable': isCheckable,
      'isDestructive': isDestructive,
      'isEnabled': isEnabled,
      'isMuted': isMuted,
      'showChevron': showChevron,
      'dividerBefore': dividerBefore,
    };
  }
}

/// Common reusable Apple Liquid Glass popup menu usable anywhere in the app.
///
/// On iOS (including iOS 26+ `UIGlassEffect`), presents the native UIKit
/// spring-morphing Liquid Glass bubble menu anchored to [anchorKey],
/// [anchorContext], or [anchorRect].
/// On Android and other platforms, renders a matching frosted glass spring
/// popup menu with identical item/header support.
class AppleLiquidGlassPopupMenu {
  static const MethodChannel _channel = MethodChannel(
    'com.shis.securecalc/liquid_glass_popup_menu',
  );

  static Rect? resolveAnchorRect({
    Rect? anchorRect,
    GlobalKey? anchorKey,
    BuildContext? anchorContext,
  }) {
    if (anchorRect != null) return anchorRect;
    final ctx = anchorKey?.currentContext ?? anchorContext;
    if (ctx == null) return null;
    final renderObject = ctx.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      final offset = renderObject.localToGlobal(Offset.zero);
      return offset & renderObject.size;
    }
    return null;
  }

  static Future<String?> show({
    required BuildContext context,
    GlobalKey? anchorKey,
    BuildContext? anchorContext,
    Rect? anchorRect,
    AppleGlassMenuHeader? header,
    required List<AppleGlassMenuItem> items,
    double preferredWidth = 228,
    AppleGlassMenuAlignment alignment = AppleGlassMenuAlignment.auto,
    double? cornerRadius,
    double? rowHeight,
    double? backdropAlpha,
    double? glassTintAlpha,
  }) async {
    if (items.isEmpty && header == null) return null;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screen = MediaQuery.sizeOf(context);
    final resolvedRect = resolveAnchorRect(
          anchorRect: anchorRect,
          anchorKey: anchorKey,
          anchorContext: anchorContext,
        ) ??
        Rect.fromLTWH(screen.width - 60, MediaQuery.paddingOf(context).top + 12, 40, 40);

    String? resolvedAvatar;
    if (header?.avatarPath != null && header!.avatarPath!.trim().isNotEmpty) {
      final raw = header.avatarPath!.trim();
      final url = resolveAvatarUrl(raw) ?? raw;
      resolvedAvatar =
          AttachmentCacheService.instance.resolveLocalPathSync(url) ?? url;
    }

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        final result = await _channel.invokeMethod<String>(
          'showMenu',
          <String, dynamic>{
            'anchorRect': <String, double>{
              'left': resolvedRect.left,
              'top': resolvedRect.top,
              'width': resolvedRect.width,
              'height': resolvedRect.height,
            },
            'isDark': isDark,
            'preferredWidth': preferredWidth,
            'cornerRadius': ?cornerRadius,
            'rowHeight': ?rowHeight,
            'backdropAlpha': ?backdropAlpha,
            'glassTintAlpha': ?glassTintAlpha,
            'alignment': alignment.name,
            if (header != null)
              'header': header.toMap(resolvedAvatarPath: resolvedAvatar),
            'items': items.map((e) => e.toMap()).toList(),
          },
        );
        return result;
      } on MissingPluginException {
        // Fall through to Flutter glass overlay if native plugin unavailable.
      }
    }

    if (!context.mounted) return null;
    return _showFlutterFallbackMenu(
      context: context,
      anchorRect: resolvedRect,
      header: header,
      items: items,
      isDark: isDark,
      preferredWidth: preferredWidth,
      alignment: alignment,
      cornerRadius: cornerRadius,
      backdropAlpha: backdropAlpha,
    );
  }

  static Future<void> dismiss() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        await _channel.invokeMethod<void>('dismissMenu');
      } catch (_) {}
    }
  }

  static Future<String?> _showFlutterFallbackMenu({
    required BuildContext context,
    required Rect anchorRect,
    required AppleGlassMenuHeader? header,
    required List<AppleGlassMenuItem> items,
    required bool isDark,
    required double preferredWidth,
    required AppleGlassMenuAlignment alignment,
    double? cornerRadius,
    double? backdropAlpha,
  }) {
    HapticFeedback.lightImpact();
    return showGeneralDialog<String>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: 'Dismiss menu',
      barrierColor: Colors.black.withValues(
        alpha: backdropAlpha ?? (isDark ? 0.22 : 0.08),
      ),
      transitionDuration: const Duration(milliseconds: 240),
      transitionBuilder: (ctx, animation, _, child) => child,
      pageBuilder: (dialogContext, animation, _) {
        return _FlutterAppleGlassMenuDialog(
          animation: animation,
          anchorRect: anchorRect,
          header: header,
          items: items,
          isDark: isDark,
          preferredWidth: preferredWidth,
          alignment: alignment,
          cornerRadius: cornerRadius ?? 24,
        );
      },
    );
  }
}

class _FlutterAppleGlassMenuDialog extends StatelessWidget {
  final Animation<double> animation;
  final Rect anchorRect;
  final AppleGlassMenuHeader? header;
  final List<AppleGlassMenuItem> items;
  final bool isDark;
  final double preferredWidth;
  final AppleGlassMenuAlignment alignment;
  final double cornerRadius;

  const _FlutterAppleGlassMenuDialog({
    required this.animation,
    required this.anchorRect,
    required this.header,
    required this.items,
    required this.isDark,
    required this.preferredWidth,
    required this.alignment,
    this.cornerRadius = 24,
  });

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screen = media.size;
    final topSafe = media.padding.top + 8;
    final bottomSafe = media.padding.bottom + 16;
    const sideMargin = 14.0;

    final menuWidth = preferredWidth.clamp(190.0, screen.width - sideMargin * 2);
    final hasCheckable = items.any((i) => i.isCheckable || i.isSelected);

    var estHeight = 16.0;
    if (header != null) estHeight += 63.0;
    for (var i = 0; i < items.length; i++) {
      if (i > 0 && items[i].dividerBefore) estHeight += 9.0;
      estHeight += items[i].subtitle != null ? 54.0 : 46.0;
    }
    final maxHeight = (screen.height - topSafe - bottomSafe - 16).clamp(180.0, 520.0);
    final cardHeight = estHeight.clamp(60.0, maxHeight);

    final bool openLeftSide;
    switch (alignment) {
      case AppleGlassMenuAlignment.left:
        openLeftSide = true;
        break;
      case AppleGlassMenuAlignment.right:
        openLeftSide = false;
        break;
      case AppleGlassMenuAlignment.auto:
        openLeftSide = anchorRect.center.dx <= screen.width / 2;
        break;
    }

    double left = openLeftSide
        ? anchorRect.left
        : (anchorRect.right - menuWidth);
    left = left.clamp(sideMargin, screen.width - menuWidth - sideMargin);

    final spaceBelow = (screen.height - bottomSafe) - (anchorRect.top + 4);
    final openBelow = spaceBelow >= cardHeight.clamp(0.0, 220.0) ||
        anchorRect.center.dy < screen.height / 2;

    double top;
    if (openBelow) {
      final preferredTop = anchorRect.height >= 36
          ? anchorRect.top
          : (anchorRect.bottom + 6);
      top = preferredTop.clamp(topSafe, screen.height - bottomSafe - cardHeight);
    } else {
      top = (anchorRect.top - cardHeight - 6).clamp(topSafe, screen.height - bottomSafe - cardHeight);
    }

    final alignX = (((anchorRect.center.dx - left) / menuWidth) * 2 - 1).clamp(-0.9, 0.9);
    final alignY = openBelow ? -0.85 : 0.85;
    final springCurve = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutBack,
      reverseCurve: Curves.easeInCubic,
    );

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: () => Navigator.of(dialogContext(context)).pop(),
            behavior: HitTestBehavior.translucent,
            child: const SizedBox.expand(),
          ),
        ),
        Positioned(
          left: left,
          top: top,
          width: menuWidth,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              final scale = 0.25 + (0.75 * springCurve.value).clamp(0.0, 0.85);
              return FadeTransition(
                opacity: CurvedAnimation(
                  parent: animation,
                  curve: const Interval(0.0, 0.55, curve: Curves.easeOut),
                ),
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment(alignX, alignY),
                  child: child,
                ),
              );
            },
            child: Material(
              color: Colors.transparent,
              child: Container(
                constraints: BoxConstraints(maxHeight: maxHeight),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(cornerRadius),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.16),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(cornerRadius),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(cornerRadius),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: isDark
                              ? [
                                  const Color(0xD928282C),
                                  const Color(0xCC1C1C1F),
                                ]
                              : [
                                  Colors.white.withValues(alpha: 0.92),
                                  const Color(0xFFF4F4F8).withValues(alpha: 0.84),
                                ],
                        ),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.18)
                              : Colors.white.withValues(alpha: 0.85),
                          width: 0.8,
                        ),
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (header != null) ...[
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    IosAvatar(
                                      name: header!.title,
                                      imagePath: header!.avatarPath,
                                      size: 38,
                                      showOnline: false,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            header!.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                              color: AppTheme.primaryText(isDark),
                                            ),
                                          ),
                                          if (header!.subtitle != null &&
                                              header!.subtitle!
                                                  .trim()
                                                  .isNotEmpty) ...[
                                            const SizedBox(height: 1),
                                            Text(
                                              header!.subtitle!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                color:
                                                    AppTheme.secondaryText(isDark),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Divider(
                                height: 1,
                                thickness: 0.6,
                                indent: 16,
                                endIndent: 16,
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.14)
                                    : Colors.black.withValues(alpha: 0.08),
                              ),
                            ],
                            for (var i = 0; i < items.length; i++) ...[
                              if (i > 0 && items[i].dividerBefore)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  child: Divider(
                                    height: 1,
                                    thickness: 0.8,
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.11)
                                        : Colors.black.withValues(alpha: 0.08),
                                  ),
                                ),
                              _FlutterMenuRow(
                                item: items[i],
                                hasCheckableColumn: hasCheckable,
                                isDark: isDark,
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  Navigator.of(context).pop(items[i].id);
                                },
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  BuildContext dialogContext(BuildContext context) => context;
}

class _FlutterMenuRow extends StatelessWidget {
  final AppleGlassMenuItem item;
  final bool hasCheckableColumn;
  final bool isDark;
  final VoidCallback onTap;

  const _FlutterMenuRow({
    required this.item,
    required this.hasCheckableColumn,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fgColor = item.isDestructive
        ? const Color(0xFFFF3B30)
        : AppTheme.primaryText(isDark);

    final isMutedStyle = !item.isEnabled || item.isMuted;

    return Opacity(
      opacity: isMutedStyle ? 0.42 : 1.0,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: item.isEnabled ? onTap : null,
            splashColor: item.isMuted ? Colors.transparent : null,
            highlightColor: item.isMuted ? Colors.transparent : null,
            hoverColor: item.isMuted ? Colors.transparent : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  if (hasCheckableColumn) ...[
                    SizedBox(
                      width: 18,
                      child: item.isSelected
                          ? Icon(
                              CupertinoIcons.checkmark_alt,
                              size: 17,
                              color: fgColor,
                            )
                          : null,
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (item.iconColor != null && item.iconBadge)
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: item.iconColor!.withValues(alpha: isDark ? 0.24 : 0.14),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: item.iconColor!.withValues(alpha: isDark ? 0.34 : 0.22),
                          width: 0.6,
                        ),
                      ),
                      child: Icon(
                        item.icon,
                        size: 18,
                        color: item.iconColor,
                      ),
                    )
                  else
                    Icon(
                      item.icon,
                      size: 19,
                      color: item.iconColor ?? fgColor,
                    ),
                  SizedBox(width: (item.iconColor != null && item.iconBadge) ? 14 : 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: item.isSelected
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: fgColor,
                            letterSpacing: -0.2,
                          ),
                        ),
                        if (item.subtitle != null &&
                            item.subtitle!.trim().isNotEmpty)
                          Text(
                            item.subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.secondaryText(isDark),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (item.badge != null && item.badge!.trim().isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.14)
                            : Colors.black.withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        item.badge!,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.secondaryText(isDark),
                        ),
                      ),
                    ),
                  ],
                  if (item.showChevron) ...[
                    const SizedBox(width: 6),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 13,
                      color: AppTheme.secondaryText(isDark).withValues(alpha: 0.55),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
