import 'package:in_app_purchase/in_app_purchase.dart';

/// Shared fallback configuration for In-App Purchases when `GET /subscription/plans`
/// is unreachable or not yet deployed.
class IapConfig {
  IapConfig._();

  static const String packageName = 'com.shis.securecalc';
  static const String monthlyProductId = 'securecalc_pro_monthly';
  static const String yearlyProductId = 'securecalc_pro_yearly';
  static const String monthlyBasePlanId = 'monthly-base';
  static const String yearlyBasePlanId = 'yearly-base';

  static const String fallbackTermsUrl = 'https://synqerp.com/calculatorchat/terms';
  static const String fallbackPrivacyUrl = 'https://synqerp.com/calculatorchat/privacy_policy';

  static const String androidManageSubscriptionsUrl = 'https://play.google.com/store/account/subscriptions?package=$packageName';
  static const String iosManageSubscriptionsUrl = 'https://apps.apple.com/account/subscriptions';

  /// Fixed UUID v5 namespace used to generate deterministic `appAccountToken` /
  /// `obfuscatedAccountId` values for StoreKit 2 & Google Play anti-fraud binding.
  static const String accountTokenNamespace =
      '6ba7b810-9dad-11d1-80b4-00c04fd430c8';

  static const List<SubscriptionCatalogPlan> fallbackPlans = [
    SubscriptionCatalogPlan(
      planCode: 'pro_yearly',
      name: 'Pro Yearly',
      billingPeriod: 'yearly',
      appleProductId: yearlyProductId,
      googleProductId: yearlyProductId,
      googleBasePlanId: yearlyBasePlanId,
      badgeText: 'BEST VALUE',
    ),
    SubscriptionCatalogPlan(
      planCode: 'pro_monthly',
      name: 'Pro Monthly',
      billingPeriod: 'monthly',
      appleProductId: monthlyProductId,
      googleProductId: monthlyProductId,
      googleBasePlanId: monthlyBasePlanId,
    ),
  ];
}

/// Catalog entry returned by `GET /api/subscription/plans`.
class SubscriptionCatalogPlan {
  final String planCode;
  final String name;
  final String billingPeriod; // 'monthly' | 'yearly'
  final String appleProductId;
  final String googleProductId;
  final String googleBasePlanId;
  final String? badgeText;

  const SubscriptionCatalogPlan({
    required this.planCode,
    required this.name,
    required this.billingPeriod,
    required this.appleProductId,
    required this.googleProductId,
    required this.googleBasePlanId,
    this.badgeText,
  });

  bool get isYearly => billingPeriod.toLowerCase() == 'yearly';
  bool get isMonthly => billingPeriod.toLowerCase() == 'monthly';

  String productIdForPlatform({required bool isIOS}) {
    final id = isIOS ? appleProductId : googleProductId;
    if (id.trim().isNotEmpty) return id.trim();
    return isYearly ? IapConfig.yearlyProductId : IapConfig.monthlyProductId;
  }

  factory SubscriptionCatalogPlan.fromJson(Map<String, dynamic> json) {
    final rawPeriod = (json['billing_period'] ?? json['billingPeriod'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final rawCode = (json['plan_code'] ?? json['planCode'] ?? '').toString();
    final billingPeriod = rawPeriod.isNotEmpty
        ? rawPeriod
        : (rawCode.toLowerCase().contains('year') ? 'yearly' : 'monthly');
    final rawBadge = (json['badge_text'] ?? json['badgeText'])?.toString().trim();

    return SubscriptionCatalogPlan(
      planCode: rawCode.isNotEmpty
          ? rawCode
          : (billingPeriod == 'yearly' ? 'pro_yearly' : 'pro_monthly'),
      name: (json['name'] ??
              (billingPeriod == 'yearly' ? 'Pro Yearly' : 'Pro Monthly'))
          .toString(),
      billingPeriod: billingPeriod,
      appleProductId: (json['apple_product_id'] ??
              json['appleProductId'] ??
              (billingPeriod == 'yearly'
                  ? IapConfig.yearlyProductId
                  : IapConfig.monthlyProductId))
          .toString(),
      googleProductId: (json['google_product_id'] ??
              json['googleProductId'] ??
              (billingPeriod == 'yearly'
                  ? IapConfig.yearlyProductId
                  : IapConfig.monthlyProductId))
          .toString(),
      googleBasePlanId: (json['google_base_plan_id'] ??
              json['googleBasePlanId'] ??
              (billingPeriod == 'yearly'
                  ? IapConfig.yearlyBasePlanId
                  : IapConfig.monthlyBasePlanId))
          .toString(),
      badgeText: (rawBadge != null && rawBadge.isNotEmpty && rawBadge != 'null')
          ? rawBadge
          : null,
    );
  }
}

/// Response wrapper for `GET /api/subscription/plans`.
class SubscriptionPlansResponse {
  final List<SubscriptionCatalogPlan> plans;
  final String termsUrl;
  final String privacyUrl;

  const SubscriptionPlansResponse({
    required this.plans,
    required this.termsUrl,
    required this.privacyUrl,
  });

  factory SubscriptionPlansResponse.fallback() =>
      const SubscriptionPlansResponse(
        plans: IapConfig.fallbackPlans,
        termsUrl: IapConfig.fallbackTermsUrl,
        privacyUrl: IapConfig.fallbackPrivacyUrl,
      );

  factory SubscriptionPlansResponse.fromJson(Map<String, dynamic> rawJson) {
    final json = rawJson['data'] is Map
        ? Map<String, dynamic>.from(rawJson['data'] as Map)
        : rawJson;

    final rawPlans = json['plans'];
    final plans = <SubscriptionCatalogPlan>[];
    if (rawPlans is List) {
      for (final item in rawPlans) {
        if (item is Map) {
          plans.add(
            SubscriptionCatalogPlan.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    String cleanUrl(dynamic v, String fallback) {
      final s = v?.toString().trim() ?? '';
      if (s.startsWith('https://') || s.startsWith('http://')) {
        return s;
      }
      return fallback;
    }

    return SubscriptionPlansResponse(
      plans: plans.isNotEmpty ? plans : IapConfig.fallbackPlans,
      termsUrl: cleanUrl(
        json['terms_url'] ?? json['termsUrl'],
        IapConfig.fallbackTermsUrl,
      ),
      privacyUrl: cleanUrl(
        json['privacy_url'] ?? json['privacyUrl'],
        IapConfig.fallbackPrivacyUrl,
      ),
    );
  }
}

/// Normalized cross-platform store subscription product combining backend
/// catalog metadata with native Google Play / StoreKit [ProductDetails].
class IapProduct {
  final String productId;
  final String title;
  final String description;
  final String formattedPrice;
  final String currencyCode;
  final String currencySymbol;
  final double rawPrice;
  final String billingPeriod; // 'monthly' | 'yearly'
  final String? badgeText;
  final String? introOfferText;
  final bool hasFreeTrial;
  final ProductDetails storeDetails;
  final String? androidOfferToken;
  final String? androidBasePlanId;

  const IapProduct({
    required this.productId,
    required this.title,
    required this.description,
    required this.formattedPrice,
    required this.currencyCode,
    required this.currencySymbol,
    required this.rawPrice,
    required this.billingPeriod,
    required this.storeDetails,
    this.badgeText,
    this.introOfferText,
    this.hasFreeTrial = false,
    this.androidOfferToken,
    this.androidBasePlanId,
  });

  bool get isYearly => billingPeriod.toLowerCase() == 'yearly';
  bool get isMonthly => billingPeriod.toLowerCase() == 'monthly';

  String get periodShortLabel => isYearly ? '/year' : '/month';
  String get periodUnitLabel => isYearly ? 'year' : 'month';

  /// Equivalent monthly price display for yearly plans (e.g. "₹166/mo").
  String? get equivalentMonthlyPriceLabel {
    if (!isYearly || rawPrice <= 0) return null;
    final monthly = rawPrice / 12.0;
    final symbol = currencySymbol.isNotEmpty ? currencySymbol : '$currencyCode ';
    final rounded = monthly >= 100
        ? monthly.round().toString()
        : monthly.toStringAsFixed(2);
    return '$symbol$rounded/mo';
  }
}

/// High-level state of the IAP purchase flow for reactive paywall rendering.
enum IapUiState {
  idle,
  loadingProducts,
  purchasing,
  verifying,
  restoring,
  pending,
  success,
  error,
}

/// Immutable UI snapshot published by `IapPurchaseService.stateNotifier`.
class IapState {
  final IapUiState status;
  final List<IapProduct> products;
  final String? activeProductId;
  final String? message;
  final bool storeAvailable;
  final String termsUrl;
  final String privacyUrl;
  final bool hasAttemptedLoad;

  const IapState({
    this.status = IapUiState.idle,
    this.products = const <IapProduct>[],
    this.activeProductId,
    this.message,
    this.storeAvailable = true,
    this.termsUrl = IapConfig.fallbackTermsUrl,
    this.privacyUrl = IapConfig.fallbackPrivacyUrl,
    this.hasAttemptedLoad = false,
  });

  bool get isBusy =>
      status == IapUiState.purchasing ||
      status == IapUiState.verifying ||
      status == IapUiState.restoring;

  IapState copyWith({
    IapUiState? status,
    List<IapProduct>? products,
    String? activeProductId,
    bool clearActiveProductId = false,
    String? message,
    bool clearMessage = false,
    bool? storeAvailable,
    String? termsUrl,
    String? privacyUrl,
    bool? hasAttemptedLoad,
  }) {
    return IapState(
      status: status ?? this.status,
      products: products ?? this.products,
      activeProductId: clearActiveProductId
          ? null
          : (activeProductId ?? this.activeProductId),
      message: clearMessage ? null : (message ?? this.message),
      storeAvailable: storeAvailable ?? this.storeAvailable,
      termsUrl: termsUrl ?? this.termsUrl,
      privacyUrl: privacyUrl ?? this.privacyUrl,
      hasAttemptedLoad: hasAttemptedLoad ?? this.hasAttemptedLoad,
    );
  }
}

/// Normalized purchase proof payload sent to `POST /subscription/verify`
/// or `POST /subscription/restore`.
class IapVerificationPayload {
  final String platform; // 'android' | 'ios'
  final String productId;
  final String? transactionId;
  final String? purchaseToken;
  final String? verificationData;
  final String? appAccountToken;

  const IapVerificationPayload({
    required this.platform,
    required this.productId,
    this.transactionId,
    this.purchaseToken,
    this.verificationData,
    this.appAccountToken,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
    'platform': platform,
    'product_id': productId,
    if (transactionId != null && transactionId!.isNotEmpty)
      'transaction_id': transactionId,
    if (purchaseToken != null && purchaseToken!.isNotEmpty)
      'purchase_token': purchaseToken,
    if (verificationData != null && verificationData!.isNotEmpty)
      'verification_data': verificationData,
    if (appAccountToken != null && appAccountToken!.isNotEmpty)
      'app_account_token': appAccountToken,
  };
}
