import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/core/network/network_exceptions.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_message.dart';
import 'package:securecalc/src/features/chat/domain/models/message_info_model.dart';
import 'package:securecalc/src/features/chat/domain/services/e2e_crypto_service.dart';
import 'package:securecalc/src/features/chat/presentation/controllers/message_info_controller.dart';
import 'package:securecalc/src/features/chat/presentation/pages/message_info_page.dart';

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
      expect(controller.showDetailedReceipts, isFalse);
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

    testWidgets('Normal 1-on-1 chat MessageInfoPage hides Read by / Delivered to user sections', (tester) async {
      final controller = MessageInfoController(
        message: sampleMessage,
        conversation: sampleConversation,
        fetcher: ({required int chatId, required int messageId}) async {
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
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: MessageInfoPage(
            message: sampleMessage,
            conversation: sampleConversation,
            controller: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Summary card is shown with Read & Delivered
      expect(find.text('Read'), findsOneWidget);
      expect(find.text('Delivered'), findsOneWidget);

      // Detailed per-user sections are NOT shown in 1-on-1 chat
      expect(find.textContaining('Read by'), findsNothing);
      expect(find.textContaining('Delivered to'), findsNothing);
      expect(find.textContaining('Remaining'), findsNothing);
      // Peer name appears only once in the AppBar subtitle, not in a receipt tile
      expect(find.text('Ragnar Lothbrok'), findsOneWidget);
    });

    testWidgets('Group chat MessageInfoPage shows Read by, Delivered to (including readers), and Remaining details', (tester) async {
      final groupConversation = ChatConversation(
        id: '150',
        name: 'Team Vault',
        avatarUrl: '',
        lastMessage: 'Hello team',
        lastMessageTime: '10:37 AM',
        isGroup: true,
        messages: const [],
      );

      final controller = MessageInfoController(
        message: sampleMessage,
        conversation: groupConversation,
        fetcher: ({required int chatId, required int messageId}) async {
          return MessageInfoModel.fromJson({
            'data': {
              'message': {
                'id': 47739,
                'message': 'Hello from vault',
                'msg_type': 'text',
                'created_at': '2026-12-03T05:07:58.920Z',
              },
              'read_at': '2026-12-03T05:09:10.000Z',
              'delivered_at': '2026-12-03T05:08:40.000Z',
              'read_by': [
                {
                  'user': {'id': 180, 'name': 'Alice'},
                  'read_at': '2026-12-03T05:09:10.000Z',
                  'delivered_at': '2026-12-03T05:08:30.000Z',
                },
              ],
              'delivered_to': [
                {
                  'user': {'id': 181, 'name': 'Bob'},
                  'delivered_at': '2026-12-03T05:08:40.000Z',
                },
              ],
              'remaining': [
                {
                  'user': {'id': 182, 'name': 'Charlie'},
                },
              ],
            }
          });
        },
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: MessageInfoPage(
            message: sampleMessage,
            conversation: groupConversation,
            controller: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.showDetailedReceipts, isTrue);
      expect(controller.groupTotalRecipients, 3);
      expect(controller.groupDeliveredReceipts.map((r) => r.user.name).toList(), ['Bob', 'Alice']);

      // Summary card includes counts
      expect(find.text('1 of 3'), findsOneWidget);
      expect(find.text('2 of 3'), findsOneWidget);

      // Detailed sections rendered with proper user breakdown
      expect(find.text('Read by (1)'), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Delivered to (2)'),
        200,
        scrollable: find.byType(Scrollable),
      );
      expect(find.text('Delivered to (2)'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Bob'),
        200,
        scrollable: find.byType(Scrollable),
      );
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('Not read yet'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Remaining (1)'),
        200,
        scrollable: find.byType(Scrollable),
      );
      expect(find.text('Remaining (1)'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Charlie'),
        200,
        scrollable: find.byType(Scrollable),
      );
      expect(find.text('Charlie'), findsOneWidget);
      expect(find.text('Pending delivery'), findsOneWidget);
    });

    testWidgets('Group chat Delivered to still lists readers when backend moves all recipients to read_by', (tester) async {
      final groupConversation = ChatConversation(
        id: '151',
        name: 'All Read Group',
        avatarUrl: '',
        lastMessage: 'Hello',
        lastMessageTime: '10:37 AM',
        isGroup: true,
        messages: const [],
      );

      final controller = MessageInfoController(
        message: sampleMessage,
        conversation: groupConversation,
        fetcher: ({required int chatId, required int messageId}) async {
          return MessageInfoModel.fromJson({
            'data': {
              'message': {
                'id': 47739,
                'message': 'Hello from vault',
                'msg_type': 'text',
                'created_at': '2026-12-03T05:07:58.920Z',
              },
              'read_at': '2026-12-03T05:09:10.000Z',
              'delivered_at': '2026-12-03T05:08:30.000Z',
              'read_by': [
                {
                  'user': {'id': 180, 'name': 'Alice'},
                  'read_at': '2026-12-03T05:09:10.000Z',
                  'delivered_at': '2026-12-03T05:08:30.000Z',
                },
                {
                  'user': {'id': 181, 'name': 'Bob'},
                  'read_at': '2026-12-03T05:09:20.000Z',
                  'delivered_at': '2026-12-03T05:08:40.000Z',
                },
              ],
              'delivered_to': [],
              'remaining': [],
            }
          });
        },
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: MessageInfoPage(
            message: sampleMessage,
            conversation: groupConversation,
            controller: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Read by all (2)'), findsOneWidget);
      expect(find.text('Delivered to all (2)'), findsOneWidget);
      expect(find.text('Read by (2)'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Delivered to (2)'),
        200,
        scrollable: find.byType(Scrollable),
      );
      expect(find.text('Delivered to (2)'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('End-to-end encrypted'),
        200,
        scrollable: find.byType(Scrollable),
      );
      expect(find.text('Alice'), findsWidgets);
      expect(find.text('Bob'), findsWidgets);
      expect(find.textContaining('Remaining'), findsNothing);
    });
  });
}
