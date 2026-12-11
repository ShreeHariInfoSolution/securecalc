import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/ios_avatar.dart';
import '../../domain/services/chat_invite_service.dart';
import '../../domain/services/server_api_service.dart';

/// Interactive first-time walkthrough shown to newly registered users when
/// they enter the vault chat list for the first time.
///
/// Guides the user through:
/// 1. Adding a friend via the `+` button (Scan QR Code / Paste Profile Code).
/// 2. Showing their own QR code via `+` -> `Share My Profile`.
/// 3. Sharing, saving, or letting friends scan their Profile QR card.
class FirstTimeConnectGuideDialog extends StatefulWidget {
  final Rect? Function() resolvePlusButtonRect;
  final VoidCallback onSkipOrDone;
  final VoidCallback onOpenAddFriendSheet;
  final VoidCallback onOpenMyQrPage;

  const FirstTimeConnectGuideDialog({
    super.key,
    required this.resolvePlusButtonRect,
    required this.onSkipOrDone,
    required this.onOpenAddFriendSheet,
    required this.onOpenMyQrPage,
  });

  @override
  State<FirstTimeConnectGuideDialog> createState() =>
      _FirstTimeConnectGuideDialogState();
}

class _FirstTimeConnectGuideDialogState
    extends State<FirstTimeConnectGuideDialog>
    with SingleTickerProviderStateMixin {
  static const int _totalSteps = 3;

  int _step = 0;
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  void _nextStep() {
    HapticFeedback.selectionClick();
    if (_step < _totalSteps - 1) {
      setState(() => _step++);
    } else {
      widget.onSkipOrDone();
    }
  }

  void _previousStep() {
    HapticFeedback.selectionClick();
    if (_step > 0) {
      setState(() => _step--);
    }
  }

  void _handleSkip() {
    HapticFeedback.lightImpact();
    widget.onSkipOrDone();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final screenSize = media.size;
    final safePadding = media.padding;
    final isCompactHeight = screenSize.height < 560;

    final targetRect = _step < 2 ? widget.resolvePlusButtonRect() : null;
    final showSpotlight =
        _step < 2 && targetRect != null && !targetRect.isEmpty;
    final spotlightRect = showSpotlight ? targetRect.inflate(7) : null;
    final anchorBelowTarget = showSpotlight &&
        !isCompactHeight &&
        (screenSize.height - spotlightRect!.bottom - safePadding.bottom) >= 320;

    const double maxCardWidth = 400.0;
    final double horizontalMargin = screenSize.width >= 600 ? 24.0 : 16.0;
    final double cardWidth = math.min(
      maxCardWidth,
      screenSize.width - (horizontalMargin * 2),
    );

    double? cardLeft;
    double? cardTop;
    double? pointerCenterX;
    if (anchorBelowTarget) {
      final preferredRight =
          math.min(screenSize.width - horizontalMargin, spotlightRect.right + 8);
      cardLeft = math.max(horizontalMargin, preferredRight - cardWidth);
      cardTop = spotlightRect.bottom + 14;
      pointerCenterX = (spotlightRect.center.dx - cardLeft).clamp(28.0, cardWidth - 28.0);
    }

    final maxAvailableCardHeight = anchorBelowTarget
        ? (screenSize.height - cardTop! - safePadding.bottom - 16)
            .clamp(220.0, 560.0)
        : (screenSize.height - safePadding.top - safePadding.bottom - 32)
            .clamp(220.0, 580.0);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_step > 0) {
          _previousStep();
        } else {
          _handleSkip();
        }
      },
      child: Material(
        color: Colors.transparent,
        child: Stack(
          children: [
            // Dimmed Scrim + Animated Spotlight Cutout
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                child: AnimatedBuilder(
                  animation: _pulseController,
                  builder: (context, _) {
                    return CustomPaint(
                      painter: _SpotlightScrimPainter(
                        spotlightRect: spotlightRect,
                        pulseValue: _pulseController.value,
                        scrimColor: Colors.black.withValues(
                          alpha: isDark ? 0.74 : 0.62,
                        ),
                        ringColor: AppTheme.primaryColor,
                      ),
                    );
                  },
                ),
              ),
            ),

            // Let user tap directly on the spotlighted `+` button
            if (spotlightRect != null)
              Positioned.fromRect(
                rect: spotlightRect,
                child: Semantics(
                  button: true,
                  label: 'Open New Chat menu',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      widget.onOpenAddFriendSheet();
                    },
                  ),
                ),
              ),

            // Positioned or Centered Walkthrough Card
            if (anchorBelowTarget)
              Positioned(
                left: cardLeft,
                top: cardTop,
                width: cardWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (pointerCenterX != null)
                      Padding(
                        padding: EdgeInsets.only(left: pointerCenterX - 9),
                        child: CustomPaint(
                          size: const Size(18, 9),
                          painter: _UpwardPointerPainter(
                            fillColor: isDark
                                ? const Color(0xFF1C1C1E)
                                : Colors.white,
                            borderColor: isDark
                                ? Colors.white.withValues(alpha: 0.12)
                                : Colors.black.withValues(alpha: 0.08),
                          ),
                        ),
                      ),
                    _buildGuideCard(
                      isDark: isDark,
                      maxHeight: maxAvailableCardHeight - 10,
                    ),
                  ],
                ),
              )
            else
              SafeArea(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: horizontalMargin,
                      vertical: 16,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxCardWidth),
                      child: _buildGuideCard(
                        isDark: isDark,
                        maxHeight: maxAvailableCardHeight,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildGuideCard({
    required bool isDark,
    required double maxHeight,
  }) {
    final cardBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    final subSurface =
        isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF3F5F9);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.08);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Container(
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: borderColor, width: 0.9),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.50 : 0.22),
              blurRadius: 30,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top bar: Step indicator + Skip button
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryColor.withValues(
                        alpha: isDark ? 0.22 : 0.11,
                      ),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      'STEP ${_step + 1} OF $_totalSteps',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: AppTheme.primaryColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Row(
                      children: List.generate(_totalSteps, (index) {
                        final active = index == _step;
                        final done = index < _step;
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          margin: const EdgeInsets.only(right: 5),
                          height: 5,
                          width: active ? 20 : 8,
                          decoration: BoxDecoration(
                            color: active || done
                                ? AppTheme.primaryColor
                                : (isDark
                                    ? Colors.white.withValues(alpha: 0.16)
                                    : Colors.black.withValues(alpha: 0.12)),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        );
                      }),
                    ),
                  ),
                  TextButton(
                    onPressed: _handleSkip,
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.secondaryText(isDark),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: const Text(
                      'Skip',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Animated Step Body
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0.05, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: KeyedSubtree(
                  key: ValueKey<int>(_step),
                  child: _buildStepBody(isDark: isDark, subSurface: subSurface),
                ),
              ),

              const SizedBox(height: 16),

              // Bottom Action Controls
              _buildFooterButtons(isDark: isDark),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepBody({
    required bool isDark,
    required Color subSurface,
  }) {
    switch (_step) {
      case 0:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _StepVisualAddFriend(isDark: isDark, subSurface: subSurface),
            const SizedBox(height: 14),
            Text(
              'Add Your First Friend',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: AppTheme.primaryText(isDark),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Tap the + button at the top right to scan a friend’s QR code or paste their profile invite code to start an encrypted chat.',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.42,
                color: AppTheme.secondaryText(isDark),
              ),
            ),
          ],
        );

      case 1:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _StepVisualShowQrOption(isDark: isDark, subSurface: subSurface),
            const SizedBox(height: 14),
            Text(
              'Show Your QR Code',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: AppTheme.primaryText(isDark),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Inside the + menu, tap “Share My Profile” to open your personal QR code so friends nearby can scan it and connect with you.',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.42,
                color: AppTheme.secondaryText(isDark),
              ),
            ),
          ],
        );

      default:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _StepVisualProfileQrCard(isDark: isDark, subSurface: subSurface),
            const SizedBox(height: 14),
            Text(
              'Scan, Share, or Save QR',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: AppTheme.primaryText(isDark),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Friends can scan your QR code straight from your screen—or you can share, download, or send your QR card image anytime.',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.42,
                color: AppTheme.secondaryText(isDark),
              ),
            ),
          ],
        );
    }
  }

  Widget _buildFooterButtons({required bool isDark}) {
    final secondaryBg =
        isDark ? const Color(0xFF2C2C2E) : const Color(0xFFEFEFF4);

    if (_step == 0) {
      return Row(
        children: [
          Expanded(
            child: _GuideSecondaryButton(
              label: 'Skip',
              backgroundColor: secondaryBg,
              textColor: AppTheme.primaryText(isDark),
              onTap: _handleSkip,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: _GuidePrimaryButton(
              label: 'Next',
              icon: CupertinoIcons.arrow_right,
              onTap: _nextStep,
            ),
          ),
        ],
      );
    }

    if (_step == 1) {
      return Row(
        children: [
          Expanded(
            child: _GuideSecondaryButton(
              label: 'Back',
              icon: CupertinoIcons.arrow_left,
              backgroundColor: secondaryBg,
              textColor: AppTheme.primaryText(isDark),
              onTap: _previousStep,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: _GuidePrimaryButton(
              label: 'Next',
              icon: CupertinoIcons.arrow_right,
              onTap: _nextStep,
            ),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: _GuideSecondaryButton(
                label: 'Show My QR',
                icon: CupertinoIcons.qrcode,
                backgroundColor:
                    AppTheme.onlineGreen.withValues(alpha: isDark ? 0.22 : 0.14),
                textColor: AppTheme.onlineGreen,
                onTap: () {
                  HapticFeedback.mediumImpact();
                  widget.onOpenMyQrPage();
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _GuidePrimaryButton(
                label: 'Done',
                icon: CupertinoIcons.check_mark,
                onTap: _nextStep,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Center(
          child: TextButton(
            onPressed: _previousStep,
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.secondaryText(isDark),
              minimumSize: const Size(80, 30),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Previous step',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }
}

class _StepVisualAddFriend extends StatelessWidget {
  final bool isDark;
  final Color subSurface;

  const _StepVisualAddFriend({
    required this.isDark,
    required this.subSurface,
  });

  @override
  Widget build(BuildContext context) {
    final rowBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: subSurface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: const BoxDecoration(
                  color: AppTheme.primaryColor,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  CupertinoIcons.add,
                  color: Colors.white,
                  size: 17,
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                CupertinoIcons.arrow_right,
                size: 14,
                color: AppTheme.secondaryText(isDark),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Choose how to connect',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryText(isDark),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: AppTheme.primaryColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          CupertinoIcons.qrcode_viewfinder,
                          size: 16,
                          color: AppTheme.primaryColor,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Scan QR Code',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.primaryText(isDark),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color:
                              const Color(0xFF5856D6).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          CupertinoIcons.doc_on_clipboard,
                          size: 15,
                          color: Color(0xFF5856D6),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Paste Code',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.primaryText(isDark),
                          ),
                        ),
                      ),
                    ],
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

class _StepVisualShowQrOption extends StatelessWidget {
  final bool isDark;
  final Color subSurface;

  const _StepVisualShowQrOption({
    required this.isDark,
    required this.subSurface,
  });

  @override
  Widget build(BuildContext context) {
    final rowBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: subSurface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: rowBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: AppTheme.onlineGreen.withValues(alpha: 0.45),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: AppTheme.onlineGreen.withValues(alpha: 0.14),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppTheme.onlineGreen.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                CupertinoIcons.qrcode,
                color: AppTheme.onlineGreen,
                size: 20,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Share My Profile',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primaryText(isDark),
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    'Show QR code, copy code, or share link',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.secondaryText(isDark),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              CupertinoIcons.chevron_right,
              size: 15,
              color: AppTheme.secondaryText(isDark),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepVisualProfileQrCard extends StatelessWidget {
  final bool isDark;
  final Color subSurface;

  const _StepVisualProfileQrCard({
    required this.isDark,
    required this.subSurface,
  });

  @override
  Widget build(BuildContext context) {
    final userId = ServerApiService.instance.currentUserId;
    final qrData =
        userId != null ? ChatInvite.forUser(userId) : 'securecalc://invite';
    final rawAvatar = ServerApiService.instance.currentUser?.avatarUrl ??
        AppPreferences.getProfileImagePath();
    final resolvedAvatar = resolveAvatarUrl(rawAvatar);
    final isNetworkAvatar = resolvedAvatar != null &&
        (resolvedAvatar.startsWith('http://') ||
            resolvedAvatar.startsWith('https://'));
    final isLocalAvatar = resolvedAvatar != null &&
        !isNetworkAvatar &&
        File(resolvedAvatar).existsSync();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: subSurface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF007AFF), Color(0xFF0A4FD5)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
              ),
              child: SizedBox(
                width: 62,
                height: 62,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    QrImageView(
                      data: qrData,
                      version: QrVersions.auto,
                      errorCorrectionLevel: QrErrorCorrectLevel.H,
                      size: 62,
                      padding: EdgeInsets.zero,
                      backgroundColor: Colors.white,
                      eyeStyle: const QrEyeStyle(
                        eyeShape: QrEyeShape.circle,
                        color: Color(0xFF0066EE),
                      ),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.circle,
                        color: Color(0xFF0D1B2A),
                      ),
                    ),
                    Container(
                      width: 19,
                      height: 19,
                      padding: const EdgeInsets.all(2),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: ClipOval(
                        child: isLocalAvatar
                            ? Image.file(
                                File(resolvedAvatar),
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => Image.asset(
                                  'assets/icons/app_icon.png',
                                  fit: BoxFit.cover,
                                ),
                              )
                            : isNetworkAvatar
                                ? Image.network(
                                    resolvedAvatar,
                                    fit: BoxFit.cover,
                                    headers:
                                        ServerApiService.instance.authToken !=
                                                null
                                            ? {
                                                'Authorization':
                                                    'Bearer ${ServerApiService.instance.authToken}',
                                              }
                                            : null,
                                    errorBuilder: (_, _, _) => Image.asset(
                                      'assets/icons/app_icon.png',
                                      fit: BoxFit.cover,
                                    ),
                                  )
                                : Image.asset(
                                    'assets/icons/app_icon.png',
                                    fit: BoxFit.cover,
                                  ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Your Profile QR Card',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryText(isDark),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _MiniTag(
                      icon: CupertinoIcons.share,
                      label: 'Share',
                      isDark: isDark,
                    ),
                    _MiniTag(
                      icon: CupertinoIcons.paperplane_fill,
                      label: 'Send',
                      isDark: isDark,
                    ),
                    _MiniTag(
                      icon: CupertinoIcons.arrow_down_to_line,
                      label: 'Save',
                      isDark: isDark,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isDark;

  const _MiniTag({
    required this.icon,
    required this.label,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: AppTheme.primaryColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppTheme.primaryText(isDark),
            ),
          ),
        ],
      ),
    );
  }
}

class _GuidePrimaryButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _GuidePrimaryButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF007AFF), Color(0xFF0A4FD5)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: AppTheme.primaryColor.withValues(alpha: 0.28),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 6),
              Icon(icon, size: 16, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}

class _GuideSecondaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color backgroundColor;
  final Color textColor;
  final VoidCallback onTap;

  const _GuideSecondaryButton({
    required this.label,
    this.icon,
    required this.backgroundColor,
    required this.textColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 46,
      child: Material(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: textColor),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SpotlightScrimPainter extends CustomPainter {
  final Rect? spotlightRect;
  final double pulseValue;
  final Color scrimColor;
  final Color ringColor;

  _SpotlightScrimPainter({
    required this.spotlightRect,
    required this.pulseValue,
    required this.scrimColor,
    required this.ringColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final fullRect = Offset.zero & size;
    final fullPath = Path()..addRect(fullRect);

    if (spotlightRect == null) {
      canvas.drawPath(fullPath, Paint()..color = scrimColor);
      return;
    }

    final holePath = Path()..addOval(spotlightRect!);
    final scrimPath = Path.combine(
      PathOperation.difference,
      fullPath,
      holePath,
    );
    canvas.drawPath(scrimPath, Paint()..color = scrimColor);

    // Inner crisp highlight border
    canvas.drawOval(
      spotlightRect!,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );

    // Outer pulsing glow ring
    final pulseRect = spotlightRect!.inflate(4 + (pulseValue * 8));
    canvas.drawOval(
      pulseRect,
      Paint()
        ..color = ringColor.withValues(alpha: 0.55 * (1 - pulseValue * 0.6))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6,
    );
  }

  @override
  bool shouldRepaint(covariant _SpotlightScrimPainter oldDelegate) {
    return oldDelegate.spotlightRect != spotlightRect ||
        oldDelegate.pulseValue != pulseValue ||
        oldDelegate.scrimColor != scrimColor ||
        oldDelegate.ringColor != ringColor;
  }
}

class _UpwardPointerPainter extends CustomPainter {
  final Color fillColor;
  final Color borderColor;

  _UpwardPointerPainter({
    required this.fillColor,
    required this.borderColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, size.height)
      ..lineTo(size.width / 2, 0)
      ..lineTo(size.width, size.height)
      ..close();

    canvas.drawPath(path, Paint()..color = fillColor);

    final edgePath = Path()
      ..moveTo(0, size.height)
      ..lineTo(size.width / 2, 0)
      ..lineTo(size.width, size.height);
    canvas.drawPath(
      edgePath,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _UpwardPointerPainter oldDelegate) {
    return oldDelegate.fillColor != fillColor ||
        oldDelegate.borderColor != borderColor;
  }
}
