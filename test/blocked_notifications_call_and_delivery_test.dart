import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/core/config/app_config.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/config/environment.dart';
import 'package:securecalc/src/core/storage/secure_storage_service.dart';
import 'package:securecalc/src/features/auth/domain/services/pin_hash_service.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';
import 'package:securecalc/src/features/chat/domain/services/call_kit_service.dart';
import 'package:securecalc/src/features/chat/domain/services/call_service.dart';
import 'package:securecalc/src/features/chat/domain/services/notification_readiness_service.dart';
import 'package:securecalc/src/features/chat/domain/services/server_api_service.dart';
import 'package:securecalc/src/features/chat/domain/services/server_chat_manager.dart';
import 'package:securecalc/src/features/chat/domain/services/socket_chat_service.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/global_call_overlay.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/notification_readiness_widgets.dart';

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
        SecureStorageService.keyDeviceKey: 'test_device_key_999999',
        SecureStorageService.keyPinSalt: salt,
        SecureStorageService.keyPinHash: PinHashService.hashPin('2580', salt),
        SecureStorageService.keyToken: 'test_jwt_token',
      },
    );
    await AppPreferences.init();
    await ServerApiService.instance.init();
    CallKitService.instance.resetVoipTokenForTesting();
    NotificationReadinessService.instance.resetForTesting();
    SocketChatService.instance.disconnect();
    SocketChatService.instance.debugLifecycleStateOverride = null;
    CallService.instance.resetForTesting();
  });

  tearDown(() {
    CallService.instance.resetForTesting();
    CallKitService.instance.resetVoipTokenForTesting();
    NotificationReadinessService.instance.resetForTesting();
    SocketChatService.instance.disconnect();
    SocketChatService.instance.debugLifecycleStateOverride = null;
  });

  group('CallKitService VoIP token buffering', () {
    test('buffers early VoIP token and replays it when PushService attaches listener', () {
      CallKitService.instance.handleVoipTokenForTesting('apns_voip_early_abc123');
      expect(CallKitService.instance.pendingVoipToken, 'apns_voip_early_abc123');

      String? received;
      CallKitService.instance.onVoipTokenUpdated = (token) {
        received = token;
      };

      expect(received, 'apns_voip_early_abc123');
      expect(CallKitService.instance.pendingVoipToken, isNull);

      // Subsequent updates deliver directly
      CallKitService.instance.handleVoipTokenForTesting('apns_voip_rotated_xyz');
      expect(received, 'apns_voip_rotated_xyz');
    });
  });

  group('NotificationReadinessService status parsing & banner state', () {
    test('parses degraded Android flags and resets dismissal when status worsens', () async {
      NotificationReadinessService.instance.statusFetcherOverride = () async => {
            'notificationsEnabled': false,
            'callChannelEnabled': false,
            'canUseFullScreenIntent': false,
            'canDrawOverlays': false,
            'sdkInt': 34,
          };

      final first = await NotificationReadinessService.instance.refresh(force: true);
      expect(first.notificationsEnabled, isFalse);
      expect(first.callChannelEnabled, isFalse);
      expect(first.canUseFullScreenIntent, isFalse);
      expect(first.canDrawOverlays, isFalse);
      expect(first.isAndroidCallBlocked, isTrue);
      expect(first.isAndroidFullScreenBlocked, isTrue);
      expect(first.needsAttention, isTrue);

      NotificationReadinessService.instance.dismissBanner();
      expect(NotificationReadinessService.instance.bannerDismissedNotifier.value, isTrue);

      // Simulate user turning notifications on while channel stays muted -> resets banner dismissal
      NotificationReadinessService.instance.statusFetcherOverride = () async => {
            'notificationsEnabled': true,
            'callChannelEnabled': false,
            'canUseFullScreenIntent': true,
            'canDrawOverlays': true,
            'sdkInt': 34,
          };
      final second = await NotificationReadinessService.instance.refresh(force: true);
      expect(second.isAndroidCallBlocked, isTrue);
      expect(NotificationReadinessService.instance.bannerDismissedNotifier.value, isFalse);
    });
  });

  group('ServerChatManager.syncDeliveryReceiptsRestOnly', () {
    test('ACKs undelivered incoming chats via HTTP without connecting socket', () async {
      CallService.instance.isCalculatorVisibleNotifier.value = true;
      SocketChatService.instance.debugLifecycleStateOverride =
          AppLifecycleState.resumed;

      final acked = <({int chatId, int? messageId})>[];
      final count = await ServerChatManager.instance.syncDeliveryReceiptsRestOnly(
        fetchChatsOverride: () async => ServerChatListPageModel(
          page: 1,
          limit: 30,
          total: 3,
          totalPages: 1,
          viewerId: 10,
          chats: [
            ServerChatModel(
              id: 101,
              members: const [],
              hasUndeliveredIncoming: true,
              unreadCount: 1,
              lastMessageId: 501,
              lastMessageSenderId: 22,
            ),
            ServerChatModel(
              id: 102,
              members: const [],
              hasUndeliveredIncoming: false,
              unreadCount: 0,
              lastMessageId: 502,
              lastMessageSenderId: 10, // self-sent
              lastMessageIsDelivered: false,
            ),
            ServerChatModel(
              id: 103,
              members: const [],
              hasUndeliveredIncoming: false,
              unreadCount: 0,
              lastMessageId: 503,
              lastMessageSenderId: 33,
              lastMessageIsDelivered: false,
            ),
            ServerChatModel(
              id: 104,
              members: const [],
              hasUndeliveredIncoming: false,
              unreadCount: 0,
              lastMessageId: 504,
              lastMessageSenderId: 44,
              lastMessageIsDelivered: null,
              lastMessageStatus: 'sent',
            ),
          ],
        ),
        ackOverride: (chatId, messageId) async {
          acked.add((chatId: chatId, messageId: messageId));
          return true;
        },
      );

      expect(count, 3);
      expect(acked.map((e) => e.chatId).toList(), [101, 103, 104]);
      expect(acked[0].messageId, isNull); // hasUndeliveredIncoming=true ACKs full chat
      expect(acked[1].messageId, 503); // incoming last message ACKs specific msg
      expect(acked[2].messageId, 504); // status='sent' with null isDelivered ACKs specific msg
      expect(SocketChatService.instance.rawSocket, isNull);
      expect(SocketChatService.instance.connectionStateNotifier.value, isFalse);
    });
  });

  group('GlobalCallOverlay foreground incoming call fallback UI', () {
    testWidgets('hides overlay when inAppIncomingCallFallbackActive is false and shows Accept/Decline when true',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: GlobalCallOverlay(
            child: Scaffold(body: Center(child: Text('Calculator Mock'))),
          ),
        ),
      );
      await tester.pump();

      // Standard incoming CallKit call -> Flutter overlay stays hidden
      CallService.instance.setupIncomingFromBackground(
        callId: 700,
        chatHeadId: 10,
        callerId: 20,
        callType: CallType.voice,
        callerName: 'Alice',
        inAppFallback: false,
      );
      await tester.pump();
      expect(find.text('Accept'), findsNothing);
      expect(find.text('Decline'), findsNothing);

      // Notifications blocked fallback -> renders in-app incoming call overlay
      CallService.instance.setupIncomingFromBackground(
        callId: 701,
        chatHeadId: 10,
        callerId: 20,
        callType: CallType.video,
        callerName: 'Bob',
        inAppFallback: true,
      );
      await tester.pump();

      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('INCOMING VIDEO CALL'), findsOneWidget);
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);

      CallService.instance.resetForTesting();
      await tester.pump();
      expect(find.text('Accept'), findsNothing);
    });
  });

  group('NotificationReadinessBanner', () {
    testWidgets('displays warning when disabled and hides on dismiss',
        (WidgetTester tester) async {
      NotificationReadinessService.instance.statusNotifier.value =
          const NotificationReadinessStatus(
        notificationsEnabled: false,
        callChannelEnabled: false,
        canUseFullScreenIntent: false,
        canDrawOverlays: false,
        sdkInt: 34,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: NotificationReadinessBanner(
              isDark: false,
              isIosOverride: true,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Notifications are off'), findsOneWidget);
      expect(find.text('Open Settings'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump();

      expect(find.text('Notifications are off'), findsNothing);
    });
  });
}
