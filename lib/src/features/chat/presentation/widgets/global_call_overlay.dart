import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:securecalc/src/app.dart';
import '../../../subscription/presentation/widgets/call_limit_dialog.dart';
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
        CallLimitDialog.show(dialogCtx, serverMessage: event.message),
      );
    });
  }

  void _onCallStateChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _callService.isCalculatorVisibleNotifier,
      builder: (context, isCalculatorVisible, _) {
        // Do not show any caller banner or overlay on the Calculator screen
        // unless the user explicitly accepted an incoming CallKit call from locked state.
        if (isCalculatorVisible && !_callService.allowOverlayOverCalculator) {
          return widget.child;
        }

        return ValueListenableBuilder<bool>(
          valueListenable: _callService.isMinimizedNotifier,
          builder: (context, isMinimized, _) {
            final state = _callService.state;

            // Native CallKit / Notification handles incoming call presentation.
            // Ignore incomingRinging on Flutter screens so no on-screen banner/overlay interrupts the app before accepting.
            final isIncoming = (state == CallState.incomingRinging);
            if (isIncoming) {
              return widget.child;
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
                  widget.child,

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

