import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_peek_preview_dialog.dart';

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
    'ChatPeekPreviewDialog renders centered header and Liquid Glass menu with leading icons on both Android and iOS',
    variant: TargetPlatformVariant(
      <TargetPlatform>{TargetPlatform.iOS, TargetPlatform.android},
    ),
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

      // Let entry animation finish cleanly
      await tester.pumpAndSettle();

      // Centered header name
      expect(find.text('Mehul Suthar'), findsOneWidget);

      // Top menu actions present
      expect(find.text('Mark as unread'), findsOneWidget);
      expect(find.text('Pin'), findsOneWidget);
      expect(find.text('Archive'), findsOneWidget);
      expect(find.text('Mute'), findsOneWidget);
      expect(find.text('Lock chat'), findsOneWidget);

      // Leading icon comes before label horizontally
      final iconBox = tester.getRect(find.byIcon(CupertinoIcons.archivebox));
      final labelBox = tester.getRect(find.text('Archive'));
      expect(iconBox.right, lessThan(labelBox.left));

      // Dragging up on the menu expands it to reveal bottom destructive items
      final menuFinder = find.text('Archive');
      await tester.drag(menuFinder, const Offset(0, -180));
      await tester.pumpAndSettle();

      expect(find.text('Block Mehul Suthar'), findsOneWidget);
      expect(find.text('Clear chat'), findsOneWidget);
      expect(find.text('Delete chat'), findsOneWidget);
    },
  );
}
