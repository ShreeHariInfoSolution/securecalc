import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_message.dart';
import 'package:securecalc/src/features/chat/domain/services/local_chat_storage.dart';
import 'package:securecalc/src/features/chat/presentation/pages/chat_detail_page.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_composer.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_detail_header.dart';

bool _isPaintedByVisibility(WidgetTester tester, Finder target) {
  final visibilities = tester.widgetList<Visibility>(
    find.ancestor(of: target, matching: find.byType(Visibility)),
  );
  return visibilities.every((v) => v.visible);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'MessageActionsOverlay hides floating header, search banner, and bottom composer via Visibility.maintain without layout jump, and restores them on dismiss',
    (tester) async {
      tester.view.physicalSize = const Size(414, 896);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final msg = ChatMessage(
        id: '101',
        senderId: 'peer',
        content: 'Long press me for overlay test',
        timestamp: DateTime(2026, 6, 15, 12, 0),
        type: 'text',
      );
      final conv = ChatConversation(
        id: 'local_overlay_test',
        name: 'Alice',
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

      final headerFinder = find.byType(ChatDetailHeader);
      final composerFinder = find.byType(ChatComposer);

      expect(headerFinder, findsOneWidget);
      expect(composerFinder, findsOneWidget);

      final headerSizeBefore = tester.getSize(headerFinder);
      final composerSizeBefore = tester.getSize(composerFinder);

      expect(_isPaintedByVisibility(tester, headerFinder), isTrue);
      expect(_isPaintedByVisibility(tester, composerFinder), isTrue);

      // Long-press the message bubble to open MessageActionsOverlay.
      await tester.longPress(
        find.textContaining('Long press me for overlay test', findRichText: true),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      // Overlay menu items are visible.
      expect(find.text('Reply'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);

      // Header and bottom composer are hidden from paint via Visibility.maintain
      // so BackdropFilter & native UiKitViews leave no top/bottom seams or
      // visible composer chrome, while keeping exact layout dimensions.
      expect(_isPaintedByVisibility(tester, headerFinder), isFalse);
      expect(_isPaintedByVisibility(tester, composerFinder), isFalse);
      expect(tester.getSize(headerFinder), headerSizeBefore);
      expect(tester.getSize(composerFinder), composerSizeBefore);

      // Dismiss overlay by tapping top-left area of the backdrop.
      await tester.tapAt(const Offset(24, 24));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Reply'), findsNothing);
      expect(_isPaintedByVisibility(tester, headerFinder), isTrue);
      expect(_isPaintedByVisibility(tester, composerFinder), isTrue);

      // Also verify in-chat search banner is hidden under MessageActionsOverlay.
      await tester.tap(find.byIcon(CupertinoIcons.ellipsis));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Search Messages'));
      await tester.pump(const Duration(milliseconds: 300));

      final searchBannerField = find.byType(TextField).first;
      expect(_isPaintedByVisibility(tester, searchBannerField), isTrue);

      await tester.longPress(
        find.textContaining('Long press me for overlay test', findRichText: true),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      expect(find.text('Reply'), findsOneWidget);
      expect(_isPaintedByVisibility(tester, searchBannerField), isFalse);
      expect(_isPaintedByVisibility(tester, headerFinder), isFalse);
      expect(_isPaintedByVisibility(tester, composerFinder), isFalse);

      await tester.tapAt(const Offset(24, 24));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(_isPaintedByVisibility(tester, searchBannerField), isTrue);
      expect(_isPaintedByVisibility(tester, headerFinder), isTrue);
      expect(_isPaintedByVisibility(tester, composerFinder), isTrue);
    },
  );
}
