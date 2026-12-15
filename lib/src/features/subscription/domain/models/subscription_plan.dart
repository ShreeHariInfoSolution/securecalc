/// Represents a user's voice + video calling quota from the backend.
class CallQuota {
  final int usedSeconds;
  final int limitSeconds;

  /// Null means unlimited (Pro user or unlimited call). Never treat null as 0.
  final int? remainingSeconds;

  const CallQuota({
    required this.usedSeconds,
    required this.limitSeconds,
    required this.remainingSeconds,
  });

  const CallQuota.unlimited({this.usedSeconds = 0, this.limitSeconds = 900})
    : remainingSeconds = null;

  bool get isUnlimited => remainingSeconds == null;

  bool get isExhausted => remainingSeconds != null && remainingSeconds! <= 0;

  int get effectiveUsedSeconds =>
      isUnlimited ? 0 : usedSeconds.clamp(0, limitSeconds);

  double get usedFraction {
    if (isUnlimited || limitSeconds <= 0) return 0.0;
    return (effectiveUsedSeconds / limitSeconds).clamp(0.0, 1.0);
  }

  double get remainingFraction {
    if (isUnlimited || limitSeconds <= 0) return 1.0;
    return (remainingSeconds! / limitSeconds).clamp(0.0, 1.0);
  }

  String get remainingSummaryLabel {
    final rem = remainingSeconds;
    if (rem == null) return 'Unlimited';
    final totalMin = limitSeconds > 0 ? (limitSeconds / 60).round() : 15;
    if (rem <= 0) return '0 min left of $totalMin';
    if (rem < 60) return '${rem}s left of $totalMin min';
    final minsLeft = (rem / 60).ceil();
    return '$minsLeft min left of $totalMin';
  }

  static String formatDurationClock(int totalSeconds) {
    final clamped = totalSeconds < 0 ? 0 : totalSeconds;
    final hours = clamped ~/ 3600;
    final mins = (clamped % 3600) ~/ 60;
    final secs = clamped % 60;
    final mStr = mins.toString().padLeft(2, '0');
    final sStr = secs.toString().padLeft(2, '0');
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:$mStr:$sStr';
    }
    return '$mStr:$sStr';
  }

  CallQuota copyWith({
    int? usedSeconds,
    int? limitSeconds,
    int? remainingSeconds,
    bool clearRemainingSeconds = false,
  }) {
    return CallQuota(
      usedSeconds: usedSeconds ?? this.usedSeconds,
      limitSeconds: limitSeconds ?? this.limitSeconds,
      remainingSeconds: clearRemainingSeconds
          ? null
          : (remainingSeconds ?? this.remainingSeconds),
    );
  }

  factory CallQuota.fromJson(
    Map<String, dynamic> json, {
    required bool isPro,
  }) {
    int parseInt(dynamic v, int fallback) {
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '') ?? fallback;
    }

    final used = parseInt(
      json['used_seconds'] ?? json['usedSeconds'],
      0,
    ).clamp(0, 1 << 30);
    final limit = parseInt(
      json['limit_seconds'] ?? json['limitSeconds'],
      900,
    ).clamp(1, 1 << 30);

    final rawRem = json['remaining_seconds'] ?? json['remainingSeconds'];
    int? remaining;
    if (isPro && rawRem == null) {
      remaining = null;
    } else if (rawRem == null) {
      remaining = isPro ? null : (limit - used).clamp(0, limit);
    } else {
      remaining = parseInt(rawRem, 0).clamp(0, limit);
    }

    return CallQuota(
      usedSeconds: used,
      limitSeconds: limit,
      remainingSeconds: remaining,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'used_seconds': usedSeconds,
    'limit_seconds': limitSeconds,
    'remaining_seconds': remainingSeconds,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CallQuota &&
          runtimeType == other.runtimeType &&
          usedSeconds == other.usedSeconds &&
          limitSeconds == other.limitSeconds &&
          remainingSeconds == other.remainingSeconds;

  @override
  int get hashCode =>
      Object.hash(usedSeconds, limitSeconds, remainingSeconds);
}

/// Server-driven ad frequency configuration.
class AdConfig {
  final int interstitialMessageThreshold;
  final int interstitialCooldownSeconds;
  final bool bannerEnabled;

  const AdConfig({
    this.interstitialMessageThreshold = 12,
    this.interstitialCooldownSeconds = 180,
    this.bannerEnabled = true,
  });

  factory AdConfig.fromJson(Map<String, dynamic> json) {
    int parseInt(dynamic v, int fallback) {
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '') ?? fallback;
    }

    bool parseBool(dynamic v, bool fallback) {
      if (v is bool) return v;
      if (v == 1 || v == '1' || v == 'true') return true;
      if (v == 0 || v == '0' || v == 'false') return false;
      return fallback;
    }

    final threshold = parseInt(
      json['interstitial_message_threshold'] ??
          json['interstitialMessageThreshold'],
      12,
    ).clamp(1, 1000);

    final cooldown = parseInt(
      json['interstitial_cooldown_seconds'] ??
          json['interstitialCooldownSeconds'],
      180,
    ).clamp(0, 86400);

    final banner = parseBool(
      json['banner_enabled'] ?? json['bannerEnabled'],
      true,
    );

    return AdConfig(
      interstitialMessageThreshold: threshold,
      interstitialCooldownSeconds: cooldown,
      bannerEnabled: banner,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'interstitial_message_threshold': interstitialMessageThreshold,
    'interstitial_cooldown_seconds': interstitialCooldownSeconds,
    'banner_enabled': bannerEnabled,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AdConfig &&
          runtimeType == other.runtimeType &&
          interstitialMessageThreshold == other.interstitialMessageThreshold &&
          interstitialCooldownSeconds == other.interstitialCooldownSeconds &&
          bannerEnabled == other.bannerEnabled;

  @override
  int get hashCode => Object.hash(
    interstitialMessageThreshold,
    interstitialCooldownSeconds,
    bannerEnabled,
  );
}

/// Complete subscription & entitlement snapshot for the signed-in user.
class SubscriptionPlan {
  final int subscription; // 1 = Pro, 0 = Free
  final bool isPro;
  final bool adsEnabled;
  final String subscriptionSource;
  final DateTime? subscriptionExpiresAt;
  final CallQuota callQuota;
  final AdConfig adConfig;

  const SubscriptionPlan({
    required this.subscription,
    required this.isPro,
    required this.adsEnabled,
    this.subscriptionSource = 'default_pro',
    this.subscriptionExpiresAt,
    required this.callQuota,
    this.adConfig = const AdConfig(),
  });

  /// Safe fallback matching Phase 1 backend default (`subscription = 1`).
  factory SubscriptionPlan.proFallback() => const SubscriptionPlan(
    subscription: 1,
    isPro: true,
    adsEnabled: false,
    subscriptionSource: 'default_pro',
    subscriptionExpiresAt: null,
    callQuota: CallQuota.unlimited(),
    adConfig: AdConfig(),
  );

  bool get isFree => !isPro;

  static bool containsPlanFields(Map<String, dynamic> json) {
    return json.containsKey('subscription') ||
        json.containsKey('is_pro') ||
        json.containsKey('isPro') ||
        json.containsKey('ads_enabled') ||
        json.containsKey('adsEnabled') ||
        json.containsKey('call_quota') ||
        json.containsKey('callQuota');
  }

  SubscriptionPlan copyWith({
    int? subscription,
    bool? isPro,
    bool? adsEnabled,
    String? subscriptionSource,
    DateTime? subscriptionExpiresAt,
    CallQuota? callQuota,
    AdConfig? adConfig,
  }) {
    return SubscriptionPlan(
      subscription: subscription ?? this.subscription,
      isPro: isPro ?? this.isPro,
      adsEnabled: adsEnabled ?? this.adsEnabled,
      subscriptionSource: subscriptionSource ?? this.subscriptionSource,
      subscriptionExpiresAt:
          subscriptionExpiresAt ?? this.subscriptionExpiresAt,
      callQuota: callQuota ?? this.callQuota,
      adConfig: adConfig ?? this.adConfig,
    );
  }

  factory SubscriptionPlan.fromJson(
    Map<String, dynamic> rawJson, {
    AdConfig? fallbackAdConfig,
    String? fallbackSource,
    CallQuota? fallbackFreeQuota,
  }) {
    final json = rawJson['data'] is Map<String, dynamic> &&
            !rawJson.containsKey('subscription') &&
            !rawJson.containsKey('is_pro')
        ? Map<String, dynamic>.from(rawJson['data'] as Map)
        : rawJson;

    bool? parseBoolNullable(dynamic v) {
      if (v == null) return null;
      if (v is bool) return v;
      if (v == 1 || v == '1' || v.toString().toLowerCase() == 'true') {
        return true;
      }
      if (v == 0 || v == '0' || v.toString().toLowerCase() == 'false') {
        return false;
      }
      return null;
    }

    int? parseIntNullable(dynamic v) {
      if (v == null) return null;
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is bool) return v ? 1 : 0;
      return int.tryParse(v.toString());
    }

    final rawSub = parseIntNullable(json['subscription']);
    final rawIsPro = parseBoolNullable(json['is_pro'] ?? json['isPro']);

    final bool isPro = rawIsPro ?? (rawSub != null ? rawSub == 1 : true);
    final int subscription = rawSub ?? (isPro ? 1 : 0);

    final rawAds = parseBoolNullable(json['ads_enabled'] ?? json['adsEnabled']);
    final bool adsEnabled = isPro ? false : (rawAds ?? true);

    final source =
        (json['subscription_source'] ?? json['subscriptionSource'])?.toString();

    DateTime? expiresAt;
    final rawExp =
        json['subscription_expires_at'] ?? json['subscriptionExpiresAt'];
    if (rawExp != null && rawExp.toString().isNotEmpty && rawExp != 'null') {
      expiresAt = DateTime.tryParse(rawExp.toString());
    }

    final rawQuota = json['call_quota'] ?? json['callQuota'];
    final CallQuota quota = rawQuota is Map
        ? CallQuota.fromJson(
            Map<String, dynamic>.from(rawQuota),
            isPro: isPro,
          )
        : (isPro
              ? const CallQuota.unlimited()
              : (fallbackFreeQuota != null && !fallbackFreeQuota.isUnlimited
                    ? fallbackFreeQuota
                    : const CallQuota(
                        usedSeconds: 0,
                        limitSeconds: 900,
                        remainingSeconds: 900,
                      )));

    final rawAdCfg = json['ad_config'] ?? json['adConfig'];
    final AdConfig adConfig = rawAdCfg is Map
        ? AdConfig.fromJson(Map<String, dynamic>.from(rawAdCfg))
        : (fallbackAdConfig ?? const AdConfig());

    return SubscriptionPlan(
      subscription: subscription,
      isPro: isPro,
      adsEnabled: adsEnabled,
      subscriptionSource: (source != null && source.isNotEmpty && source != 'null')
          ? source
          : (fallbackSource ?? (isPro ? 'default_pro' : 'manual')),
      subscriptionExpiresAt: expiresAt,
      callQuota: quota,
      adConfig: adConfig,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'subscription': subscription,
    'is_pro': isPro,
    'ads_enabled': adsEnabled,
    'subscription_source': subscriptionSource,
    'subscription_expires_at': subscriptionExpiresAt?.toIso8601String(),
    'call_quota': callQuota.toJson(),
    'ad_config': adConfig.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SubscriptionPlan &&
          runtimeType == other.runtimeType &&
          subscription == other.subscription &&
          isPro == other.isPro &&
          adsEnabled == other.adsEnabled &&
          subscriptionSource == other.subscriptionSource &&
          subscriptionExpiresAt == other.subscriptionExpiresAt &&
          callQuota == other.callQuota &&
          adConfig == other.adConfig;

  @override
  int get hashCode => Object.hash(
    subscription,
    isPro,
    adsEnabled,
    subscriptionSource,
    subscriptionExpiresAt,
    callQuota,
    adConfig,
  );
}
