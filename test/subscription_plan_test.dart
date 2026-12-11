import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';
import 'package:securecalc/src/features/chat/domain/services/call_service.dart';
import 'package:securecalc/src/features/subscription/domain/models/subscription_plan.dart';
import 'package:securecalc/src/features/subscription/domain/services/subscription_service.dart';
import 'package:securecalc/src/features/subscription/presentation/widgets/call_limit_dialog.dart';
import 'package:securecalc/src/features/subscription/presentation/widgets/call_quota_countdown_pill.dart';
import 'package:securecalc/src/features/subscription/presentation/widgets/plan_status_card.dart';

void main() {
  setUp(() {
    SubscriptionService.instance.resetForTesting();
    CallService.instance.callRemainingSecondsNotifier.value = null;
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
}
