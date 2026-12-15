import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_message.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_composer.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/ios_liquid_glass_composer_shell.dart';

void main() {
  final conversation = ChatConversation(
    id: '42',
    name: 'Test User',
    avatarUrl: '',
    lastMessage: 'Hello',
    lastMessageTime: '12:00 PM',
    unreadCount: 0,
    peerUserId: 42,
    disappearType: 1,
    messages: const [],
  );

  final sampleReplyMessage = ChatMessage(
    id: '101',
    senderId: '42',
    content: 'Hey, check this out!',
    timestamp: DateTime(2026, 12, 14, 12, 0),
    type: 'text',
  );

  Widget buildComposer(
    TextEditingController textController,
    FocusNode focusNode,
    ChatComposerController composerController, {
    ChatMessage? replyingMessage,
    VoidCallback? onCancelReply,
    VoidCallback? onSendText,
    ValueChanged<bool>? onTypingChanged,
  }) {
    return Scaffold(
      backgroundColor: const Color(0xFFF2F2F7),
      body: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ChatComposer(
              inputController: textController,
              inputFocusNode: focusNode,
              editingMessage: null,
              replyingMessage: replyingMessage,
              conversation: conversation,
              chatName: 'Test User',
              groupMemberNames: const {},
              isSending: false,
              onCancelEditing: () {},
              onCancelReply: onCancelReply ?? () {},
              onTypingChanged: onTypingChanged ?? (_) {},
              onSendText: () async => onSendText?.call(),
              onSendAttachment: ({
                required file,
                required fileName,
                required fileType,
                caption,
                isHd = false,
                bundleId,
              }) async {},
              controller: composerController,
            ),
          ),
        ],
      ),
    );
  }

  testWidgets(
    'iOS uses full native IosLiquidGlassComposerShell (UiKitView), syncs text/reply/send/menu, and avoids Flutter BackdropFilter',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      const popupChannel = MethodChannel(
        'com.shis.securecalc/liquid_glass_popup_menu',
      );
      Map<dynamic, dynamic>? capturedMenuArgs;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(popupChannel, (call) async {
        if (call.method == 'showMenu') {
          capturedMenuArgs = call.arguments as Map<dynamic, dynamic>;
          return null;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(popupChannel, null);
      });

      final textController = TextEditingController();
      final focusNode = FocusNode();
      final composerController = ChatComposerController();
      var sendCount = 0;
      var cancelReplyCount = 0;
      var typingActive = false;
      ChatMessage? activeReply;
      late StateSetter modalSetState;

      addTearDown(() {
        textController.dispose();
        focusNode.dispose();
      });

      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: const Scaffold(body: SizedBox.expand()),
        ),
      );

      navKey.currentState!.push(
        CupertinoPageRoute<void>(
          builder: (_) => StatefulBuilder(
            builder: (context, setState) {
              modalSetState = setState;
              return buildComposer(
                textController,
                focusNode,
                composerController,
                replyingMessage: activeReply,
                onCancelReply: () {
                  cancelReplyCount++;
                  setState(() => activeReply = null);
                },
                onSendText: () => sendCount++,
                onTypingChanged: (v) => typingActive = v,
              );
            },
          ),
        ),
      );

      // First frame of push transition -> zero BackdropFilter.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );

      final animatingClipRect = tester.widget<ClipRect>(
        find
            .descendant(
              of: find.byType(ChatComposer),
              matching: find.byType(ClipRect),
            )
            .first,
      );
      expect(animatingClipRect.clipBehavior, Clip.none);

      // Settle at rest -> native IosLiquidGlassComposerShell backs the full composer.
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );

      final shellFinder = find.descendant(
        of: find.byType(ChatComposer),
        matching: find.byType(IosLiquidGlassComposerShell),
      );
      expect(shellFinder, findsOneWidget);

      var shell = tester.widget<IosLiquidGlassComposerShell>(shellFinder);
      expect(shell.circleSize, 48.0);
      expect(shell.gap, 10.0);
      expect(shell.cornerRadius, 24.0);
      expect(shell.hasBanner, isFalse);
      expect(shell.menuOpen, isFalse);
      expect(shell.voiceState, 'idle');

      final uiKitView = tester.widget<UiKitView>(
        find.descendant(
          of: shellFinder,
          matching: find.byType(UiKitView),
        ),
      );
      expect(
        uiKitView.viewType,
        'com.shis.securecalc/liquid_glass_composer_shell',
      );
      expect(
        uiKitView.hitTestBehavior,
        PlatformViewHitTestBehavior.translucent,
      );

      // Anchor rects for + menu (48x48 left) and Camera genie route (34x34 right).
      final plusAnchor = find.descendant(
        of: find.byType(ChatComposer),
        matching: find.byWidgetPredicate(
          (w) =>
              w is SizedBox && w.key != null && w.width == 48.0 && w.height == 48.0,
        ),
      );
      final camAnchor = find.descendant(
        of: find.byType(ChatComposer),
        matching: find.byWidgetPredicate(
          (w) =>
              w is SizedBox && w.key != null && w.width == 34.0 && w.height == 34.0,
        ),
      );
      expect(plusAnchor, findsOneWidget);
      expect(camAnchor, findsOneWidget);
      expect(
        tester.getRect(plusAnchor).right,
        lessThan(tester.getRect(camAnchor).left),
      );

      // Native UIKit + bubble invokes onPlusTap -> opens native iOS Liquid Glass menu.
      shell.onPlusTap();
      await tester.pumpAndSettle();
      expect(capturedMenuArgs, isNotNull);
      expect(capturedMenuArgs!['alignment'], 'left');
      expect(capturedMenuArgs!['cornerRadius'], 28.0);
      expect(capturedMenuArgs!['rowHeight'], 50.0);
      expect(capturedMenuArgs!['glassTintAlpha'], 0.40);
      final sentItems = (capturedMenuArgs!['items'] as List<dynamic>)
          .cast<Map<dynamic, dynamic>>();
      expect(
        sentItems.map((e) => e['title']).toList(),
        ['Camera', 'Gallery', 'Location', 'Files', 'Voice', 'Disappearing'],
      );
      expect(sentItems.every((e) => e['iconBadge'] == true), isTrue);

      // Native UITextView typing + send callbacks integrate with ChatComposer.
      textController.text = 'Hello native iOS glass';
      shell.onTextChanged('Hello native iOS glass');
      await tester.pump();
      expect(typingActive, isTrue);

      shell.onSendTap();
      await tester.pump();
      expect(sendCount, 1);

      // Sliding a message to reply activates full-width native glass reply banner above the row.
      final idleHeight = tester.getSize(shellFinder).height;
      modalSetState(() => activeReply = sampleReplyMessage);
      await tester.pumpAndSettle();

      shell = tester.widget<IosLiquidGlassComposerShell>(shellFinder);
      expect(shell.hasBanner, isTrue);
      expect(shell.bannerKind, 'reply');
      expect(shell.bannerTitle, 'Replying to Test User');
      expect(shell.bannerSubtitle, 'Hey, check this out!');
      expect(tester.getSize(shellFinder).height, idleHeight + 62.0);

      // Cancelling the reply banner collapses layout immediately while keeping
      // 62pt closing headroom for 220ms so UIKit animates out without clipping.
      shell.onCancelBanner();
      await tester.pump();
      expect(cancelReplyCount, 1);
      shell = tester.widget<IosLiquidGlassComposerShell>(shellFinder);
      expect(shell.hasBanner, isFalse);
      expect(shell.extraTop, 62.0);

      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      shell = tester.widget<IosLiquidGlassComposerShell>(shellFinder);
      expect(shell.extraTop, 0.0);
      expect(tester.getSize(shellFinder).height, idleHeight);

      // Start popping (swipe-back) -> still zero Flutter BackdropFilter.
      navKey.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Android keeps single-pill ChatComposer layout unchanged',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      final textController = TextEditingController();
      final focusNode = FocusNode();
      final composerController = ChatComposerController();
      addTearDown(() {
        textController.dispose();
        focusNode.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: buildComposer(textController, focusNode, composerController),
        ),
      );
      await tester.pumpAndSettle();

      // Single BackdropFilter for Android's unified pill and Material add icon inside pill.
      expect(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(BackdropFilter),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(IosLiquidGlassComposerShell),
        ),
        findsNothing,
      );
      expect(find.byIcon(Icons.add_rounded), findsOneWidget);
      expect(find.text('GIF'), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.camera_fill), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.mic_fill), findsOneWidget);
    },
  );
}
