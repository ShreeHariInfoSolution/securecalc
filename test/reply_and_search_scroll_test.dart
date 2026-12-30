import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_message.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';
import 'package:securecalc/src/features/chat/domain/services/local_chat_storage.dart';
import 'package:securecalc/src/features/chat/presentation/pages/chat_detail_page.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_bubble.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_message_list.dart';

ChatMessage _makeMsg({
  required String id,
  String senderId = 'user',
  String content = 'Message',
  DateTime? timestamp,
  String type = 'text',
  String? mediaUrl,
  int? replyToId,
  String? replySender,
  String? replyPreview,
  String? bundleId,
}) {
  return ChatMessage(
    id: id,
    senderId: senderId,
    content: content,
    timestamp: timestamp ?? DateTime(2026, 6, 15, 12, 0),
    type: type,
    mediaUrl: mediaUrl,
    replyToId: replyToId,
    replySender: replySender,
    replyPreview: replyPreview,
    bundleId: bundleId,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Reply tag persistence & parsing', () {
    test('ChatMessage.mergeOneWay preserves replyToId and reply snapshot', () {
      final local = _makeMsg(
        id: 'local_1',
        content: 'My reply',
        replyToId: 42,
        replySender: 'Alice',
        replyPreview: 'Original hello',
      );
      final incomingWithoutReply = _makeMsg(
        id: '900',
        content: 'My reply',
      ).copyWith(status: 'sent');

      final merged = local.mergeOneWay(incomingWithoutReply);
      expect(merged.id, '900');
      expect(merged.replyToId, 42);
      expect(merged.replySender, 'Alice');
      expect(merged.replyPreview, 'Original hello');
    });

    test('ServerMessageModel.fromJson parses reply_to_id, replyToId, and nested reply_to', () {
      final base = <String, dynamic>{
        'id': 10,
        'chat_head_id': 1,
        'sender_id': 2,
        'message': 'hi',
        'created_at': '2026-06-15T12:00:00Z',
      };

      expect(
        ServerMessageModel.fromJson({...base, 'reply_to_id': 77}).replyToId,
        77,
      );
      expect(
        ServerMessageModel.fromJson({...base, 'replyToId': '88'}).replyToId,
        88,
      );
      expect(
        ServerMessageModel.fromJson({
          ...base,
          'reply_to': {'id': 99, 'message': 'orig'}
        }).replyToId,
        99,
      );
      expect(
        ServerMessageModel.fromJson({...base, 'replyTo': 105}).replyToId,
        105,
      );
    });
  });

  group('Reply quote rendering & tap handling', () {
    testWidgets(
      'ChatMessageList renders reply tag even when original message is missing from loaded list',
      (tester) async {
        final conv = ChatConversation(
          id: '1',
          name: 'Alice',
          avatarUrl: '',
          lastMessage: '',
          lastMessageTime: '',
          messages: const [],
        );
        int? tappedId;
        final msgs = [
          _makeMsg(
            id: '200',
            senderId: 'peer',
            content: 'Reply to old msg with snapshot',
            replyToId: 10,
            replySender: 'You',
            replyPreview: 'Old cached quote',
          ),
          _makeMsg(
            id: '201',
            senderId: 'user',
            content: 'Reply to unloaded msg without snapshot',
            timestamp: DateTime(2026, 6, 15, 12, 1),
            replyToId: 5,
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ChatMessageList(
                messages: msgs,
                isLoadingMessages: false,
                isLoadingMore: false,
                isPeerTyping: false,
                showJumpToLatest: false,
                newMessagesWhileAway: 0,
                historyError: null,
                scrollController: ScrollController(),
                conversation: conv,
                groupMemberNames: const {},
                chatName: 'Alice',
                chatAvatar: '',
                onShowMessageActions: (_, _, _, {reactionsOnly = false}) {},
                onBeginReply: (_) {},
                onTapReply: (id) => tappedId = id,
                onJumpToLatest: () {},
                onReloadMessages: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Old cached quote'), findsOneWidget);
        expect(find.text('Tap to view original message'), findsOneWidget);

        await tester.tap(find.text('Tap to view original message'));
        await tester.pump(const Duration(milliseconds: 350));
        expect(tappedId, 5);
      },
    );

    testWidgets(
      'ChatBubble renders reply preview on standalone emoji and sticker replies',
      (tester) async {
        int? tapped;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  ChatBubble(
                    id: '300',
                    message: '🔥',
                    isMe: true,
                    timestamp: DateTime(2026, 6, 15, 12, 0),
                    replyToId: 12,
                    replySender: 'Alice',
                    replyText: 'Check this out',
                    onTapReply: (id) => tapped = id,
                  ),
                  ChatBubble(
                    id: '301',
                    message: 'stk_happy',
                    type: 'sticker',
                    mediaUrl: 'stk_happy',
                    isMe: false,
                    timestamp: DateTime(2026, 6, 15, 12, 1),
                    replyToId: 15,
                    replySender: 'You',
                    replyText: 'Sticker reply quote',
                    onTapReply: (id) => tapped = id,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(BubbleReplyPreview), findsNWidgets(2));
        expect(find.text('Check this out'), findsOneWidget);
        expect(find.text('Sticker reply quote'), findsOneWidget);

        await tester.tap(find.text('Sticker reply quote'));
        await tester.pump();
        expect(tapped, 15);
      },
    );
  });

  group('Tap-to-reply redirect & search centering with keyboard', () {
    testWidgets(
      'ChatDetailPage tap-to-reply jumps to far older message past tall bubbles and highlights it',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final t0 = DateTime(2026, 6, 15, 10, 0);
        final messages = <ChatMessage>[
          for (var i = 1; i <= 45; i++)
            _makeMsg(
              id: '$i',
              senderId: i.isEven ? 'user' : 'peer',
              // Make intermediate bubbles tall multi-line text so naive 78px estimate misses!
              content: i == 3
                  ? 'TAGGED_ORIGINAL_MESSAGE'
                  : (i == 45
                      ? 'Reply pointing back to #3'
                      : 'Filler message #$i\nLine 2 of message\nLine 3 of message\nLine 4 of message\nLine 5 of message'),
              timestamp: t0.add(Duration(minutes: i)),
              replyToId: i == 45 ? 3 : null,
            ),
        ];

        final conv = ChatConversation(
          id: 'local_test_chat',
          name: 'Bob',
          avatarUrl: '',
          lastMessage: 'Reply pointing back to #3',
          lastMessageTime: '10:45 AM',
          messages: messages,
        );
        await LocalChatStorage.instance.cacheMessages(conv.id, messages);

        await tester.pumpWidget(
          MaterialApp(
            home: ChatDetailPage(conversation: conv),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));

        // Original message #3 should initially be scrolled far out of view,
        // while reply quote on #45 is visible near the bottom.
        expect(
          find.textContaining('Reply pointing back to #3', findRichText: true),
          findsOneWidget,
        );
        final replyQuote = find.byType(BubbleReplyPreview).last;
        expect(replyQuote, findsOneWidget);

        await tester.tap(replyQuote);
        await tester.pump(const Duration(milliseconds: 350));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }

        // Original #3 bubble renders via RichText; reply quote on #45 is offstage now.
        final targetFinder = find.textContaining(
          'TAGGED_ORIGINAL_MESSAGE',
          findRichText: true,
        );
        expect(targetFinder, findsAtLeastNWidgets(1));

        // Verify the tagged message is visible inside the viewport (not under header or composer).
        final rect = tester.getRect(targetFinder.first);
        expect(rect.top, greaterThanOrEqualTo(60.0));
        expect(rect.bottom, lessThanOrEqualTo(740.0));
      },
    );

    testWidgets(
      'In-chat search centers matched message above open keyboard and keeps focus across next/prev taps',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        const screenH = 800.0;
        const keyboardH = 300.0;
        tester.view.physicalSize = const Size(400, screenH);
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: keyboardH);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.view.resetViewInsets();
        });

        final t0 = DateTime(2026, 6, 15, 10, 0);
        final messages = <ChatMessage>[
          for (var i = 1; i <= 40; i++)
            _makeMsg(
              id: '$i',
              senderId: i.isEven ? 'user' : 'peer',
              content: i == 8
                  ? 'First alpha_target match here'
                  : (i == 22
                      ? 'Second alpha_target match here'
                      : 'Spacer message #$i\nExtra line A\nExtra line B\nExtra line C'),
              timestamp: t0.add(Duration(minutes: i)),
            ),
        ];

        final conv = ChatConversation(
          id: 'local_search_chat',
          name: 'Carol',
          avatarUrl: '',
          lastMessage: 'Spacer message #40',
          lastMessageTime: '10:40 AM',
          messages: messages,
        );
        await LocalChatStorage.instance.cacheMessages(conv.id, messages);

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(400, screenH),
                viewInsets: EdgeInsets.only(bottom: keyboardH),
              ),
              child: ChatDetailPage(conversation: conv),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));

        // Open search menu -> tap "Search Messages"
        await tester.tap(find.byIcon(CupertinoIcons.ellipsis));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Search Messages'));
        await tester.pump(const Duration(milliseconds: 300));

        final searchField = find.byType(TextField).first;
        expect(searchField, findsOneWidget);
        await tester.enterText(searchField, 'alpha_target');
        await tester.pump(const Duration(milliseconds: 400)); // debounce
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }

        // Newest match (#22) is selected first.
        final secondMatch = find.textContaining(
          'Second alpha_target match here',
          findRichText: true,
        );
        expect(secondMatch, findsOneWidget);

        final rect22 = tester.getRect(secondMatch);
        // Must sit strictly below header + search banner (~124px)
        expect(rect22.top, greaterThan(115.0));
        // Must sit strictly above keyboard (800 - 300 = 500) AND above composer (~440)
        expect(rect22.bottom, lessThan(screenH - keyboardH - 45.0));

        // Check centering: center should be close to midpoint between ~124 and ~430 (~277).
        final visibleCenter = (124.0 + (screenH - keyboardH - 68.0)) / 2;
        expect((rect22.center.dy - visibleCenter).abs(), lessThan(45.0));

        // Tap chevron_up to move to older match (#8) — should keep focus & center #8 above keyboard
        await tester.tap(
          find.byWidgetPredicate(
            (w) => w is Icon && w.icon == CupertinoIcons.chevron_up && w.size == 18,
          ),
        );
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }

        final firstMatch = find.textContaining(
          'First alpha_target match here',
          findRichText: true,
        );
        expect(firstMatch, findsOneWidget);
        final rect8 = tester.getRect(firstMatch);
        expect(rect8.top, greaterThan(115.0));
        expect(rect8.bottom, lessThan(screenH - keyboardH - 45.0));
        expect(math.max(0.0, (rect8.center.dy - visibleCenter).abs()), lessThan(45.0));
      },
    );
  });
}
