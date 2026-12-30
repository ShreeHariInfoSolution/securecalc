import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../domain/models/subscription_plan.dart';
import '../../domain/services/iap_purchase_service.dart';
import '../../domain/services/subscription_service.dart';

/// Displays the user's current plan (Pro vs Free), renewal/expiry details,
/// remaining 15-min call quota, and upgrade/manage/restore actions inside
/// Vault Settings (`SecretSettingsPage`).
class PlanStatusCard extends StatelessWidget {
  final VoidCallback? onUpgradeTap;
  final VoidCallback? onManageTap;
  final VoidCallback? onRestoreTap;

  const PlanStatusCard({
    super.key,
    this.onUpgradeTap,
    this.onManageTap,
    this.onRestoreTap,
  });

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

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    return '${_months[local.month - 1]} ${local.day}, ${local.year}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ValueListenableBuilder<SubscriptionPlan>(
      valueListenable: SubscriptionService.instance.planNotifier,
      builder: (context, plan, _) {
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 280),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeIn,
          child: plan.isPro
              ? _buildProCard(isDark, plan)
              : _buildFreeCard(isDark, plan),
        );
      },
    );
  }

  Widget _buildProCard(bool isDark, SubscriptionPlan plan) {
    final activeSub = plan.activeSubscription;
    final expiresAt = activeSub?.expiresAt ?? plan.subscriptionExpiresAt;
    final sourceLabel = plan.sourceDisplayLabel;

    final String subtitle;
    if (activeSub != null && activeSub.isInGracePeriod) {
      subtitle = 'Grace period · update payment method in $sourceLabel';
    } else if (activeSub != null &&
        activeSub.isCanceled &&
        expiresAt != null) {
      subtitle = 'Expires ${_formatDate(expiresAt)} · Auto-renew off';
    } else if (activeSub != null && expiresAt != null) {
      final prefix = activeSub.isTrial ? 'Trial ends' : 'Renews';
      subtitle =
          '${activeSub.tierLabel} · $prefix ${_formatDate(expiresAt)} ($sourceLabel)';
    } else if (expiresAt != null && plan.isStoreManaged) {
      subtitle = 'Active until ${_formatDate(expiresAt)} ($sourceLabel)';
    } else {
      subtitle = 'Pro: unlimited calls, no ads';
    }

    final badgeLabel = activeSub != null && activeSub.isTrial
        ? 'TRIAL'
        : 'PRO';
    final badgeColor = activeSub != null && activeSub.isInGracePeriod
        ? const Color(0xFFFF9F0A)
        : AppTheme.onlineGreen;
    final showManage = plan.isStoreManaged || onManageTap != null;

    return Container(
      key: const ValueKey('plan_pro'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [const Color(0xFF14273D), const Color(0xFF1B1F2E)]
              : [const Color(0xFFEAF3FF), const Color(0xFFF5F9FF)],
        ),
        border: Border.all(
          color: AppTheme.primaryColor.withValues(alpha: isDark ? 0.35 : 0.22),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: AppTheme.primaryColor.withValues(alpha: isDark ? 0.12 : 0.06),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF0A84FF), Color(0xFF30D158)],
                  ),
                ),
                child: const Icon(
                  CupertinoIcons.checkmark_seal_fill,
                  color: Colors.white,
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            'SecureCalc Pro',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                              color: AppTheme.primaryText(isDark),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(
                              alpha: isDark ? 0.22 : 0.16,
                            ),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            badgeLabel,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                              color: badgeColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.72)
                            : Colors.black.withValues(alpha: 0.62),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (showManage) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onManageTap ??
                    () => IapPurchaseService.instance.openManageSubscriptions(),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  backgroundColor: AppTheme.primaryColor.withValues(
                    alpha: isDark ? 0.16 : 0.10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                icon: const Icon(
                  CupertinoIcons.arrow_up_right_square,
                  size: 14,
                  color: AppTheme.primaryColor,
                ),
                label: const Text(
                  'Manage Subscription',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryColor,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFreeCard(bool isDark, SubscriptionPlan plan) {
    final quota = plan.callQuota;
    final remainingFraction = quota.remainingFraction;
    final remSec = quota.remainingSeconds ?? 0;
    final isExhausted = quota.isExhausted;
    final isLow = !isExhausted && remSec <= 180;

    final barColor = isExhausted
        ? const Color(0xFFFF5A52)
        : (isLow ? const Color(0xFFFF9F0A) : AppTheme.primaryColor);

    return Container(
      key: const ValueKey('plan_free'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: barColor.withValues(alpha: isDark ? 0.20 : 0.12),
                ),
                child: Icon(
                  isExhausted
                      ? CupertinoIcons.timer_fill
                      : CupertinoIcons.phone_badge_plus,
                  color: barColor,
                  size: 21,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            'Standard Plan',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                              color: AppTheme.primaryText(isDark),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.10)
                                : Colors.black.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            'FREE',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                              color: AppTheme.secondaryText(isDark),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Free: ${quota.remainingSummaryLabel}',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: barColor,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                CallQuota.formatDurationClock(remSec),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: AppTheme.primaryText(isDark),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: TweenAnimationBuilder<double>(
              duration: const Duration(milliseconds: 400),
              curve: Curves.easeOutCubic,
              tween: Tween<double>(
                begin: remainingFraction,
                end: remainingFraction,
              ),
              builder: (context, value, _) {
                return LinearProgressIndicator(
                  value: value,
                  minHeight: 7,
                  backgroundColor: isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : Colors.black.withValues(alpha: 0.07),
                  valueColor: AlwaysStoppedAnimation<Color>(barColor),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isExhausted
                          ? 'Voice & video call quota used'
                          : 'Voice & video share a 15-min quota',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.secondaryText(isDark),
                      ),
                    ),
                    if (onRestoreTap != null) ...[
                      const SizedBox(height: 2),
                      GestureDetector(
                        onTap: onRestoreTap,
                        child: Text(
                          'Restore Purchases',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.primaryColor.withValues(alpha: 0.9),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (onUpgradeTap != null)
                GestureDetector(
                  onTap: onUpgradeTap,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryColor,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: const Text(
                      'Upgrade',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryColor.withValues(
                      alpha: isDark ? 0.14 : 0.09,
                    ),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: const Text(
                    'Upgrade coming soon',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.primaryColor,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
