import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/app.dart';
import 'package:securecalc/src/core/config/app_config.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/config/environment.dart';
import 'package:securecalc/src/core/storage/secure_storage_service.dart';
import 'package:securecalc/src/features/auth/domain/services/pin_hash_service.dart';
import 'package:securecalc/src/features/calculator/presentation/pages/calculator_page.dart';
import 'package:securecalc/src/features/chat/domain/services/call_service.dart';
import 'package:securecalc/src/features/chat/domain/services/server_api_service.dart';
import 'package:securecalc/src/features/chat/domain/services/socket_chat_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    AppConfig.initialize(Environment.dev);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final salt = PinHashService.generateSalt();
    SecureStorageService.instance.enableInMemoryTestMode(
      initialValues: {
        SecureStorageService.keyDeviceKey: 'test_device_key_123456',
        SecureStorageService.keyPinSalt: salt,
        SecureStorageService.keyPinHash: PinHashService.hashPin('2580', salt),
        SecureStorageService.keyToken: 'test_jwt_token',
      },
    );
    await AppPreferences.init();
    await ServerApiService.instance.init();
    SocketChatService.instance.disconnect();
    SocketChatService.instance.isDuressModeActive = false;
    SocketChatService.instance.debugLifecycleStateOverride = null;
    CallService.instance.state = CallState.idle;
    CallService.instance.isCalculatorVisibleNotifier.value = true;
  });

  tearDown(() {
    SocketChatService.instance.disconnect();
    SocketChatService.instance.isDuressModeActive = false;
    SocketChatService.instance.debugLifecycleStateOverride = null;
    CallService.instance.state = CallState.idle;
    CallService.instance.isCalculatorVisibleNotifier.value = true;
  });

  group('SocketChatService background & lock presence guard', () {
    test('defaults isCalculatorVisibleNotifier to true on startup', () {
      expect(CallService.instance.isCalculatorVisibleNotifier.value, isTrue);
      expect(SocketChatService.instance.canConnectSocket(), isFalse);
    });

    test('blocks socket connection in non-resumed states (notification background wake)', () {
      CallService.instance.isCalculatorVisibleNotifier.value = false;

      for (final state in <AppLifecycleState>[
        AppLifecycleState.paused,
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.detached,
      ]) {
        SocketChatService.instance.debugLifecycleStateOverride = state;
        expect(
          SocketChatService.instance.canConnectSocket(),
          isFalse,
          reason: 'Should never connect socket in $state',
        );
        SocketChatService.instance.connect();
        expect(SocketChatService.instance.rawSocket, isNull);
        expect(SocketChatService.instance.connectionStateNotifier.value, isFalse);
      }
    });

    test('blocks socket connection in foreground while locked on Calculator', () {
      SocketChatService.instance.debugLifecycleStateOverride =
          AppLifecycleState.resumed;
      CallService.instance.isCalculatorVisibleNotifier.value = true;

      expect(SocketChatService.instance.canConnectSocket(), isFalse);
      SocketChatService.instance.connect();
      expect(SocketChatService.instance.rawSocket, isNull);
    });

    test('blocks socket connection in duress vault mode', () {
      SocketChatService.instance.debugLifecycleStateOverride =
          AppLifecycleState.resumed;
      CallService.instance.isCalculatorVisibleNotifier.value = false;
      SocketChatService.instance.isDuressModeActive = true;

      expect(SocketChatService.instance.canConnectSocket(), isFalse);
      SocketChatService.instance.connect();
      expect(SocketChatService.instance.rawSocket, isNull);
    });

    test('allows socket connection only when foreground resumed and vault unlocked', () {
      SocketChatService.instance.debugLifecycleStateOverride =
          AppLifecycleState.resumed;
      CallService.instance.isCalculatorVisibleNotifier.value = false;
      SocketChatService.instance.isDuressModeActive = false;

      expect(SocketChatService.instance.canConnectSocket(), isTrue);
    });

    test('allows socket connection for active/incoming call even while backgrounded or locked', () {
      SocketChatService.instance.debugLifecycleStateOverride =
          AppLifecycleState.paused;
      CallService.instance.isCalculatorVisibleNotifier.value = true;

      expect(
        SocketChatService.instance.canConnectSocket(forceForCall: true),
        isTrue,
      );

      CallService.instance.state = CallState.connecting;
      expect(SocketChatService.instance.canConnectSocket(), isTrue);

      CallService.instance.state = CallState.idle;
      SocketChatService.instance.disconnectIfNotAllowed();
      expect(SocketChatService.instance.rawSocket, isNull);
    });
  });

  group('SynqChatApp lifecycle & Calculator visibility transitions', () {
    testWidgets(
      'backgrounding locks to Calculator synchronously and resumed while locked keeps socket disconnected',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(const SynqChatApp());
        await tester.pump();

        // Starts locked on CalculatorPage
        expect(find.byType(CalculatorPage), findsOneWidget);
        expect(CallService.instance.isCalculatorVisibleNotifier.value, isTrue);

        // Simulate vault was unlocked in foreground
        CallService.instance.isCalculatorVisibleNotifier.value = false;
        SocketChatService.instance.debugLifecycleStateOverride =
            AppLifecycleState.resumed;
        expect(SocketChatService.instance.canConnectSocket(), isTrue);

        // App moves to background (paused)
        SocketChatService.instance.debugLifecycleStateOverride =
            AppLifecycleState.paused;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);

        // Immediately marked as locked before post-frame so no socket connect can race
        expect(CallService.instance.isCalculatorVisibleNotifier.value, isTrue);
        expect(SocketChatService.instance.rawSocket, isNull);
        expect(SocketChatService.instance.canConnectSocket(), isFalse);

        await tester.pump();
        expect(find.byType(CalculatorPage), findsOneWidget);
        expect(CallService.instance.isCalculatorVisibleNotifier.value, isTrue);

        // App resumes onto Calculator screen (not unlocked yet) -> socket must remain disconnected
        SocketChatService.instance.debugLifecycleStateOverride =
            AppLifecycleState.resumed;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();

        expect(CallService.instance.isCalculatorVisibleNotifier.value, isTrue);
        expect(SocketChatService.instance.rawSocket, isNull);
        expect(SocketChatService.instance.canConnectSocket(), isFalse);
      },
    );

    testWidgets(
      'replacing CalculatorPage with another CalculatorPage preserves isCalculatorVisibleNotifier == true',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(const SynqChatApp());
        await tester.pump();

        // Trigger inactive then paused (as happens on iOS/Android app switch)
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();

        expect(find.byType(CalculatorPage), findsOneWidget);
        expect(CallService.instance.isCalculatorVisibleNotifier.value, isTrue);
      },
    );
  });
}
