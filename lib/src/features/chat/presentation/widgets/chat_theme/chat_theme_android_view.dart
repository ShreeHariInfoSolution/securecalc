import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat_wallpaper_widget.dart';
import 'chat_theme_models.dart';

class ChatThemeAndroidTopBar extends StatelessWidget {
  final String subtitle;
  final bool showChatOverlay;
  final bool isDark;
  final VoidCallback onBack;
  final VoidCallback onTogglePreview;

  const ChatThemeAndroidTopBar({
    super.key,
    required this.subtitle,
    required this.showChatOverlay,
    required this.isDark,
    required this.onBack,
    required this.onTogglePreview,
  });

  @override
  Widget build(BuildContext context) {
    final pillSurface = isDark
        ? const Color(0xD91A1C20)
        : const Color(0xEBFFFFFF);
    final fg = isDark ? Colors.white : const Color(0xFF1C1B1F);
    final muted = isDark ? Colors.white70 : Colors.black54;

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
        child: Row(
          children: [
            Material(
              key: const ValueKey('chat_theme_android_back_btn'),
              color: pillSurface,
              shape: const CircleBorder(),
              elevation: 2,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onBack,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Icon(Icons.arrow_back_rounded, size: 20, color: fg),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Material(
                color: pillSurface,
                borderRadius: BorderRadius.circular(18),
                elevation: 2,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Chat Theme',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: fg,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Material(
              key: const ValueKey('chat_theme_android_preview_toggle'),
              color: pillSurface,
              shape: const CircleBorder(),
              elevation: 2,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTogglePreview,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Icon(
                    showChatOverlay
                        ? Icons.visibility_rounded
                        : Icons.visibility_off_rounded,
                    size: 20,
                    color: fg,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ChatThemeAndroidCollapsedPill extends StatelessWidget {
  final Color accentColor;
  final VoidCallback onExpand;

  const ChatThemeAndroidCollapsedPill({
    super.key,
    required this.accentColor,
    required this.onExpand,
  });

  @override
  Widget build(BuildContext context) {
    final fg = ChatThemeCatalog.bubbleForegroundColor(accentColor);
    return FilledButton.icon(
      key: const ValueKey('chat_theme_android_expand_btn'),
      style: FilledButton.styleFrom(
        backgroundColor: accentColor,
        foregroundColor: fg,
        elevation: 6,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      onPressed: () {
        HapticFeedback.lightImpact();
        onExpand();
      },
      icon: const Icon(Icons.palette_rounded, size: 18),
      label: const Text(
        'Customize Theme',
        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
      ),
    );
  }
}

class ChatThemeAndroidBottomPanel extends StatelessWidget {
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

  const ChatThemeAndroidBottomPanel({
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
    final sheetBg = isDark ? const Color(0xF51A1C20) : const Color(0xFAFFFFFF);
    final primaryText = isDark ? Colors.white : const Color(0xFF1C1B1F);
    final secondaryText = isDark ? Colors.white60 : Colors.black54;
    final activePreset = ChatThemeCatalog.findPreset(selectedWallpaperType);
    final canMatchPresetColor = activePreset != null &&
        activePreset.recommendedBubbleColor.toARGB32() !=
            selectedBubbleColor.toARGB32();
    final applyFg = ChatThemeCatalog.bubbleForegroundColor(selectedBubbleColor);

    return Material(
      color: sheetBg,
      elevation: 16,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxSheetH),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad + 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Material drag handle
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black26,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),

              Row(
                children: [
                  Expanded(
                    child: SegmentedButton<ChatThemeTab>(
                      showSelectedIcon: false,
                      style: SegmentedButton.styleFrom(
                        selectedBackgroundColor:
                            selectedBubbleColor.withValues(alpha: 0.16),
                        selectedForegroundColor: primaryText,
                        foregroundColor: secondaryText,
                        side: BorderSide(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.14)
                              : Colors.black.withValues(alpha: 0.12),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: const [
                        ButtonSegment(
                          value: ChatThemeTab.themes,
                          icon: Icon(Icons.wallpaper_rounded, size: 16),
                          label: Text('Wallpaper'),
                        ),
                        ButtonSegment(
                          value: ChatThemeTab.bubbleColor,
                          icon: Icon(Icons.chat_bubble_rounded, size: 15),
                          label: Text('Bubble Color'),
                        ),
                      ],
                      selected: {activeTab},
                      onSelectionChanged: (set) {
                        HapticFeedback.selectionClick();
                        onTabChanged(set.first);
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    key: const ValueKey('chat_theme_android_collapse_btn'),
                    onPressed: onCollapse,
                    tooltip: 'Hide controls',
                    icon: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: secondaryText,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              if (activeTab == ChatThemeTab.themes) ...[
                _buildWallpaperCarousel(isDark, primaryText, secondaryText),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.brightness_4_rounded,
                          size: 16,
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
                            child: ActionChip(
                              visualDensity: VisualDensity.compact,
                              avatar: CircleAvatar(
                                backgroundColor:
                                    activePreset.recommendedBubbleColor,
                                radius: 6,
                              ),
                              label: const Text(
                                'Match Bubble',
                                style: TextStyle(fontSize: 11),
                              ),
                              onPressed: onMatchRecommendedColor,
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
                SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 4,
                    activeTrackColor: selectedBubbleColor,
                    thumbColor: selectedBubbleColor,
                    inactiveTrackColor:
                        isDark ? Colors.white24 : Colors.black12,
                  ),
                  child: Slider(
                    value: dimValue,
                    min: 0.0,
                    max: 0.6,
                    divisions: 12,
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

              const SizedBox(height: 8),

              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: OutlinedButton(
                      key: const ValueKey('chat_theme_android_reset_btn'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        side: BorderSide(
                          color: isDark ? Colors.white24 : Colors.black26,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: isSaving ? null : onReset,
                      child: Text(
                        'Reset',
                        style: TextStyle(
                          color: primaryText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 3,
                    child: FilledButton(
                      key: const ValueKey('chat_theme_android_save_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: selectedBubbleColor,
                        foregroundColor: applyFg,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: isSaving ? null : onSave,
                      child: isSaving
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                color: applyFg,
                                strokeWidth: 2,
                              ),
                            )
                          : const Text(
                              'Apply Theme',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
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
    );
  }

  Widget _buildWallpaperCarousel(
    bool isDark,
    Color primaryText,
    Color secondaryText,
  ) {
    final presets = ChatThemeCatalog.presets;
    return SizedBox(
      height: 88,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: presets.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, idx) {
          if (idx == 0) {
            final isCustom = selectedWallpaperType == 'custom';
            return InkWell(
              key: const ValueKey('chat_theme_gallery_btn'),
              borderRadius: BorderRadius.circular(16),
              onTap: onPickGallery,
              child: Container(
                width: 68,
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF282B32)
                      : const Color(0xFFECEFF4),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isCustom ? selectedBubbleColor : Colors.transparent,
                    width: 2.2,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.add_photo_alternate_rounded,
                      size: 22,
                      color: isCustom ? selectedBubbleColor : secondaryText,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Gallery',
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
            child: Container(
              width: 70,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isSelected ? selectedBubbleColor : Colors.transparent,
                  width: 2.4,
                ),
              ),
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
                          Colors.black.withValues(alpha: 0.52),
                        ],
                      ),
                    ),
                  ),
                  if (isSelected)
                    Positioned(
                      top: 5,
                      right: 5,
                      child: CircleAvatar(
                        radius: 8,
                        backgroundColor: selectedBubbleColor,
                        child: Icon(
                          Icons.check_rounded,
                          size: 11,
                          color: ChatThemeCatalog.bubbleForegroundColor(
                            selectedBubbleColor,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 4,
                    right: 4,
                    bottom: 6,
                    child: Text(
                      preset.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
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
                    ),
                  ),
                ),
                const SizedBox(width: 8),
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
              ActionChip(
                visualDensity: VisualDensity.compact,
                label: Text(
                  'Match ${activePreset.title}',
                  style: const TextStyle(fontSize: 11),
                ),
                onPressed: onMatchRecommendedColor,
              ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 50,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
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
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: option.color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected
                          ? (isDark ? Colors.white : Colors.black87)
                          : Colors.transparent,
                      width: 2.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: option.color.withValues(alpha: 0.35),
                        blurRadius: isSelected ? 6 : 2,
                      ),
                    ],
                  ),
                  child: isSelected
                      ? Icon(
                          Icons.check_rounded,
                          size: 18,
                          color: ChatThemeCatalog.bubbleForegroundColor(
                            option.color,
                          ),
                        )
                      : null,
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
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
        SliderTheme(
          data: SliderThemeData(
            trackHeight: 4,
            activeTrackColor: selectedBubbleColor,
            thumbColor: selectedBubbleColor,
            inactiveTrackColor: isDark ? Colors.white24 : Colors.black12,
          ),
          child: Slider(
            value: lightness,
            min: 0.24,
            max: 0.64,
            divisions: 20,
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
