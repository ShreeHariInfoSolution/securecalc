import 'package:flutter/material.dart';

import 'bubble_grouping.dart';

/// Shared theme-model use for the adaptive date pill.
import '../../../../../core/config/shared_chat_theme.dart';

/// Formats and displays day/time headers between message groups without
/// requiring the `intl` package.
class TimeHeader extends StatelessWidget {
  final DateTime timestamp;

  /// Optional adaptive colors resolved by the caller from the active chat
  /// theme / wallpaper. When omitted the pill falls back to brightness-derived
  /// defaults (kept for previews / non-chat contexts).
  final Color? pillColor;
  final Color? foregroundColor;

  const TimeHeader({
    super.key,
    required this.timestamp,
    this.pillColor,
    this.foregroundColor,
  });

  /// Resolves the date-pill background so it stays legible over the chat
  /// wallpaper/theme rather than a hard-coded black/white overlay.
  static Color pillBackground(bool isDark, {SharedChatTheme? theme}) {
    // Custom bubble color drives the most explicit intent; fall back to
    // brightness-based glass pill otherwise.
    final bubble = theme?.color;
    if (bubble != null) {
      // Blend the bubble color into the pill at low alpha for an adaptive tint.
      return bubble.withValues(alpha: 0.55);
    }
    return isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.055);
  }

  static Color pillForeground(bool isDark, {SharedChatTheme? theme}) {
    final bubble = theme?.color;
    if (bubble != null && bubble.computeLuminance() < 0.4) {
      return Colors.white;
    }
    return isDark ? const Color(0xFFD1D1D6) : const Color(0xFF8E8E93);
  }

  static const _months = [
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

  static String formatTime(DateTime timestamp) {
    final local = timestamp.toLocal();
    final hour24 = local.hour;
    final hour = hour24 > 12 ? hour24 - 12 : (hour24 == 0 ? 12 : hour24);
    final minute = local.minute.toString().padLeft(2, '0');
    final period = hour24 >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
  }

  static String formatHeader(DateTime timestamp, {DateTime? now}) {
    final local = timestamp.toLocal();
    final ref = (now ?? DateTime.now()).toLocal();
    final day = DateTime(local.year, local.month, local.day);
    final today = DateTime(ref.year, ref.month, ref.day);
    final timeStr = formatTime(local);

    if (day == today) return 'Today at $timeStr';
    if (day == today.subtract(const Duration(days: 1))) {
      return 'Yesterday at $timeStr';
    }
    return '${local.day} ${_months[local.month - 1]} ${local.year} at $timeStr';
  }

  static bool shouldShow(DateTime? previousTimestamp, DateTime currentTimestamp) {
    if (previousTimestamp == null) return true;
    return !BubbleGrouping.sameLocalDay(previousTimestamp, currentTimestamp);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = pillColor ?? pillBackground(isDark);
    final fg = foregroundColor ?? pillForeground(isDark);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.10),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Text(
            formatHeader(timestamp),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}

class DateLabel extends StatelessWidget {
  final String text;

  /// Optional adaptive foreground so the label stays legible over wallpapers.
  final Color? color;

  const DateLabel(this.text, {super.key, this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 13),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: color ?? const Color(0xFF8E8E93),
          fontSize: 13,
          fontWeight: FontWeight.w500,
          letterSpacing: .1,
        ),
      ),
    );
  }
}
