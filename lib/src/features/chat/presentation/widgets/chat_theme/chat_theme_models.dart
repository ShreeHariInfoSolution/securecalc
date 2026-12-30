import 'package:flutter/material.dart';

import '../../../../../core/config/app_preferences.dart';
import '../../../../../core/theme/app_theme.dart';

enum ChatThemeTab {
  themes,
  bubbleColor,
}

@immutable
class ChatThemePreset {
  final String id;
  final String title;
  final String subtitle;
  final Color recommendedBubbleColor;
  final double recommendedDim;

  const ChatThemePreset({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.recommendedBubbleColor,
    this.recommendedDim = 0.15,
  });
}

@immutable
class ChatBubbleColorOption {
  final String name;
  final Color color;

  const ChatBubbleColorOption({
    required this.name,
    required this.color,
  });
}

/// Resolved adaptive colors for the chat screen's top profile blur bar,
/// floating pills, bottom composer, and frosted glass scrims based on the
/// active wallpaper theme and bubble color selection.
@immutable
class ChatThemeChromeColors {
  final Color bubbleColor;
  final Color bubbleForeground;
  final Color readableAccent;
  final Color sendGradientTop;
  final String wallpaperType;
  final bool hasThemedBackdrop;
  final bool useDarkChrome;
  final Color backdropTopColor;
  final Color backdropBottomColor;

  // Top bar & iOS Liquid Glass header
  final List<Color> iosHeaderScrimColors;
  final List<Color> androidHeaderGradient;
  final Color headerBorderColor;
  final Color headerForeground;
  final Color headerSecondaryForeground;
  final Color glassButtonTint;
  final Color glassButtonBorder;
  final Color iosHeaderGlassTint;
  final Color iosOverlayCardTint;

  // Bottom composer & iOS Liquid Glass composer
  final List<Color> composerPillGradient;
  final List<Color> composerRimColors;
  final List<Color> composerBottomFadeColors;
  final List<Color> composerPlusGradient;
  final Color composerForeground;
  final Color composerSecondaryForeground;
  final Color composerHintForeground;
  final Color iosComposerGlassTint;
  final Color barSurfaceColor;

  const ChatThemeChromeColors({
    required this.bubbleColor,
    required this.bubbleForeground,
    required this.readableAccent,
    required this.sendGradientTop,
    required this.wallpaperType,
    required this.hasThemedBackdrop,
    required this.useDarkChrome,
    required this.backdropTopColor,
    required this.backdropBottomColor,
    required this.iosHeaderScrimColors,
    required this.androidHeaderGradient,
    required this.headerBorderColor,
    required this.headerForeground,
    required this.headerSecondaryForeground,
    required this.glassButtonTint,
    required this.glassButtonBorder,
    required this.iosHeaderGlassTint,
    required this.iosOverlayCardTint,
    required this.composerPillGradient,
    required this.composerRimColors,
    required this.composerBottomFadeColors,
    required this.composerPlusGradient,
    required this.composerForeground,
    required this.composerSecondaryForeground,
    required this.composerHintForeground,
    required this.iosComposerGlassTint,
    required this.barSurfaceColor,
  });

  factory ChatThemeChromeColors.resolve({
    String? chatId,
    String? backgroundUrl,
    required bool isDark,
    String? wallpaperTypeOverride,
    Color? bubbleColorOverride,
  }) {
    final bubbleColor = bubbleColorOverride ??
        AppPreferences.getChatBubbleColor(chatId: chatId);
    final bubbleForeground = ChatThemeCatalog.bubbleForegroundColor(bubbleColor);

    final image = AppPreferences.chatBackground(chatId, backgroundUrl);
    final hasServerBg = wallpaperTypeOverride == null && image != null && image.trim().isNotEmpty;
    final wallpaperType = wallpaperTypeOverride ??
        (hasServerBg
            ? 'server'
            : AppPreferences.getWallpaperType(chatId: chatId));

    final isPresetDark = wallpaperType != 'default' || hasServerBg || wallpaperType.startsWith('preset_');
    final hasThemedBackdrop = wallpaperType != 'default' || hasServerBg;
    final useDarkChrome = isDark || isPresetDark;

    final (topBase, bottomBase) = _backdropAnchorColors(
      wallpaperType: wallpaperType,
      isDark: isDark,
    );

    final readableAccent = _ensureReadableAccent(
      bubbleColor,
      onDark: useDarkChrome,
    );

    final bubbleHsl = HSLColor.fromColor(bubbleColor);
    final sendGradientTop = bubbleHsl
        .withLightness((bubbleHsl.lightness + 0.11).clamp(0.18, 0.78))
        .toColor();

    final topBlend = Color.lerp(
      topBase,
      bubbleColor,
      isPresetDark ? 0.22 : (hasThemedBackdrop ? 0.18 : 0.15),
    )!;
    final bottomBlend = Color.lerp(
      bottomBase,
      bubbleColor,
      isPresetDark ? 0.24 : (hasThemedBackdrop ? 0.18 : 0.15),
    )!;

    final iosHeaderScrimColors = useDarkChrome
        ? [
            topBlend.withValues(alpha: 0.92),
            topBlend.withValues(alpha: 0.76),
            topBlend.withValues(alpha: 0.36),
            topBlend.withValues(alpha: 0.0),
          ]
        : [
            topBlend.withValues(alpha: 0.95),
            topBlend.withValues(alpha: 0.80),
            topBlend.withValues(alpha: 0.40),
            topBlend.withValues(alpha: 0.0),
          ];

    final androidHeaderGradient = useDarkChrome
        ? [
            topBlend.withValues(alpha: 0.92),
            topBlend.withValues(alpha: 0.64),
            topBlend.withValues(alpha: 0.22),
          ]
        : [
            topBlend.withValues(alpha: 0.96),
            topBlend.withValues(alpha: 0.82),
            topBlend.withValues(alpha: 0.45),
          ];

    final headerBorderColor = useDarkChrome
        ? Color.lerp(Colors.white, readableAccent, 0.32)!
            .withValues(alpha: 0.20)
        : Color.lerp(Colors.black, bubbleColor, 0.28)!
            .withValues(alpha: 0.10);

    final headerForeground = useDarkChrome ? Colors.white : Colors.black;
    final headerSecondaryForeground =
        useDarkChrome ? const Color(0xFFEBEBF5) : const Color(0xFF3C3C43);

    final glassButtonTint = useDarkChrome
        ? Color.lerp(Colors.white, bubbleColor, 0.22)!.withValues(alpha: 0.14)
        : Color.lerp(Colors.white, bubbleColor, 0.18)!.withValues(alpha: 0.78);
    final glassButtonBorder = useDarkChrome
        ? Color.lerp(Colors.white, readableAccent, 0.25)!.withValues(alpha: 0.24)
        : Color.lerp(Colors.white, bubbleColor, 0.25)!.withValues(alpha: 0.85);

    final iosGlassBase = useDarkChrome
        ? Color.lerp(
            isPresetDark ? topBase : const Color(0xFF1E1E22),
            bubbleColor,
            hasThemedBackdrop ? 0.24 : 0.14,
          )!
        : Color.lerp(
            const Color(0xFFF2F2F7),
            bubbleColor,
            hasThemedBackdrop ? 0.20 : 0.16,
          )!;

    final iosHeaderGlassTint =
        iosGlassBase.withValues(alpha: useDarkChrome ? 0.56 : 0.68);
    final iosComposerGlassTint =
        Color.lerp(
          useDarkChrome
              ? (isPresetDark ? bottomBase : const Color(0xFF1E1E22))
              : const Color(0xFFF2F2F7),
          bubbleColor,
          hasThemedBackdrop ? 0.24 : 0.16,
        )!.withValues(alpha: useDarkChrome ? 0.56 : 0.68);

    final iosOverlayCardTint = Color.lerp(
      useDarkChrome ? const Color(0xFF202026) : const Color(0xFFF8F8FB),
      iosGlassBase,
      0.55,
    )!.withValues(alpha: useDarkChrome ? 0.80 : 0.86);

    final composerPillBase = useDarkChrome
        ? Color.lerp(
            isPresetDark ? bottomBase : const Color(0xFF242428),
            bubbleColor,
            hasThemedBackdrop ? 0.24 : 0.12,
          )!
        : Color.lerp(
            Colors.white,
            bubbleColor,
            hasThemedBackdrop ? 0.18 : 0.14,
          )!;

    final composerPillGradient = useDarkChrome
        ? [
            composerPillBase.withValues(alpha: 0.78),
            Color.lerp(composerPillBase, Colors.black, 0.20)!
                .withValues(alpha: 0.70),
          ]
        : [
            composerPillBase.withValues(alpha: 0.85),
            composerPillBase.withValues(alpha: 0.68),
          ];

    final composerRimColors = useDarkChrome
        ? [
            Color.lerp(Colors.white, readableAccent, 0.28)!
                .withValues(alpha: 0.42),
            Colors.white.withValues(alpha: 0.05),
            Color.lerp(Colors.white, readableAccent, 0.22)!
                .withValues(alpha: 0.18),
          ]
        : [
            Colors.white.withValues(alpha: 0.95),
            Color.lerp(Colors.black, bubbleColor, 0.25)!
                .withValues(alpha: 0.07),
            Color.lerp(Colors.white, bubbleColor, 0.15)!
                .withValues(alpha: 0.76),
          ];

    final composerBottomFadeColors = [
      bottomBlend.withValues(alpha: 0.0),
      bottomBlend.withValues(
        alpha: useDarkChrome ? (isPresetDark ? 0.52 : 0.36) : 0.32,
      ),
    ];

    final composerPlusGradient = useDarkChrome
        ? [
            Color.lerp(Colors.white, bubbleColor, 0.26)!
                .withValues(alpha: 0.24),
            Color.lerp(Colors.white, bubbleColor, 0.18)!
                .withValues(alpha: 0.10),
          ]
        : [
            Color.lerp(Colors.white, bubbleColor, 0.06)!
                .withValues(alpha: 0.96),
            Color.lerp(Colors.white, bubbleColor, 0.14)!
                .withValues(alpha: 0.64),
          ];

    final composerForeground = useDarkChrome
        ? Colors.white.withValues(alpha: 0.95)
        : const Color(0xFF141416);
    final composerSecondaryForeground =
        useDarkChrome ? Colors.white70 : Colors.black54;
    final composerHintForeground = useDarkChrome
        ? Colors.white.withValues(alpha: 0.44)
        : Colors.black.withValues(alpha: 0.36);

    final barSurfaceColor = Color.lerp(
      useDarkChrome
          ? (isPresetDark ? topBase : const Color(0xFF1C1C1E))
          : const Color(0xFFF9F9FB),
      bubbleColor,
      hasThemedBackdrop ? 0.20 : 0.15,
    )!.withValues(alpha: useDarkChrome ? 0.90 : 0.94);

    return ChatThemeChromeColors(
      bubbleColor: bubbleColor,
      bubbleForeground: bubbleForeground,
      readableAccent: readableAccent,
      sendGradientTop: sendGradientTop,
      wallpaperType: wallpaperType,
      hasThemedBackdrop: hasThemedBackdrop,
      useDarkChrome: useDarkChrome,
      backdropTopColor: topBase,
      backdropBottomColor: bottomBase,
      iosHeaderScrimColors: iosHeaderScrimColors,
      androidHeaderGradient: androidHeaderGradient,
      headerBorderColor: headerBorderColor,
      headerForeground: headerForeground,
      headerSecondaryForeground: headerSecondaryForeground,
      glassButtonTint: glassButtonTint,
      glassButtonBorder: glassButtonBorder,
      iosHeaderGlassTint: iosHeaderGlassTint,
      iosOverlayCardTint: iosOverlayCardTint,
      composerPillGradient: composerPillGradient,
      composerRimColors: composerRimColors,
      composerBottomFadeColors: composerBottomFadeColors,
      composerPlusGradient: composerPlusGradient,
      composerForeground: composerForeground,
      composerSecondaryForeground: composerSecondaryForeground,
      composerHintForeground: composerHintForeground,
      iosComposerGlassTint: iosComposerGlassTint,
      barSurfaceColor: barSurfaceColor,
    );
  }

  static (Color, Color) _backdropAnchorColors({
    required String wallpaperType,
    required bool isDark,
  }) {
    switch (wallpaperType) {
      case 'preset_1': // Midnight Mesh
        return (const Color(0xFF090D1F), const Color(0xFF0A4D8C));
      case 'preset_2': // Sunset Glow
        return (const Color(0xFF280D36), const Color(0xFFB83344));
      case 'preset_3': // Emerald Forest
        return (const Color(0xFF032119), const Color(0xFF0D7C5F));
      case 'preset_4': // Cyberpunk Neon
        return (const Color(0xFF1B0230), const Color(0xFFA91079));
      case 'preset_5': // Royal Velvet
        return (const Color(0xFF12002B), const Color(0xFF4C1D95));
      case 'preset_6': // Arctic Aurora
        return (const Color(0xFF041C2C), const Color(0xFF16697A));
      case 'preset_7': // Ocean Dusk
        return isDark
            ? (const Color(0xFF0A192F), const Color(0xFF1D4ED8))
            : (const Color(0xFF0F2B46), const Color(0xFF2B7A9E));
      case 'preset_8': // Rose Quartz
        return isDark
            ? (const Color(0xFF2C1022), const Color(0xFF7D244E))
            : (const Color(0xFF4B1D3F), const Color(0xFFC2597C));
      case 'preset_9': // Obsidian Slate
        return isDark
            ? (const Color(0xFF0B0D10), const Color(0xFF262C36))
            : (const Color(0xFF1F242D), const Color(0xFF4B5563));
      case 'custom':
      case 'server':
        return (const Color(0xFF14151B), const Color(0xFF14151B));
      default:
        final canvas = AppTheme.chatCanvas(isDark);
        return (isDark ? const Color(0xFF0A0A0C) : const Color(0xFFF6F6F9), canvas);
    }
  }

  static Color _ensureReadableAccent(Color base, {required bool onDark}) {
    final hsl = HSLColor.fromColor(base);
    if (onDark) {
      if (hsl.lightness < 0.58) {
        return hsl.withLightness(0.64).toColor();
      }
      return base;
    } else {
      if (hsl.lightness > 0.48) {
        return hsl.withLightness(0.42).toColor();
      }
      return base;
    }
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ChatThemeChromeColors &&
            other.bubbleColor == bubbleColor &&
            other.wallpaperType == wallpaperType &&
            other.useDarkChrome == useDarkChrome &&
            other.backdropTopColor == backdropTopColor &&
            other.backdropBottomColor == backdropBottomColor);
  }

  @override
  int get hashCode => Object.hash(
        bubbleColor,
        wallpaperType,
        useDarkChrome,
        backdropTopColor,
        backdropBottomColor,
      );
}

abstract final class ChatThemeCatalog {
  static const List<ChatThemePreset> presets = [
    ChatThemePreset(
      id: 'default',
      title: 'Default',
      subtitle: 'Clean adaptive',
      recommendedBubbleColor: Color(0xFF007AFF),
      recommendedDim: 0.0,
    ),
    ChatThemePreset(
      id: 'preset_1',
      title: 'Midnight',
      subtitle: 'Deep sky mesh',
      recommendedBubbleColor: Color(0xFF0A84FF),
      recommendedDim: 0.12,
    ),
    ChatThemePreset(
      id: 'preset_6',
      title: 'Aurora',
      subtitle: 'Arctic teal',
      recommendedBubbleColor: Color(0xFF0D9488),
      recommendedDim: 0.14,
    ),
    ChatThemePreset(
      id: 'preset_7',
      title: 'Ocean Dusk',
      subtitle: 'Cobalt horizon',
      recommendedBubbleColor: Color(0xFF2563EB),
      recommendedDim: 0.14,
    ),
    ChatThemePreset(
      id: 'preset_5',
      title: 'Velvet',
      subtitle: 'Royal violet',
      recommendedBubbleColor: Color(0xFF7C3AED),
      recommendedDim: 0.15,
    ),
    ChatThemePreset(
      id: 'preset_4',
      title: 'Cyber Neon',
      subtitle: 'Magenta pulse',
      recommendedBubbleColor: Color(0xFFD946EF),
      recommendedDim: 0.18,
    ),
    ChatThemePreset(
      id: 'preset_8',
      title: 'Rose Quartz',
      subtitle: 'Warm berry',
      recommendedBubbleColor: Color(0xFFE11D48),
      recommendedDim: 0.14,
    ),
    ChatThemePreset(
      id: 'preset_2',
      title: 'Sunset',
      subtitle: 'Amber coral',
      recommendedBubbleColor: Color(0xFFEA580C),
      recommendedDim: 0.15,
    ),
    ChatThemePreset(
      id: 'preset_3',
      title: 'Emerald',
      subtitle: 'Deep forest',
      recommendedBubbleColor: Color(0xFF16A34A),
      recommendedDim: 0.14,
    ),
    ChatThemePreset(
      id: 'preset_9',
      title: 'Obsidian',
      subtitle: 'Stealth slate',
      recommendedBubbleColor: Color(0xFF3A3A3C),
      recommendedDim: 0.16,
    ),
  ];

  static const List<ChatBubbleColorOption> bubbleColors = [
    ChatBubbleColorOption(name: 'iOS Blue', color: Color(0xFF007AFF)),
    ChatBubbleColorOption(name: 'Cobalt', color: Color(0xFF2563EB)),
    ChatBubbleColorOption(name: 'Indigo', color: Color(0xFF5856D6)),
    ChatBubbleColorOption(name: 'Violet', color: Color(0xFF7C3AED)),
    ChatBubbleColorOption(name: 'Orchid', color: Color(0xFFAF52DE)),
    ChatBubbleColorOption(name: 'Rose', color: Color(0xFFFF2D55)),
    ChatBubbleColorOption(name: 'Crimson', color: Color(0xFFE11D48)),
    ChatBubbleColorOption(name: 'Coral', color: Color(0xFFFF6B4A)),
    ChatBubbleColorOption(name: 'Amber', color: Color(0xFFFF9500)),
    ChatBubbleColorOption(name: 'Emerald', color: Color(0xFF34C759)),
    ChatBubbleColorOption(name: 'Teal', color: Color(0xFF0D9488)),
    ChatBubbleColorOption(name: 'Graphite', color: Color(0xFF3A3A3C)),
  ];

  static ChatThemePreset? findPreset(String id) {
    for (final preset in presets) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  static String describeBubbleColor(Color color) {
    final val = color.toARGB32();
    if (val == 0xFF007AFF) return 'iOS Blue (Default)';
    for (final option in bubbleColors) {
      if (option.color.toARGB32() == val) {
        return option.name;
      }
    }
    switch (val) {
      case 0xFF30B0C7:
        return 'Ocean Teal';
      case 0xFFFF3B30:
        return 'Crimson Red';
      case 0xFFFFCC00:
        return 'Electric Gold';
      case 0xFF0A84FF:
        return 'Sky Blue';
      case 0xFFD946EF:
        return 'Neon Magenta';
      case 0xFFEA580C:
        return 'Sunset Flame';
      case 0xFF16A34A:
        return 'Forest Green';
    }
    final hex = (val & 0x00FFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
    return 'Custom #$hex';
  }

  static String describeWallpaperType(String type) {
    if (type == 'custom') return 'Custom Gallery Photo';
    return findPreset(type)?.title ?? 'Default Canvas';
  }

  /// Ensures readable contrast on lighter bubble shades while preserving crisp
  /// white typography on saturated/dark colors.
  static Color bubbleForegroundColor(Color bubbleColor) {
    return bubbleColor.computeLuminance() > 0.62
        ? const Color(0xFF141416)
        : Colors.white;
  }

  static Color applyBubbleLightness(Color baseColor, double lightness) {
    final hsl = HSLColor.fromColor(baseColor);
    return hsl.withLightness(lightness.clamp(0.22, 0.65)).toColor();
  }
}
