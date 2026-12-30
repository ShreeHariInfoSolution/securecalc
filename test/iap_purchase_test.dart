import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/network/network_exceptions.dart';
import 'package:securecalc/src/features/subscription/domain/models/iap_product.dart';
import 'package:securecalc/src/features/subscription/domain/models/subscription_plan.dart';
import 'package:securecalc/src/features/subscription/domain/services/ad_manager_service.dart';
import 'package:securecalc/src/features/subscription/domain/services/iap_purchase_service.dart';
import 'package:securecalc/src/features/subscription/domain/services/subscription_service.dart';
import 'package:securecalc/src/features/subscription/presentation/pages/pro_paywall_sheet.dart';
import 'package:securecalc/src/features/subscription/presentation/widgets/plan_status_card.dart';

class _FakeStoreAdapter implements IapStoreAdapter {
  final StreamController<List<PurchaseDetails>> controller =
      StreamController<List<PurchaseDetails>>.broadcast();

  bool available = true;
  List<ProductDetails> productsToReturn = <ProductDetails>[];
  List<String> notFoundIds = <String>[];
  IAPError? queryError;
  bool buyResult = true;
  Object? buyException;
  PurchaseParam? lastPurchaseParam;
  final List<PurchaseDetails> completedPurchases = <PurchaseDetails>[];
  int restoreCalls = 0;
  String? lastRestoreUser;
  List<GooglePlayPurchaseDetails> existingAndroidSubs =
      <GooglePlayPurchaseDetails>[];

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => controller.stream;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<ProductDetailsResponse> queryProductDetails(
    Set<String> identifiers,
  ) async {
    return ProductDetailsResponse(
      productDetails: productsToReturn,
      notFoundIDs: notFoundIds,
      error: queryError,
    );
  }

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    lastPurchaseParam = purchaseParam;
    if (buyException != null) throw buyException!;
    return buyResult;
  }

  @override
  Future<void> completePurchase(PurchaseDetails purchase) async {
    completedPurchases.add(purchase);
  }

  @override
  Future<void> restorePurchases({String? applicationUserName}) async {
    restoreCalls++;
    lastRestoreUser = applicationUserName;
  }

  @override
  Future<List<GooglePlayPurchaseDetails>>
  queryExistingAndroidSubscriptions() async => existingAndroidSubs;

  @override
  Future<bool> showManageSubscriptionsSheet() async => false;

  void dispose() {
    controller.close();
  }
}

class _FakeBackendAdapter implements IapBackendAdapter {
  SubscriptionPlansResponse? plansResponse;
  SubscriptionPlan? verifyResponse;
  Object? verifyError;
  SubscriptionPlan? restoreResponse;
  Object? restoreError;
  SubscriptionPlan? statusResponse;
  int verifyCalls = 0;
  int restoreCalls = 0;
  int refreshCalls = 0;
  IapVerificationPayload? lastVerifyPayload;
  List<IapVerificationPayload>? lastRestorePayloads;
  SubscriptionPlan? appliedPlan;

  @override
  Future<SubscriptionPlansResponse?> getSubscriptionPlans() async =>
      plansResponse;

  @override
  Future<SubscriptionPlan> verifyPurchase(
    IapVerificationPayload payload,
  ) async {
    verifyCalls++;
    lastVerifyPayload = payload;
    if (verifyError != null) throw verifyError!;
    return verifyResponse ?? _proPlan();
  }

  @override
  Future<SubscriptionPlan?> restorePurchases(
    List<IapVerificationPayload> payloads,
  ) async {
    restoreCalls++;
    lastRestorePayloads = payloads;
    if (restoreError != null) throw restoreError!;
    return restoreResponse;
  }

  @override
  Future<SubscriptionPlan?> refreshStatus() async {
    refreshCalls++;
    return statusResponse;
  }

  @override
  void applyPlan(SubscriptionPlan plan, {int? userId}) {
    appliedPlan = plan;
    SubscriptionService.instance.resetForTesting(plan);
  }
}

SubscriptionPlan _proPlan({
  String productId = IapConfig.yearlyProductId,
  String platform = 'google',
  String status = 'active',
  bool autoRenew = true,
  bool isTrial = false,
  DateTime? expiresAt,
}) => SubscriptionPlan(
  subscription: 1,
  isPro: true,
  adsEnabled: false,
  subscriptionSource: platform == 'apple' ? 'apple_iap' : 'google_iap',
  subscriptionExpiresAt: expiresAt ?? DateTime(2027, 1, 15),
  activeSubscription: ActiveSubscription(
    platform: platform,
    productId: productId,
    status: status,
    autoRenewEnabled: autoRenew,
    isTrial: isTrial,
    expiresAt: expiresAt ?? DateTime(2027, 1, 15),
  ),
  callQuota: const CallQuota.unlimited(),
);

SubscriptionPlan _freePlan({int remainingSeconds = 600}) => SubscriptionPlan(
  subscription: 0,
  isPro: false,
  adsEnabled: true,
  subscriptionSource: 'free',
  callQuota: CallQuota(
    usedSeconds: 900 - remainingSeconds,
    limitSeconds: 900,
    remainingSeconds: remainingSeconds,
  ),
);

ProductDetails _simpleProduct({
  required String id,
  required String title,
  required String price,
  required double rawPrice,
  String currencyCode = 'INR',
  String currencySymbol = '₹',
}) => ProductDetails(
  id: id,
  title: title,
  description: '$title description',
  price: price,
  rawPrice: rawPrice,
  currencyCode: currencyCode,
  currencySymbol: currencySymbol,
);

GooglePlayProductDetails _googleSubProduct({
  required String productId,
  required String basePlanId,
  String? offerId,
  required List<PricingPhaseWrapper> phases,
}) {
  final wrapper = ProductDetailsWrapper(
    description: '$productId desc',
    name: productId,
    productId: productId,
    productType: ProductType.subs,
    title: productId,
    subscriptionOfferDetails: [
      SubscriptionOfferDetailsWrapper(
        basePlanId: basePlanId,
        offerId: offerId,
        offerTags: const <String>[],
        offerIdToken: 'token_${basePlanId}_${offerId ?? 'base'}',
        pricingPhases: phases,
      ),
    ],
  );
  return GooglePlayProductDetails.fromProductDetails(wrapper).first;
}

PurchaseDetails _fakePurchase({
  required String productId,
  required PurchaseStatus status,
  String purchaseId = 'tx_123',
  String token = 'tok_abc',
  bool pendingComplete = true,
  IAPError? error,
}) {
  final details = PurchaseDetails(
    purchaseID: purchaseId,
    productID: productId,
    verificationData: PurchaseVerificationData(
      localVerificationData: token,
      serverVerificationData: token,
      source: 'test',
    ),
    transactionDate: '1735000000000',
    status: status,
  );
  details.pendingCompletePurchase = pendingComplete;
  details.error = error;
  return details;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeStoreAdapter store;
  late _FakeBackendAdapter backend;
  late IapPurchaseService service;

  setUp(() {
    AppPreferences.isPresentingExternalOverlay = false;
    SubscriptionService.instance.resetForTesting(_freePlan());
    AdManagerService.instance.setPaywallVisible(false);
    store = _FakeStoreAdapter();
    backend = _FakeBackendAdapter();
    service = IapPurchaseService.forTesting(
      storeAdapter: store,
      backendAdapter: backend,
      platform: TargetPlatform.android,
    );
  });

  tearDown(() {
    service.disposeForTesting();
    store.dispose();
    AppPreferences.isPresentingExternalOverlay = false;
    AdManagerService.instance.setPaywallVisible(false);
  });

  group('Models & ApiException codes', () {
    test('parses active_subscription cleanly and preserves backward compat', () {
      final pro = SubscriptionPlan.fromJson(<String, dynamic>{
        'subscription': 1,
        'is_pro': true,
        'ads_enabled': false,
        'subscription_source': 'google_iap',
        'subscription_expires_at': '2027-02-01T00:00:00.000Z',
        'active_subscription': <String, dynamic>{
          'platform': 'google',
          'product_id': 'securecalc_pro_yearly',
          'status': 'canceled',
          'auto_renew_enabled': false,
          'is_trial': false,
          'expires_at': '2027-02-01T00:00:00.000Z',
        },
        'call_quota': <String, dynamic>{
          'used_seconds': 120,
          'limit_seconds': 900,
          'remaining_seconds': null,
        },
      });

      expect(pro.isStoreManaged, isTrue);
      expect(pro.sourceDisplayLabel, 'Google Play');
      expect(pro.activeSubscription?.isYearly, isTrue);
      expect(pro.activeSubscription?.isCanceled, isTrue);
      expect(pro.activeSubscription?.autoRenewEnabled, isFalse);

      final free = SubscriptionPlan.fromJson(<String, dynamic>{
        'subscription': 0,
        'is_pro': false,
        'ads_enabled': true,
        'active_subscription': null,
      });
      expect(free.activeSubscription, isNull);
      expect(free.isStoreManaged, isFalse);
    });

    test('ApiException identifies PRO_REQUIRED, 409 conflict, and pending', () {
      final proErr = ApiException(
        statusCode: 403,
        code: 'PRO_REQUIRED',
        message: 'Upgrade needed',
      );
      expect(proErr.isProRequired, isTrue);
      expect(proErr.isReceiptConflict, isFalse);

      final conflict = ApiException(
        statusCode: 409,
        code: 'RECEIPT_BELONGS_TO_OTHER_ACCOUNT',
        message: 'Already linked',
      );
      expect(conflict.isReceiptConflict, isTrue);

      final pending = ApiException(
        statusCode: 202,
        code: 'PURCHASE_PENDING',
        message: 'Pending',
      );
      expect(pending.isPurchasePending, isTrue);
    });

    test('accountTokenForUser generates valid deterministic UUID v5', () {
      final a1 = IapPurchaseService.accountTokenForUser(42);
      final a2 = IapPurchaseService.accountTokenForUser(42);
      final b = IapPurchaseService.accountTokenForUser(43);

      final uuidRegex = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      expect(a1, equals(a2));
      expect(a1, isNot(equals(b)));
      expect(uuidRegex.hasMatch(a1), isTrue);
    });
  });

  group('IapPurchaseService catalog & purchase lifecycle', () {
    test('loads catalog with Yearly sorted first and trial phase preserved', () async {
      store.productsToReturn = [
        _googleSubProduct(
          productId: IapConfig.monthlyProductId,
          basePlanId: IapConfig.monthlyBasePlanId,
          phases: const [
            PricingPhaseWrapper(
              billingCycleCount: 0,
              billingPeriod: 'P1M',
              formattedPrice: '₹299',
              priceAmountMicros: 299000000,
              priceCurrencyCode: 'INR',
              recurrenceMode: RecurrenceMode.infiniteRecurring,
            ),
          ],
        ),
        _googleSubProduct(
          productId: IapConfig.yearlyProductId,
          basePlanId: IapConfig.yearlyBasePlanId,
          offerId: 'free-trial-7d',
          phases: const [
            PricingPhaseWrapper(
              billingCycleCount: 1,
              billingPeriod: 'P7D',
              formattedPrice: 'Free',
              priceAmountMicros: 0,
              priceCurrencyCode: 'INR',
              recurrenceMode: RecurrenceMode.finiteRecurring,
            ),
            PricingPhaseWrapper(
              billingCycleCount: 0,
              billingPeriod: 'P1Y',
              formattedPrice: '₹1,999',
              priceAmountMicros: 1999000000,
              priceCurrencyCode: 'INR',
              recurrenceMode: RecurrenceMode.infiniteRecurring,
            ),
          ],
        ),
      ];

      await service.init(userId: 7);
      await Future<void>.delayed(Duration.zero);

      expect(service.state.products.length, 2);
      expect(service.state.products.first.isYearly, isTrue);
      expect(service.state.products.first.formattedPrice, '₹1,999');
      expect(service.state.products.first.rawPrice, 1999.0);
      expect(service.state.products.first.hasFreeTrial, isTrue);
      expect(service.state.products.first.introOfferText, contains('7 days free'));
    });

    test('purchased flow verifies with backend BEFORE completing purchase', () async {
      final prod = _simpleProduct(
        id: IapConfig.yearlyProductId,
        title: 'Pro Yearly',
        price: '₹1,999',
        rawPrice: 1999,
      );
      store.productsToReturn = [prod];
      backend.verifyResponse = _proPlan();

      await service.init(userId: 10);
      await Future<void>.delayed(Duration.zero);

      await service.purchasePlan(service.state.products.first);
      expect(AppPreferences.isPresentingExternalOverlay, isTrue);
      expect(
        store.lastPurchaseParam?.applicationUserName,
        IapPurchaseService.accountTokenForUser(10),
      );

      store.controller.add([
        _fakePurchase(
          productId: IapConfig.yearlyProductId,
          status: PurchaseStatus.purchased,
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(backend.verifyCalls, 1);
      expect(SubscriptionService.instance.isPro, isTrue);
      expect(store.completedPurchases.length, 1);
      expect(AppPreferences.isPresentingExternalOverlay, isFalse);
      expect(service.state.status, IapUiState.success);
    });

    test('network error keeps purchase unacknowledged and retries on resume', () async {
      store.productsToReturn = [
        _simpleProduct(
          id: IapConfig.monthlyProductId,
          title: 'Pro Monthly',
          price: '₹299',
          rawPrice: 299,
        ),
      ];
      backend.verifyError = Exception('No internet');

      await service.init(userId: 11);
      await Future<void>.delayed(Duration.zero);

      store.controller.add([
        _fakePurchase(
          productId: IapConfig.monthlyProductId,
          status: PurchaseStatus.purchased,
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(backend.verifyCalls, 1);
      expect(store.completedPurchases, isEmpty);
      expect(SubscriptionService.instance.isPro, isFalse);
      expect(service.state.status, IapUiState.error);

      // Now network recovers -> retry completes purchase cleanly.
      backend.verifyError = null;
      backend.verifyResponse = _proPlan(productId: IapConfig.monthlyProductId);
      service.onAppResumed();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(backend.verifyCalls, 2);
      expect(store.completedPurchases.length, 1);
      expect(SubscriptionService.instance.isPro, isTrue);
    });

    test('409 conflict displays account mismatch and completes stale entry', () async {
      backend.verifyError = ApiException(
        statusCode: 409,
        code: 'RECEIPT_BELONGS_TO_OTHER_ACCOUNT',
        message: 'Linked to another user',
      );
      await service.init(userId: 12);
      await Future<void>.delayed(Duration.zero);

      store.controller.add([
        _fakePurchase(
          productId: IapConfig.yearlyProductId,
          status: PurchaseStatus.purchased,
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(SubscriptionService.instance.isPro, isFalse);
      expect(store.completedPurchases.length, 1);
      expect(service.state.status, IapUiState.error);
      expect(service.state.message, contains('different account'));
    });

    test('pending status does not grant Pro or complete purchase', () async {
      await service.init(userId: 13);
      await Future<void>.delayed(Duration.zero);

      store.controller.add([
        _fakePurchase(
          productId: IapConfig.monthlyProductId,
          status: PurchaseStatus.pending,
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(SubscriptionService.instance.isPro, isFalse);
      expect(backend.verifyCalls, 0);
      expect(store.completedPurchases, isEmpty);
      expect(service.state.status, IapUiState.pending);
    });

    test('canceled purchase clears overlay guard silently', () async {
      store.productsToReturn = [
        _simpleProduct(
          id: IapConfig.monthlyProductId,
          title: 'Pro Monthly',
          price: '₹299',
          rawPrice: 299,
        ),
      ];
      await service.init(userId: 14);
      await Future<void>.delayed(Duration.zero);

      await service.purchasePlan(service.state.products.first);
      expect(AppPreferences.isPresentingExternalOverlay, isTrue);

      store.controller.add([
        _fakePurchase(
          productId: IapConfig.monthlyProductId,
          status: PurchaseStatus.canceled,
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(AppPreferences.isPresentingExternalOverlay, isFalse);
      expect(service.state.status, IapUiState.idle);
      expect(service.state.message, isNull);
    });

    test('restore timeout falls back to status check without hanging', () async {
      backend.statusResponse = _freePlan();
      await service.init(userId: 15);
      await Future<void>.delayed(Duration.zero);

      await service.restorePurchases();
      await Future<void>.delayed(const Duration(milliseconds: 350));

      expect(store.restoreCalls, 1);
      expect(backend.refreshCalls, 1);
      expect(service.state.status, IapUiState.idle);
      expect(service.state.message, contains('No active subscriptions'));
      expect(AppPreferences.isPresentingExternalOverlay, isFalse);
    });
  });

  group('Ad pause & Widgets', () {
    test('setPaywallVisible pauses ads flag without touching external overlay', () {
      expect(AppPreferences.isPresentingExternalOverlay, isFalse);
      AdManagerService.instance.setPaywallVisible(true);
      expect(AdManagerService.instance.isPaywallVisible, isTrue);
      expect(AppPreferences.isPresentingExternalOverlay, isFalse);
      AdManagerService.instance.setPaywallVisible(false);
      expect(AdManagerService.instance.isPaywallVisible, isFalse);
    });

    testWidgets('ProPaywallSheet renders Yearly default, benefits, and footer', (
      tester,
    ) async {
      store.productsToReturn = [
        _simpleProduct(
          id: IapConfig.monthlyProductId,
          title: 'Pro Monthly',
          price: '₹299',
          rawPrice: 299,
        ),
        _simpleProduct(
          id: IapConfig.yearlyProductId,
          title: 'Pro Yearly',
          price: '₹1,999',
          rawPrice: 1999,
        ),
      ];
      await service.init(userId: 21);
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProPaywallSheet(
              iapService: service,
              subscriptionService: SubscriptionService.instance,
              disableStealthGuardForTest: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Upgrade to Pro'), findsOneWidget);
      expect(find.text('Unlimited Voice & Video Calls'), findsOneWidget);
      expect(find.text('Ad-Free & Instant Calls'), findsOneWidget);
      expect(find.text('Create & Manage Groups'), findsOneWidget);
      expect(find.text('Yearly'), findsOneWidget);
      expect(find.text('Monthly'), findsOneWidget);
      expect(find.text('Restore Purchases'), findsOneWidget);
      expect(find.text('Terms of Use'), findsOneWidget);
      expect(find.text('Privacy Policy'), findsOneWidget);
      expect(find.text('Continue — ₹1,999/year'), findsOneWidget);
    });

    testWidgets('PlanStatusCard shows renewal info and Manage for active IAP Pro', (
      tester,
    ) async {
      SubscriptionService.instance.resetForTesting(
        _proPlan(platform: 'apple', expiresAt: DateTime(2027, 1, 15)),
      );
      var managedTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlanStatusCard(onManageTap: () => managedTapped = true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('SecureCalc Pro'), findsOneWidget);
      expect(find.textContaining('Yearly · Renews Jan 15, 2027'), findsOneWidget);
      expect(find.text('Manage Subscription'), findsOneWidget);

      await tester.tap(find.text('Manage Subscription'));
      expect(managedTapped, isTrue);
    });
  });
}
