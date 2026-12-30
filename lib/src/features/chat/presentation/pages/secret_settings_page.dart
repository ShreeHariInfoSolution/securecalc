import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/widgets/app_bottom_sheet.dart';
import 'package:securecalc/src/core/widgets/compact_settings_header.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';
import 'package:securecalc/src/core/widgets/shake_panic_wrapper.dart';
import 'package:securecalc/src/features/calculator/presentation/pages/calculator_page.dart';
import 'package:securecalc/src/core/utils/app_toast.dart';
import 'package:securecalc/src/features/subscription/domain/services/iap_purchase_service.dart';
import 'package:securecalc/src/features/subscription/domain/services/subscription_service.dart';
import 'package:securecalc/src/features/subscription/presentation/pages/pro_paywall_sheet.dart';
import 'package:securecalc/src/features/subscription/presentation/widgets/plan_status_card.dart';

import '../../domain/services/call_service.dart';
import '../../domain/services/server_chat_manager.dart';
import '../../domain/services/socket_chat_service.dart';
import '../widgets/locked_chat_pin_sheets.dart';
import '../widgets/notification_readiness_widgets.dart';
import 'blocked_users_page.dart';
import 'settings/appearance_settings_page.dart';
import 'settings/disguise_settings_page.dart';
import 'settings/help_support_page.dart';
import 'settings/media_auto_download_settings_page.dart';
import 'settings/personal_settings_page.dart';

class SecretSettingsPage extends StatefulWidget {
  final bool showBackButton;

  const SecretSettingsPage({super.key, this.showBackButton = false});

  @override
  State<SecretSettingsPage> createState() => _SecretSettingsPageState();
}

class _SecretSettingsPageState extends State<SecretSettingsPage> {
  bool _bannerDismissed = false;

  @override
  void initState() {
    super.initState();
    unawaited(SubscriptionService.instance.refreshStatus());
  }

  Future<void> _restorePurchases() async {
    await IapPurchaseService.instance.restorePurchases();
    if (!mounted) return;
    final state = IapPurchaseService.instance.state;
    final msg = state.message;
    if (msg != null && msg.isNotEmpty) {
      AppToast.show(msg, isError: state.status.name == 'error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ShakePanicWrapper(
      child: Scaffold(
        backgroundColor: isDark
            ? AppTheme.darkBackground
            : AppTheme.lightBackground,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              // Header
              CompactSettingsHeader(
                title: 'Vault Settings',
                showBackButton: widget.showBackButton && Navigator.canPop(context),
              ),

              // Content List
              Expanded(
                child: ListView(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 100.0),
                  children: [
                    // Profile Header Section (Screenshot 1)
                    _buildProfileHeader(isDark),

                    const SizedBox(height: 14),

                    // Plan & Call Quota Card (Pro vs Free)
                    PlanStatusCard(
                      onUpgradeTap: () => ProPaywallSheet.show(context),
                      onRestoreTap: _restorePurchases,
                    ),

                    const SizedBox(height: 16),

                    // Setup Notification Banner
                    if (!_bannerDismissed) ...[
                      _buildSetupBanner(isDark),
                      const SizedBox(height: 16),
                    ],

                    // Call & Delivery Reliability Status Card
                    NotificationReadinessSettingsCard(isDark: isDark),

                    const SizedBox(height: 16),

                    // Grouped Settings Card
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: isDark ? 0.3 : 0.03,
                            ),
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
                          children: [
                            _buildSettingListTile(
                              context: context,
                              title: 'Personal Profile & Passcode',
                              icon: Icons.person_outline_rounded,
                              isDark: isDark,
                              targetPage: const PersonalSettingsPage(),
                            ),
                            Divider(
                              height: 1,
                              indent: 52,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.06),
                            ),
                            ListTile(
                              leading: Icon(
                                Icons.lock_outline_rounded,
                                size: 22,
                                color: isDark ? Colors.white70 : Colors.black87,
                              ),
                              title: Text(
                                'Locked Chat PIN',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: isDark ? Colors.white : Colors.black,
                                ),
                              ),
                              trailing: const Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                                color: AppTheme.subtitleGrey,
                              ),
                              onTap: () =>
                                  LockedChatPinFlow.showManagePinFlow(context),
                            ),
                            Divider(
                              height: 1,
                              indent: 52,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.06),
                            ),
                            _buildSettingListTile(
                              context: context,
                              title: 'Appearance & Theme',
                              icon: Icons.palette_outlined,
                              isDark: isDark,
                              targetPage: const AppearanceSettingsPage(),
                            ),
                            Divider(
                              height: 1,
                              indent: 52,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.06),
                            ),
                            _buildSettingListTile(
                              context: context,
                              title: 'Disguise & Security Sensors',
                              icon: Icons.shield_outlined,
                              isDark: isDark,
                              targetPage: const DisguiseSettingsPage(),
                            ),
                            Divider(
                              height: 1,
                              indent: 52,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.06),
                            ),
                            _buildSettingListTile(
                              context: context,
                              title: 'Media Auto-Download',
                              icon: Icons.file_download_outlined,
                              isDark: isDark,
                              targetPage: const MediaAutoDownloadSettingsPage(),
                            ),
                            Divider(
                              height: 1,
                              indent: 52,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.06),
                            ),
                            _buildSettingListTile(
                              context: context,
                              title: 'Blocked Users',
                              icon: Icons.block_rounded,
                              isDark: isDark,
                              targetPage: const BlockedUsersPage(),
                            ),
                            // Divider(
                            //   height: 1,
                            //   indent: 52,
                            //   color: isDark
                            //       ? Colors.white.withValues(alpha: 0.08)
                            //       : Colors.black.withValues(alpha: 0.06),
                            // ),
                            // _buildSettingListTile(
                            //   context: context,
                            //   title: 'Emergency & Vault Zone',
                            //   icon: Icons.warning_amber_rounded,
                            //   isDark: isDark,
                            //   targetPage: const EmergencySettingsPage(),
                            // ),
                            Divider(
                              height: 1,
                              indent: 52,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.06),
                            ),
                            _buildSettingListTile(
                              context: context,
                              title: 'Help & Support & Backup',
                              icon: Icons.help_outline_rounded,
                              isDark: isDark,
                              targetPage: const HelpSupportPage(),
                            ),
                            Divider(
                              height: 1,
                              indent: 52,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.06),
                            ),
                            ListTile(
                              leading: Icon(
                                Icons.privacy_tip_outlined,
                                size: 22,
                                color: isDark ? Colors.white70 : Colors.black87,
                              ),
                              title: Text(
                                'Privacy Policy & Disclosures',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: isDark ? Colors.white : Colors.black,
                                ),
                              ),
                              trailing: const Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                                color: AppTheme.subtitleGrey,
                              ),
                              onTap: () => _showPrivacyPolicyDialog(context),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Logout Button Card
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: isDark ? 0.3 : 0.03,
                            ),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Material(
                        color: isDark ? AppTheme.darkSurface : Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          leading: const Icon(
                            Icons.logout_rounded,
                            color: Colors.redAccent,
                            size: 22,
                          ),
                          title: const Text(
                            'LOG OUT',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: Colors.redAccent,
                              letterSpacing: 0.5,
                            ),
                          ),
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            color: AppTheme.subtitleGrey,
                            size: 20,
                          ),
                          onTap: () async {
                            await ServerChatManager.instance.logout();
                            if (context.mounted) {
                              SocketChatService.instance.isDuressModeActive = false;
                              CallService.instance.isCalculatorVisibleNotifier.value = true;
                              SocketChatService.instance.disconnectIfNotAllowed();
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Logged out. All account data cleared from this device.',
                                  ),
                                ),
                              );
                              Navigator.of(
                                context,
                                rootNavigator: true,
                              ).pushAndRemoveUntil(
                                PageRouteBuilder(
                                  transitionDuration: Duration.zero,
                                  reverseTransitionDuration: Duration.zero,
                                  pageBuilder:
                                      (context, animation, secondaryAnimation) {
                                        return const CalculatorPage();
                                      },
                                ),
                                (route) => false,
                              );
                            }
                          },
                        ),
                      ),
                    ),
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

  void _showPrivacyPolicyDialog(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    AppBottomSheet.showInfo(
      context,
      title: 'Privacy & Data Safety',
      icon: CupertinoIcons.shield_lefthalf_fill,
      tone: AppSheetTone.primary,
      closeLabel: 'Close',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Calculator Vault Privacy Policy',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 15,
              color: AppTheme.primaryText(isDark),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '1. End-to-End Encryption:\nAll chat messages, photos, videos, and documents exchanged in the vault are encrypted client-side using AES-256 before transmission.\n\n'
            '2. User Data & Storage:\nVault content is stored securely on device. Account credentials are managed via secure token authentication.\n\n'
            '3. App Disguise & Security:\nThe calculator interface functions as a disguise. Entering your secret passcode unlocks the vault. Panic gestures (shake device) instantly lock the vault.\n\n'
            '4. Permissions Disclosure:\n- Camera: Capturing media inside vault.\n- Microphone: Recording voice notes.\n- Media & Files: Attaching photos/files via system photo picker.',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.5,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProfileHeader(bool isDark) {
    return ValueListenableBuilder<String>(
      valueListenable: AppPreferences.displayNameNotifier,
      builder: (context, displayName, _) {
        return ValueListenableBuilder<String?>(
          valueListenable: AppPreferences.profileImagePathNotifier,
          builder: (context, profileImgPath, _) {
            return Column(
              children: [
                // Status Pill Badge matching WebSocket Connection State
                ValueListenableBuilder<bool>(
                  valueListenable:
                      SocketChatService.instance.connectionStateNotifier,
                  builder: (context, isConnected, _) {
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: isDark ? AppTheme.darkSurface : Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isConnected
                              ? AppTheme.onlineGreen.withValues(alpha: 0.3)
                              : Colors.redAccent.withValues(alpha: 0.3),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: isDark ? 0.25 : 0.04,
                            ),
                            blurRadius: 6,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: isConnected
                                  ? AppTheme.onlineGreen
                                  : Colors.redAccent,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            isConnected ? 'Online' : 'Offline',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: isConnected
                                  ? (isDark ? Colors.white : Colors.black)
                                  : Colors.redAccent,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 16),

                // Large Avatar
                IosAvatar(
                  name: displayName,
                  imagePath: profileImgPath,
                  size: 92,
                  showOnline: false,
                ),
                const SizedBox(height: 12),

                // Display Name + Verified Badge
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      displayName,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        letterSpacing: -0.3,
                        color: isDark ? Colors.white : Colors.black,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(
                      Icons.check_circle_rounded,
                      size: 20,
                      color: AppTheme.primaryColor,
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildSetupBanner(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF), // Soft blue bg
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.check_box_outlined,
              color: AppTheme.primaryColor,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Finish vault email setup',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                SizedBox(height: 4),
                Text(
                  'Use email address to log in or recover your secret vault.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.subtitleGrey,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          GestureDetector(
            onTap: () {
              setState(() {
                _bannerDismissed = true;
              });
            },
            child: const Icon(
              Icons.close_rounded,
              size: 18,
              color: AppTheme.subtitleGrey,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingListTile({
    required BuildContext context,
    required String title,
    required IconData icon,
    required bool isDark,
    required Widget targetPage,
  }) {
    return ListTile(
      leading: Icon(
        icon,
        size: 22,
        color: isDark ? Colors.white70 : Colors.black87,
      ),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white : Colors.black,
        ),
      ),
      trailing: const Icon(
        Icons.chevron_right_rounded,
        size: 20,
        color: AppTheme.subtitleGrey,
      ),
      onTap: () {
        Navigator.of(context)
            .push(MaterialPageRoute(builder: (context) => targetPage));
      },
    );
  }
}
