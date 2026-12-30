import 'dart:ui';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/theme/font_size_controller.dart';
import 'package:securecalc/src/core/theme/theme_controller.dart';
import 'package:securecalc/src/core/utils/app_toast.dart';
import 'package:securecalc/src/core/widgets/compact_settings_header.dart';
import 'package:securecalc/src/core/widgets/shake_panic_wrapper.dart';

import '../../../domain/services/push_service.dart';
import '../../widgets/bubble/bubble_grouping.dart';
import '../../widgets/bubble/bubble_surface.dart';
import '../../widgets/chat_theme/chat_theme_models.dart';
import '../../widgets/chat_wallpaper_widget.dart';
import '../chat_wallpaper_page.dart';

class AppearanceSettingsPage extends StatelessWidget {
  final bool? isIosOverride;

  const AppearanceSettingsPage({super.key, this.isIosOverride});

  bool get _isIos =>
      isIosOverride ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isIos = _isIos;

    return ShakePanicWrapper(
      child: Scaffold(
        backgroundColor: isDark
            ? AppTheme.darkBackground
            : AppTheme.lightBackground,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              const CompactSettingsHeader(title: 'Appearance & Theme'),
              Expanded(
                child: ListView(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 100.0),
                  children: [
                    _buildSectionHeader('THEME MODE', isDark, isIos),
                    const SizedBox(height: 8),
                    ValueListenableBuilder<ThemeMode>(
                      valueListenable: ThemeController.instance,
                      builder: (context, currentMode, _) {
                        return ValueListenableBuilder<int>(
                          valueListenable: AppPreferences.chatBubbleColorNotifier,
                          builder: (context, bubbleInt, _) {
                            final accentColor = Color(bubbleInt);
                            return _buildCardContainer(
                              isDark: isDark,
                              isIos: isIos,
                              padding: const EdgeInsets.all(16.0),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Choose App Theme',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryText(isDark),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  const Text(
                                    'Tap any phone preview below to switch mode',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.subtitleGrey,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  _build3PhoneRow(
                                    context: context,
                                    currentMode: currentMode,
                                    isDark: isDark,
                                    isIos: isIos,
                                    accentColor: accentColor,
                                  ),
                                ],
                              ),
                            );
                          },
                        );
                      },
                    ),

                    const SizedBox(height: 22),

                    _buildSectionHeader(
                      'DEFAULT CHAT THEME & BUBBLE COLOR',
                      isDark,
                      isIos,
                    ),
                    const SizedBox(height: 8),
                    _buildDefaultChatThemeCard(context, isDark, isIos),

                    const SizedBox(height: 22),

                    _buildSectionHeader('TEXT & FONT SIZE', isDark, isIos),
                    const SizedBox(height: 8),
                    _buildFontScaleSection(isDark, isIos),

                    const SizedBox(height: 22),

                    _buildNotificationSoundSection(context, isDark, isIos),

                    const SizedBox(height: 12),

                    _buildTestNotificationButton(isDark, isIos),

                    const SizedBox(height: 20),

                    _buildDisguiseGuaranteeCard(isDark, isIos),

                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCardContainer({
    required bool isDark,
    required bool isIos,
    required Widget child,
    EdgeInsetsGeometry? padding,
  }) {
    final radius = isIos ? 20.0 : 16.0;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: isIos
            ? Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.black.withValues(alpha: 0.05),
                width: 0.8,
              )
            : null,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.04),
            blurRadius: isIos ? 14 : 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: padding != null ? Padding(padding: padding, child: child) : child,
      ),
    );
  }

  Widget _buildSectionHeader(String title, bool isDark, bool isIos) {
    return Padding(
      padding: const EdgeInsets.only(left: 6.0, bottom: 2.0),
      child: Text(
        title,
        style: TextStyle(
          fontSize: isIos ? 11.5 : 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
          color: isDark ? Colors.white38 : AppTheme.subtitleGrey,
        ),
      ),
    );
  }

  Widget _buildDefaultChatThemeCard(
    BuildContext context,
    bool isDark,
    bool isIos,
  ) {
    return ValueListenableBuilder<int>(
      valueListenable: AppPreferences.chatBubbleColorNotifier,
      builder: (context, _, _) {
        return ValueListenableBuilder<String>(
          valueListenable: AppPreferences.chatWallpaperNotifier,
          builder: (context, _, _) {
            final bubbleColor = AppPreferences.getChatBubbleColor();
            final wallpaperType = AppPreferences.getWallpaperType();
            final colorName = ChatThemeCatalog.describeBubbleColor(bubbleColor);
            final wallpaperName = ChatThemeCatalog.describeWallpaperType(
              wallpaperType,
            );
            final outgoingFg =
                ChatThemeCatalog.bubbleForegroundColor(bubbleColor);

            return _buildCardContainer(
              isDark: isDark,
              isIos: isIos,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Mini Live Wallpaper + Bubble Preview Banner
                  GestureDetector(
                    onTap: () => ChatWallpaperPage.openDefault(context),
                    child: ClipRRect(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(isIos ? 20 : 16),
                      ),
                      child: SizedBox(
                        height: 122,
                        width: double.infinity,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ChatWallpaperWidget(isDark: isDark),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: BubbleSurface(
                                      isOutgoing: false,
                                      showTail: true,
                                      position: BubbleGroupPosition.single,
                                      color: AppTheme.receivedBubble(isDark),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 7,
                                      ),
                                      child: Text(
                                        'Hey! Loving the new look ✨',
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black87,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: BubbleSurface(
                                      isOutgoing: true,
                                      showTail: true,
                                      position: BubbleGroupPosition.single,
                                      color: bubbleColor,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 7,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            'Custom bubbles & theme!',
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: outgoingFg,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          const SizedBox(width: 5),
                                          const Icon(
                                            Icons.done_all_rounded,
                                            size: 13,
                                            color: Color(0xFF53BDEB),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Positioned(
                              top: 8,
                              right: 10,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: BackdropFilter(
                                  filter: ImageFilter.blur(
                                    sigmaX: 10,
                                    sigmaY: 10,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 4,
                                    ),
                                    color: Colors.black.withValues(alpha: 0.45),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          isIos
                                              ? CupertinoIcons.sparkles
                                              : Icons.auto_awesome_rounded,
                                          size: 12,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          wallpaperName,
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // Quick Bubble Color Swatch Bar
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Default Bubble Color',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.primaryText(isDark),
                              ),
                            ),
                            Text(
                              colorName,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: bubbleColor,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 44,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            itemCount: ChatThemeCatalog.bubbleColors.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 10),
                            itemBuilder: (context, idx) {
                              final option = ChatThemeCatalog.bubbleColors[idx];
                              final isSelected =
                                  (bubbleColor.toARGB32() & 0x00FFFFFF) ==
                                      (option.color.toARGB32() & 0x00FFFFFF);
                              return GestureDetector(
                                key: ValueKey(
                                  'appearance_bubble_swatch_${option.name}',
                                ),
                                onTap: () async {
                                  HapticFeedback.selectionClick();
                                  await AppPreferences.setChatBubbleColor(
                                    option.color,
                                  );
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  width: 38,
                                  height: 38,
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: isSelected
                                          ? (isDark
                                              ? Colors.white
                                              : Colors.black87)
                                          : Colors.transparent,
                                      width: 2,
                                    ),
                                  ),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: option.color,
                                      shape: BoxShape.circle,
                                    ),
                                    child: isSelected
                                        ? Icon(
                                            isIos
                                                ? CupertinoIcons.check_mark
                                                : Icons.check_rounded,
                                            size: 16,
                                            color: ChatThemeCatalog
                                                .bubbleForegroundColor(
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
                      ],
                    ),
                  ),

                  Divider(
                    height: 1,
                    indent: 16,
                    endIndent: 16,
                    color: AppTheme.listDivider(isDark),
                  ),

                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.vertical(
                        bottom: Radius.circular(isIos ? 20 : 16),
                      ),
                    ),
                    leading: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: bubbleColor.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        isIos
                            ? CupertinoIcons.paintbrush_fill
                            : Icons.palette_rounded,
                        size: 18,
                        color: bubbleColor,
                      ),
                    ),
                    title: Text(
                      'Customize Chat Wallpaper & Shades',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.primaryText(isDark),
                      ),
                    ),
                    subtitle: Text(
                      '$wallpaperName • $colorName',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.subtitleGrey,
                      ),
                    ),
                    trailing: Icon(
                      isIos
                          ? CupertinoIcons.chevron_forward
                          : Icons.chevron_right_rounded,
                      size: 18,
                      color: AppTheme.subtitleGrey,
                    ),
                    onTap: () => ChatWallpaperPage.openDefault(context),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildFontScaleSection(bool isDark, bool isIos) {
    return ValueListenableBuilder<double>(
      valueListenable: FontSizeController.instance,
      builder: (context, currentScale, _) {
        return _buildCardContainer(
          isDark: isDark,
          isIos: isIos,
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Text Scale Size',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryText(isDark),
                    ),
                  ),
                  Text(
                    FontSizeController.instance.currentLabel,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (isIos)
                SizedBox(
                  width: double.infinity,
                  child: CupertinoSlidingSegmentedControl<double>(
                    groupValue: currentScale,
                    backgroundColor: isDark
                        ? Colors.white.withValues(alpha: 0.10)
                        : Colors.black.withValues(alpha: 0.06),
                    thumbColor:
                        isDark ? const Color(0xFF3A3A3E) : Colors.white,
                    children: {
                      0.9: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 7),
                        child: Text(
                          'Small',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      1.0: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 7),
                        child: Text(
                          'Medium',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      1.15: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 7),
                        child: Text(
                          'Large',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    },
                    onValueChanged: (newScale) {
                      if (newScale == null) return;
                      HapticFeedback.selectionClick();
                      FontSizeController.instance.setScale(newScale);
                      AppPreferences.setFontScale(newScale);
                    },
                  ),
                )
              else
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<double>(
                    showSelectedIcon: true,
                    style: SegmentedButton.styleFrom(
                      selectedBackgroundColor:
                          AppTheme.primaryColor.withValues(alpha: 0.14),
                      selectedForegroundColor: AppTheme.primaryColor,
                      side: BorderSide(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.12)
                            : Colors.black.withValues(alpha: 0.08),
                      ),
                    ),
                    segments: const [
                      ButtonSegment(value: 0.9, label: Text('Small')),
                      ButtonSegment(value: 1.0, label: Text('Medium')),
                      ButtonSegment(value: 1.15, label: Text('Large')),
                    ],
                    selected: {currentScale},
                    onSelectionChanged: (newSelection) {
                      HapticFeedback.selectionClick();
                      final newScale = newSelection.first;
                      FontSizeController.instance.setScale(newScale);
                      AppPreferences.setFontScale(newScale);
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTestNotificationButton(bool isDark, bool isIos) {
    if (isIos) {
      return SizedBox(
        width: double.infinity,
        child: CupertinoButton(
          color: isDark
              ? AppTheme.primaryColor.withValues(alpha: 0.18)
              : AppTheme.primaryColor.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(16),
          padding: const EdgeInsets.symmetric(vertical: 13),
          onPressed: () async {
            await PushService.instance.showTestNotification();
            AppToast.show('Test notification triggered!');
          },
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                CupertinoIcons.bell_fill,
                color: AppTheme.primaryColor,
                size: 17,
              ),
              SizedBox(width: 8),
              Text(
                'Test Notification & Sound',
                style: TextStyle(
                  color: AppTheme.primaryColor,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 12),
          side: const BorderSide(color: AppTheme.primaryColor),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        icon: const Icon(
          Icons.send_rounded,
          color: AppTheme.primaryColor,
          size: 18,
        ),
        label: const Text(
          'Test Notification & Sound',
          style: TextStyle(
            color: AppTheme.primaryColor,
            fontWeight: FontWeight.bold,
          ),
        ),
        onPressed: () async {
          await PushService.instance.showTestNotification();
          AppToast.show('Test notification triggered!');
        },
      ),
    );
  }

  Widget _buildDisguiseGuaranteeCard(bool isDark, bool isIos) {
    return _buildCardContainer(
      isDark: isDark,
      isIos: isIos,
      padding: const EdgeInsets.all(16.0),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppTheme.primaryColor.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isIos ? CupertinoIcons.lock_shield_fill : Icons.shield_rounded,
              color: AppTheme.primaryColor,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Calculator Guarantee: The main Calculator disguise screen always stays pitch-black iOS style regardless of theme choice.',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white70 : Colors.black87,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _build3PhoneRow({
    required BuildContext context,
    required ThemeMode currentMode,
    required bool isDark,
    required bool isIos,
    required Color accentColor,
  }) {
    return Row(
      children: [
        _buildPhoneMockupCard(
          context: context,
          title: 'System',
          subtitle: 'Auto Match',
          mode: ThemeMode.system,
          currentMode: currentMode,
          isDark: isDark,
          isIos: isIos,
          accentColor: accentColor,
          gradient: const LinearGradient(
            colors: [Color(0xFFE5E5EA), Color(0xFF1C1C1E)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        const SizedBox(width: 10),
        _buildPhoneMockupCard(
          context: context,
          title: 'Light',
          subtitle: 'Bright Clean',
          mode: ThemeMode.light,
          currentMode: currentMode,
          isDark: isDark,
          isIos: isIos,
          accentColor: accentColor,
          gradient: const LinearGradient(
            colors: [Color(0xFFF2F2F7), Color(0xFFFFFFFF)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        const SizedBox(width: 10),
        _buildPhoneMockupCard(
          context: context,
          title: 'Dark',
          subtitle: 'OLED Black',
          mode: ThemeMode.dark,
          currentMode: currentMode,
          isDark: isDark,
          isIos: isIos,
          accentColor: accentColor,
          gradient: const LinearGradient(
            colors: [Color(0xFF1C1C1E), Color(0xFF000000)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
      ],
    );
  }

  Widget _buildPhoneMockupCard({
    required BuildContext context,
    required String title,
    required String subtitle,
    required ThemeMode mode,
    required ThemeMode currentMode,
    required bool isDark,
    required bool isIos,
    required Color accentColor,
    required Gradient gradient,
  }) {
    final isSelected = currentMode == mode;

    return Expanded(
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          ThemeController.instance.setThemeMode(mode);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF000000) : const Color(0xFFF2F2F7),
            borderRadius: BorderRadius.circular(isIos ? 18 : 16),
            border: isSelected
                ? Border.all(color: AppTheme.primaryColor, width: 1.6)
                : Border.all(color: Colors.transparent, width: 1.6),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: AppTheme.primaryColor.withValues(alpha: 0.25),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: Column(
            children: [
              Container(
                width: 58,
                height: 88,
                decoration: BoxDecoration(
                  gradient: gradient,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.10)
                        : Colors.black.withValues(alpha: 0.06),
                    width: 0.6,
                  ),
                ),
                child: Column(
                  children: [
                    const SizedBox(height: 5),
                    Container(
                      width: 14,
                      height: 3,
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white54 : Colors.black38,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      margin: const EdgeInsets.only(left: 14, right: 6),
                      height: 10,
                      decoration: BoxDecoration(
                        color: accentColor,
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      margin: const EdgeInsets.only(left: 6, right: 18),
                      height: 10,
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white24 : Colors.black12,
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                  color: isSelected
                      ? AppTheme.primaryColor
                      : (isDark ? Colors.white70 : Colors.black87),
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 10,
                  color: AppTheme.subtitleGrey,
                ),
              ),
              const SizedBox(height: 6),
              Icon(
                isSelected
                    ? (isIos
                        ? CupertinoIcons.check_mark_circled_solid
                        : Icons.check_circle_rounded)
                    : (isIos
                        ? CupertinoIcons.circle
                        : Icons.radio_button_unchecked_rounded),
                size: 18,
                color: isSelected
                    ? AppTheme.primaryColor
                    : Colors.grey.shade400,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNotificationSoundSection(
    BuildContext context,
    bool isDark,
    bool isIos,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader('NOTIFICATION TONE & SOUNDS', isDark, isIos),
        const SizedBox(height: 8),
        ValueListenableBuilder<String>(
          valueListenable: AppPreferences.notificationSoundNotifier,
          builder: (context, currentSound, _) {
            final soundName = AppPreferences.getNotificationSoundLabel(
              currentSound,
            );
            return _buildCardContainer(
              isDark: isDark,
              isIos: isIos,
              child: ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(isIos ? 20 : 16),
                ),
                leading: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: AppTheme.primaryColor.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    isIos
                        ? CupertinoIcons.speaker_2_fill
                        : Icons.notifications_active_rounded,
                    color: AppTheme.primaryColor,
                    size: 19,
                  ),
                ),
                title: const Text(
                  'Message Notification Sound',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  soundName,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.subtitleGrey,
                  ),
                ),
                trailing: Icon(
                  isIos
                      ? CupertinoIcons.chevron_forward
                      : Icons.chevron_right_rounded,
                  size: 18,
                  color: AppTheme.subtitleGrey,
                ),
                onTap: () => _showNotificationSoundPicker(
                  context,
                  currentSound,
                  isDark,
                  isIos,
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  void _showNotificationSoundPicker(
    BuildContext context,
    String currentSound,
    bool isDark,
    bool isIos,
  ) {
    final AudioPlayer player = AudioPlayer();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        String selected = currentSound;
        String? playingSound;

        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppTheme.subtitleGrey.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Notification Sound',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Select a custom tone for incoming chat notifications',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppTheme.subtitleGrey,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ...AppPreferences.notificationSounds.entries.map((entry) {
                      final soundKey = entry.key;
                      final soundLabel = entry.value['name'] ?? 'Tone';
                      final fileName = entry.value['file'] ?? '$soundKey.wav';
                      final isSelected = selected == soundKey;
                      final isPlaying = playingSound == soundKey;

                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? AppTheme.primaryColor.withValues(alpha: 0.1)
                              : (isDark
                                  ? const Color(0xFF2C2C2E)
                                  : const Color(0xFFF2F2F7)),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isSelected
                                ? AppTheme.primaryColor
                                : Colors.transparent,
                            width: 1.5,
                          ),
                        ),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          leading: IconButton(
                            icon: Icon(
                              isPlaying
                                  ? (isIos
                                      ? CupertinoIcons.stop_circle_fill
                                      : Icons.stop_circle_rounded)
                                  : (isIos
                                      ? CupertinoIcons.play_circle_fill
                                      : Icons.play_circle_fill_rounded),
                              color: AppTheme.primaryColor,
                              size: 28,
                            ),
                            onPressed: () async {
                              try {
                                if (isPlaying) {
                                  await player.stop();
                                  setSheetState(() => playingSound = null);
                                } else {
                                  await player.stop();
                                  setSheetState(() => playingSound = soundKey);
                                  await player.play(
                                    AssetSource('sounds/$fileName'),
                                  );
                                  player.onPlayerComplete.listen((_) {
                                    setSheetState(() => playingSound = null);
                                  });
                                }
                              } catch (e) {
                                debugPrint(
                                  '[AudioPlayer] Error playing sound: $e',
                                );
                                setSheetState(() => playingSound = null);
                              }
                            },
                          ),
                          title: Text(
                            soundLabel,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                              color: isSelected
                                  ? AppTheme.primaryColor
                                  : (isDark ? Colors.white : Colors.black87),
                            ),
                          ),
                          trailing: isSelected
                              ? Icon(
                                  isIos
                                      ? CupertinoIcons.check_mark_circled_solid
                                      : Icons.check_circle_rounded,
                                  color: AppTheme.primaryColor,
                                )
                              : null,
                          onTap: () async {
                            setSheetState(() => selected = soundKey);
                            try {
                              await player.stop();
                              setSheetState(() => playingSound = soundKey);
                              await player.play(
                                AssetSource('sounds/$fileName'),
                              );
                              player.onPlayerComplete.listen((_) {
                                setSheetState(() => playingSound = null);
                              });
                            } catch (_) {}
                          },
                        ),
                      );
                    }),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryColor,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: () async {
                          await player.stop();
                          await player.dispose();
                          await AppPreferences.setNotificationSound(selected);
                          if (sheetContext.mounted) {
                            Navigator.pop(sheetContext);
                            AppToast.show(
                              'Notification sound set to ${AppPreferences.getNotificationSoundLabel(selected)}',
                            );
                          }
                        },
                        child: const Text(
                          'Save Notification Sound',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ).then((_) {
      player.stop();
      player.dispose();
    });
  }
}
