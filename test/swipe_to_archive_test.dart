import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/features/chat/domain/services/local_chat_storage.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/swipe_to_archive_tile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await LocalChatStorage.instance.init();
  });

  group('SwipeToArchiveTile', () {
    testWidgets('short swipe left reveals Archive button and tapping commits', (tester) async {
      var archived = false;
      String? activeId;

      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SwipeToArchiveTile.archive(
                id: 'chat_1',
                activeSwipedId: activeId,
                rowBackgroundColor: Colors.white,
                onSwipeStarted: () => setState(() => activeId = 'chat_1'),
                onClose: () => setState(() => activeId = null),
                onArchive: () => archived = true,
                child: const SizedBox(
                  height: 72,
                  width: double.infinity,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Alice'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.drag(find.text('Alice'), const Offset(-72, 0));
      await tester.pumpAndSettle();

      expect(find.text('Archive'), findsOneWidget);
      expect(archived, isFalse);

      await tester.tap(find.text('Archive'));
      await tester.pumpAndSettle();

      expect(archived, isTrue);
    });

    testWidgets('deep swipe left commits archive automatically', (tester) async {
      var archived = false;

      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SwipeToArchiveTile.archive(
              id: 'chat_2',
              activeSwipedId: null,
              rowBackgroundColor: Colors.white,
              onSwipeStarted: () {},
              onArchive: () => archived = true,
              child: const SizedBox(
                height: 72,
                width: double.infinity,
                child: Text('Bob'),
              ),
            ),
          ),
        ),
      );

      await tester.drag(find.text('Bob'), const Offset(-260, 0));
      await tester.pumpAndSettle();

      expect(archived, isTrue);
    });

    testWidgets('unarchive variant reveals Unarchive and triggers callback', (tester) async {
      var unarchived = false;

      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SwipeToArchiveTile.unarchive(
              id: 'chat_3',
              activeSwipedId: null,
              rowBackgroundColor: Colors.white,
              onSwipeStarted: () {},
              onUnarchive: () => unarchived = true,
              child: const SizedBox(
                height: 72,
                width: double.infinity,
                child: Text('Charlie'),
              ),
            ),
          ),
        ),
      );

      await tester.drag(find.text('Charlie'), const Offset(-260, 0));
      await tester.pumpAndSettle();

      expect(unarchived, isTrue);
    });

    test('setConversationArchived is idempotent', () async {
      await LocalChatStorage.instance.createOrGetConversation(
        deviceId: '42',
        displayName: 'Dana',
      );

      await LocalChatStorage.instance.setConversationArchived('42', true);
      await LocalChatStorage.instance.setConversationArchived('42', true);
      var loaded = await LocalChatStorage.instance.loadConversations();
      expect(loaded.single.isArchived, isTrue);

      await LocalChatStorage.instance.setConversationArchived('42', false);
      loaded = await LocalChatStorage.instance.loadConversations();
      expect(loaded.single.isArchived, isFalse);
    });
  });
}
