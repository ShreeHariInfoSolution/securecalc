import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:securecalc/src/app.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';
import '../../../subscription/domain/services/ad_manager_service.dart';
import '../../../subscription/presentation/pages/pro_paywall_sheet.dart';
import '../../../subscription/presentation/widgets/call_limit_dialog.dart';
import '../../../subscription/presentation/widgets/vault_banner_ad.dart';
import '../../domain/services/call_island_manager.dart';
import '../../domain/services/call_service.dart';
import '../pages/video_call_page.dart';
import '../pages/voice_call_page.dart';
import 'floating_call_widget.dart';
import 'minimized_call_bar.dart';

class GlobalCallOverlay extends StatefulWidget {
  final Widget child;

  const GlobalCallOverlay({super.key, required this.child});

  @override
  State<GlobalCallOverlay> createState() => _GlobalCallOverlayState();
}

class _GlobalCallOverlayState extends State<GlobalCallOverlay> {
  final _callService = CallService.instance;
  final _adManager = AdManagerService.instance;
  StreamSubscription<CallQuotaExceededEvent>? _quotaExceededSub;

  @override
  void initState() {
    super.initState();
    _callService.addListener(_onCallStateChanged);
    _quotaExceededSub = _callService.onQuotaExceeded.listen(_onQuotaExceeded);
    CallIslandManager.instance.init();
  }

  @override
  void dispose() {
    _quotaExceededSub?.cancel();
    CallIslandManager.instance.dispose();
    _callService.removeListener(_onCallStateChanged);
    super.dispose();
  }

  void _onQuotaExceeded(CallQuotaExceededEvent event) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final dialogCtx = navigatorKey.currentContext ?? context;
      if (!dialogCtx.mounted) return;
      unawaited(
        CallLimitDialog.show(
          dialogCtx,
          serverMessage: event.message,
          onUpgradeTap: () {
            final paywallCtx = navigatorKey.currentContext;
            if (paywallCtx != null && paywallCtx.mounted) {
              unawaited(ProPaywallSheet.show(paywallCtx));
            }
          },
        ),
      );
    });
  }

  void _onCallStateChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Widget _buildChildWithTopBannerIfAllowed(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: _adManager.topBannerHeightNotifier,
      builder: (context, bannerHeight, _) {
        final mediaQuery = MediaQuery.of(context);
        final adjustedChild = bannerHeight > 0
            ? MediaQuery(
                data: mediaQuery.copyWith(
                  padding: mediaQuery.padding.copyWith(
                    top: math.max(mediaQuery.padding.top, bannerHeight + 4.0),
                  ),
                  viewPadding: mediaQuery.viewPadding.copyWith(
                    top: math.max(
                      mediaQuery.viewPadding.top,
                      bannerHeight + 4.0,
                    ),
                  ),
                ),
                child: widget.child,
              )
            : widget.child;

        return Stack(
          children: [
            adjustedChild,
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: VaultBannerAd(placement: VaultBannerPlacement.top),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _callService.isCalculatorVisibleNotifier,
      builder: (context, isCalculatorVisible, _) {
        // Do not show any caller banner or overlay on the Calculator screen
        // unless the user explicitly accepted an incoming CallKit call from locked state.
        if (isCalculatorVisible && !_callService.allowOverlayOverCalculator) {
          return _buildChildWithTopBannerIfAllowed(context);
        }

        return ValueListenableBuilder<bool>(
          valueListenable: _callService.isMinimizedNotifier,
          builder: (context, isMinimized, _) {
            final state = _callService.state;

            // Native CallKit / Notification handles incoming call presentation unless
            // OS notifications / call channel are blocked in foreground.
            final isIncoming = (state == CallState.incomingRinging);
            final showInAppIncomingOverlay =
                isIncoming && _callService.inAppIncomingCallFallbackActive;
            if (isIncoming && !showInAppIncomingOverlay) {
              return _buildChildWithTopBannerIfAllowed(context);
            }

            final isCallActive = (state == CallState.active ||
                state == CallState.outgoingRinging ||
                state == CallState.connecting);

            final isVideoCall = _callService.callType == CallType.video;

            final showFullCallPage = isCallActive && !isMinimized;
            final showFloatingVideoWindow = isCallActive && isMinimized && isVideoCall;
            final showVoiceTopCallBar = isCallActive && isMinimized && !isVideoCall;

            final topPadding = MediaQuery.paddingOf(context).top;
            final topBarHeight = topPadding > 0 ? topPadding + 46.0 : 52.0;

            return Stack(
              children: [
                // Main App Content (Pushed down with top rounded corners ONLY for minimized Voice Calls)
                if (showVoiceTopCallBar)
                  Positioned.fill(
                    top: topBarHeight,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                      child: MediaQuery(
                        data: MediaQuery.of(context).copyWith(
                          padding: MediaQuery.of(context).padding.copyWith(top: 6.0),
                          viewPadding: MediaQuery.of(context).viewPadding.copyWith(top: 6.0),
                        ),
                        child: widget.child,
                      ),
                    ),
                  )
                else
                  _buildChildWithTopBannerIfAllowed(context),

                // Voice Call Top App Bar Banner (for Minimized Voice Calls)
                if (showVoiceTopCallBar)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: TopAppBarCallBanner(
                      callService: _callService,
                      onTapExpand: () {
                        FocusManager.instance.primaryFocus?.unfocus();
                        unawaited(SystemChannels.textInput.invokeMethod('TextInput.hide'));
                        _callService.setMinimized(false);
                      },
                    ),
                  ),

                // Video Call Floating Small Window (for Minimized Video Calls)
                if (showFloatingVideoWindow)
                  FloatingCallWidget(
                    callService: _callService,
                    onTap: () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      unawaited(SystemChannels.textInput.invokeMethod('TextInput.hide'));
                      _callService.setMinimized(false);
                    },
                  ),

                // In-app Incoming Call Overlay when OS notifications / call channel are blocked
                if (showInAppIncomingOverlay)
                  Positioned.fill(
                    child: _IncomingCallFallbackOverlay(
                      callService: _callService,
                    ),
                  ),

                // Full Screen Call Page Overlay
                if (showFullCallPage)
                  Positioned.fill(
                    child: isVideoCall ? const VideoCallPage() : const VoiceCallPage(),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

class _IncomingCallFallbackOverlay extends StatelessWidget {
  final CallService callService;

  const _IncomingCallFallbackOverlay({required this.callService});

  @override
  Widget build(BuildContext context) {
    final isVideo = callService.callType == CallType.video;
    final callerName =
        callService.peerName.trim().isNotEmpty ? callService.peerName : 'Incoming Call';

    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF0D1B2A),
              Color(0xFF1B263B),
              Color(0xFF0B132B),
            ],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
            child: Column(
              children: [
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF38BDF8).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    isVideo ? 'INCOMING VIDEO CALL' : 'INCOMING VOICE CALL',
                    style: const TextStyle(
                      color: Color(0xFFA5F3FC),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.4,
                    ),
                  ),
                ),
                const SizedBox(height: 36),
                IosAvatar(
                  name: callerName,
                  imagePath: callService.peerAvatar.isNotEmpty
                      ? callService.peerAvatar
                      : null,
                  size: 112,
                  showOnline: false,
                ),
                const SizedBox(height: 24),
                Text(
                  callerName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Notifications are disabled — ringing in-app',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Color(0xFFCBD5E1),
                    fontSize: 14,
                  ),
                ),
                const Spacer(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _IncomingActionCircle(
                      label: 'Decline',
                      icon: Icons.call_end_rounded,
                      color: const Color(0xFFEF4444),
                      onTap: () => unawaited(callService.rejectCall()),
                    ),
                    _IncomingActionCircle(
                      label: 'Accept',
                      icon: isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                      color: const Color(0xFF22C55E),
                      onTap: () => unawaited(
                        callService.acceptCall().catchError((_) {}),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _IncomingActionCircle extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _IncomingActionCircle({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: color,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 72,
              height: 72,
              child: Icon(icon, color: Colors.white, size: 32),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
