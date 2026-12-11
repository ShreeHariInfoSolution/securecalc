import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';
import 'package:securecalc/src/features/chat/domain/services/local_chat_storage.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/conversation_tile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LocalChatStorage.instance.setAccountId(9002);
    await LocalChatStorage.instance.init();
    await LocalChatStorage.instance.clearChats();
  });

  group('Group avatar model & URL sanitization', () {
    test('ServerChatModel.fromJson ignores avatar fallback when group_avatar key is null or empty', () {
      final chatNull = ServerChatModel.fromJson(<String, dynamic>{
        'id': 10,
        'is_group': true,
        'group_name': 'Design Team',
        'group_avatar': null,
        'avatar': 'member_avatar.jpg',
      });
      expect(chatNull.groupAvatar, isNull);

      final chatSentinel = ServerChatModel.fromJson(<String, dynamic>{
        'id': 11,
        'is_group': true,
        'group_name': 'Design Team',
        'group_avatar': 'null',
        'avatar': 'member_avatar.jpg',
      });
      expect(chatSentinel.groupAvatar, isNull);

      final chatUndefined = ServerChatModel.fromJson(<String, dynamic>{
        'id': 12,
        'is_group': true,
        'group_name': 'Design Team',
        'groupAvatar': 'undefined',
        'avatar': 'member_avatar.jpg',
      });
      expect(chatUndefined.groupAvatar, isNull);

      final chatValid = ServerChatModel.fromJson(<String, dynamic>{
        'id': 13,
        'is_group': true,
        'group_name': 'Design Team',
        'group_avatar': '/files/group_13.png',
      });
      expect(chatValid.groupAvatar, '/files/group_13.png');
    });

    test('resolveAvatarUrl returns null for empty and sentinel strings', () {
      expect(resolveAvatarUrl(null), isNull);
      expect(resolveAvatarUrl(''), isNull);
      expect(resolveAvatarUrl('   '), isNull);
      expect(resolveAvatarUrl('null'), isNull);
      expect(resolveAvatarUrl('NULL'), isNull);
      expect(resolveAvatarUrl('undefined'), isNull);
      expect(resolveAvatarUrl('avatar.jpg'), isNotNull);
    });

    test('LocalChatStorage.updatePeerProfile does not overwrite group conversations', () async {
      await LocalChatStorage.instance.createOrGetConversation(
        deviceId: '777',
        displayName: 'Core Group',
        avatarUrl: '',
        isGroup: true,
      );

      await LocalChatStorage.instance.updatePeerProfile(
        deviceId: '777',
        displayName: 'Alice',
        avatarUrl: 'https://example.com/alice.jpg',
      );

      final conv = LocalChatStorage.instance.conversationsNotifier.value
          .firstWhere((c) => c.id == '777');
      expect(conv.name, 'Core Group');
      expect(conv.avatarUrl, isEmpty);
    });
  });

  group('ConversationTile & IosAvatar group fallback rendering', () {
    testWidgets('empty group avatar renders basic initials avatar without Image or online badge', (tester) async {
      const conv = ChatConversation(
        id: '101',
        name: 'Project Team',
        avatarUrl: '',
        lastMessage: 'Hello group',
        lastMessageTime: '10:00 AM',
        unreadCount: 0,
        isOnline: true,
        isGroup: true,
        messages: [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ConversationTile(
              conversation: conv,
              onTap: () {},
            ),
          ),
        ),
      );

      expect(find.text('PT'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      final avatarWidget = tester.widget<IosAvatar>(find.byType(IosAvatar));
      expect(avatarWidget.showOnline, isFalse);
      expect(avatarWidget.isOnline, isFalse);
      expect(avatarWidget.isGroup, isTrue);
    });

    testWidgets('group avatar with "null" sentinel renders basic initials avatar without Image', (tester) async {
      const conv = ChatConversation(
        id: '102',
        name: 'Alpha Squad',
        avatarUrl: 'null',
        lastMessage: 'Update',
        lastMessageTime: '10:05 AM',
        unreadCount: 0,
        isGroup: true,
        messages: [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ConversationTile(
              conversation: conv,
              onTap: () {},
            ),
          ),
        ),
      );

      expect(find.text('AS'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('group with empty name and empty avatar renders group icon fallback', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: IosAvatar(
              name: '',
              imagePath: '',
              isGroup: true,
              showOnline: true,
              isOnline: true,
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.group_rounded), findsOneWidget);
      expect(find.byIcon(Icons.person_rounded), findsNothing);
      expect(find.byType(Image), findsNothing);
    });
  });
}
