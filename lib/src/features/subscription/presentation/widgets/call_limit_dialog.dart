import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_bottom_sheet.dart';
import '../../domain/services/subscription_service.dart';

/// Displays a premium bottom sheet when the 15-minute free call quota
/// has been exhausted (either via pre-check, 402 ack, or server `quota_exceeded`).
class CallLimitDialog extends StatelessWidget {
  final String message;

  /// Single Phase-2 hook where the Upgrade action will be wired once IAP/gateway is enabled.
  final VoidCallback? onUpgradeTap;

  const CallLimitDialog({
    super.key,
    required this.message,
    this.onUpgradeTap,
  });

  static bool _isShowing = false;

  static Future<void> show(
    BuildContext context, {
    String? serverMessage,
    VoidCallback? onUpgradeTap,
  }) async {
    if (_isShowing) return;
    _isShowing = true;
    HapticFeedback.mediumImpact();

    final cleanMessage =
        (serverMessage != null && serverMessage.trim().isNotEmpty)
            ? serverMessage.trim()
            : 'Your 15-minute free call limit has been reached.';

    try {
      await AppBottomSheet.showCustom<void>(
        context,
        showCloseButton: true,
        builder: (ctx) => CallLimitDialog(
          message: cleanMessage,
          onUpgradeTap: onUpgradeTap == null
              ? null
              : () {
                  Navigator.of(ctx).pop();
                  onUpgradeTap();
                },
        ),
      );
    } finally {
      _isShowing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final quota = SubscriptionService.instance.current.callQuota;
    final totalMin = quota.limitSeconds > 0 ? (quota.limitSeconds / 60).round() : 15;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 58,
          height: 58,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFFF9F0A), Color(0xFFFF5A52)],
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFFF7A2F).withValues(alpha: 0.28),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: const Icon(
            CupertinoIcons.timer_fill,
            color: Colors.white,
            size: 28,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Free Call Limit Reached',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: AppTheme.primaryText(isDark),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            height: 1.4,
            color: isDark
                ? Colors.white.withValues(alpha: 0.76)
                : Colors.black.withValues(alpha: 0.68),
          ),
        ),
        const SizedBox(height: 16),

        // Usage indicator
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 12,
          ),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      'Free Voice & Video Time',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.secondaryText(isDark),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '$totalMin / $totalMin min used',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFFF5A52),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: 1.0,
                  minHeight: 6,
                  backgroundColor: isDark
                      ? Colors.white.withValues(alpha: 0.12)
                      : Colors.black.withValues(alpha: 0.08),
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    Color(0xFFFF5A52),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Single Phase-2 upgrade placeholder slot (disabled in Phase 1)
        if (onUpgradeTap != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppSheetPrimaryButton(
              label: 'Upgrade to Pro',
              color: AppTheme.primaryColor,
              onPressed: onUpgradeTap,
            ),
          )
        else
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            decoration: BoxDecoration(
              color: AppTheme.primaryColor.withValues(
                alpha: isDark ? 0.14 : 0.08,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  CupertinoIcons.sparkles,
                  size: 14,
                  color: AppTheme.primaryColor.withValues(alpha: 0.85),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Pro upgrades coming soon',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.primaryColor.withValues(alpha: 0.9),
                    ),
                  ),
                ),
              ],
            ),
          ),

        if (onUpgradeTap != null)
          AppSheetSecondaryButton(
            label: 'OK',
            onPressed: () => Navigator.of(context).pop(),
          )
        else
          AppSheetPrimaryButton(
            label: 'OK',
            color: AppTheme.primaryColor,
            onPressed: () => Navigator.of(context).pop(),
          ),
      ],
    );
  }
}
