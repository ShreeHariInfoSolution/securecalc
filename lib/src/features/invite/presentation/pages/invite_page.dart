import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../core/widgets/compact_settings_header.dart';
import '../../../../core/widgets/shake_panic_wrapper.dart';
import '../../domain/models/app_invite_config.dart';
import '../../domain/services/app_invite_share_service.dart';
import '../widgets/invite_feature_card.dart';

class InvitePage extends StatefulWidget {
  final bool showBackButton;

  const InvitePage({super.key, this.showBackButton = false});

  @override
  State<InvitePage> createState() => _InvitePageState();
}

class _InvitePageState extends State<InvitePage>
    with AutomaticKeepAliveClientMixin {
  final GlobalKey _promoCardKey = GlobalKey();
  final GlobalKey _shareButtonKey = GlobalKey();
  final GlobalKey _headerShareButtonKey = GlobalKey();

  bool _isSharing = false;

  @override
  bool get wantKeepAlive => true;

  Rect? _shareOriginRect(GlobalKey buttonKey) {
    final renderObj = buttonKey.currentContext?.findRenderObject();
    if (renderObj is RenderBox && renderObj.hasSize) {
      return renderObj.localToGlobal(Offset.zero) & renderObj.size;
    }
    return null;
  }

  Future<void> _handleShare(GlobalKey originKey) async {
    if (_isSharing) return;
    HapticFeedback.mediumImpact();
    setState(() => _isSharing = true);
    try {
      await AppInviteShareService.instance.shareEverywhere(
        cardKey: _promoCardKey,
        sharePositionOrigin: _shareOriginRect(originKey),
      );
    } catch (e) {
      debugPrint('[InvitePage] Share error: $e');
      AppToast.show('Could not open the share sheet.', isError: true);
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomSafe = MediaQuery.paddingOf(context).bottom;
    final bg = isDark ? AppTheme.darkBackground : AppTheme.lightBackground;
    final gradient = AppInviteConfig.defaultTheme.gradient;
    final isIos = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

    // Clear the floating bottom tab bar when hosted inside ConversationListPage.
    final double bottomListPadding = widget.showBackButton
        ? bottomSafe + 24
        : isIos
            ? (bottomSafe > 0 ? bottomSafe + 84 : 92)
            : (bottomSafe > 0 ? bottomSafe + 96 : 104);

    return ShakePanicWrapper(
      child: Scaffold(
        backgroundColor: bg,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              CompactSettingsHeader(
                title: 'Invite Friends',
                showBackButton:
                    widget.showBackButton && Navigator.canPop(context),
                trailing: _HeaderShareButton(
                  key: _headerShareButtonKey,
                  gradient: gradient,
                  isLoading: _isSharing,
                  onTap: () => _handleShare(_headerShareButtonKey),
                ),
              ),
              Expanded(
                child: ListView(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: EdgeInsets.fromLTRB(
                    20,
                    4,
                    20,
                    bottomListPadding,
                  ),
                  children: [
                    Text(
                      'Share this poster with iOS & Android links and QR codes.',
                      style: TextStyle(
                        fontSize: 14,
                        color: AppTheme.secondaryText(isDark),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Animation is OUTSIDE the RepaintBoundary so the
                            // exported PNG is never half-faded.
                            TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0, end: 1),
                              duration: const Duration(milliseconds: 350),
                              curve: Curves.easeOutCubic,
                              builder: (context, t, child) => Opacity(
                                opacity: t,
                                child: Transform.scale(
                                  scale: 0.96 + 0.04 * t,
                                  child: child,
                                ),
                              ),
                              child: RepaintBoundary(
                                key: _promoCardKey,
                                child: const InviteFeatureCard(),
                              ),
                            ),
                            const SizedBox(height: 18),
                            _PrimaryShareButton(
                              key: _shareButtonKey,
                              gradient: gradient,
                              isLoading: _isSharing,
                              onTap: () => _handleShare(_shareButtonKey),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeaderShareButton extends StatelessWidget {
  final List<Color> gradient;
  final bool isLoading;
  final VoidCallback onTap;

  const _HeaderShareButton({
    super.key,
    required this.gradient,
    required this.isLoading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Share invite',
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: gradient,
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: gradient.first.withValues(alpha: 0.28),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: InkWell(
            onTap: isLoading ? null : onTap,
            child: Center(
              child: isLoading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(
                      CupertinoIcons.share,
                      size: 18,
                      color: Colors.white,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PrimaryShareButton extends StatelessWidget {
  final List<Color> gradient;
  final bool isLoading;
  final VoidCallback onTap;

  const _PrimaryShareButton({
    super.key,
    required this.gradient,
    required this.isLoading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        height: 56,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: gradient,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: gradient.first.withValues(alpha: 0.30),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: InkWell(
          onTap: isLoading ? null : onTap,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (isLoading)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Colors.white,
                  ),
                )
              else
                const Icon(CupertinoIcons.share, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              const Text(
                'Share invite',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
