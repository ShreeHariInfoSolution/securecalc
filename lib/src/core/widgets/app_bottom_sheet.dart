import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// Semantic tone for [AppBottomSheet] icon badge and primary action styling.
enum AppSheetTone {
  primary,
  destructive,
  warning,
  success,
  neutral,
}

/// Reusable premium bottom sheet component for confirmations, text inputs,
/// permission prompts, informational views, and custom modal sheets.
///
/// Matches the app's iOS / frosted-glass visual language across light and dark
/// themes with safe-area, keyboard-insets, and haptic feedback built in.
class AppBottomSheet extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final bool showDragHandle;
  final bool showCloseButton;
  final VoidCallback? onClose;

  const AppBottomSheet({
    super.key,
    required this.child,
    this.padding,
    this.showDragHandle = true,
    this.showCloseButton = false,
    this.onClose,
  });

  static Color toneColor(AppSheetTone tone, bool isDark) {
    switch (tone) {
      case AppSheetTone.primary:
        return AppTheme.primaryColor;
      case AppSheetTone.destructive:
        return isDark ? const Color(0xFFFF453A) : const Color(0xFFFF3B30);
      case AppSheetTone.warning:
        return isDark ? const Color(0xFFFF9F0A) : const Color(0xFFFF9500);
      case AppSheetTone.success:
        return AppTheme.onlineGreen;
      case AppSheetTone.neutral:
        return isDark ? Colors.white70 : Colors.black87;
    }
  }

  /// Presents a custom [child] inside the unified frosted bottom-sheet chrome.
  static Future<T?> showCustom<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    bool isDismissible = true,
    bool enableDrag = true,
    bool useRootNavigator = false,
    bool showDragHandle = true,
    bool showCloseButton = false,
    EdgeInsetsGeometry? padding,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      useRootNavigator: useRootNavigator,
      isDismissible: isDismissible,
      enableDrag: enableDrag,
      backgroundColor: Colors.transparent,
      barrierColor: AppTheme.overlayScrim(isDark),
      builder: (sheetCtx) {
        return AppBottomSheet(
          showDragHandle: showDragHandle,
          showCloseButton: showCloseButton,
          padding: padding,
          onClose: () => Navigator.of(sheetCtx).pop(),
          child: builder(sheetCtx),
        );
      },
    );
  }

  /// Shows a premium confirmation bottom sheet returning `true` on confirm,
  /// `false` on cancel, or `null` if dismissed.
  static Future<bool?> showConfirm(
    BuildContext context, {
    required String title,
    String? message,
    String confirmLabel = 'Confirm',
    String cancelLabel = 'Cancel',
    IconData? icon,
    AppSheetTone tone = AppSheetTone.primary,
    Color? accentColor,
    Widget? extraContent,
    bool isDismissible = true,
    bool useRootNavigator = false,
    bool showWarningBanner = false,
  }) {
    HapticFeedback.selectionClick();
    return showCustom<bool>(
      context,
      isDismissible: isDismissible,
      enableDrag: isDismissible,
      useRootNavigator: useRootNavigator,
      builder: (sheetCtx) {
        final isDark = Theme.of(sheetCtx).brightness == Brightness.dark;
        final color = accentColor ?? toneColor(tone, isDark);
        final isDestructive = tone == AppSheetTone.destructive;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              AppSheetIconBadge(icon: icon, color: color),
              const SizedBox(height: 14),
            ],
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
                color: AppTheme.primaryText(isDark),
              ),
            ),
            if (message != null && message.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              if (showWarningBanner)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: isDark ? 0.14 : 0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: color.withValues(alpha: 0.28),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        CupertinoIcons.exclamationmark_triangle_fill,
                        size: 18,
                        color: color,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          message,
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.4,
                            fontWeight: FontWeight.w500,
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.90)
                                : Colors.black87,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.42,
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.72)
                          : Colors.black.withValues(alpha: 0.65),
                    ),
                  ),
                ),
            ],
            if (extraContent != null) ...[
              const SizedBox(height: 14),
              extraContent,
            ],
            const SizedBox(height: 22),
            AppSheetPrimaryButton(
              label: confirmLabel,
              color: color,
              onPressed: () {
                if (isDestructive) {
                  HapticFeedback.mediumImpact();
                } else {
                  HapticFeedback.selectionClick();
                }
                Navigator.of(sheetCtx).pop(true);
              },
            ),
            const SizedBox(height: 10),
            AppSheetSecondaryButton(
              label: cancelLabel,
              onPressed: () => Navigator.of(sheetCtx).pop(false),
            ),
          ],
        );
      },
    );
  }

  /// Shows a keyboard-aware single-field input bottom sheet (e.g. Create Folder,
  /// Rename Item). Returns the trimmed non-empty string or `null` if cancelled.
  static Future<String?> showInput(
    BuildContext context, {
    required String title,
    String? subtitle,
    String initialValue = '',
    String placeholder = '',
    String confirmLabel = 'Save',
    String cancelLabel = 'Cancel',
    IconData? icon,
    AppSheetTone tone = AppSheetTone.primary,
    TextInputAction textInputAction = TextInputAction.done,
    int? maxLength,
    String? Function(String value)? validator,
  }) {
    HapticFeedback.selectionClick();
    return showCustom<String>(
      context,
      builder: (sheetCtx) => _AppSheetInputBody(
        title: title,
        subtitle: subtitle,
        initialValue: initialValue,
        placeholder: placeholder,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        icon: icon,
        tone: tone,
        textInputAction: textInputAction,
        maxLength: maxLength,
        validator: validator,
      ),
    );
  }

  /// Shows an informational or scrollable content bottom sheet (e.g. Privacy Policy).
  static Future<void> showInfo(
    BuildContext context, {
    required String title,
    String? message,
    Widget? content,
    String closeLabel = 'Close',
    IconData? icon,
    AppSheetTone tone = AppSheetTone.primary,
    bool showCloseButton = true,
  }) {
    HapticFeedback.selectionClick();
    return showCustom<void>(
      context,
      showCloseButton: showCloseButton,
      builder: (sheetCtx) {
        final isDark = Theme.of(sheetCtx).brightness == Brightness.dark;
        final color = toneColor(tone, isDark);
        final maxBodyHeight = MediaQuery.sizeOf(sheetCtx).height * 0.56;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              AppSheetIconBadge(icon: icon, color: color),
              const SizedBox(height: 12),
            ],
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
                color: AppTheme.primaryText(isDark),
              ),
            ),
            const SizedBox(height: 14),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxBodyHeight),
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: content ??
                    Text(
                      message ?? '',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.5,
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.78)
                            : Colors.black.withValues(alpha: 0.72),
                      ),
                    ),
              ),
            ),
            const SizedBox(height: 20),
            AppSheetPrimaryButton(
              label: closeLabel,
              color: color,
              onPressed: () => Navigator.of(sheetCtx).pop(),
            ),
          ],
        );
      },
    );
  }

  /// Shows a permission-request rationale bottom sheet with an action to open Settings.
  static Future<void> showPermission(
    BuildContext context, {
    required String title,
    required String message,
    required VoidCallback onOpenSettings,
    IconData icon = CupertinoIcons.lock_shield_fill,
    String openSettingsLabel = 'Open Settings',
    String cancelLabel = 'Cancel',
    AppSheetTone tone = AppSheetTone.primary,
  }) async {
    final open = await showConfirm(
      context,
      title: title,
      message: message,
      icon: icon,
      tone: tone,
      confirmLabel: openSettingsLabel,
      cancelLabel: cancelLabel,
    );
    if (open == true) {
      onOpenSettings();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final bottomInset = media.viewInsets.bottom;
    final bottomSafe = media.padding.bottom;
    const topRadius = BorderRadius.vertical(top: Radius.circular(28));

    final surfaceColor = isDark
        ? const Color(0xF21C1C1E)
        : const Color(0xFAFFFFFF);

    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: media.size.height * 0.90,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: topRadius,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.16),
                blurRadius: 32,
                offset: const Offset(0, -8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: topRadius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: surfaceColor,
                  borderRadius: topRadius,
                  border: Border(
                    top: BorderSide(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.16)
                          : Colors.black.withValues(alpha: 0.08),
                      width: 0.8,
                    ),
                  ),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: Stack(
                    children: [
                      // Subtle top specular highlight
                      Positioned(
                        top: 0,
                        left: 48,
                        right: 48,
                        height: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Colors.white.withValues(alpha: 0),
                                Colors.white.withValues(alpha: isDark ? 0.25 : 0.85),
                                Colors.white.withValues(alpha: 0),
                              ],
                            ),
                          ),
                        ),
                      ),
                      SingleChildScrollView(
                        physics: const ClampingScrollPhysics(),
                        padding: padding ??
                            EdgeInsets.fromLTRB(
                              20,
                              showDragHandle ? 10 : 20,
                              20,
                              bottomInset > 0
                                  ? 18
                                  : math.max(20.0, bottomSafe + 12.0),
                            ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (showDragHandle || showCloseButton)
                              SizedBox(
                                height: showCloseButton ? 32 : 16,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    if (showDragHandle)
                                      Align(
                                        alignment: Alignment.topCenter,
                                        child: Container(
                                          width: 38,
                                          height: 4.5,
                                          margin: const EdgeInsets.only(top: 2),
                                          decoration: BoxDecoration(
                                            color: isDark
                                                ? Colors.white.withValues(alpha: 0.24)
                                                : Colors.black.withValues(alpha: 0.16),
                                            borderRadius: BorderRadius.circular(99),
                                          ),
                                        ),
                                      ),
                                    if (showCloseButton)
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: GestureDetector(
                                          onTap: () {
                                            HapticFeedback.selectionClick();
                                            if (onClose != null) {
                                              onClose!();
                                            } else {
                                              Navigator.of(context).pop();
                                            }
                                          },
                                          child: Container(
                                            width: 30,
                                            height: 30,
                                            decoration: BoxDecoration(
                                              color: isDark
                                                  ? const Color(0xFF3A3A3C)
                                                  : const Color(0xFFE5E5EA),
                                              shape: BoxShape.circle,
                                            ),
                                            child: Icon(
                                              Icons.close_rounded,
                                              size: 18,
                                              color: isDark
                                                  ? Colors.white
                                                  : Colors.black87,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            if (showDragHandle || showCloseButton)
                              const SizedBox(height: 8),
                            child,
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Circular tinted icon badge used at the top of bottom sheets.
class AppSheetIconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;

  const AppSheetIconBadge({
    super.key,
    required this.icon,
    required this.color,
    this.size = 56,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color.withValues(alpha: isDark ? 0.24 : 0.16),
            color.withValues(alpha: isDark ? 0.12 : 0.08),
          ],
        ),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.38 : 0.28),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: isDark ? 0.18 : 0.12),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Icon(
        icon,
        size: size * 0.48,
        color: color,
      ),
    );
  }
}

/// Full-width primary or destructive CTA button for [AppBottomSheet].
class AppSheetPrimaryButton extends StatelessWidget {
  final String label;
  final Color color;
  final VoidCallback? onPressed;

  const AppSheetPrimaryButton({
    super.key,
    required this.label,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        borderRadius: BorderRadius.circular(15),
        color: color,
        disabledColor: color.withValues(alpha: 0.45),
        onPressed: onPressed,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

/// Full-width subtle secondary / cancel button for [AppBottomSheet].
class AppSheetSecondaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;

  const AppSheetSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        borderRadius: BorderRadius.circular(15),
        color: isDark
            ? Colors.white.withValues(alpha: 0.10)
            : Colors.black.withValues(alpha: 0.06),
        onPressed: () {
          HapticFeedback.selectionClick();
          onPressed?.call();
        },
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
            color: AppTheme.primaryText(isDark),
          ),
        ),
      ),
    );
  }
}

class _AppSheetInputBody extends StatefulWidget {
  final String title;
  final String? subtitle;
  final String initialValue;
  final String placeholder;
  final String confirmLabel;
  final String cancelLabel;
  final IconData? icon;
  final AppSheetTone tone;
  final TextInputAction textInputAction;
  final int? maxLength;
  final String? Function(String value)? validator;

  const _AppSheetInputBody({
    required this.title,
    required this.subtitle,
    required this.initialValue,
    required this.placeholder,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.icon,
    required this.tone,
    required this.textInputAction,
    required this.maxLength,
    required this.validator,
  });

  @override
  State<_AppSheetInputBody> createState() => _AppSheetInputBodyState();
}

class _AppSheetInputBodyState extends State<_AppSheetInputBody> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    if (widget.initialValue.isNotEmpty) {
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.initialValue.length,
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (widget.validator != null) {
      final err = widget.validator!(value);
      if (err != null) {
        HapticFeedback.lightImpact();
        setState(() => _errorText = err);
        return;
      }
    } else if (value.isEmpty) {
      HapticFeedback.lightImpact();
      setState(() => _errorText = 'Please enter a value');
      return;
    }
    HapticFeedback.selectionClick();
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = AppBottomSheet.toneColor(widget.tone, isDark);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.icon != null) ...[
          AppSheetIconBadge(icon: widget.icon!, color: color, size: 50),
          const SizedBox(height: 12),
        ],
        Text(
          widget.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: AppTheme.primaryText(isDark),
          ),
        ),
        if (widget.subtitle != null && widget.subtitle!.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            widget.subtitle!,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: isDark
                  ? Colors.white.withValues(alpha: 0.70)
                  : Colors.black.withValues(alpha: 0.62),
            ),
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _controller,
          autofocus: true,
          maxLength: widget.maxLength,
          textInputAction: widget.textInputAction,
          onSubmitted: (_) => _submit(),
          onChanged: (_) {
            if (_errorText != null) {
              setState(() => _errorText = null);
            }
          },
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w500,
            color: AppTheme.primaryText(isDark),
          ),
          decoration: InputDecoration(
            hintText: widget.placeholder,
            hintStyle: TextStyle(
              color: isDark ? Colors.white38 : Colors.black38,
            ),
            counterText: '',
            filled: true,
            fillColor: isDark
                ? const Color(0xFF2C2C2E)
                : const Color(0xFFF2F2F7),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(
                color: color.withValues(alpha: 0.65),
                width: 1.4,
              ),
            ),
            suffixIcon: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder: (context, val, _) {
                if (val.text.isEmpty) return const SizedBox.shrink();
                return IconButton(
                  icon: Icon(
                    CupertinoIcons.xmark_circle_fill,
                    size: 18,
                    color: isDark ? Colors.white38 : Colors.black38,
                  ),
                  onPressed: () {
                    _controller.clear();
                    if (_errorText != null) {
                      setState(() => _errorText = null);
                    }
                  },
                );
              },
            ),
          ),
        ),
        if (_errorText != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _errorText!,
              style: TextStyle(
                color: isDark
                    ? const Color(0xFFFF453A)
                    : const Color(0xFFFF3B30),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: AppSheetSecondaryButton(
                label: widget.cancelLabel,
                onPressed: () => Navigator.of(context).pop(null),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: AppSheetPrimaryButton(
                label: widget.confirmLabel,
                color: color,
                onPressed: _submit,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
