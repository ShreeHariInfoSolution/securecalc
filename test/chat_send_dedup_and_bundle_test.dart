import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_message.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';
import 'package:securecalc/src/features/chat/domain/services/e2e_crypto_service.dart';
import 'package:securecalc/src/features/chat/domain/services/local_chat_storage.dart';
import 'package:securecalc/src/features/chat/domain/utils/forward_marker.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_bubble.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_message_list.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LocalChatStorage.instance.setAccountId(9002);
    await LocalChatStorage.instance.init();
    await LocalChatStorage.instance.clearChats();
  });

  group('LocalChatStorage.saveMessage dedup & clientId reconciliation', () {
    const chatId = '42';
    const peerName = 'Peer';

    test('consecutive pending GIFs do not overwrite each other and reconcile by clientId', () async {
      final t1 = DateTime.utc(2026, 12, 11, 10, 0, 0);
      final t2 = t1.add(const Duration(milliseconds: 500));

      final gif1 = ChatMessage(
        id: 'local_upload_1000_1',
        senderId: 'user',
        content: 'GIF',
        timestamp: t1,
        type: 'image/gif',
        mediaUrl: 'https://media.giphy.com/media/1/giphy.gif',
        fileName: 'gif_1.gif',
        status: 'sending',
        clientId: 'local_upload_1000_1',
      );
      final gif2 = ChatMessage(
        id: 'local_upload_1001_2',
        senderId: 'user',
        content: 'GIF',
        timestamp: t2,
        type: 'image/gif',
        mediaUrl: 'https://media.giphy.com/media/2/giphy.gif',
        fileName: 'gif_2.gif',
        status: 'sending',
        clientId: 'local_upload_1001_2',
      );

      await LocalChatStorage.instance.saveMessage(
        deviceId: chatId,
        peerName: peerName,
        message: gif1,
      );
      await LocalChatStorage.instance.saveMessage(
        deviceId: chatId,
        peerName: peerName,
        message: gif2,
      );

      var stored = await LocalChatStorage.instance.loadMessages(chatId);
      expect(stored.length, 2);
      expect(stored.map((m) => m.id), ['local_upload_1000_1', 'local_upload_1001_2']);

      // Confirm GIF #1 from server -> must replace only gif1, keeping gif2 intact
      final confirmed1 = ChatMessage(
        id: '801',
        senderId: 'user',
        content: 'GIF',
        timestamp: t1.add(const Duration(seconds: 1)),
        type: 'image/gif',
        mediaUrl: '/uploads/gif_1.gif',
        fileName: 'gif_1.gif',
        status: 'sent',
        clientId: 'local_upload_1000_1',
      );
      await LocalChatStorage.instance.saveMessage(
        deviceId: chatId,
        peerName: peerName,
        message: confirmed1,
      );

      stored = await LocalChatStorage.instance.loadMessages(chatId);
      expect(stored.length, 2);
      expect(stored.any((m) => m.id == '801'), isTrue);
      expect(stored.any((m) => m.id == 'local_upload_1001_2'), isTrue);

      // Late local save of gif1 must NOT downgrade confirmed server ID '801'
      await LocalChatStorage.instance.saveMessage(
        deviceId: chatId,
        peerName: peerName,
        message: gif1.copyWith(mediaUrl: '/staged/gif_1.gif'),
      );
      stored = await LocalChatStorage.instance.loadMessages(chatId);
      expect(stored.length, 2);
      expect(stored.firstWhere((m) => m.clientId == 'local_upload_1000_1').id, '801');
    });

    test('consecutive pending voice notes and same-caption documents stay distinct', () async {
      final t1 = DateTime.utc(2026, 12, 11, 10, 5, 0);
      final v1 = ChatMessage(
        id: 'local_upload_2000_1',
        senderId: 'user',
        content: 'Voice message',
        timestamp: t1,
        type: 'audio/m4a',
        mediaUrl: '/tmp/v1.m4a',
        fileName: 'v1.m4a',
        status: 'sending',
        clientId: 'local_upload_2000_1',
      );
      final v2 = ChatMessage(
        id: 'local_upload_2000_2',
        senderId: 'user',
        content: 'Voice message',
        timestamp: t1.add(const Duration(seconds: 1)),
        type: 'audio/m4a',
        mediaUrl: '/tmp/v2.m4a',
        fileName: 'v2.m4a',
        status: 'sending',
        clientId: 'local_upload_2000_2',
      );
      final d1 = ChatMessage(
        id: 'local_upload_2000_3',
        senderId: 'user',
        content: 'Report',
        timestamp: t1.add(const Duration(seconds: 2)),
        type: 'application/pdf',
        mediaUrl: '/tmp/a.pdf',
        fileName: 'a.pdf',
        status: 'sending',
        clientId: 'local_upload_2000_3',
      );
      final d2 = ChatMessage(
        id: 'local_upload_2000_4',
        senderId: 'user',
        content: 'Report',
        timestamp: t1.add(const Duration(seconds: 3)),
        type: 'application/pdf',
        mediaUrl: '/tmp/b.pdf',
        fileName: 'b.pdf',
        status: 'sending',
        clientId: 'local_upload_2000_4',
      );

      for (final m in [v1, v2, d1, d2]) {
        await LocalChatStorage.instance.saveMessage(
          deviceId: chatId,
          peerName: peerName,
          message: m,
        );
      }

      final stored = await LocalChatStorage.instance.loadMessages(chatId);
      expect(stored.length, 4);
    });

    test('confirmed server message with non-empty clientId never steals a different pending slot', () async {
      final t1 = DateTime.utc(2026, 12, 11, 10, 10, 0);
      final pending1 = ChatMessage(
        id: 'local_upload_3000_1',
        senderId: 'user',
        content: 'Photo',
        timestamp: t1,
        type: 'image/jpeg',
        mediaUrl: '/tmp/p1.jpg',
        fileName: 'p1.jpg',
        status: 'sending',
        clientId: 'local_upload_3000_1',
      );
      await LocalChatStorage.instance.saveMessage(
        deviceId: chatId,
        peerName: peerName,
        message: pending1,
      );

      final serverOther = ChatMessage(
        id: '900',
        senderId: 'user',
        content: 'Photo',
        timestamp: t1.add(const Duration(seconds: 2)),
        type: 'image/jpeg',
        mediaUrl: '/uploads/p2.jpg',
        fileName: 'p1.jpg',
        status: 'sent',
        clientId: 'local_upload_3000_2',
      );
      await LocalChatStorage.instance.saveMessage(
        deviceId: chatId,
        peerName: peerName,
        message: serverOther,
      );

      final stored = await LocalChatStorage.instance.loadMessages(chatId);
      expect(stored.length, 2);
      expect(stored.map((m) => m.id).toSet(), {'local_upload_3000_1', '900'});
    });
  });

  group('bundleId invisible marker & storage persistence', () {
    test('encodeMessageMarkers round-trips bundleId and forwarded flag through cleanMessageContentString and E2E', () {
      const chatKey = 'chat_key_77';
      const bundle = 'b_1765432109876';
      const plain = 'Vacation album';

      final marked = encodeMessageMarkers(
        plain,
        forwarded: true,
        bundleId: bundle,
      );
      expect(hasFwdMarker(marked), isTrue);
      expect(extractBundleMarker(marked), bundle);
      expect(stripMessageMarkers(marked), plain);
      expect(cleanMessageContentString(marked), marked);

      final encrypted = E2eCryptoService.instance.encryptText(marked, chatKey);
      final sm = ServerMessageModel.fromJson(<String, dynamic>{
        'id': 555,
        'chat_head_id': 77,
        'sender_id': 12,
        'message': encrypted,
        'file_path': '/uploads/img1.jpg',
        'file_type': 'image/jpeg',
        'file_name': 'img1.jpg',
        'created_at': '2026-12-11T10:20:00.000Z',
      });

      expect(sm.forwardedFlag(chatKey), isTrue);
      expect(sm.bundleId(chatKey), bundle);
      expect(sm.decryptedContent(chatKey), plain);
    });

    test('LocalChatStorage preserves bundleId across reload', () async {
      const chatId = '77';
      final t1 = DateTime.utc(2026, 12, 11, 10, 30, 0);
      await LocalChatStorage.instance.saveMessage(
        deviceId: chatId,
        peerName: 'Friend',
        message: ChatMessage(
          id: '1001',
          senderId: 'user',
          content: 'Photo',
          timestamp: t1,
          type: 'image/jpeg',
          mediaUrl: '/uploads/a.jpg',
          fileName: 'a.jpg',
          status: 'sent',
          bundleId: 'b_999',
        ),
      );

      final loaded = await LocalChatStorage.instance.loadMessages(chatId);
      expect(loaded.length, 1);
      expect(loaded.first.bundleId, 'b_999');
    });
  });

  group('ChatMessageList WhatsApp-style persisted bundleId grouping', () {
    ChatConversation makeConversation() => ChatConversation(
          id: '10',
          name: 'Alice',
          avatarUrl: '',
          lastMessage: '',
          lastMessageTime: '10:00 AM',
          messages: const [],
        );

    Widget buildList(List<ChatMessage> messages) {
      final scroll = ScrollController();
      return MaterialApp(
        home: Scaffold(
          body: ChatMessageList(
            messages: messages,
            isLoadingMessages: false,
            isLoadingMore: false,
            isPeerTyping: false,
            showJumpToLatest: false,
            newMessagesWhileAway: 0,
            historyError: null,
            scrollController: scroll,
            conversation: makeConversation(),
            groupMemberNames: const {},
            chatName: 'Alice',
            chatAvatar: '',
            onShowMessageActions: (_, _, _, {bool reactionsOnly = false}) {},
            onBeginReply: (_) {},
            onJumpToLatest: () {},
            onReloadMessages: () {},
          ),
        ),
      );
    }

    testWidgets('single photos sent 2s apart never merge into a bundle', (tester) async {
      final t1 = DateTime.utc(2026, 12, 11, 11, 0, 0);
      final msgs = [
        ChatMessage(
          id: '1',
          senderId: 'user',
          content: 'Photo',
          timestamp: t1,
          type: 'image/jpeg',
          mediaUrl: '/tmp/one.jpg',
          fileName: 'one.jpg',
          status: 'sent',
          bundleId: null,
        ),
        ChatMessage(
          id: '2',
          senderId: 'user',
          content: 'Photo',
          timestamp: t1.add(const Duration(seconds: 2)),
          type: 'image/jpeg',
          mediaUrl: '/tmp/two.jpg',
          fileName: 'two.jpg',
          status: 'sent',
          bundleId: null,
        ),
      ];

      await tester.pumpWidget(buildList(msgs));
      await tester.pump();

      final bubbles = tester.widgetList<ChatBubble>(find.byType(ChatBubble)).toList();
      expect(bubbles.length, 2);
      expect(bubbles[0].groupedImages, isNull);
      expect(bubbles[1].groupedImages, isNull);
    });

    testWidgets('multi-pick photo+video batch stays grouped by bundleId and separates distinct batches', (tester) async {
      final t1 = DateTime.utc(2026, 12, 11, 11, 5, 0);
      final msgs = [
        // Batch 1: 3 items (2 photos + 1 video)
        ChatMessage(
          id: '10',
          senderId: 'user',
          content: 'Photo',
          timestamp: t1,
          type: 'image/jpeg',
          mediaUrl: '/tmp/p1.jpg',
          fileName: 'p1.jpg',
          status: 'sent',
          bundleId: 'b_1',
        ),
        ChatMessage(
          id: '11',
          senderId: 'user',
          content: 'Video',
          timestamp: t1.add(const Duration(seconds: 5)),
          type: 'video/mp4',
          mediaUrl: '/tmp/v1.mp4',
          fileName: 'v1.mp4',
          status: 'sent',
          bundleId: 'b_1',
        ),
        ChatMessage(
          id: '12',
          senderId: 'user',
          content: 'Photo',
          timestamp: t1.add(const Duration(seconds: 10)),
          type: 'image/jpeg',
          mediaUrl: '/tmp/p2.jpg',
          fileName: 'p2.jpg',
          status: 'sent',
          bundleId: 'b_1',
        ),
        // Batch 2 immediately after: 2 photos with different bundleId
        ChatMessage(
          id: '13',
          senderId: 'user',
          content: 'Photo',
          timestamp: t1.add(const Duration(seconds: 11)),
          type: 'image/jpeg',
          mediaUrl: '/tmp/p3.jpg',
          fileName: 'p3.jpg',
          status: 'sent',
          bundleId: 'b_2',
        ),
        ChatMessage(
          id: '14',
          senderId: 'user',
          content: 'Photo',
          timestamp: t1.add(const Duration(seconds: 12)),
          type: 'image/jpeg',
          mediaUrl: '/tmp/p4.jpg',
          fileName: 'p4.jpg',
          status: 'sent',
          bundleId: 'b_2',
        ),
      ];

      await tester.pumpWidget(buildList(msgs));
      await tester.pump();

      final bubbles = tester.widgetList<ChatBubble>(find.byType(ChatBubble)).toList();
      expect(bubbles.length, 2);
      // reversed: true list orders newest group first or inspect by id
      final b1Bubble = bubbles.firstWhere((b) => b.id == '10');
      final b2Bubble = bubbles.firstWhere((b) => b.id == '13');
      expect(b1Bubble.groupedImages?.map((m) => m.id).toList(), ['10', '11', '12']);
      expect(b2Bubble.groupedImages?.map((m) => m.id).toList(), ['13', '14']);
    });

    testWidgets('captioned item inside a bundle starts a separate bubble', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final t1 = DateTime.utc(2026, 12, 11, 11, 8, 0);
      final msgs = [
        ChatMessage(
          id: '15',
          senderId: 'user',
          content: 'Photo',
          timestamp: t1,
          type: 'image/jpeg',
          mediaUrl: '/tmp/c1.jpg',
          fileName: 'c1.jpg',
          status: 'sent',
          bundleId: 'b_cap',
        ),
        ChatMessage(
          id: '16',
          senderId: 'user',
          content: 'Sunset shot',
          timestamp: t1.add(const Duration(seconds: 1)),
          type: 'image/jpeg',
          mediaUrl: '/tmp/c2.jpg',
          fileName: 'c2.jpg',
          status: 'sent',
          bundleId: 'b_cap',
        ),
        ChatMessage(
          id: '17',
          senderId: 'user',
          content: 'Photo',
          timestamp: t1.add(const Duration(seconds: 2)),
          type: 'image/jpeg',
          mediaUrl: '/tmp/c3.jpg',
          fileName: 'c3.jpg',
          status: 'sent',
          bundleId: 'b_cap',
        ),
      ];

      await tester.pumpWidget(buildList(msgs));
      await tester.pump();

      final bubbles = tester.widgetList<ChatBubble>(find.byType(ChatBubble)).toList();
      expect(bubbles.length, 2);
      final first = bubbles.firstWhere((b) => b.id == '15');
      final second = bubbles.firstWhere((b) => b.id == '16');
      expect(first.groupedImages, isNull);
      expect(second.groupedImages?.map((m) => m.id).toList(), ['16', '17']);
    });

    testWidgets('GIFs and documents never bundle even if consecutive', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final t1 = DateTime.utc(2026, 12, 11, 11, 10, 0);
      final msgs = [
        ChatMessage(
          id: '20',
          senderId: 'user',
          content: 'GIF',
          timestamp: t1,
          type: 'image/gif',
          mediaUrl: '/tmp/a.gif',
          fileName: 'a.gif',
          status: 'sent',
          bundleId: 'b_ignored',
        ),
        ChatMessage(
          id: '21',
          senderId: 'user',
          content: 'GIF',
          timestamp: t1.add(const Duration(milliseconds: 200)),
          type: 'image/gif',
          mediaUrl: '/tmp/b.gif',
          fileName: 'b.gif',
          status: 'sent',
          bundleId: 'b_ignored',
        ),
        ChatMessage(
          id: '22',
          senderId: 'user',
          content: 'doc1.pdf',
          timestamp: t1.add(const Duration(milliseconds: 400)),
          type: 'application/pdf',
          mediaUrl: '/tmp/doc1.pdf',
          fileName: 'doc1.pdf',
          status: 'sent',
        ),
        ChatMessage(
          id: '23',
          senderId: 'user',
          content: 'doc2.pdf',
          timestamp: t1.add(const Duration(milliseconds: 600)),
          type: 'application/pdf',
          mediaUrl: '/tmp/doc2.pdf',
          fileName: 'doc2.pdf',
          status: 'sent',
        ),
      ];

      await tester.pumpWidget(buildList(msgs));
      await tester.pump();

      final bubbles = tester.widgetList<ChatBubble>(find.byType(ChatBubble)).toList();
      expect(bubbles.length, 4);
      for (final b in bubbles) {
        expect(b.groupedImages, isNull);
      }
    });
  });
}
