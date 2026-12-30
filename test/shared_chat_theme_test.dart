import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_theme/chat_theme_preview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/config/shared_chat_theme.dart';
import 'package:securecalc/src/core/network/network_exceptions.dart';
import 'package:securecalc/src/core/storage/secure_storage_service.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/services/server_api_service.dart';
import 'package:securecalc/src/features/chat/presentation/pages/chat_wallpaper_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = ServerApiService.instance;
  final item = {
    'id': 85,
    'background_url': '/api/uploads/shared.jpg',
    'bubble_color': '#10B981',
    'theme_version': 2,
    'theme_updated_by': 180,
    'theme_updated_at': '2026-12-17T12:00:00.000Z',
  };
  late SharedChatThemes store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({'PREF_SERVER_USER_ID': 180});
    SecureStorageService.instance.enableInMemoryTestMode(
      initialValues: {'token': 'test-session'},
    );
    await AppPreferences.init();
    await api.init();
    store = SharedChatThemes.active;
  });

  test(
    'list fields and socket updates stay scoped to each chat and account',
    () async {
      await http.runWithClient(
        () async {
          final response = await api.getChatsPage();
          expect(response.chats.first.sharedTheme.updatedBy, 180);
        },
        () => MockClient((req) async {
          expect(req.headers['X-Chat-Theme-Version'], '1');
          expect(req.headers['Authorization'], 'Bearer test-session');
          return http.Response(
            jsonEncode({
              'data': {
                'viewer_id': 180,
                'items': [
                  item,
                  {'id': 43, 'theme_version': 0, 'background_url': 'old.jpg'},
                ],
              },
            }),
            200,
          );
        }),
      );
      expect(store.read('43').backgroundUrl, 'old.jpg');
      expect(store.read('85').updatedAt, item['theme_updated_at']);
      int updates = 0;
      store.listen('85').addListener(() => updates++);
      void event(int v, String color) => store.applyEvent({
        'chat_head_id': 85,
        'change_type': 'theme',
        'bubble_color': color,
        'theme_version': v,
      });
      event(3, '#112233');
      event(3, '#223344');
      event(1, '#334455');
      expect(updates, 1);
      store.apply(85, SharedChatTheme.fromJson(item));
      store.apply(85, SharedChatTheme.fromJson({'id': 85}));
      expect(store.read('85').backgroundUrl, item['background_url']);
      expect(
        AppPreferences.getChatBubbleColor(chatId: '85'),
        const Color(0xff112233),
      );
      expect(store.read('43').bubbleColor, isNull);
      final prefs = await SharedPreferences.getInstance();
      SharedChatThemes.bind(577, prefs);
      expect(SharedChatThemes.active.read('85').version, isNull);
      store.apply(85, SharedChatTheme.fromJson({'theme_version': 10}));
      SharedChatThemes.bind(180, prefs);
      expect(SharedChatThemes.active.read('85').version, 3);
    },
  );

  test('explicit null restores the personal color without clearing a missing image', () async {
    await AppPreferences.setChatBubbleColor(
      const Color(0xffabcdef),
      chatId: '85',
    );
    store.apply(85, SharedChatTheme.fromJson(item));
    store.apply(
      85,
      SharedChatTheme.fromJson({'theme_version': 3, 'bubble_color': null}),
    );
    expect(
      AppPreferences.getChatBubbleColor(chatId: '85'),
      const Color(0xffabcdef),
    );
    expect(AppPreferences.chatBackground('85', null), item['background_url']);
    store.apply(
      85,
      SharedChatTheme.fromJson({'theme_version': 4, 'background_url': null}),
    );
    expect(AppPreferences.chatBackground('85', 'stale.jpg'), isNull);
  });

  test(
    'multipart sends only changed fields, resetting both in one request',
    () async {
      store.apply(85, SharedChatTheme.fromJson(item));
      var count = 0;
      await http.runWithClient(
        () async {
          await api.updateChatTheme(85, bubbleColor: '#ff0055');
          expect(store.read('85').backgroundUrl, item['background_url']);
          await api.updateChatTheme(
            85,
            resetBubbleColor: true,
            removeBackground: true,
          );
          expect(store.read('85').backgroundUrl, isNull);
          expect(store.read('85').color, isNull);
        },
        () => MockClient((req) async {
          count++;
          expect(req.method, 'PUT');
          expect(req.url.path, endsWith('/chats/85/background'));
          expect(req.headers['X-Chat-Theme-Version'], '1');
          expect(req.headers['Authorization'], 'Bearer test-session');
          expect(req.headers['content-type'], contains('multipart/form-data'));
          if (count == 1) {
            expect(req.body, contains('name="bubble_color"'));
            expect(req.body, contains('#FF0055'));
            expect(req.body, isNot(contains('background')));
          } else {
            expect(req.body, contains('name="reset_bubble_color"'));
            expect(req.body, contains('name="remove_background"'));
          }
          return http.Response(
            jsonEncode({
              'data': {
                'id': 85,
                'theme_version': 2 + count,
                'bubble_color': count == 1 ? '#FF0055' : null,
                if (count == 2) 'background_url': null,
              },
            }),
            200,
          );
        }),
      );
      expect(count, 2);
    },
  );

  test('one PUT can upload an image together with a color', () async {
    final dir = await Directory.systemTemp.createTemp('shared-theme-test');
    addTearDown(() => dir.delete(recursive: true));
    final image = await File('${dir.path}/theme.png').writeAsBytes([1, 2, 3]);
    var count = 0;
    await http.runWithClient(
      () => api.updateChatTheme(85, image: image, bubbleColor: '#10B981'),
      () => MockClient((req) async {
        count++;
        expect(req.body, contains('name="background_image"'));
        expect(req.body, contains('image/png'));
        expect(req.body, contains('name="bubble_color"'));
        return http.Response(jsonEncode({'data': item}), 200);
      }),
    );
    expect(count, 1);
    expect(store.read('85').version, 2);
  });

  for (final status in [400, 403, 409, 415]) {
    test('HTTP $status preserves the previous theme', () async {
      store.apply(85, SharedChatTheme.fromJson(item));
      await http.runWithClient(
        () async {
          await expectLater(
            api.updateChatTheme(85, resetBubbleColor: true),
            throwsA(
              isA<ApiException>().having((e) => e.statusCode, 'status', status),
            ),
          );
        },
        () => MockClient(
          (req) async => http.Response('{"message":"Rejected"}', status),
        ),
      );
      expect(store.read('85').bubbleColor, '#10B981');
    });
  }

  testWidgets('live color follows the current chat until a local edit', (
    tester,
  ) async {
    const chat = ChatConversation(
      id: '85',
      name: 'Sample',
      avatarUrl: '',
      lastMessage: '',
      lastMessageTime: '',
      messages: [],
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: ChatWallpaperPage(conversation: chat, isIosOverride: false),
      ),
    );
    await tester.pumpAndSettle();
    Color preview() => tester
        .widget<ChatThemeLivePreview>(find.byType(ChatThemeLivePreview))
        .bubbleColor;
    void change(int id, int version) => store.applyEvent({
      'chat_head_id': id,
      'change_type': 'theme',
      'bubble_color': '#112233',
      'theme_version': version,
    });
    final initial = preview();
    change(43, 1);
    await tester.pump();
    expect(preview(), initial);
    change(85, 1);
    await tester.pump();
    expect(preview(), const Color(0xff112233));
    await tester.tap(find.text('Bubble Color'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('chat_theme_bubble_swatch_Rose')),
    );
    await tester.pumpAndSettle();
    change(85, 2);
    await tester.pump();
    expect(preview(), const Color(0xffff2d55));
    await tester.tap(
      find.byKey(const ValueKey('chat_theme_android_reset_btn')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset bubble color'));
    await tester.pumpAndSettle();
    expect(preview(), initial);
    expect(store.read('85').bubbleColor, '#112233');
  });

  testWidgets('blocked and non-admin chats cannot edit a shared theme', (
    tester,
  ) async {
    const chat = ChatConversation(
      id: '85',
      name: 'Sample',
      avatarUrl: '',
      lastMessage: '',
      lastMessageTime: '',
      messages: [],
    );
    for (final c in [
      chat.copyWith(isBlocked: true),
      chat.copyWith(isGroup: true, myRole: 'member'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(home: ChatWallpaperPage(conversation: c)),
      );
      expect(
        find.text('Theme editing is unavailable for this chat.'),
        findsOneWidget,
      );
    }
    expect(chat.copyWith(isGroup: true, myRole: 'admin').canEditTheme, isTrue);
  });
}
