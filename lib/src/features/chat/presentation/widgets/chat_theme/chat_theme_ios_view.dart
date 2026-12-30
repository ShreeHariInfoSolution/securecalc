import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat_wallpaper_widget.dart';
import 'chat_theme_models.dart';

class ChatThemeIosTopBar extends StatelessWidget {
  final String subtitle;
  final bool showChatOverlay;
  final bool isDark;
  final VoidCallback onBack;
  final VoidCallback onTogglePreview;

  const ChatThemeIosTopBar({
    super.key,
    required this.subtitle,
    required this.showChatOverlay,
    required this.isDark,
    required this.onBack,
    required this.onTogglePreview,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _IosGlassIconCircle(
              key: const ValueKey('chat_theme_ios_back_btn'),
              icon: CupertinoIcons.back,
              isDark: isDark,
              onTap: onBack,
            ),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Colors.black.withValues(alpha: 0.48),
                            Colors.black.withValues(alpha: 0.34),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.24),
                          width: 0.8,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Chat Theme',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                            ),
                          ),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.75),
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _IosGlassIconCircle(
              key: const ValueKey('chat_theme_ios_preview_toggle'),
              icon: showChatOverlay
                  ? CupertinoIcons.eye_fill
                  : CupertinoIcons.eye_slash_fill,
              isDark: isDark,
              onTap: onTogglePreview,
            ),
          ],
        ),
      ),
    );
  }
}

class _IosGlassIconCircle extends StatelessWidget {
  final IconData icon;
  final bool isDark;
  final VoidCallback onTap;

  const _IosGlassIconCircle({
    super.key,
    required this.icon,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.black.withValues(alpha: 0.42),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.26),
                width: 0.8,
              ),
            ),
            child: Icon(
              icon,
              color: Colors.white,
              size: 19,
            ),
          ),
        ),
      ),
    );
  }
}

class ChatThemeIosCollapsedPill extends StatelessWidget {
  final VoidCallback onExpand;

  const ChatThemeIosCollapsedPill({
    super.key,
    required this.onExpand,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const ValueKey('chat_theme_ios_expand_btn'),
      onTap: () {
        HapticFeedback.lightImpact();
        onExpand();
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.62),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.28),
                width: 0.9,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  CupertinoIcons.paintbrush_fill,
                  size: 16,
                  color: Colors.white,
                ),
                SizedBox(width: 8),
                Text(
                  'Customize Theme',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                  ),
                ),
                SizedBox(width: 6),
                Icon(
                  CupertinoIcons.chevron_up,
                  size: 14,
                  color: Colors.white,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ChatThemeIosBottomPanel extends StatelessWidget {
  final ChatThemeTab activeTab;
  final String selectedWallpaperType;
  final double dimValue;
  final Color selectedBubbleColor;
  final bool isDark;
  final bool isSaving;
  final ValueChanged<ChatThemeTab> onTabChanged;
  final ValueChanged<ChatThemePreset> onPresetSelected;
  final VoidCallback onPickGallery;
  final ValueChanged<double> onDimChanged;
  final ValueChanged<Color> onBubbleColorChanged;
  final VoidCallback onMatchRecommendedColor;
  final VoidCallback onReset;
  final VoidCallback onSave;
  final VoidCallback onCollapse;

  const ChatThemeIosBottomPanel({
    super.key,
    required this.activeTab,
    required this.selectedWallpaperType,
    required this.dimValue,
    required this.selectedBubbleColor,
    required this.isDark,
    required this.isSaving,
    required this.onTabChanged,
    required this.onPresetSelected,
    required this.onPickGallery,
    required this.onDimChanged,
    required this.onBubbleColorChanged,
    required this.onMatchRecommendedColor,
    required this.onReset,
    required this.onSave,
    required this.onCollapse,
  });

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final maxSheetH = MediaQuery.sizeOf(context).height * 0.54;
    final primaryText = isDark ? Colors.white : const Color(0xFF111114);
    final secondaryText = isDark ? Colors.white60 : Colors.black54;
    final activePreset = ChatThemeCatalog.findPreset(selectedWallpaperType);
    final canMatchPresetColor = activePreset != null &&
        activePreset.recommendedBubbleColor.toARGB32() !=
            selectedBubbleColor.toARGB32();
    final applyFg = ChatThemeCatalog.bubbleForegroundColor(selectedBubbleColor);

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: Container(
          constraints: BoxConstraints(maxHeight: maxSheetH),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? [
                      const Color(0xE81F1F23),
                      const Color(0xF5141417),
                    ]
                  : [
                      const Color(0xF2FFFFFF),
                      const Color(0xFAF4F4F8),
                    ],
            ),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
            border: Border(
              top: BorderSide(
                color: Colors.white.withValues(alpha: isDark ? 0.18 : 0.90),
                width: 0.9,
              ),
            ),
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(16, 8, 16, bottomPad + 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Grabber
                Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.24)
                        : Colors.black.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),

                // Header + Segmented Control + Hide
                Row(
                  children: [
                    Expanded(
                      child: CupertinoSlidingSegmentedControl<ChatThemeTab>(
                        groupValue: activeTab,
                        backgroundColor: isDark
                            ? Colors.white.withValues(alpha: 0.10)
                            : Colors.black.withValues(alpha: 0.06),
                        thumbColor: isDark
                            ? const Color(0xFF3A3A3E)
                            : Colors.white,
                        children: {
                          ChatThemeTab.themes: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 7,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  CupertinoIcons.photo_on_rectangle,
                                  size: 14,
                                  color: activeTab == ChatThemeTab.themes
                                      ? primaryText
                                      : secondaryText,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'Wallpaper',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: activeTab == ChatThemeTab.themes
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: activeTab == ChatThemeTab.themes
                                        ? primaryText
                                        : secondaryText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ChatThemeTab.bubbleColor: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 7,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  CupertinoIcons.chat_bubble_fill,
                                  size: 13.5,
                                  color: activeTab == ChatThemeTab.bubbleColor
                                      ? selectedBubbleColor
                                      : secondaryText,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'Bubble Color',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight:
                                        activeTab == ChatThemeTab.bubbleColor
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                    color:
                                        activeTab == ChatThemeTab.bubbleColor
                                            ? primaryText
                                            : secondaryText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        },
                        onValueChanged: (tab) {
                          if (tab == null) return;
                          HapticFeedback.selectionClick();
                          onTabChanged(tab);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      key: const ValueKey('chat_theme_ios_collapse_btn'),
                      onTap: () {
                        HapticFeedback.lightImpact();
                        onCollapse();
                      },
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.10)
                              : Colors.black.withValues(alpha: 0.06),
                        ),
                        child: Icon(
                          CupertinoIcons.chevron_down,
                          size: 16,
                          color: secondaryText,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 14),

                if (activeTab == ChatThemeTab.themes) ...[
                  _buildWallpaperCarousel(isDark, primaryText, secondaryText),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(
                            CupertinoIcons.moon_stars_fill,
                            size: 14,
                            color: selectedBubbleColor,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Wallpaper Dimming',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: primaryText,
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          if (canMatchPresetColor)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  onMatchRecommendedColor();
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: activePreset.recommendedBubbleColor
                                        .withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: activePreset.recommendedBubbleColor
                                          .withValues(alpha: 0.4),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          color: activePreset
                                              .recommendedBubbleColor,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        'Match Bubble',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: primaryText,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          Text(
                            '${(dimValue * 100).round()}%',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: selectedBubbleColor,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: CupertinoSlider(
                      value: dimValue,
                      min: 0.0,
                      max: 0.6,
                      divisions: 12,
                      activeColor: selectedBubbleColor,
                      onChanged: onDimChanged,
                    ),
                  ),
                ] else ...[
                  _buildBubbleColorControls(
                    primaryText: primaryText,
                    secondaryText: secondaryText,
                    activePreset: activePreset,
                    canMatchPresetColor: canMatchPresetColor,
                  ),
                ],

                const SizedBox(height: 10),

                // Actions Row
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: CupertinoButton(
                        key: const ValueKey('chat_theme_ios_reset_btn'),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.10)
                            : Colors.black.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(16),
                        onPressed: isSaving ? null : onReset,
                        child: Text(
                          'Reset',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: primaryText,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 3,
                      child: CupertinoButton(
                        key: const ValueKey('chat_theme_ios_save_btn'),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        color: selectedBubbleColor,
                        borderRadius: BorderRadius.circular(16),
                        onPressed: isSaving ? null : onSave,
                        child: isSaving
                            ? CupertinoActivityIndicator(color: applyFg)
                            : Text(
                                'Apply Theme',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: applyFg,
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

  Widget _buildWallpaperCarousel(
    bool isDark,
    Color primaryText,
    Color secondaryText,
  ) {
    final presets = ChatThemeCatalog.presets;
    return SizedBox(
      height: 92,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: presets.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, idx) {
          if (idx == 0) {
            final isCustom = selectedWallpaperType == 'custom';
            return GestureDetector(
              key: const ValueKey('chat_theme_gallery_btn'),
              onTap: onPickGallery,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 70,
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.09)
                      : Colors.black.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: isCustom
                        ? selectedBubbleColor
                        : (isDark
                            ? Colors.white.withValues(alpha: 0.14)
                            : Colors.black.withValues(alpha: 0.08)),
                    width: isCustom ? 2.4 : 1,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      CupertinoIcons.photo_fill_on_rectangle_fill,
                      size: 23,
                      color: isCustom ? selectedBubbleColor : secondaryText,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Photos',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: isCustom ? selectedBubbleColor : primaryText,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          final preset = presets[idx - 1];
          final isSelected = selectedWallpaperType == preset.id;
          return GestureDetector(
            key: ValueKey('chat_theme_preset_${preset.id}'),
            onTap: () {
              HapticFeedback.selectionClick();
              onPresetSelected(preset);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 72,
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isSelected ? selectedBubbleColor : Colors.transparent,
                  width: 2.2,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ChatWallpaperWidget.buildPresetWallpaper(preset.id, isDark),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.56),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: preset.recommendedBubbleColor,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.2),
                        ),
                      ),
                    ),
                    if (isSelected)
                      Positioned(
                        top: 5,
                        right: 5,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: selectedBubbleColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.4),
                          ),
                          child: Icon(
                            CupertinoIcons.check_mark,
                            size: 10,
                            color: ChatThemeCatalog.bubbleForegroundColor(
                              selectedBubbleColor,
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      left: 5,
                      right: 5,
                      bottom: 6,
                      child: Text(
                        preset.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBubbleColorControls({
    required Color primaryText,
    required Color secondaryText,
    required ChatThemePreset? activePreset,
    required bool canMatchPresetColor,
  }) {
    final lightness =
        HSLColor.fromColor(selectedBubbleColor).lightness.clamp(0.24, 0.64);
    final colorName = ChatThemeCatalog.describeBubbleColor(selectedBubbleColor);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: selectedBubbleColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isDark ? Colors.white54 : Colors.black26,
                      width: 1,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  colorName,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: primaryText,
                  ),
                ),
              ],
            ),
            if (canMatchPresetColor && activePreset != null)
              GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  onMatchRecommendedColor();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: activePreset.recommendedBubbleColor
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Match ${activePreset.title}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: primaryText,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 52,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: ChatThemeCatalog.bubbleColors.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, idx) {
              final option = ChatThemeCatalog.bubbleColors[idx];
              final isSelected =
                  (selectedBubbleColor.toARGB32() & 0x00FFFFFF) ==
                      (option.color.toARGB32() & 0x00FFFFFF);
              return GestureDetector(
                key: ValueKey('chat_theme_bubble_swatch_${option.name}'),
                onTap: () {
                  HapticFeedback.selectionClick();
                  onBubbleColorChanged(option.color);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 44,
                  height: 44,
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected
                          ? (isDark ? Colors.white : Colors.black87)
                          : Colors.transparent,
                      width: 2.2,
                    ),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: option.color,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: option.color.withValues(alpha: 0.38),
                          blurRadius: isSelected ? 8 : 3,
                        ),
                      ],
                    ),
                    child: isSelected
                        ? Icon(
                            CupertinoIcons.check_mark,
                            size: 18,
                            color: ChatThemeCatalog.bubbleForegroundColor(
                              option.color,
                            ),
                          )
                        : null,
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Shade & Brightness',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: secondaryText,
              ),
            ),
            Text(
              '${(lightness * 100).round()}%',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: selectedBubbleColor,
              ),
            ),
          ],
        ),
        SizedBox(
          width: double.infinity,
          child: CupertinoSlider(
            value: lightness,
            min: 0.24,
            max: 0.64,
            divisions: 20,
            activeColor: selectedBubbleColor,
            onChanged: (val) {
              onBubbleColorChanged(
                ChatThemeCatalog.applyBubbleLightness(selectedBubbleColor, val),
              );
            },
          ),
        ),
      ],
    );
  }
}
