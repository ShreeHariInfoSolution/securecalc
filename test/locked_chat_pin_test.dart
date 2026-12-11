import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';
import 'package:securecalc/src/features/chat/domain/services/e2e_crypto_service.dart';
import 'package:securecalc/src/features/chat/domain/utils/forward_marker.dart';
import 'package:securecalc/src/features/chat/presentation/pages/locked_chats_page.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/locked_chat_pin_sheets.dart';

void main() {
  group('LockPinStatusModel.fromJson', () {
    test('parses nested data.is_default == true', () {
      final model = LockPinStatusModel.fromJson({
        'success': true,
        'data': {
          'is_default': true,
          'failed_attempts': 0,
        },
      });
      expect(model.isDefault, isTrue);
      expect(model.hasCustomPin, isFalse);
      expect(model.isLockedOut, isFalse);
      expect(model.failedAttempts, 0);
    });

    test('parses nested data.is_default == false and lockout metadata', () {
      final model = LockPinStatusModel.fromJson({
        'data': {
          'is_default': false,
          'is_locked_out': true,
          'failed_attempts': 5,
          'retry_after_seconds': 900,
        },
      });
      expect(model.isDefault, isFalse);
      expect(model.hasCustomPin, isTrue);
      expect(model.isLockedOut, isTrue);
      expect(model.failedAttempts, 5);
      expect(model.retryAfterSeconds, 900);
    });

    test('parses top-level fallback fields', () {
      final model = LockPinStatusModel.fromJson({
        'has_custom_pin': true,
      });
      expect(model.isDefault, isFalse);
      expect(model.hasCustomPin, isTrue);
    });
  });

  group('LockedChatPinFlow.validateNewLockPin', () {
    test('rejects pins shorter than 4 or longer than 6 digits', () {
      expect(LockedChatPinFlow.validateNewLockPin('123'), isNotNull);
      expect(LockedChatPinFlow.validateNewLockPin('1234567'), isNotNull);
      expect(LockedChatPinFlow.validateNewLockPin('12ab'), isNotNull);
    });

    test('rejects default 1234 PIN', () {
      expect(LockedChatPinFlow.validateNewLockPin('1234'), isNotNull);
    });

    test('rejects PIN equal to currentPin', () {
      expect(
        LockedChatPinFlow.validateNewLockPin('4821', currentPin: '4821'),
        isNotNull,
      );
    });

    test('accepts valid 4 to 6 digit custom PINs', () {
      expect(LockedChatPinFlow.validateNewLockPin('4821'), isNull);
      expect(LockedChatPinFlow.validateNewLockPin('48219'), isNull);
      expect(LockedChatPinFlow.validateNewLockPin('482190'), isNull);
      expect(
        LockedChatPinFlow.validateNewLockPin('4821', currentPin: '1234'),
        isNull,
      );
    });
  });

  group('LockedChatsPage last message parsing & preview formatting', () {
    test('decrypts standard ENC:v1 last_message map and strips FWD marker', () {
      final cipher = E2eCryptoService.instance.encryptText(
        addFwdMarker('Secret hello 👋'),
        'chat_key_42',
      );
      final chat = ServerChatModel.fromJson({
        'id': 42,
        'is_locked': true,
        'last_message': {
          'id': 101,
          'sender_id': 7,
          'message': null,
          'ciphertext': cipher,
          'msg_type': 'text',
        },
      });
      expect(LockedChatsPage.formatChatPreview(chat), 'Secret hello 👋');
    });

    test('unwraps JSON-stringified API last_message object cleanly', () {
      final cipher = E2eCryptoService.instance.encryptText(
        'Meet at 5pm',
        'chat_key_99',
      );
      final chat = ServerChatModel.fromJson({
        'id': 99,
        'is_locked': true,
        'last_message':
            '{"id":555,"chat_head_id":99,"sender_id":3,"message":"$cipher","ciphertext":"$cipher","msg_type":"text"}',
      });
      expect(LockedChatsPage.formatChatPreview(chat), 'Meet at 5pm');
    });

    test('unwraps Dart-stringified Map last_message without leaking raw map', () {
      final cipher = E2eCryptoService.instance.encryptText(
        'Clean text',
        'chat_key_77',
      );
      final chat = ServerChatModel.fromJson({
        'id': 77,
        'is_locked': true,
        'last_message': '{id: 12, sender_id: 4, message: $cipher}',
      });
      expect(LockedChatsPage.formatChatPreview(chat), 'Clean text');
    });

    test('formats location, attachment, call, and deleted previews properly', () {
      final locChat = ServerChatModel.fromJson({
        'id': 10,
        'last_message': {
          'msg_type': 'live_location',
          'live_location': {'latitude': 23.02, 'longitude': 72.57, 'is_live': true},
        },
      });
      expect(LockedChatsPage.formatChatPreview(locChat), '📍 Live location');

      final photoChat = ServerChatModel.fromJson({
        'id': 11,
        'last_message': {
          'file_path': '/uploads/pic.jpg',
          'file_name': 'pic.jpg',
          'file_type': 'image/jpeg',
        },
      });
      expect(LockedChatsPage.formatChatPreview(photoChat), '📷 Photo');

      final callChat = ServerChatModel.fromJson({
        'id': 12,
        'last_message': {
          'msg_type': 'call',
          'call_type': 'video',
          'call_status': 'missed',
        },
      });
      expect(LockedChatsPage.formatChatPreview(callChat), '📹 Missed video call');

      final deletedChat = ServerChatModel.fromJson({
        'id': 13,
        'last_message': {
          'is_deleted': true,
          'message': 'hidden',
        },
      });
      expect(
        LockedChatsPage.formatChatPreview(deletedChat),
        'This message was deleted',
      );
    });

    test('never leaks raw API JSON stored in local conversation cache', () {
      final chat = ServerChatModel.fromJson({
        'id': 88,
        'last_message_created_at': '2026-12-10T10:00:00Z',
        'last_message': {
          'message': 'Latest clean message',
          'created_at': '2026-12-10T10:00:00Z',
        },
      });
      final staleLocal = ChatConversation(
        id: '88',
        name: 'Peer',
        avatarUrl: '',
        lastMessage: '{"id":1,"message":"stale"}',
        lastMessageTime: '9:00 AM',
        lastActivityAt: DateTime.parse('2026-12-10T09:00:00Z'),
        messages: const [],
      );
      expect(
        LockedChatsPage.formatChatPreview(chat, localConv: staleLocal),
        'Latest clean message',
      );
    });
  });
}
