import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_peek_preview_dialog.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/ios_liquid_glass_peek_menu.dart';

void main() {
  final testConversation = ChatConversation(
    id: '42',
    name: 'Mehul Suthar',
    avatarUrl: '',
    lastMessage: 'Ha',
    lastMessageTime: '9:34 AM',
    unreadCount: 0,
    peerUserId: 99,
    messages: const [],
  );

  testWidgets(
    'Android ChatPeekPreviewDialog shows all 9 menu items immediately without scrolling',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: ChatPeekPreviewDialog(
              conversation: testConversation,
              isDuressMode: true,
              originRect: const Rect.fromLTWH(0, 260, 390, 74),
              onOpenChat: () {},
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Centered header name
      expect(find.text('Mehul Suthar'), findsOneWidget);

      // All 9 menu items visible immediately without scrolling or dragging
      expect(find.text('Mark as unread'), findsOneWidget);
      expect(find.text('Pin'), findsOneWidget);
      expect(find.text('Archive'), findsOneWidget);
      expect(find.text('Mute'), findsOneWidget);
      expect(find.text('Lock chat'), findsOneWidget);
      expect(find.text('Hide my profile'), findsOneWidget);
      expect(find.text('Block Mehul Suthar'), findsOneWidget);
      expect(find.text('Clear chat'), findsOneWidget);
      expect(find.text('Delete chat'), findsOneWidget);

      // Leading icon comes before label horizontally
      final iconBox = tester.getRect(find.byIcon(CupertinoIcons.archivebox));
      final labelBox = tester.getRect(find.text('Archive'));
      expect(iconBox.right, lessThan(labelBox.left));

      // Bottom-most item is completely within viewport
      final deleteBox = tester.getRect(find.text('Delete chat'));
      expect(deleteBox.bottom, lessThanOrEqualTo(844.0));
    },
  );

  testWidgets(
    'iOS ChatPeekPreviewDialog renders native IosLiquidGlassPeekMenu with all 9 items and no scroll needed',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: ChatPeekPreviewDialog(
              conversation: testConversation,
              isDuressMode: true,
              originRect: const Rect.fromLTWH(0, 260, 390, 74),
              onOpenChat: () {},
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Mehul Suthar'), findsOneWidget);

      final menuFinder = find.byType(IosLiquidGlassPeekMenu);
      expect(menuFinder, findsOneWidget);

      final menu = tester.widget<IosLiquidGlassPeekMenu>(menuFinder);
      expect(menu.needsScroll, isFalse);
      expect(menu.isDark, isTrue);
      expect(
        menu.items.map((e) => e.title).toList(),
        [
          'Mark as unread',
          'Pin',
          'Archive',
          'Mute',
          'Lock chat',
          'Hide my profile',
          'Block Mehul Suthar',
          'Clear chat',
          'Delete chat',
        ],
      );
      expect(menu.items.last.isDestructive, isTrue);
      expect(menu.height, equals(9 * menu.rowHeight + menu.verticalPad * 2));
    },
  );
}
