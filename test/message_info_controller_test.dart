import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/core/network/network_exceptions.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_message.dart';
import 'package:securecalc/src/features/chat/domain/models/message_info_model.dart';
import 'package:securecalc/src/features/chat/domain/services/e2e_crypto_service.dart';
import 'package:securecalc/src/features/chat/presentation/controllers/message_info_controller.dart';

void main() {
  group('MessageInfoModel & MessageInfoController', () {
    final sampleConversation = ChatConversation(
      id: '99',
      name: 'Ragnar Lothbrok',
      avatarUrl: '',
      lastMessage: 'Hello',
      lastMessageTime: '10:37 AM',
      messages: const [],
    );

    final sampleMessage = ChatMessage(
      id: '47739',
      senderId: 'user',
      content: 'Hello from vault',
      timestamp: DateTime.parse('2026-12-03T05:07:58.920Z'),
      isDelivered: false,
      isRead: false,
    );

    test('MessageInfoModel parses API response and decrypts E2E message', () {
      const chatId = 99;
      final key = E2eCryptoService.instance.getChatKey(chatId);
      final encrypted = E2eCryptoService.instance.encryptText('Secret hello', key);

      final payload = <String, dynamic>{
        'status': 200,
        'message': 'Message info',
        'data': {
          'message': {
            'id': 47739,
            'message': encrypted,
            'file_path': null,
            'file_name': null,
            'file_type': null,
            'msg_type': 'text',
            'created_at': '2026-12-03T05:07:58.920Z',
          },
          'read_at': '2026-12-03T05:08:47.256Z',
          'delivered_at': '2026-12-03T05:08:47.256Z',
          'read_by': [
            {
              'user': {
                'id': 180,
                'name': 'Ragnar Lothbrok',
                'avatar': '/api/uploads/avatars/37d5f20eba55224fa0a3a2acd8669c15.bin',
                'role': 'member',
                'is_online': false,
                'last_seen_at': '2026-12-05T19:11:09.568Z',
                'profile_visible': true,
              },
              'read_at': '2026-12-03T05:08:47.256Z',
              'delivered_at': '2026-12-03T05:08:47.256Z',
            }
          ],
          'delivered_to': [],
          'remaining': [],
        },
      };

      final parsed = MessageInfoModel.fromJson(payload, chatId: chatId);

      expect(parsed.messageId, 47739);
      expect(parsed.decryptedMessage, 'Secret hello');
      expect(parsed.isRead, isTrue);
      expect(parsed.isDelivered, isTrue);
      expect(parsed.readAt, DateTime.parse('2026-12-03T05:08:47.256Z'));
      expect(parsed.deliveredAt, DateTime.parse('2026-12-03T05:08:47.256Z'));
      expect(parsed.readBy.length, 1);
      expect(parsed.readBy.first.user.id, 180);
      expect(parsed.readBy.first.user.name, 'Ragnar Lothbrok');
      expect(
        parsed.readBy.first.user.avatar,
        '/api/uploads/avatars/37d5f20eba55224fa0a3a2acd8669c15.bin',
      );
      expect(parsed.deliveredTo, isEmpty);
      expect(parsed.remaining, isEmpty);
    });

    test('MessageInfoController transitions through loading to loaded with API receipts', () async {
      final controller = MessageInfoController(
        message: sampleMessage,
        conversation: sampleConversation,
        fetcher: ({required int chatId, required int messageId}) async {
          expect(chatId, 99);
          expect(messageId, 47739);
          return MessageInfoModel.fromJson({
            'data': {
              'message': {
                'id': 47739,
                'message': 'Hello from vault',
                'msg_type': 'text',
                'created_at': '2026-12-03T05:07:58.920Z',
              },
              'read_at': '2026-12-03T05:08:47.256Z',
              'delivered_at': '2026-12-03T05:08:40.000Z',
              'read_by': [
                {
                  'user': {'id': 180, 'name': 'Ragnar Lothbrok'},
                  'read_at': '2026-12-03T05:08:47.256Z',
                  'delivered_at': '2026-12-03T05:08:40.000Z',
                }
              ],
              'delivered_to': [],
              'remaining': [],
            }
          });
        },
      );

      final states = <MessageInfoStatus>[];
      controller.addListener(() => states.add(controller.status));

      await controller.load();

      expect(states, [MessageInfoStatus.loading, MessageInfoStatus.loaded]);
      expect(controller.isRead, isTrue);
      expect(controller.isDelivered, isTrue);
      expect(controller.readBy.length, 1);
      expect(controller.readAt, DateTime.parse('2026-12-03T05:08:47.256Z').toLocal());
      expect(controller.deliveredAt, DateTime.parse('2026-12-03T05:08:40.000Z').toLocal());
      controller.dispose();
    });

    test('MessageInfoController handles network error cleanly and preserves fallback', () async {
      final controller = MessageInfoController(
        message: sampleMessage.copyWith(isDelivered: true),
        conversation: sampleConversation,
        fetcher: ({required int chatId, required int messageId}) async {
          throw NetworkException('No internet connection.');
        },
      );

      await controller.load();

      expect(controller.status, MessageInfoStatus.error);
      expect(controller.errorMessage, 'No internet connection.');
      expect(controller.isDelivered, isTrue);
      expect(controller.isRead, isFalse);
      controller.dispose();
    });
  });
}
