import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/services/local_chat_storage.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_detail_header.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/ios_liquid_glass_chat_header.dart';

void main() {
  final testConversation = ChatConversation(
    id: '10',
    name: 'Denny Str',
    avatarUrl: '',
    lastMessage: 'Haa',
    lastMessageTime: '2:34 PM',
    unreadCount: 2,
    peerUserId: 99,
    messages: const [],
  );

  final otherConversation = ChatConversation(
    id: '20',
    name: 'Alex',
    avatarUrl: '',
    lastMessage: 'Ping',
    lastMessageTime: '2:30 PM',
    unreadCount: 5,
    peerUserId: 100,
    messages: const [],
  );

  final lockedOtherConversation = ChatConversation(
    id: '30',
    name: 'Hidden',
    avatarUrl: '',
    lastMessage: 'Secret',
    lastMessageTime: '2:29 PM',
    unreadCount: 9,
    peerUserId: 101,
    isLocked: true,
    messages: const [],
  );

  tearDown(() {
    LocalChatStorage.instance.conversationsNotifier.value = const [];
  });

  testWidgets(
    'Android keeps classic Flutter GlassButton ChatDetailHeader',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      LocalChatStorage.instance.conversationsNotifier.value = [
        testConversation,
        otherConversation,
      ];

      final isOnline = ValueNotifier<bool>(true);
      final isTyping = ValueNotifier<bool>(false);
      addTearDown(() {
        isOnline.dispose();
        isTyping.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatDetailHeader(
              conversation: testConversation,
              chatName: 'Denny Str',
              chatAvatar: '',
              isPeerOnline: isOnline,
              isPeerTyping: isTyping,
              onOpenChatInfo: () {},
              onVoiceCallTap: () {},
              onVideoCallTap: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(IosLiquidGlassChatHeader), findsNothing);
      expect(find.byType(GlassButton), findsWidgets);
      expect(find.text('Denny Str'), findsOneWidget);
    },
  );

  testWidgets(
    'iOS uses native IosLiquidGlassChatHeader with unread count from other unlocked chats and full menu items',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      LocalChatStorage.instance.conversationsNotifier.value = [
        testConversation,
        otherConversation,
        lockedOtherConversation,
      ];

      final isOnline = ValueNotifier<bool>(false);
      final isTyping = ValueNotifier<bool>(true);
      addTearDown(() {
        isOnline.dispose();
        isTyping.dispose();
      });

      var openedInfo = false;
      var searched = false;
      var openedMedia = false;
      var openedTheme = false;
      var toggledMute = false;
      var blocked = false;
      var clearedChat = false;
      var videoCalled = false;
      var voiceCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatDetailHeader(
              conversation: testConversation,
              chatName: 'Denny Str',
              chatAvatar: '',
              isPeerOnline: isOnline,
              isPeerTyping: isTyping,
              onOpenChatInfo: () => openedInfo = true,
              onSearchMessages: () => searched = true,
              onOpenMediaGallery: () => openedMedia = true,
              onOpenChatTheme: () => openedTheme = true,
              onDisappearingMessages: () {},
              onToggleMute: () => toggledMute = true,
              onBlockTap: () => blocked = true,
              onClearChat: () => clearedChat = true,
              onVideoCallTap: () => videoCalled = true,
              onVoiceCallTap: () => voiceCalled = true,
            ),
          ),
        ),
      );

      final headerFinder = find.byType(IosLiquidGlassChatHeader);
      expect(headerFinder, findsOneWidget);
      expect(find.byType(GlassButton), findsNothing);

      final header = tester.widget<IosLiquidGlassChatHeader>(headerFinder);
      expect(header.chatName, 'Denny Str');
      // Only unlocked other chats are counted (otherConversation = 5; current = 2 excluded; locked = 9 excluded)
      expect(header.unreadCount, 5);
      expect(header.statusText, 'typing...');
      expect(header.statusKind, 'typing');
      expect(header.showVideoCall, isTrue);
      expect(header.showVoiceCall, isTrue);
      expect(
        header.menuItems.map((e) => e.id).toList(),
        ['search', 'info', 'media', 'theme', 'mute', 'block', 'clear_chat'],
      );

      header.onVideoCallTap?.call();
      header.onVoiceCallTap?.call();
      header.onMenuAction('search');
      header.onMenuAction('info');
      header.onMenuAction('media');
      header.onMenuAction('theme');
      header.onMenuAction('mute');
      header.onMenuAction('block');
      header.onMenuAction('clear_chat');

      expect(videoCalled, isTrue);
      expect(voiceCalled, isTrue);
      expect(searched, isTrue);
      expect(openedInfo, isTrue);
      expect(openedMedia, isTrue);
      expect(openedTheme, isTrue);
      expect(toggledMute, isTrue);
      expect(blocked, isTrue);
      expect(clearedChat, isTrue);

      // Lightweight top-to-bottom gradient scrim renders behind UiKitView without
      // ShaderMask + BackdropFilter saveLayer/blur overhead during scrolling.
      expect(
        find.descendant(
          of: headerFinder,
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: headerFinder,
          matching: find.byType(ShaderMask),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: headerFinder,
          matching: find.byType(DecoratedBox),
        ),
        findsOneWidget,
      );
      expect(header.isDark, isFalse);

      // Verify dark mode propagates properly
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: ChatDetailHeader(
              conversation: testConversation,
              chatName: 'Denny Str',
              chatAvatar: '',
              isPeerOnline: isOnline,
              isPeerTyping: isTyping,
              onOpenChatInfo: () {},
              onVideoCallTap: () {},
              onVoiceCallTap: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final darkHeader = tester.widget<IosLiquidGlassChatHeader>(
        find.byType(IosLiquidGlassChatHeader),
      );
      expect(darkHeader.isDark, isTrue);
    },
  );
}
