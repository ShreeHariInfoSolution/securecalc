import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../domain/services/notification_readiness_service.dart';

class NotificationReadinessBanner extends StatelessWidget {
  final bool isDark;
  final bool isIosOverride;

  const NotificationReadinessBanner({
    super.key,
    required this.isDark,
    this.isIosOverride = false,
  });

  @override
  Widget build(BuildContext context) {
    final service = NotificationReadinessService.instance;
    return ValueListenableBuilder<bool>(
      valueListenable: service.bannerDismissedNotifier,
      builder: (context, dismissed, _) {
        if (dismissed) return const SizedBox.shrink();
        return ValueListenableBuilder<NotificationReadinessStatus>(
          valueListenable: service.statusNotifier,
          builder: (context, status, _) {
            if (!status.needsAttention) return const SizedBox.shrink();

            final isIos = isIosOverride || Platform.isIOS;
            final String title;
            final String subtitle;
            final String primaryLabel;
            final VoidCallback onPrimaryTap;
            String? secondaryLabel;
            VoidCallback? onSecondaryTap;

            if (isIos) {
              title = 'Notifications are off';
              subtitle =
                  'Calls still ring via CallKit, but message banners and closed-app delivery ticks need Notifications enabled.';
              primaryLabel = 'Open Settings';
              onPrimaryTap = () => unawaited(service.openNotificationSettings());
            } else if (!status.notificationsEnabled) {
              title = 'OS notifications are disabled';
              subtitle = status.canDrawOverlays
                  ? 'Delivery ticks & overlay wake calls stay active, or re-enable system notifications.'
                  : 'Delivery ticks still work. Enable notifications or Display Over Other Apps so locked calls ring full-screen.';
              primaryLabel = 'Enable Notifications';
              onPrimaryTap = () => unawaited(service.openNotificationSettings());
              if (!status.canDrawOverlays) {
                secondaryLabel = 'Overlay Backup';
                onSecondaryTap = () => unawaited(service.openOverlaySettings());
              }
            } else if (!status.callChannelEnabled) {
              title = 'Incoming call channel muted';
              subtitle =
                  'Turn on the Incoming Calls channel so calls ring and wake the screen normally.';
              primaryLabel = 'Fix Call Channel';
              onPrimaryTap = () => unawaited(
                service.openNotificationSettings(channelId: 'incoming_calls'),
              );
            } else {
              title = 'Full-screen call alerts disabled';
              subtitle =
                  'Allow Full-Screen Intent in Settings so calls pop up over the lock screen.';
              primaryLabel = 'Allow Full-Screen';
              onPrimaryTap =
                  () => unawaited(service.openFullScreenIntentSettings());
            }

            return Container(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF2B2111)
                    : const Color(0xFFFFF8EB),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.notifications_off_outlined,
                        color: Color(0xFFD97706),
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              subtitle,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.35,
                                color: isDark
                                    ? Colors.white70
                                    : Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      InkWell(
                        onTap: service.dismissBanner,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: isDark ? Colors.white54 : Colors.black45,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilledButton.tonal(
                        onPressed: onPrimaryTap,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          primaryLabel,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (secondaryLabel != null && onSecondaryTap != null)
                        OutlinedButton(
                          onPressed: onSecondaryTap,
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            secondaryLabel,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class NotificationReadinessSettingsCard extends StatefulWidget {
  final bool isDark;

  const NotificationReadinessSettingsCard({
    super.key,
    required this.isDark,
  });

  @override
  State<NotificationReadinessSettingsCard> createState() =>
      _NotificationReadinessSettingsCardState();
}

class _NotificationReadinessSettingsCardState
    extends State<NotificationReadinessSettingsCard> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(NotificationReadinessService.instance.refresh(force: true));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(NotificationReadinessService.instance.refresh(force: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = NotificationReadinessService.instance;
    final isDark = widget.isDark;

    return ValueListenableBuilder<NotificationReadinessStatus>(
      valueListenable: service.statusNotifier,
      builder: (context, status, _) {
        final isAndroid = Platform.isAndroid;
        final isIos = Platform.isIOS;

        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.03),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Material(
            color: isDark ? AppTheme.darkSurface : Colors.white,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: Row(
                    children: [
                      Icon(
                        status.needsAttention
                            ? Icons.warning_amber_rounded
                            : Icons.verified_user_outlined,
                        size: 20,
                        color: status.needsAttention
                            ? const Color(0xFFD97706)
                            : AppTheme.onlineGreen,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Call & Delivery Reliability',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    ],
                  ),
                ),
                _ReadinessRow(
                  isDark: isDark,
                  title: 'OS Notifications',
                  subtitle: isIos
                      ? (status.notificationsEnabled
                          ? 'Banners and background delivery sync active'
                          : 'Off — CallKit calls still ring; open Settings to restore message banners')
                      : (status.notificationsEnabled
                          ? 'Enabled'
                          : 'Blocked — message delivery ACKs stay active; foreground calls ring in-app'),
                  isOk: status.notificationsEnabled,
                  actionLabel: status.notificationsEnabled ? 'Manage' : 'Enable',
                  onTap: () => unawaited(service.openNotificationSettings()),
                ),
                if (isAndroid) ...[
                  _divider(isDark),
                  _ReadinessRow(
                    isDark: isDark,
                    title: 'Incoming Call Channel',
                    subtitle: status.callChannelEnabled
                        ? 'High-priority ringing enabled'
                        : 'Channel muted or blocked',
                    isOk: status.callChannelEnabled,
                    actionLabel: status.callChannelEnabled ? 'Manage' : 'Fix',
                    onTap: () => unawaited(
                      service.openNotificationSettings(
                        channelId: 'incoming_calls',
                      ),
                    ),
                  ),
                  if (status.sdkInt >= 34 || !status.canUseFullScreenIntent) ...[
                    _divider(isDark),
                    _ReadinessRow(
                      isDark: isDark,
                      title: 'Full-Screen Call Alerts',
                      subtitle: status.canUseFullScreenIntent
                          ? 'Allowed on lock screen'
                          : 'Disabled in Android 14+ Settings',
                      isOk: status.canUseFullScreenIntent,
                      actionLabel:
                          status.canUseFullScreenIntent ? 'Manage' : 'Allow',
                      onTap: () =>
                          unawaited(service.openFullScreenIntentSettings()),
                    ),
                  ],
                  _divider(isDark),
                  _ReadinessRow(
                    isDark: isDark,
                    title: 'Ring Over Other Apps (Backup)',
                    subtitle: status.canDrawOverlays
                        ? 'Backup lock-screen call UI enabled even when notifications are off'
                        : 'Optional — lets locked incoming calls ring if notifications are disabled',
                    isOk: status.canDrawOverlays,
                    isOptional: true,
                    actionLabel: status.canDrawOverlays ? 'Manage' : 'Enable',
                    onTap: () => unawaited(service.openOverlaySettings()),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _divider(bool isDark) {
    return Divider(
      height: 1,
      indent: 16,
      color: isDark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.black.withValues(alpha: 0.06),
    );
  }
}

class _ReadinessRow extends StatelessWidget {
  final bool isDark;
  final String title;
  final String subtitle;
  final bool isOk;
  final bool isOptional;
  final String actionLabel;
  final VoidCallback onTap;

  const _ReadinessRow({
    required this.isDark,
    required this.title,
    required this.subtitle,
    required this.isOk,
    this.isOptional = false,
    required this.actionLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final badgeColor = isOk
        ? AppTheme.onlineGreen
        : (isOptional ? AppTheme.primaryColor : const Color(0xFFD97706));
    final badgeText = isOk ? 'Ready' : (isOptional ? 'Optional' : 'Blocked');

    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      title: Row(
        children: [
          Flexible(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              badgeText,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: badgeColor,
              ),
            ),
          ),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          subtitle,
          style: const TextStyle(
            fontSize: 12,
            color: AppTheme.subtitleGrey,
            height: 1.3,
          ),
        ),
      ),
      trailing: TextButton(
        onPressed: onTap,
        child: Text(
          actionLabel,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
