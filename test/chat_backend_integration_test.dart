import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/core/network/network_exceptions.dart';
import 'package:securecalc/src/core/storage/secure_storage_service.dart';
import 'package:securecalc/src/core/widgets/typing_dots.dart';
import 'package:securecalc/src/features/auth/domain/services/pin_hash_service.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';
import 'package:securecalc/src/features/chat/domain/services/chat_pin_cache.dart';
import 'package:securecalc/src/features/chat/domain/services/server_api_service.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_message_list.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_wallpaper_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final salt = PinHashService.generateSalt();
  final status = LockPinStatusModel.fromJson({
    'data': {
      'lock_pin': {
        'is_lock_pin_set': true,
        'lock_pin_hash': PinHashService.hashPin('2580', salt),
        'lock_pin_salt': salt,
      },
    },
  });

  setUp(() {
    SecureStorageService.instance.enableInMemoryTestMode(
      initialValues: {'token': 'test-session'},
    );
  });

  test('chat list accepts image paths, nested images and legacy URLs', () {
    for (final value in [
      ' /uploads/bg.jpg ',
      {'url': '/uploads/bg.jpg'},
    ]) {
      final chat = ServerChatModel.fromJson({
        'id': 1,
        'background_image': value,
      });
      expect(
        resolveBackgroundUrl(chat.backgroundUrl),
        'https://synqerp.com/calculatorchat/uploads/bg.jpg',
      );
    }
    expect(
      ServerChatModel.fromJson({'id': 2, 'background_url': 'old.jpg'})
          .backgroundUrl,
      'old.jpg',
    );
    expect(
      ServerChatModel.fromJson({'id': 3, 'background_image': '  '})
          .backgroundUrl,
      isNull,
    );
  });

  test(
    'account-scoped verification and 15 minute lockout survive status refresh',
    () async {
      await ChatPinCache.save(7, status);
      await ChatPinCache.verify(7, '2580');
      expect(ChatPinCache.read(8), isNull);
      for (var n = 0; n < 5; n++) {
        await expectLater(
          ChatPinCache.verify(7, '5555'),
          throwsA(isA<ApiException>()),
        );
      }
      await ChatPinCache.save(7, status);
      expect(ChatPinCache.read(7)!.isLockedOut, isTrue);
      final cache = jsonDecode(
        SecureStorageService.instance.readSync(
          SecureStorageService.keyChatPin,
        )!,
      );
      expect(
        cache['until'] - DateTime.now().millisecondsSinceEpoch,
        inInclusiveRange(890000, 900000),
      );
      await expectLater(
        ChatPinCache.verify(7, '2580'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'code', 429)),
      );
    },
  );

  test('new API sends only session auth for chat actions and blocks wrong PINs locally', () async {
    SharedPreferences.setMockInitialValues({'PREF_SERVER_USER_ID': 7});
    final api = ServerApiService.instance;
    await api.init();
    await ChatPinCache.save(7, status);
    final paths = <String>[];
    await http.runWithClient(
      () async {
        await expectLater(
          api.getLockedChats(pin: '9999'),
          throwsA(isA<ApiException>()),
        );
        expect(paths, isEmpty);
        await api.lockChat(1, pin: '');
        await api.getLockedChats(pin: '2580');
        await api.unlockChat(1, pin: '2580');
      },
      () => MockClient((request) async {
        paths.add(request.url.path.split('/').last);
        expect(request.headers['Authorization'], 'Bearer test-session');
        expect(request.headers.containsKey('x-pin'), isFalse);
        expect(request.body, isNot(contains('pin')));
        return http.Response('{"success":true,"data":{"chats":[]}}', 200);
      }),
    );
    expect(paths, ['lock', 'locked', 'unlock']);
  });

  test(
    'first setup sends a salted hash and a later lock uses no PIN',
    () async {
      SharedPreferences.setMockInitialValues({'PREF_SERVER_USER_ID': 7});
      final api = ServerApiService.instance;
      await api.init();
      await ChatPinCache.save(7, const LockPinStatusModel(isDefault: true));
      final paths = <String>[];
      await http.runWithClient(
        () async {
          await api.setOrChangeLockPin(currentPin: '1234', newPin: '2580');
          await api.lockChat(1, pin: '');
          await api.lockChat(2, pin: '');
          await api.verifyLockPin('2580');
        },
        () => MockClient((request) async {
          paths.add(request.url.path.split('/').last);
          final body = jsonDecode(request.body) as Map;
          if (request.method == 'PUT') {
            expect(
              body.keys,
              unorderedEquals(['new_pin_hash', 'new_pin_salt']),
            );
            expect(
              body['new_pin_hash'],
              PinHashService.hashPin('2580', body['new_pin_salt']),
            );
          } else {
            expect(body, isEmpty);
          }
          return http.Response('{"success":true}', 200);
        }),
      );
      expect(paths, ['lock-pin', 'lock', 'lock']);
    },
  );

  test('older PIN is verified online once before local verification', () async {
    SharedPreferences.setMockInitialValues({'PREF_SERVER_USER_ID': 7});
    final api = ServerApiService.instance;
    await api.init();
    await ChatPinCache.save(
      7,
      LockPinStatusModel.fromJson({
        'is_lock_pin_set': true,
        'needs_online_verify': true,
      }),
    );
    final paths = <String>[];
    await http.runWithClient(
      () async {
        await api.verifyLockPin('2580');
        await api.verifyLockPin('2580');
      },
      () => MockClient((request) async {
        paths.add(request.url.path.split('/').last);
        if (request.method == 'POST') {
          return http.Response('{"success":true}', 200);
        }
        return http.Response(
          jsonEncode({
            'is_lock_pin_set': true,
            'lock_pin_salt': salt,
            'lock_pin_hash': status.hash,
          }),
          200,
        );
      }),
    );
    expect(paths, ['verify', 'status']);
  });

  test('an unsuccessful verification never fetches locked chats', () async {
    SharedPreferences.setMockInitialValues({'PREF_SERVER_USER_ID': 7});
    final api = ServerApiService.instance;
    await api.init();
    await ChatPinCache.save(
      7,
      LockPinStatusModel.fromJson({
        'is_lock_pin_set': true,
        'needs_online_verify': true,
      }),
    );
    await http.runWithClient(
      () async {
        await expectLater(
          api.getLockedChats(pin: '9999'),
          throwsA(isA<ApiException>()),
        );
      },
      () => MockClient((request) async {
        expect(request.url.path, endsWith('/verify'));
        return http.Response('{"success":true,"data":{"valid":false}}', 200);
      }),
    );
  });

  testWidgets('opening a chat animates dots in place of the spinner', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatMessageList(
            messages: const [],
            isLoadingMessages: true,
            isLoadingMore: false,
            isPeerTyping: false,
            showJumpToLatest: false,
            newMessagesWhileAway: 0,
            historyError: null,
            scrollController: scroll,
            conversation: ChatConversation(
              id: '7',
              name: 'Chat',
              avatarUrl: '',
              lastMessage: '',
              lastMessageTime: '',
              messages: const [],
            ),
            groupMemberNames: const {},
            chatName: 'Chat',
            chatAvatar: '',
            onShowMessageActions: (_, _, _, {bool reactionsOnly = false}) {},
            onBeginReply: (_) {},
            onJumpToLatest: () {},
            onReloadMessages: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TypingDots), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}
