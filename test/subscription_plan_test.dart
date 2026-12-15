import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/core/widgets/apple_liquid_glass_popup_menu.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';
import 'package:securecalc/src/features/chat/domain/services/call_service.dart';
import 'package:securecalc/src/features/subscription/domain/models/subscription_plan.dart';
import 'package:securecalc/src/features/subscription/domain/services/ad_manager_service.dart';
import 'package:securecalc/src/features/subscription/domain/services/subscription_service.dart';
import 'package:securecalc/src/features/subscription/presentation/widgets/call_limit_dialog.dart';
import 'package:securecalc/src/features/subscription/presentation/widgets/call_quota_countdown_pill.dart';
import 'package:securecalc/src/features/subscription/presentation/widgets/plan_status_card.dart';

void main() {
  const adsChannel = MethodChannel('plugins.flutter.io/google_mobile_ads');

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(adsChannel, (MethodCall call) async {
      return null;
    });
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(adsChannel, null);
  });

  setUp(() {
    SubscriptionService.instance.resetForTesting();
    CallService.instance.callRemainingSecondsNotifier.value = null;
    CallService.instance.isCalculatorVisibleNotifier.value = false;
    AdManagerService.instance.setVaultActive(
      isUnlocked: false,
      isDuressMode: false,
    );
  });

  group('SubscriptionPlan parsing', () {
    test('treats Pro remaining_seconds null as unlimited (never 0)', () {
      final plan = SubscriptionPlan.fromJson(<String, dynamic>{
        'subscription': 1,
        'is_pro': true,
        'ads_enabled': false,
        'subscription_source': 'default_pro',
        'call_quota': <String, dynamic>{
          'used_seconds': 0,
          'limit_seconds': 900,
          'remaining_seconds': null,
        },
        'ad_config': <String, dynamic>{
          'interstitial_message_threshold': 12,
          'interstitial_cooldown_seconds': 180,
          'banner_enabled': true,
        },
      });

      expect(plan.subscription, 1);
      expect(plan.isPro, isTrue);
      expect(plan.adsEnabled, isFalse);
      expect(plan.callQuota.isUnlimited, isTrue);
      expect(plan.callQuota.isExhausted, isFalse);
      expect(plan.callQuota.remainingSeconds, isNull);
    });

    test('parses Free plan quota and custom ad_config cleanly', () {
      final plan = SubscriptionPlan.fromJson(<String, dynamic>{
        'subscription': 0,
        'is_pro': false,
        'ads_enabled': true,
        'subscription_source': 'manual',
        'call_quota': <String, dynamic>{
          'used_seconds': 300,
          'limit_seconds': 900,
          'remaining_seconds': 600,
        },
        'ad_config': <String, dynamic>{
          'interstitial_message_threshold': 8,
          'interstitial_cooldown_seconds': 120,
          'banner_enabled': false,
        },
      });

      expect(plan.subscription, 0);
      expect(plan.isPro, isFalse);
      expect(plan.adsEnabled, isTrue);
      expect(plan.callQuota.usedSeconds, 300);
      expect(plan.callQuota.limitSeconds, 900);
      expect(plan.callQuota.remainingSeconds, 600);
      expect(plan.callQuota.isExhausted, isFalse);
      expect(plan.callQuota.remainingSummaryLabel, '10 min left of 15');
      expect(plan.adConfig.interstitialMessageThreshold, 8);
      expect(plan.adConfig.interstitialCooldownSeconds, 120);
      expect(plan.adConfig.bannerEnabled, isFalse);
    });

    test('subscription_updated preserves last ad_config when omitted', () {
      SubscriptionService.instance.applyFromJson(<String, dynamic>{
        'subscription': 0,
        'is_pro': false,
        'ads_enabled': true,
        'call_quota': <String, dynamic>{
          'used_seconds': 0,
          'limit_seconds': 900,
          'remaining_seconds': 900,
        },
        'ad_config': <String, dynamic>{
          'interstitial_message_threshold': 20,
          'interstitial_cooldown_seconds': 240,
          'banner_enabled': false,
        },
      });

      SubscriptionService.instance.applySocketUpdate(<String, dynamic>{
        'subscription': 0,
        'is_pro': false,
        'ads_enabled': true,
        'call_quota': <String, dynamic>{
          'used_seconds': 840,
          'limit_seconds': 900,
          'remaining_seconds': 60,
        },
      });

      final current = SubscriptionService.instance.current;
      expect(current.callQuota.remainingSeconds, 60);
      expect(current.adConfig.interstitialMessageThreshold, 20);
      expect(current.adConfig.interstitialCooldownSeconds, 240);
      expect(current.adConfig.bannerEnabled, isFalse);
    });

    test('UserModel parses embedded plan fields while keeping backward compatibility', () {
      final legacyUser = UserModel.fromJson(<String, dynamic>{
        'id': 7,
        'name': 'Legacy',
      });
      expect(legacyUser.plan, isNull);

      final userWithPlan = UserModel.fromJson(<String, dynamic>{
        'id': 8,
        'name': 'Free User',
        'subscription': 0,
        'is_pro': false,
        'ads_enabled': true,
        'call_quota': <String, dynamic>{
          'used_seconds': 900,
          'limit_seconds': 900,
          'remaining_seconds': 0,
        },
      });
      expect(userWithPlan.plan, isNotNull);
      expect(userWithPlan.plan!.isPro, isFalse);
      expect(userWithPlan.plan!.callQuota.isExhausted, isTrue);
    });
  });

  group('Subscription widgets', () {
    testWidgets('PlanStatusCard updates immediately when admin flips Free -> Pro', (
      tester,
    ) async {
      SubscriptionService.instance.applyFromJson(<String, dynamic>{
        'subscription': 0,
        'is_pro': false,
        'ads_enabled': true,
        'call_quota': <String, dynamic>{
          'used_seconds': 300,
          'limit_seconds': 900,
          'remaining_seconds': 600,
        },
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Padding(padding: EdgeInsets.all(16), child: PlanStatusCard())),
        ),
      );

      expect(find.text('Standard Plan'), findsOneWidget);
      expect(find.text('Free: 10 min left of 15'), findsOneWidget);

      SubscriptionService.instance.applySocketUpdate(<String, dynamic>{
        'subscription': 1,
        'is_pro': true,
        'ads_enabled': false,
        'call_quota': <String, dynamic>{
          'used_seconds': 300,
          'limit_seconds': 900,
          'remaining_seconds': null,
        },
      });
      await tester.pumpAndSettle();

      expect(find.text('SecureCalc Pro'), findsOneWidget);
      expect(find.text('Pro: unlimited calls, no ads'), findsOneWidget);
    });

    testWidgets('CallQuotaCountdownPill renders remaining time and hides on null', (
      tester,
    ) async {
      CallService.instance.callRemainingSecondsNotifier.value = 125;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CallQuotaCountdownPill(callService: CallService.instance),
          ),
        ),
      );

      expect(find.text('02:05 left'), findsOneWidget);

      CallService.instance.callRemainingSecondsNotifier.value = null;
      await tester.pumpAndSettle();

      expect(find.text('02:05 left'), findsNothing);
    });

    testWidgets('CallLimitDialog renders server message and OK button', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => CallLimitDialog.show(
                  context,
                  serverMessage: 'Your 15-minute free call limit has been reached.',
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Free Call Limit Reached'), findsOneWidget);
      expect(
        find.text('Your 15-minute free call limit has been reached.'),
        findsOneWidget,
      );
      expect(find.text('Pro upgrades coming soon'), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(find.text('Free Call Limit Reached'), findsNothing);
    });
  });

  group('Non-Pro restrictions, 15-min quota, and ad gating', () {
    test('recordCallUsageLocally deducts seconds and preserves quota on partial JSON', () {
      SubscriptionService.instance.applyFromJson(<String, dynamic>{
        'subscription': 0,
        'is_pro': false,
        'ads_enabled': true,
        'call_quota': <String, dynamic>{
          'used_seconds': 0,
          'limit_seconds': 900,
          'remaining_seconds': 900,
        },
      });

      SubscriptionService.instance.recordCallUsageLocally(120);
      expect(SubscriptionService.instance.remainingCallSeconds, 780);
      expect(SubscriptionService.instance.current.callQuota.usedSeconds, 120);

      // Partial status update omitting call_quota must retain local remaining seconds
      SubscriptionService.instance.applyFromJson(<String, dynamic>{
        'subscription': 0,
        'is_pro': false,
        'ads_enabled': true,
      });
      expect(SubscriptionService.instance.remainingCallSeconds, 780);
    });

    test('CallService ensureQuotaCountdownStarted starts 15-min timer for Free users', () {
      SubscriptionService.instance.applyFromJson(<String, dynamic>{
        'subscription': 0,
        'is_pro': false,
        'ads_enabled': true,
        'call_quota': <String, dynamic>{
          'used_seconds': 0,
          'limit_seconds': 900,
          'remaining_seconds': 900,
        },
      });

      CallService.instance.ensureQuotaCountdownStarted();
      expect(CallService.instance.callRemainingSecondsNotifier.value, 900);

      // Upgrading to Pro clears countdown immediately
      SubscriptionService.instance.applySocketUpdate(<String, dynamic>{
        'subscription': 1,
        'is_pro': true,
        'ads_enabled': false,
      });
      CallService.instance.ensureQuotaCountdownStarted();
      expect(CallService.instance.callRemainingSecondsNotifier.value, isNull);
    });

    test('AdManagerService activates periodic timer and banner gate only for Free Vault', () async {
      SubscriptionService.instance.applyFromJson(<String, dynamic>{
        'subscription': 0,
        'is_pro': false,
        'ads_enabled': true,
      });

      AdManagerService.instance.setVaultActive(
        isUnlocked: true,
        isDuressMode: false,
      );
      expect(AdManagerService.instance.adsAllowedNotifier.value, isTrue);
      expect(AdManagerService.instance.hasPeriodicTimerActive, isTrue);

      // Calculator hides ads and stops periodic timer
      CallService.instance.isCalculatorVisibleNotifier.value = true;
      expect(AdManagerService.instance.adsAllowedNotifier.value, isFalse);
      expect(AdManagerService.instance.hasPeriodicTimerActive, isFalse);
      expect(
        await AdManagerService.instance.showRewardedBeforeCall(),
        PreCallAdResult.proceed,
      );

      // Re-entering Vault in Duress mode keeps ads disabled
      CallService.instance.isCalculatorVisibleNotifier.value = false;
      AdManagerService.instance.setVaultActive(
        isUnlocked: true,
        isDuressMode: true,
      );
      expect(AdManagerService.instance.adsAllowedNotifier.value, isFalse);
      expect(AdManagerService.instance.hasPeriodicTimerActive, isFalse);
      expect(
        await AdManagerService.instance.showRewardedBeforeCall(),
        PreCallAdResult.proceed,
      );

      // Pro users never get ads or timers
      SubscriptionService.instance.applySocketUpdate(<String, dynamic>{
        'subscription': 1,
        'is_pro': true,
        'ads_enabled': false,
      });
      AdManagerService.instance.setVaultActive(
        isUnlocked: true,
        isDuressMode: false,
      );
      expect(AdManagerService.instance.adsAllowedNotifier.value, isFalse);
      expect(AdManagerService.instance.hasPeriodicTimerActive, isFalse);
      expect(await AdManagerService.instance.showInterstitialBeforeCall(), isFalse);
      expect(
        await AdManagerService.instance.showRewardedBeforeCall(),
        PreCallAdResult.proceed,
      );
    });

    testWidgets('Muted AppleGlassMenuItem looks light (0.42 opacity) and returns id on tap', (
      tester,
    ) async {
      String? picked;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    picked = await AppleLiquidGlassPopupMenu.show(
                      context: context,
                      items: const [
                        AppleGlassMenuItem(
                          id: 'new_chat',
                          title: 'New Chat',
                          sfSymbol: 'person.badge.plus',
                          icon: CupertinoIcons.person_badge_plus,
                        ),
                        AppleGlassMenuItem(
                          id: 'new_group',
                          title: 'New Group',
                          sfSymbol: 'person.2.fill',
                          icon: CupertinoIcons.person_2_fill,
                          isMuted: true,
                        ),
                      ],
                    );
                  },
                  child: const Text('Menu'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Menu'));
      await tester.pumpAndSettle();

      final newGroupText = find.text('New Group');
      expect(newGroupText, findsOneWidget);

      final opacityWidget = tester.widget<Opacity>(
        find.ancestor(of: newGroupText, matching: find.byType(Opacity)).first,
      );
      expect(opacityWidget.opacity, closeTo(0.42, 0.01));

      await tester.tap(newGroupText);
      await tester.pumpAndSettle();

      expect(picked, 'new_group');
    });
  });
}
