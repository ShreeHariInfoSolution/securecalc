import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/presentation/pages/chat_wallpaper_page.dart';
import 'package:securecalc/src/features/chat/presentation/pages/settings/appearance_settings_page.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/bubble/bubble_surface.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_composer.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_detail_header.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_theme/chat_theme_android_view.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_theme/chat_theme_ios_view.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_theme/chat_theme_models.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/ios_liquid_glass_chat_header.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/ios_liquid_glass_composer_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _buildLauncherHost(Widget Function() builder) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            key: const ValueKey('open_theme_btn'),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => builder()),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPreferences.init();
  });

  group('ChatWallpaperPage (Chat Theme Studio) separated iOS & Android UI', () {
    final sampleConversation = ChatConversation(
      id: 'local_chat_42',
      name: 'Alex Morgan',
      avatarUrl: '',
      lastMessage: 'Hello',
      lastMessageTime: '10:42 AM',
      messages: const [],
    );

    testWidgets(
      'iOS mode renders Liquid Glass / Cupertino controls, allows bubble color change, and saves per-chat theme',
      (tester) async {
        await tester.pumpWidget(
          _buildLauncherHost(
            () => ChatWallpaperPage(
              conversation: sampleConversation,
              isIosOverride: true,
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open_theme_btn')));
        await tester.pumpAndSettle();

        expect(find.byType(ChatThemeIosTopBar), findsOneWidget);
        expect(find.byType(ChatThemeIosBottomPanel), findsOneWidget);
        expect(find.byType(ChatThemeAndroidTopBar), findsNothing);
        expect(find.byType(ChatThemeAndroidBottomPanel), findsNothing);
        expect(
          find.byType(CupertinoSlidingSegmentedControl<ChatThemeTab>),
          findsOneWidget,
        );
        expect(find.byType(BubbleSurface), findsWidgets);

        // Select Midnight preset wallpaper
        await tester.tap(find.byKey(const ValueKey('chat_theme_preset_preset_1')));
        await tester.pumpAndSettle();

        // Switch to Bubble Color tab
        await tester.tap(find.text('Bubble Color'));
        await tester.pumpAndSettle();

        expect(find.byType(CupertinoSlider), findsOneWidget);

        // Pick Rose bubble color swatch
        await tester.tap(
          find.byKey(const ValueKey('chat_theme_bubble_swatch_Rose')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Rose'), findsOneWidget);

        // Apply Theme -> saves wallpaper & bubble color for this chat and pops
        await tester.tap(find.byKey(const ValueKey('chat_theme_ios_save_btn')));
        await tester.pumpAndSettle();

        expect(
          AppPreferences.getWallpaperType(chatId: 'local_chat_42'),
          'preset_1',
        );
        expect(
          AppPreferences.getChatBubbleColor(chatId: 'local_chat_42').toARGB32(),
          const Color(0xFFFF2D55).toARGB32(),
        );
      },
    );

    testWidgets(
      'iOS collapse & expand pill works cleanly without layout errors',
      (tester) async {
        await tester.pumpWidget(
          _buildLauncherHost(
            () => ChatWallpaperPage(
              conversation: sampleConversation,
              isIosOverride: true,
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open_theme_btn')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('chat_theme_ios_collapse_btn')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('chat_theme_ios_expand_btn')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('chat_theme_ios_expand_btn')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('chat_theme_ios_expand_btn')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Android mode renders Material 3 controls, Match Bubble updates color, and Reset clears per-chat override',
      (tester) async {
        await AppPreferences.setChatBubbleColor(
          const Color(0xFFFF9500),
          chatId: 'local_chat_42',
        );

        await tester.pumpWidget(
          _buildLauncherHost(
            () => ChatWallpaperPage(
              conversation: sampleConversation,
              isIosOverride: false,
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open_theme_btn')));
        await tester.pumpAndSettle();

        expect(find.byType(ChatThemeAndroidTopBar), findsOneWidget);
        expect(find.byType(ChatThemeAndroidBottomPanel), findsOneWidget);
        expect(find.byType(ChatThemeIosTopBar), findsNothing);
        expect(find.byType(SegmentedButton<ChatThemeTab>), findsOneWidget);

        // Tap Aurora preset & match its recommended bubble color
        await tester.tap(find.byKey(const ValueKey('chat_theme_preset_preset_6')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Match Bubble'));
        await tester.pumpAndSettle();

        // Save theme and verify Aurora + Teal persisted
        await tester.tap(
          find.byKey(const ValueKey('chat_theme_android_save_btn')),
        );
        await tester.pumpAndSettle();

        expect(
          AppPreferences.getWallpaperType(chatId: 'local_chat_42'),
          'preset_6',
        );
        expect(
          AppPreferences.getChatBubbleColor(chatId: 'local_chat_42').toARGB32(),
          const Color(0xFF0D9488).toARGB32(),
        );

        // Re-open, Reset, and Apply -> reverts to default canvas and global bubble color
        await tester.tap(find.byKey(const ValueKey('open_theme_btn')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('chat_theme_android_reset_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('chat_theme_android_save_btn')),
        );
        await tester.pumpAndSettle();

        expect(
          AppPreferences.getWallpaperType(chatId: 'local_chat_42'),
          'default',
        );
        expect(
          AppPreferences.hasPerChatBubbleColor('local_chat_42'),
          isFalse,
        );
      },
    );
  });

  group('AppearanceSettingsPage separated iOS & Android + Bubble Color', () {
    testWidgets(
      'iOS AppearanceSettingsPage shows CupertinoSlidingSegmentedControl and live global bubble color swatches',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: AppearanceSettingsPage(isIosOverride: true),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('DEFAULT CHAT THEME & BUBBLE COLOR'), findsOneWidget);
        expect(find.byType(BubbleSurface), findsWidgets);

        await tester.scrollUntilVisible(
          find.text('Customize Chat Wallpaper & Shades'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('appearance_bubble_swatch_Violet')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('appearance_bubble_swatch_Violet')),
        );
        await tester.pumpAndSettle();

        expect(
          AppPreferences.getChatBubbleColor().toARGB32(),
          const Color(0xFF7C3AED).toARGB32(),
        );
        expect(find.text('Violet'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.byType(CupertinoSlidingSegmentedControl<double>),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.byType(CupertinoSlidingSegmentedControl<double>),
          findsOneWidget,
        );
        expect(find.byType(SegmentedButton<double>), findsNothing);
      },
    );

    testWidgets(
      'Android AppearanceSettingsPage shows Material SegmentedButton and bubble swatches',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: AppearanceSettingsPage(isIosOverride: false),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Customize Chat Wallpaper & Shades'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('appearance_bubble_swatch_Emerald')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('appearance_bubble_swatch_Emerald')),
        );
        await tester.pumpAndSettle();

        expect(
          AppPreferences.getChatBubbleColor().toARGB32(),
          const Color(0xFF34C759).toARGB32(),
        );

        await tester.scrollUntilVisible(
          find.byType(SegmentedButton<double>),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.byType(SegmentedButton<double>), findsOneWidget);
        expect(
          find.byType(CupertinoSlidingSegmentedControl<double>),
          findsNothing,
        );
      },
    );
  });

  group('Theme-reactive ChatDetailHeader & ChatComposer chrome', () {
    final conversation = ChatConversation(
      id: 'theme_reactive_chat_1',
      name: 'Taylor Swift',
      avatarUrl: '',
      lastMessage: 'Hey',
      lastMessageTime: '11:00 AM',
      messages: const [],
    );

    test(
      'ChatThemeChromeColors adapts header blur, glass tint, and composer colors per wallpaper and bubble color',
      () {
        final defaultLight = ChatThemeChromeColors.resolve(
          wallpaperTypeOverride: 'default',
          bubbleColorOverride: const Color(0xFF007AFF),
          isDark: false,
        );
        expect(defaultLight.useDarkChrome, isFalse);
        expect(defaultLight.hasThemedBackdrop, isFalse);
        expect(defaultLight.bubbleColor, const Color(0xFF007AFF));

        final midnightLightMode = ChatThemeChromeColors.resolve(
          wallpaperTypeOverride: 'preset_1',
          bubbleColorOverride: const Color(0xFFFF2D55),
          isDark: false,
        );
        // Dark mesh preset switches header/composer chrome to dark atmospheric glass
        expect(midnightLightMode.useDarkChrome, isTrue);
        expect(midnightLightMode.hasThemedBackdrop, isTrue);
        expect(midnightLightMode.headerForeground, Colors.white);
        expect(midnightLightMode.bubbleColor, const Color(0xFFFF2D55));
        expect(
          midnightLightMode.iosHeaderScrimColors.first,
          isNot(equals(defaultLight.iosHeaderScrimColors.first)),
        );
        expect(
          midnightLightMode.composerBottomFadeColors.last,
          isNot(equals(defaultLight.composerBottomFadeColors.last)),
        );
      },
    );

    testWidgets(
      'Android ChatDetailHeader and ChatComposer update live when wallpaper and bubble color change',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        final isOnline = ValueNotifier<bool>(true);
        final isTyping = ValueNotifier<bool>(true);
        final inputController = TextEditingController(text: 'Hello theme');
        final inputFocusNode = FocusNode();
        addTearDown(() {
          isOnline.dispose();
          isTyping.dispose();
          inputController.dispose();
          inputFocusNode.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: Scaffold(
              body: Column(
                children: [
                  ChatDetailHeader(
                    conversation: conversation,
                    chatName: conversation.name,
                    chatAvatar: '',
                    isPeerOnline: isOnline,
                    isPeerTyping: isTyping,
                    onOpenChatInfo: () {},
                  ),
                  const Spacer(),
                  ChatComposer(
                    inputController: inputController,
                    inputFocusNode: inputFocusNode,
                    editingMessage: null,
                    replyingMessage: null,
                    conversation: conversation,
                    chatName: conversation.name,
                    groupMemberNames: const {},
                    isSending: false,
                    onCancelEditing: () {},
                    onCancelReply: () {},
                    onTypingChanged: (_) {},
                    onSendText: () async {},
                    onSendAttachment: ({
                      required file,
                      required fileName,
                      required fileType,
                      caption,
                      isHd = false,
                      bundleId,
                    }) async {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initially default light mode -> typing indicator is dark-legible blue & header text is black
        final initialTyping = tester.widget<AutoScrollingText>(
          find.byType(AutoScrollingText),
        );
        expect(initialTyping.style.color, isNot(Colors.white));

        // Switch to Sunset preset + Emerald bubble color
        await AppPreferences.setChatWallpaper(
          type: 'preset_2',
          chatId: conversation.id,
        );
        await AppPreferences.setChatBubbleColor(
          const Color(0xFF34C759),
          chatId: conversation.id,
        );
        await tester.pumpAndSettle();

        // Header title switches to light foreground over Sunset dark atmospheric blur
        final titleText = tester.widget<Text>(find.text('Taylor Swift'));
        expect(titleText.style?.color, Colors.white);

        // Typing indicator adapts to readable Emerald accent
        final updatedTyping = tester.widget<AutoScrollingText>(
          find.byType(AutoScrollingText),
        );
        final expectedChrome = ChatThemeChromeColors.resolve(
          chatId: conversation.id,
          isDark: false,
        );
        expect(updatedTyping.style.color, expectedChrome.readableAccent);

        // Composer TextField text switches to crisp white and cursor uses readable accent
        final composerField = tester.widget<TextField>(find.byType(TextField));
        expect(composerField.cursorColor, expectedChrome.readableAccent);
        expect(composerField.style?.color, expectedChrome.composerForeground);
      },
    );

    testWidgets(
      'iOS ChatDetailHeader and ChatComposer pass reactive themeChrome to native Liquid Glass shells',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        final isOnline = ValueNotifier<bool>(false);
        final isTyping = ValueNotifier<bool>(false);
        final inputController = TextEditingController();
        final inputFocusNode = FocusNode();
        addTearDown(() {
          isOnline.dispose();
          isTyping.dispose();
          inputController.dispose();
          inputFocusNode.dispose();
        });

        await AppPreferences.setChatWallpaper(
          type: 'preset_5',
          chatId: conversation.id,
        );
        await AppPreferences.setChatBubbleColor(
          const Color(0xFF7C3AED),
          chatId: conversation.id,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light().copyWith(platform: TargetPlatform.iOS),
            home: Scaffold(
              body: Column(
                children: [
                  ChatDetailHeader(
                    conversation: conversation,
                    chatName: conversation.name,
                    chatAvatar: '',
                    isPeerOnline: isOnline,
                    isPeerTyping: isTyping,
                    onOpenChatInfo: () {},
                  ),
                  const Spacer(),
                  ChatComposer(
                    inputController: inputController,
                    inputFocusNode: inputFocusNode,
                    editingMessage: null,
                    replyingMessage: null,
                    conversation: conversation,
                    chatName: conversation.name,
                    groupMemberNames: const {},
                    isSending: false,
                    onCancelEditing: () {},
                    onCancelReply: () {},
                    onTypingChanged: (_) {},
                    onSendText: () async {},
                    onSendAttachment: ({
                      required file,
                      required fileName,
                      required fileType,
                      caption,
                      isHd = false,
                      bundleId,
                    }) async {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final iosHeader = tester.widget<IosLiquidGlassChatHeader>(
          find.byType(IosLiquidGlassChatHeader),
        );
        expect(iosHeader.themeChrome?.wallpaperType, 'preset_5');
        expect(iosHeader.themeChrome?.useDarkChrome, isTrue);
        expect(
          iosHeader.themeChrome?.bubbleColor.toARGB32(),
          const Color(0xFF7C3AED).toARGB32(),
        );

        final iosComposer = tester.widget<IosLiquidGlassComposerShell>(
          find.byType(IosLiquidGlassComposerShell),
        );
        expect(iosComposer.themeChrome?.wallpaperType, 'preset_5');
        expect(iosComposer.themeChrome?.useDarkChrome, isTrue);
        expect(
          iosComposer.themeChrome?.bubbleColor.toARGB32(),
          const Color(0xFF7C3AED).toARGB32(),
        );

        // Live-update bubble color to Rose and confirm both shells update immediately
        await AppPreferences.setChatBubbleColor(
          const Color(0xFFFF2D55),
          chatId: conversation.id,
        );
        await tester.pumpAndSettle();

        final updatedHeader = tester.widget<IosLiquidGlassChatHeader>(
          find.byType(IosLiquidGlassChatHeader),
        );
        final updatedComposer = tester.widget<IosLiquidGlassComposerShell>(
          find.byType(IosLiquidGlassComposerShell),
        );
        expect(
          updatedHeader.themeChrome?.bubbleColor.toARGB32(),
          const Color(0xFFFF2D55).toARGB32(),
        );
        expect(
          updatedComposer.themeChrome?.bubbleColor.toARGB32(),
          const Color(0xFFFF2D55).toARGB32(),
        );
      },
    );
  });
}
