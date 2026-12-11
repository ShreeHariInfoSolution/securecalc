import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_message.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';
import 'package:securecalc/src/features/chat/domain/services/delivery_ack_service.dart';
import 'package:securecalc/src/features/chat/domain/services/local_chat_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LocalChatStorage.instance.setAccountId(9001);
    await LocalChatStorage.instance.init();
    await LocalChatStorage.instance.clearChats();
    DeliveryAckService.instance.clearForTesting();
  });

  group('ChatMessage monotonic status & group allDelivered gating', () {
    test('status transitions strictly one-way via mergeOneWay', () {
      final t1 = DateTime.utc(2026, 12, 7, 10, 0, 0);
      final readAt = DateTime.utc(2026, 12, 7, 10, 1, 0);
      final readMsg = ChatMessage(
        id: '101',
        senderId: 'user',
        content: 'hello',
        timestamp: t1,
        isRead: true,
        isDelivered: true,
        allDelivered: true,
        status: 'read',
        deliveredAt: t1,
        readAt: readAt,
        clientId: 'local_101',
      );

      final staleSnapshot = ChatMessage(
        id: '101',
        senderId: 'user',
        content: 'hello',
        timestamp: t1,
        isRead: false,
        isDelivered: false,
        allDelivered: true,
        status: 'sent',
      );

      final merged = readMsg.mergeOneWay(staleSnapshot);
      expect(merged.messageStatus, MessageStatus.read);
      expect(merged.isRead, isTrue);
      expect(merged.isDelivered, isTrue);
      expect(merged.status, 'read');
      expect(merged.readAt, readAt);
      expect(merged.clientId, 'local_101');
    });

    test('group allDelivered=false keeps delivered status at sent until allDelivered=true', () {
      final t1 = DateTime.utc(2026, 12, 7, 10, 0, 0);
      final partialGroup = ChatMessage(
        id: '201',
        senderId: 'user',
        content: 'group msg',
        timestamp: t1,
        isDelivered: true,
        allDelivered: false,
        status: 'delivered',
      );
      expect(partialGroup.messageStatus, MessageStatus.sent);

      final fullGroup = partialGroup.mergeOneWay(
        ChatMessage(
          id: '201',
          senderId: 'user',
          content: 'group msg',
          timestamp: t1,
          isDelivered: true,
          allDelivered: true,
          status: 'delivered',
        ),
      );
      expect(fullGroup.messageStatus, MessageStatus.delivered);
      expect(fullGroup.allDelivered, isTrue);
    });
  });

  group('ServerModels parsing for watermarks and group flags', () {
    test('ServerChatModel parses watermarks, undelivered flag, and gates group all_delivered=false', () {
      final chat = ServerChatModel.fromJson(<String, dynamic>{
        'id': 55,
        'is_group': true,
        'group_name': 'Team',
        'unread_count': 0,
        'has_undelivered_incoming': true,
        'last_outgoing_delivered_at': '2026-12-07T08:00:00.000Z',
        'last_outgoing_read_at': '2026-12-07T07:50:00.000Z',
        'last_message': <String, dynamic>{
          'id': 999,
          'sender_id': 10,
          'status': 'delivered',
          'is_delivered': true,
          'is_read': false,
          'all_delivered': false,
          'created_at': '2026-12-07T08:05:00.000Z',
        },
      });

      expect(chat.hasUndeliveredIncoming, isTrue);
      expect(chat.lastOutgoingDeliveredAt, '2026-12-07T08:00:00.000Z');
      expect(chat.lastOutgoingReadAt, '2026-12-07T07:50:00.000Z');
      expect(chat.lastMessageIsDelivered, isFalse);
      expect(chat.lastMessageIsRead, isFalse);
    });

    test('ServerMessageModel parses read_at, client_id, all_delivered, and ignores delivered when all_delivered=false', () {
      final msg = ServerMessageModel.fromJson(<String, dynamic>{
        'id': 400,
        'chat_head_id': 12,
        'sender_id': 5,
        'message': 'hi',
        'status': 'delivered',
        'is_delivered': true,
        'is_read': false,
        'all_delivered': false,
        'all_read': false,
        'client_id': 'local_abc',
        'delivered_at': '2026-12-07T08:00:00.000Z',
        'read_at': null,
        'created_at': '2026-12-07T07:59:00.000Z',
      });

      expect(msg.clientId, 'local_abc');
      expect(msg.allDelivered, isFalse);
      expect(msg.allRead, isFalse);
      expect(msg.isDelivered, isFalse);
      expect(msg.status, 'sent');
    });
  });

  group('LocalChatStorage delivery and read watermark precision', () {
    test('markAllOutgoingMessagesAsDelivered marks ONLY listed messageIds and never touches newer messages', () async {
      final t1 = DateTime.utc(2026, 12, 7, 10, 0, 0);
      final t2 = DateTime.utc(2026, 12, 7, 10, 0, 10);
      final t3 = DateTime.utc(2026, 12, 7, 10, 0, 20);

      await LocalChatStorage.instance.saveMessage(
        deviceId: '77',
        peerName: 'Alice',
        message: ChatMessage(
          id: '1',
          senderId: 'user',
          content: 'first',
          timestamp: t1,
          status: 'sent',
          clientId: 'local_1',
        ),
      );
      await LocalChatStorage.instance.saveMessage(
        deviceId: '77',
        peerName: 'Alice',
        message: ChatMessage(
          id: '2',
          senderId: 'user',
          content: 'second',
          timestamp: t2,
          status: 'sent',
          clientId: 'local_2',
        ),
      );
      await LocalChatStorage.instance.saveMessage(
        deviceId: '77',
        peerName: 'Alice',
        message: ChatMessage(
          id: 'local_3',
          senderId: 'user',
          content: 'third sending',
          timestamp: t3,
          status: 'sending',
        ),
      );

      await LocalChatStorage.instance.markAllOutgoingMessagesAsDelivered(
        '77',
        messageIds: const ['1'],
        deliveredAt: DateTime.utc(2026, 12, 7, 10, 0, 5),
      );

      final loaded = await LocalChatStorage.instance.loadMessages('77');
      final m1 = loaded.firstWhere((m) => m.id == '1');
      final m2 = loaded.firstWhere((m) => m.id == '2');
      final m3 = loaded.firstWhere((m) => m.id == 'local_3');

      expect(m1.messageStatus, MessageStatus.delivered);
      expect(m2.messageStatus, MessageStatus.sent);
      expect(m3.messageStatus, MessageStatus.sending);
    });

    test('markAllOutgoingMessagesAsRead applies strictly up to readThrough watermark', () async {
      final t1 = DateTime.utc(2026, 12, 7, 11, 0, 0);
      final t2 = DateTime.utc(2026, 12, 7, 11, 0, 10);
      final t3 = DateTime.utc(2026, 12, 7, 11, 0, 20);

      for (final m in [
        ChatMessage(id: '10', senderId: 'user', content: 'm10', timestamp: t1, isDelivered: true, status: 'delivered'),
        ChatMessage(id: '11', senderId: 'user', content: 'm11', timestamp: t2, isDelivered: true, status: 'delivered'),
        ChatMessage(id: '12', senderId: 'user', content: 'm12', timestamp: t3, status: 'sent'),
      ]) {
        await LocalChatStorage.instance.saveMessage(
          deviceId: '88',
          peerName: 'Bob',
          message: m,
        );
      }

      await LocalChatStorage.instance.markAllOutgoingMessagesAsRead(
        '88',
        readThrough: t2,
      );

      final loaded = await LocalChatStorage.instance.loadMessages('88');
      expect(loaded.firstWhere((m) => m.id == '10').messageStatus, MessageStatus.read);
      expect(loaded.firstWhere((m) => m.id == '11').messageStatus, MessageStatus.read);
      expect(loaded.firstWhere((m) => m.id == '12').messageStatus, MessageStatus.sent);
    });

    test('saveMessage reconciles by clientId and preserves one-way status', () async {
      final t1 = DateTime.utc(2026, 12, 7, 12, 0, 0);
      await LocalChatStorage.instance.saveMessage(
        deviceId: '99',
        peerName: 'Carol',
        message: ChatMessage(
          id: '500',
          senderId: 'user',
          content: 'hi',
          timestamp: t1,
          clientId: 'local_c1',
          isDelivered: true,
          isRead: true,
          status: 'read',
        ),
      );

      // Simulate stale save with matching clientId and older status='sent'
      await LocalChatStorage.instance.saveMessage(
        deviceId: '99',
        peerName: 'Carol',
        message: ChatMessage(
          id: '500',
          senderId: 'user',
          content: 'hi',
          timestamp: t1,
          clientId: 'local_c1',
          isDelivered: false,
          isRead: false,
          status: 'sent',
        ),
      );

      final loaded = await LocalChatStorage.instance.loadMessages('99');
      expect(loaded.length, 1);
      expect(loaded.first.messageStatus, MessageStatus.read);
    });
  });

  group('DeliveryAckService guards', () {
    test('rejects invalid chatId cleanly', () async {
      final ok = await DeliveryAckService.instance.ackDelivered(chatId: 0);
      expect(ok, isFalse);

      final bg = await DeliveryAckService.instance.ackInBackground(
        baseUrl: 'https://example.com',
        authToken: '',
        chatId: 10,
      );
      expect(bg.success, isFalse);
      expect(bg.refreshedToken, isNull);
    });
  });
}
