import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/config/app_preferences.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/font_size_controller.dart';
import 'core/theme/theme_controller.dart';
import 'core/utils/keyboard_dismiss_observer.dart';
import 'features/auth/presentation/pages/device_bootstrap_page.dart';
import 'features/calculator/presentation/pages/calculator_page.dart';
import 'features/chat/domain/services/call_kit_service.dart';
import 'features/chat/domain/services/call_service.dart';
import 'features/chat/domain/services/notification_readiness_service.dart';
import 'features/chat/domain/services/outgoing_message_queue_service.dart';
import 'features/chat/domain/services/push_service.dart';
import 'features/chat/domain/services/server_api_service.dart';
import 'features/chat/domain/services/server_chat_manager.dart';
import 'features/chat/domain/services/socket_chat_service.dart';
import 'features/chat/presentation/widgets/global_call_overlay.dart';

/// Global key to access root navigator state from lifecycle events.
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// Global route observer used to detect screen transitions away from top-level pages.
final RouteObserver<ModalRoute<void>> appRouteObserver =
    RouteObserver<ModalRoute<void>>();

/// Root application widget disguised as a Calculator app.
class SynqChatApp extends StatefulWidget {
  const SynqChatApp({super.key});

  @override
  State<SynqChatApp> createState() => _SynqChatAppState();
}

class _SynqChatAppState extends State<SynqChatApp> with WidgetsBindingObserver {
  static const _securityChannel = MethodChannel('com.shis.securecalc/security');
  Timer? _lockedDeliveryPollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    CallService.instance.isCalculatorVisibleNotifier.addListener(
      _syncLockedDeliveryPollState,
    );
    _syncLockedDeliveryPollState();
    _securityChannel.setMethodCallHandler((call) async {
      if (call.method == 'onScreenshot') {
        _handleScreenshotTaken();
      } else if (call.method == 'onNativeCallEnded') {
        if (CallService.instance.state != CallState.idle) {
          unawaited(CallService.instance.hangUp());
        }
      } else if (call.method == 'onNativeCallHoldChanged') {
        final args = call.arguments is Map ? Map<String, dynamic>.from(call.arguments as Map) : {};
        final isOnHold = args['isOnHold'] == true;
        if (CallService.instance.state != CallState.idle) {
          unawaited(CallService.instance.handleNativeHoldChanged(isOnHold, fromCallKit: true));
        }
      } else if (call.method == 'onNativeCallMuteChanged') {
        final args = call.arguments is Map ? Map<String, dynamic>.from(call.arguments as Map) : {};
        final isMuted = args['isMuted'] == true;
        if (CallService.instance.state != CallState.idle) {
          CallService.instance.handleNativeMuteChanged(isMuted);
        }
      } else if (call.method == 'onNativeCallAccepted') {
        final args = call.arguments is Map
            ? Map<String, dynamic>.from(call.arguments as Map)
            : <String, dynamic>{};
        return CallKitService.instance.handleNativeAcceptedCall(args);
      }
    });
  }

  void _handleScreenshotTaken() {
    CallService.instance.allowOverlayOverCalculator = false;
    hideKeyboardNow();
    _lockToCalculator();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(PushService.instance.clearBadge());
      unawaited(NotificationReadinessService.instance.refresh(force: true));
      unawaited(PushService.instance.ensureVoipTokenRegisteredOnResume());
      if (CallService.instance.state == CallState.active ||
          CallService.instance.state == CallState.connecting) {
        unawaited(CallService.instance.retryVideoTrackIfNeeded());
        if (!CallService.instance.isOnHold) {
          unawaited(CallService.instance.reapplyRoute());
        }
      }
      if (ServerApiService.instance.authToken != null) {
        if (SocketChatService.instance.canConnectSocket()) {
          _stopLockedDeliveryPollTimer();
          SocketChatService.instance.connect();
          OutgoingMessageQueueService.instance.onConnectivityChanged(
            isLikelyOnline: true,
          );
          unawaited(ServerChatManager.instance.syncChats());
        } else {
          SocketChatService.instance.disconnectIfNotAllowed();
          unawaited(
            ServerChatManager.instance.syncDeliveryReceiptsRestOnly(
              minInterval: const Duration(seconds: 3),
            ),
          );
          _syncLockedDeliveryPollState();
        }
      } else {
        _stopLockedDeliveryPollTimer();
      }
      return;
    }

    _stopLockedDeliveryPollTimer();

    if (state == AppLifecycleState.detached) {
      if (CallService.instance.state == CallState.idle) {
        SocketChatService.instance.disconnect();
      }
      return;
    }

    // Lock back to Calculator on inactive (Recents App Switcher / Swipe Up / Screen Lock), paused, or hidden.
    // ALWAYS reset picker flags and lock to Calculator immediately to protect Recents snapshot buffer,
    // UNLESS a call is currently active or ringing.
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      AppPreferences.isPickerActive = false;
      if (CallService.instance.state != CallState.idle ||
          AppPreferences.isPresentingExternalOverlay) {
        return;
      }
      SocketChatService.instance.disconnect();
      _lockToCalculator();
      return;
    }

    if (state == AppLifecycleState.inactive) {
      if (CallService.instance.state != CallState.idle ||
          AppPreferences.isPresentingExternalOverlay) {
        return;
      }
      if (!AppPreferences.isChangingSettings) {
        SocketChatService.instance.disconnect();
        _lockToCalculator();
      }
    }
  }

  void _lockToCalculator() {
    hideKeyboardNow();
    SocketChatService.instance.isDuressModeActive = false;
    CallService.instance.isCalculatorVisibleNotifier.value = true;
    if (CallService.instance.state == CallState.idle) {
      SocketChatService.instance.disconnect();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      CallService.instance.isCalculatorVisibleNotifier.value = true;
      final nav = navigatorKey.currentState;
      if (nav != null) {
        nav.pushAndRemoveUntil(
          PageRouteBuilder(
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
            pageBuilder: (context, animation, secondaryAnimation) {
              return AppPreferences.isDeviceReadyLocally
                  ? const CalculatorPage()
                  : const DeviceBootstrapPage();
            },
          ),
          (route) => false,
        );
      }
    });
  }

  void _syncLockedDeliveryPollState() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final isForeground =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    final token = ServerApiService.instance.authToken;
    final shouldPoll = isForeground &&
        token != null &&
        token.isNotEmpty &&
        CallService.instance.isCalculatorVisibleNotifier.value &&
        !SocketChatService.instance.canConnectSocket();

    if (!shouldPoll) {
      _stopLockedDeliveryPollTimer();
      return;
    }

    if (_lockedDeliveryPollTimer != null) return;
    _lockedDeliveryPollTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) {
        final currentLifecycle = WidgetsBinding.instance.lifecycleState;
        final stillForeground = currentLifecycle == null ||
            currentLifecycle == AppLifecycleState.resumed;
        if (!stillForeground ||
            ServerApiService.instance.authToken == null ||
            SocketChatService.instance.canConnectSocket()) {
          _stopLockedDeliveryPollTimer();
          return;
        }
        unawaited(
          ServerChatManager.instance.syncDeliveryReceiptsRestOnly(
            minInterval: const Duration(seconds: 6),
          ),
        );
      },
    );
  }

  void _stopLockedDeliveryPollTimer() {
    _lockedDeliveryPollTimer?.cancel();
    _lockedDeliveryPollTimer = null;
  }

  @override
  void dispose() {
    _stopLockedDeliveryPollTimer();
    CallService.instance.isCalculatorVisibleNotifier.removeListener(
      _syncLockedDeliveryPollState,
    );
    if (CallService.instance.state != CallState.idle) {
      CallService.instance.hangUp();
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: FontSizeController.instance,
      builder: (context, fontScale, child) {
        return ValueListenableBuilder<ThemeMode>(
          valueListenable: ThemeController.instance,
          builder: (context, themeMode, child) {
            return MaterialApp(
              navigatorKey: navigatorKey,
              navigatorObservers: [KeyboardDismissObserver(), appRouteObserver],
              title: 'Calculator',
              debugShowCheckedModeBanner: false,
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: themeMode,
              builder: (context, child) {
                return MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(fontScale)),
                  child: GlobalCallOverlay(child: child!),
                );
              },
              home: AppPreferences.isDeviceReadyLocally
                  ? const CalculatorPage()
                  : const DeviceBootstrapPage(),
            );
          },
        );
      },
    );
  }
}
