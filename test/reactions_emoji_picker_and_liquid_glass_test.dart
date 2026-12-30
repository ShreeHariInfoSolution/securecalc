import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_message.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';
import 'package:securecalc/src/features/chat/domain/services/local_chat_storage.dart';
import 'package:securecalc/src/features/chat/domain/utils/emoji_normalizer.dart';
import 'package:securecalc/src/features/chat/presentation/pages/chat_detail_page.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_bubble.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/emoji_picker_sheet.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/ios_liquid_glass_peek_menu.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/ios_liquid_glass_reaction_bar.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    EmojiPickerSheet.resetCacheForTest();
  });

  group('Emoji normalization & reaction persistence', () {
    test('normalizeChatReaction handles JSON encoding, maps, null strings, and heart VS16', () {
      expect(normalizeChatReaction(null), isNull);
      expect(normalizeChatReaction(''), isNull);
      expect(normalizeChatReaction('   '), isNull);
      expect(normalizeChatReaction('null'), isNull);
      expect(normalizeChatReaction('undefined'), isNull);
      expect(normalizeChatReaction('""'), isNull);
      expect(normalizeChatReaction(jsonEncode('""')), isNull);

      expect(normalizeChatReaction('star'), 'star');
      expect(normalizeChatReaction('\u2764'), '\u2764\uFE0F');
      expect(normalizeChatReaction(jsonEncode('\u2764')), '\u2764\uFE0F');
      expect(
        normalizeChatReaction(jsonEncode(jsonEncode('\u2764'))),
        '\u2764\uFE0F',
      );
      expect(normalizeChatReaction({'chat_react': '\u2764'}), '\u2764\uFE0F');
      expect(normalizeChatReaction({'reaction': '🔥'}), '🔥');
      expect(normalizeEmojiText('\u2764 👍'), '\u2764\uFE0F 👍');
    });

    test('ChatMessage.copyWith clears reaction when clearReaction is true', () {
      final base = ChatMessage(
        id: '10',
        senderId: 'user',
        content: 'hello',
        timestamp: DateTime(2026, 6, 15, 12, 0),
        reaction: '🔥',
        replyToId: 5,
        isForwarded: true,
        isSaved: true,
      );

      final unchanged = base.copyWith(reaction: null);
      expect(unchanged.reaction, '🔥');

      final cleared = base.copyWith(clearReaction: true);
      expect(cleared.reaction, isNull);
      expect(cleared.replyToId, 5);
      expect(cleared.isForwarded, isTrue);
      expect(cleared.isSaved, isTrue);
    });
  });

  group('ChatBubble reaction display across bubble types', () {
    testWidgets('renders normalized reaction pill on text, jumbo emoji, and grouped album bubbles and taps open reactionsOnly', (tester) async {
      ChatMessage? tappedTarget;
      bool? tappedReactionsOnly;

      final textMsg = ChatMessage(
        id: '1',
        senderId: 'peer',
        content: 'Regular text',
        timestamp: DateTime(2026, 6, 15, 12, 0),
        type: 'text',
        reaction: '\u2764',
      );

      final jumboMsg = ChatMessage(
        id: '2',
        senderId: 'peer',
        content: '😂',
        timestamp: DateTime(2026, 6, 15, 12, 1),
        type: 'text',
        reaction: '🔥',
      );

      final album1 = ChatMessage(
        id: '3',
        senderId: 'peer',
        content: '',
        timestamp: DateTime(2026, 6, 15, 12, 2),
        type: 'image',
        mediaUrl: 'https://example.com/a.jpg',
        reaction: '👏',
      );
      final album2 = ChatMessage(
        id: '4',
        senderId: 'peer',
        content: '',
        timestamp: DateTime(2026, 6, 15, 12, 2),
        type: 'image',
        mediaUrl: 'https://example.com/b.jpg',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  ChatBubble(
                    id: textMsg.id,
                    sourceMessage: textMsg,
                    message: textMsg.content,
                    isMe: false,
                    timestamp: textMsg.timestamp,
                    reactions: const ['\u2764'],
                    onShowMessageActions: (msg, pos, size, {reactionsOnly = false}) {
                      tappedTarget = msg;
                      tappedReactionsOnly = reactionsOnly;
                    },
                  ),
                  ChatBubble(
                    id: jumboMsg.id,
                    sourceMessage: jumboMsg,
                    message: jumboMsg.content,
                    isMe: false,
                    timestamp: jumboMsg.timestamp,
                    reactions: const ['🔥'],
                    onShowMessageActions: (msg, pos, size, {reactionsOnly = false}) {
                      tappedTarget = msg;
                      tappedReactionsOnly = reactionsOnly;
                    },
                  ),
                  ChatBubble(
                    id: album1.id,
                    sourceMessage: album1,
                    message: album1.content,
                    isMe: false,
                    timestamp: album1.timestamp,
                    type: 'image',
                    groupedImages: [album1, album2],
                    onShowMessageActions: (msg, pos, size, {reactionsOnly = false}) {
                      tappedTarget = msg;
                      tappedReactionsOnly = reactionsOnly;
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('\u2764\uFE0F'), findsOneWidget);
      expect(find.text('🔥'), findsOneWidget);
      expect(find.text('👏'), findsOneWidget);

      await tester.tap(find.text('🔥'));
      await tester.pump();
      expect(tappedTarget?.id, '2');
      expect(tappedReactionsOnly, isTrue);

      await tester.tap(find.text('👏'));
      await tester.pump();
      expect(tappedTarget?.id, '3');
      expect(tappedReactionsOnly, isTrue);
    });
  });

  group('EmojiPickerSheet', () {
    testWidgets('shows full emoji catalog, always-open search, keyword filtering, and Remove action', (tester) async {
      String? selected;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmojiPickerSheet(
              currentReaction: '👍',
              onSelected: (value) => selected = value,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Search input is always open at the top
      final searchField = find.byType(TextField);
      expect(searchField, findsOneWidget);

      // Current reaction shows Remove button
      expect(find.text('Remove'), findsOneWidget);

      // Search by keyword filters across the full catalog (not just 30 emojis)
      await tester.enterText(searchField, 'unicorn');
      await tester.pump();
      expect(find.text('🦄'), findsOneWidget);

      await tester.enterText(searchField, 'rocket');
      await tester.pump();
      expect(find.text('🚀'), findsOneWidget);

      await tester.tap(find.text('🚀'));
      await tester.pump();
      expect(selected, '🚀');

      // Tapping Remove emits empty string to clear the reaction
      await tester.tap(find.text('Remove'));
      await tester.pump();
      expect(selected, '');
    });

    testWidgets('updates selected category tab while scrolling and scrolls on tab tap', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            body: EmojiPickerSheet(
              onSelected: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Color? chipIconColor(String tooltip) {
        final icon = tester.widget<Icon>(
          find.descendant(
            of: find.byTooltip(tooltip),
            matching: find.byType(Icon),
          ),
        );
        return icon.color;
      }

      // Initially Recent is selected
      expect(chipIconColor('Recent'), Colors.black);
      expect(chipIconColor('Smileys & Emotion'), Colors.black54);

      // Scroll down through the emoji grid into Smileys & Emotion / later categories
      final emojiScrollable = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      );
      await tester.drag(emojiScrollable, const Offset(0, -450));
      await tester.pumpAndSettle();

      expect(chipIconColor('Recent'), Colors.black54);
      expect(chipIconColor('Smileys & Emotion'), Colors.black);

      // Drag further down into Gestures & People / Hearts & Love
      await tester.drag(emojiScrollable, const Offset(0, -850));
      await tester.pumpAndSettle();
      expect(chipIconColor('Smileys & Emotion'), Colors.black54);

      // Tapping the far-right Objects & Symbols tab scrolls to it and highlights it
      await tester.ensureVisible(find.byTooltip('Objects & Symbols'));
      await tester.tap(find.byTooltip('Objects & Symbols'));
      await tester.pumpAndSettle();

      expect(chipIconColor('Objects & Symbols'), Colors.black);
      expect(find.text('OBJECTS & SYMBOLS'), findsOneWidget);

      // Scrolling back up to the top restores Recent as selected and brings it into view
      await tester.fling(emojiScrollable, const Offset(0, 3000), 4000);
      await tester.pumpAndSettle();
      expect(chipIconColor('Recent'), Colors.black);
      expect(tester.getCenter(find.byTooltip('Recent')).dx, greaterThanOrEqualTo(0));
    });
  });

  group('MessageActionsOverlay & ChatDetailPage reactions + iOS Liquid Glass', () {
    testWidgets(
      'iOS MessageActionsOverlay uses native IosLiquidGlassReactionBar and IosLiquidGlassPeekMenu with SF Symbols and Delete divider',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        tester.view.physicalSize = const Size(1170, 2532);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final msg = ChatMessage(
          id: '101',
          senderId: 'peer',
          content: 'Liquid glass check',
          timestamp: DateTime(2026, 6, 15, 12, 0),
          type: 'text',
        );
        final conv = ChatConversation(
          id: 'local_ios_glass_test',
          name: 'Alice',
          avatarUrl: '',
          lastMessage: msg.content,
          lastMessageTime: '12:00 PM',
          messages: [msg],
        );
        await LocalChatStorage.instance.cacheMessages(conv.id, [msg]);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: ChatDetailPage(conversation: conv),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));

        await tester.longPress(
          find.textContaining('Liquid glass check', findRichText: true),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        final barFinder = find.byType(IosLiquidGlassReactionBar);
        final menuFinder = find.byType(IosLiquidGlassPeekMenu);
        expect(barFinder, findsOneWidget);
        expect(menuFinder, findsOneWidget);

        final bar = tester.widget<IosLiquidGlassReactionBar>(barFinder);
        expect(bar.emojis, contains('❤️'));
        expect(bar.isDark, isTrue);

        final menu = tester.widget<IosLiquidGlassPeekMenu>(menuFinder);
        expect(menu.items.any((i) => i.title == 'Reply' && i.sfSymbol == 'arrowshape.turn.up.left'), isTrue);
        final deleteItem = menu.items.firstWhere((i) => i.title == 'Delete');
        expect(deleteItem.isDestructive, isTrue);
        expect(deleteItem.dividerBefore, isTrue);
        expect(deleteItem.sfSymbol, 'trash');

        // Dismiss overlay
        await tester.tapAt(const Offset(24, 24));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      },
    );

    testWidgets(
      'Full reaction flow on ChatDetailPage: quick reaction, full emoji picker (+), and toggling reaction off preserves message fields',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        tester.view.physicalSize = const Size(414, 896);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final msg = ChatMessage(
          id: '202',
          senderId: 'peer',
          content: 'React to me!',
          timestamp: DateTime(2026, 6, 15, 12, 0),
          type: 'text',
          isForwarded: true,
          isSaved: true,
        );
        final conv = ChatConversation(
          id: 'local_react_flow_test',
          name: 'Bob',
          avatarUrl: '',
          lastMessage: msg.content,
          lastMessageTime: '12:00 PM',
          messages: [msg],
        );
        await LocalChatStorage.instance.cacheMessages(conv.id, [msg]);

        await tester.pumpWidget(
          MaterialApp(
            home: ChatDetailPage(conversation: conv),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));

        // 1. Long-press to open overlay, tap + to open full searchable EmojiPickerSheet
        await tester.longPress(
          find.textContaining('React to me!', findRichText: true),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        await tester.tap(find.byIcon(Icons.add_rounded).last);
        await tester.pumpAndSettle();

        expect(find.byType(EmojiPickerSheet), findsOneWidget);
        await tester.enterText(
          find.descendant(
            of: find.byType(EmojiPickerSheet),
            matching: find.byType(TextField),
          ),
          'rocket',
        );
        await tester.pump();
        await tester.tap(find.text('🚀'));
        await tester.pumpAndSettle();

        // Reaction appears on the bubble and preserved Forwarded tag remains
        expect(find.text('🚀'), findsOneWidget);
        expect(find.text('Forwarded'), findsOneWidget);

        // 2. Tap the reaction pill (reactionsOnly mode) and tap + -> Remove to clear
        await tester.tap(find.text('🚀'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 450));

        await tester.tap(find.byIcon(Icons.add_rounded).last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove'));
        await tester.pumpAndSettle();

        expect(find.text('🚀'), findsNothing);
        expect(find.text('Forwarded'), findsOneWidget);

        // Verify persisted state also cleared reaction while keeping metadata
        final stored = await LocalChatStorage.instance.loadMessages(conv.id);
        final storedMsg = stored.firstWhere((m) => m.id == '202');
        expect(storedMsg.reaction, isNull);
        expect(storedMsg.isForwarded, isTrue);
        expect(storedMsg.isSaved, isTrue);
      },
    );

    test('EmojiPickerSheet ranks quick reactions by usage count and recency and persists across reloads', () async {
      expect(
        EmojiPickerSheet.getQuickReactions(),
        const ['👍', '❤️', '😂', '😮', '😢', '🙏', '👻'],
      );

      // Use 🚀 once, 🔥 twice, and 🎉 once (🎉 is more recent than 🚀 on tie)
      await EmojiPickerSheet.recordRecent('🚀');
      await EmojiPickerSheet.recordRecent('🔥');
      await EmojiPickerSheet.recordRecent('🔥');
      await EmojiPickerSheet.recordRecent('🎉');

      expect(
        EmojiPickerSheet.getQuickReactions(),
        const ['🔥', '🎉', '🚀', '👍', '❤️', '😂', '😮'],
      );
      expect(
        EmojiPickerSheet.getFrequentlyUsedEmojis().take(3).toList(),
        const ['🔥', '🎉', '🚀'],
      );

      // Simulate cold restart (clear in-memory cache and reload from SharedPreferences)
      EmojiPickerSheet.resetCacheForTest();
      await EmojiPickerSheet.ensureLoaded();

      expect(
        EmojiPickerSheet.getQuickReactions(),
        const ['🔥', '🎉', '🚀', '👍', '❤️', '😂', '😮'],
      );
    });

    testWidgets(
      'iOS reaction bar shows most-used emojis first after reacting',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        tester.view.physicalSize = const Size(1170, 2532);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await EmojiPickerSheet.recordRecent('🔥');
        await EmojiPickerSheet.recordRecent('🔥');
        await EmojiPickerSheet.recordRecent('🚀');

        final msg = ChatMessage(
          id: '303',
          senderId: 'peer',
          content: 'Check adaptive reaction bar',
          timestamp: DateTime(2026, 6, 15, 12, 0),
          type: 'text',
        );
        final conv = ChatConversation(
          id: 'local_ios_most_used_test',
          name: 'Charlie',
          avatarUrl: '',
          lastMessage: msg.content,
          lastMessageTime: '12:00 PM',
          messages: [msg],
        );
        await LocalChatStorage.instance.cacheMessages(conv.id, [msg]);

        await tester.pumpWidget(
          MaterialApp(
            home: ChatDetailPage(conversation: conv),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));

        await tester.longPress(
          find.textContaining('Check adaptive reaction bar', findRichText: true),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        final bar = tester.widget<IosLiquidGlassReactionBar>(
          find.byType(IosLiquidGlassReactionBar),
        );
        expect(bar.emojis, const ['🔥', '🚀', '👍', '❤️', '😂', '😮', '😢']);

        await tester.tapAt(const Offset(24, 24));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
  });
}
