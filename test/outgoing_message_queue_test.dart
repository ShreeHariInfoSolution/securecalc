import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_message.dart';
import 'package:securecalc/src/features/chat/domain/services/local_chat_storage.dart';
import 'package:securecalc/src/features/chat/domain/services/outgoing_message_queue_service.dart';
import 'package:securecalc/src/features/chat/domain/services/server_chat_manager.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_bubble.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final queue = OutgoingMessageQueueService.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LocalChatStorage.instance.setAccountId(9001);
    await LocalChatStorage.instance.init();
    await LocalChatStorage.instance.clearChats();

    queue.autoFlushAttachments = false;
    queue.enableReachabilityTimer = false;
    queue.reachabilityProbe = () async => true;
    queue.sendExecutor = null;
    await queue.resetForTesting(accountId: 9001);
  });

  tearDown(() async {
    queue.reachabilityProbe = null;
    queue.sendExecutor = null;
    await queue.resetForTesting(accountId: null);
  });

  group('ChatMessage failed/queued status semantics', () {
    test('status=failed maps to MessageStatus.failed even with local_ id', () {
      final msg = ChatMessage(
        id: 'local_1700000000_0',
        senderId: 'user',
        content: 'offline hello',
        timestamp: DateTime.utc(2026, 12, 7, 10, 0),
        status: 'failed',
      );
      expect(msg.messageStatus, MessageStatus.failed);

      final queued = msg.copyWith(status: 'queued');
      // Failed cannot silently downgrade; queued on fresh local message is sending.
      expect(queued.messageStatus, MessageStatus.sending);

      final freshSending = ChatMessage(
        id: 'local_1700000000_1',
        senderId: 'user',
        content: 'sending hello',
        timestamp: DateTime.utc(2026, 12, 7, 10, 0),
        status: 'sending',
      );
      expect(freshSending.messageStatus, MessageStatus.sending);
      expect(
        freshSending.copyWith(status: 'failed').messageStatus,
        MessageStatus.failed,
      );
    });

    test('sent/delivered/read messages never downgrade to failed', () {
      final sent = ChatMessage(
        id: '101',
        senderId: 'user',
        content: 'already sent',
        timestamp: DateTime.utc(2026, 12, 7, 10, 0),
        status: 'sent',
      );
      expect(sent.copyWith(status: 'failed').messageStatus, MessageStatus.sent);
    });
  });

  group('OutgoingMessageQueueService offline & slow-network behavior', () {
    test(
      'offline enqueue marks message failed with error text, persists across restart, and auto-flushes FIFO on reconnect',
      () async {
        var online = false;
        var nextServerId = 500;
        final sentContents = <String>[];
        final events = <OutgoingMessageEvent>[];
        final sub = queue.events.listen(events.add);
        addTearDown(sub.cancel);

        queue.reachabilityProbe = () async => online;
        queue.sendExecutor = (item) async {
          sentContents.add(item.text);
          final serverId = (++nextServerId).toString();
          final apiTs = DateTime.utc(2026, 12, 7, 12, 0, nextServerId - 500);
          final confirmed = ChatMessage(
            id: serverId,
            senderId: 'user',
            content: item.text,
            timestamp: apiTs,
            status: 'delivered',
            isDelivered: true,
            clientId: item.localId,
          );
          await LocalChatStorage.instance.saveMessage(
            deviceId: item.chatId,
            peerName: item.peerName,
            message: confirmed,
          );
          return SendMessageResult(message: confirmed);
        };

        final m1 = await queue.enqueueAndSend(
          chatId: '42',
          peerName: 'Alice',
          text: 'First offline msg',
          localId: 'local_q_1',
        );
        final m2 = await queue.enqueueAndSend(
          chatId: '42',
          peerName: 'Alice',
          text: 'Second offline msg',
          localId: 'local_q_2',
        );

        // Let async _pump settle
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(queue.isOnlineNotifier.value, isFalse);
        expect(queue.pendingCountNotifier.value, 2);
        expect(sentContents, isEmpty);
        expect(queue.errorForMessage(m1.id), 'No internet connection');
        expect(queue.errorForMessage(m2.id), 'No internet connection');

        var stored = await LocalChatStorage.instance.loadMessages('42');
        expect(stored.length, 2);
        expect(
          stored.every((m) => m.messageStatus == MessageStatus.failed),
          isTrue,
        );

        // Simulate app restart for the same account while still offline.
        await queue.initForAccount(9001);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(queue.pendingCountNotifier.value, 2);
        expect(queue.errorForMessage('local_q_1'), 'No internet connection');

        // Connectivity returns -> background flush sends FIFO & updates API IDs/timestamps.
        online = true;
        queue.onConnectivityChanged(isLikelyOnline: true);
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(queue.isOnlineNotifier.value, isTrue);
        expect(queue.pendingCountNotifier.value, 0);
        expect(sentContents, ['First offline msg', 'Second offline msg']);

        stored = await LocalChatStorage.instance.loadMessages('42');
        expect(stored.length, 2);
        expect(stored.map((m) => m.id).toList(), ['501', '502']);
        expect(
          stored.every((m) => m.messageStatus == MessageStatus.delivered),
          isTrue,
        );
        expect(
          stored.first.timestamp.toUtc(),
          DateTime.utc(2026, 12, 7, 12, 0, 1),
        );
        expect(
          events.where((e) => e.type == OutgoingMessageEventType.sent).length,
          2,
        );
      },
    );

    test(
      'slow-network timeout shows slow error + Resend state and manual retry sends with API placement',
      () async {
        var shouldTimeout = true;
        queue.reachabilityProbe = () async => true;
        queue.sendExecutor = (item) async {
          if (shouldTimeout) {
            return const SendMessageResult(
              error: 'Connection timed out. Please try again.',
              isTimeout: true,
            );
          }
          final confirmed = ChatMessage(
            id: '777',
            senderId: 'user',
            content: item.text,
            timestamp: DateTime.utc(2026, 12, 7, 15, 30, 0),
            status: 'sent',
            clientId: item.localId,
          );
          await LocalChatStorage.instance.saveMessage(
            deviceId: item.chatId,
            peerName: item.peerName,
            message: confirmed,
          );
          return SendMessageResult(message: confirmed);
        };

        await queue.enqueueAndSend(
          chatId: '55',
          peerName: 'Bob',
          text: 'Slow net test',
          localId: 'local_slow_1',
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(queue.pendingCountNotifier.value, 1);
        expect(
          queue.errorForMessage('local_slow_1'),
          'Network is slow · Tap Resend',
        );

        var stored = await LocalChatStorage.instance.loadMessages('55');
        expect(stored.single.messageStatus, MessageStatus.failed);

        // User taps Resend once network stabilizes
        shouldTimeout = false;
        await queue.retry('local_slow_1');
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(queue.pendingCountNotifier.value, 0);
        stored = await LocalChatStorage.instance.loadMessages('55');
        expect(stored.single.id, '777');
        expect(stored.single.messageStatus, MessageStatus.sent);
        expect(
          stored.single.timestamp.toUtc(),
          DateTime.utc(2026, 12, 7, 15, 30, 0),
        );
      },
    );

    test(
      'permanent 4xx disables auto-retry and discard removes from queue & local storage',
      () async {
        var sendAttempts = 0;
        queue.reachabilityProbe = () async => true;
        queue.sendExecutor = (item) async {
          sendAttempts++;
          return const SendMessageResult(
            error: 'Invalid recipient',
            statusCode: 400,
          );
        };

        await queue.enqueueAndSend(
          chatId: '66',
          peerName: 'Carol',
          text: 'Bad payload',
          localId: 'local_bad_1',
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(sendAttempts, 1);
        expect(queue.itemsForChat('66').single.autoRetryOnReconnect, isFalse);

        // Background flush should NOT auto-retry permanent 4xx items
        await queue.flushQueue();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(sendAttempts, 1);

        // User discards the failed message
        await queue.discard('local_bad_1');
        expect(queue.pendingCountNotifier.value, 0);
        final stored = await LocalChatStorage.instance.loadMessages('66');
        expect(stored, isEmpty);
      },
    );
  });

  group('ChatBubble failed state UI', () {
    testWidgets(
      'failed bubble displays error label + Resend button instead of sent tick',
      (WidgetTester tester) async {
        var resentTapped = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ChatBubble(
                id: 'local_ui_1',
                message: 'Hello offline',
                isMe: true,
                timestamp: DateTime(2026, 12, 7, 14, 0),
                status: 'failed',
                showDeliveryStatus: true,
                failedErrorText: 'No internet connection',
                onResendTap: () {
                  resentTapped = true;
                },
              ),
            ),
          ),
        );

        expect(find.text('No internet connection'), findsOneWidget);
        expect(find.text('Resend'), findsOneWidget);
        expect(find.byIcon(Icons.check), findsNothing);
        expect(find.byIcon(Icons.done_all), findsNothing);

        await tester.tap(find.text('Resend'));
        await tester.pump();
        expect(resentTapped, isTrue);
      },
    );
  });
}
