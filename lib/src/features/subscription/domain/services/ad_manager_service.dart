import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../chat/domain/services/call_service.dart';
import '../models/subscription_plan.dart';
import 'subscription_service.dart';

/// Manages AdMob initialization, banner unit IDs, pre-call rewarded/interstitial
/// ads, and periodic interstitial pacing for Free (`subscription == 0`) users only.
///
/// Hard rules enforced here:
/// - Never initialize MobileAds for Pro users (`subscription == 1`).
/// - Never initialize or show ads on Calculator, Duress, or Call screens.
/// - Never pass chat text, contact names, or identifiers to AdRequest.
/// - Dispose loaded ads the instant `isPro` flips true.
enum PreCallAdResult {
  /// User is Pro, ads are disabled, user completed the ad & earned the reward,
  /// or no ad was available so calling should not be blocked.
  proceed,

  /// A rewarded ad was shown and dismissed before the user earned the reward.
  rewardNotEarned,
}

class AdManagerService {
  AdManagerService._();

  static final AdManagerService instance = AdManagerService._();

  // Debug builds use Google's official test ad units to avoid invalid-traffic
  // policy issues; release/profile builds use the configured AdMob unit IDs.
  static String get bannerAdUnitId {
    if (kIsWeb) return '';
    if (kDebugMode) {
      return Platform.isIOS
          ? 'ca-app-pub-3940256099942544/2934735716'
          : 'ca-app-pub-3940256099942544/6300978111';
    }
    return Platform.isIOS
        ? 'ca-app-pub-8370441946348769/5340214632'
        : 'ca-app-pub-8370441946348769/8510524648';
  }

  static String get interstitialAdUnitId {
    if (kIsWeb) return '';
    if (kDebugMode) {
      return Platform.isIOS
          ? 'ca-app-pub-3940256099942544/4411468910'
          : 'ca-app-pub-3940256099942544/1033173712';
    }
    return Platform.isIOS
        ? 'ca-app-pub-8370441946348769/8972337889'
        : 'ca-app-pub-8370441946348769/3840651898';
  }

  static String get rewardedAdUnitId {
    if (kIsWeb) return '';
    if (kDebugMode) {
      return Platform.isIOS
          ? 'ca-app-pub-3940256099942544/1712485313'
          : 'ca-app-pub-3940256099942544/5224354917';
    }
    return Platform.isIOS
        ? 'ca-app-pub-8370441946348769/6103850554'
        : 'ca-app-pub-8370441946348769/3762337258';
  }

  /// Contextless ad request so E2E chat data never touches the Ad SDK.
  static const AdRequest contextlessRequest = AdRequest();

  final ValueNotifier<bool> adsAllowedNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isBannerVisibleNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<double> topBannerHeightNotifier = ValueNotifier<double>(0.0);

  bool _initialized = false;
  Future<bool>? _initFuture;
  bool _isVaultActive = false;
  bool _isDuressMode = false;
  bool _isPaywallVisible = false;
  bool _listenersBound = false;

  @visibleForTesting
  bool get isPaywallVisible => _isPaywallVisible;

  /// Pauses interstitial presentation while the Pro paywall sheet is open
  /// without setting `AppPreferences.isPresentingExternalOverlay` (so
  /// backgrounding from the paywall still locks back to `CalculatorPage`).
  void setPaywallVisible(bool visible) {
    if (_isPaywallVisible == visible) return;
    _isPaywallVisible = visible;
    if (visible) {
      _cancelPeriodicTimer();
    } else {
      _reschedulePeriodicTimer();
    }
  }

  InterstitialAd? _interstitialAd;
  bool _isLoadingInterstitial = false;
  Completer<InterstitialAd?>? _interstitialLoadCompleter;
  bool _isShowingInterstitial = false;

  RewardedAd? _rewardedAd;
  bool _isLoadingRewarded = false;
  Completer<RewardedAd?>? _rewardedLoadCompleter;
  bool _isShowingRewarded = false;

  int _sentMessagesInSession = 0;
  DateTime? _lastInterstitialShownAt;
  Timer? _periodicInterstitialTimer;

  @visibleForTesting
  DateTime? get lastInterstitialShownAt => _lastInterstitialShownAt;

  @visibleForTesting
  bool get hasPeriodicTimerActive => _periodicInterstitialTimer?.isActive ?? false;

  void setTopBannerHeight(double height) {
    final normalized = height <= 0 ? 0.0 : height;
    if ((topBannerHeightNotifier.value - normalized).abs() > 0.2) {
      topBannerHeightNotifier.value = normalized;
    }
  }

  void _ensureListenersBound() {
    if (_listenersBound) return;
    _listenersBound = true;
    _planSub = SubscriptionService.instance.stream.listen((plan) {
      _syncState(plan);
    });
    CallService.instance.addListener(_onCallStateChanged);
    CallService.instance.isCalculatorVisibleNotifier.addListener(
      _onVisibilityChanged,
    );
  }

  StreamSubscription<SubscriptionPlan>? _planSub;

  void _onCallStateChanged() {
    _updateAdsAllowedFlag();
    _reschedulePeriodicTimer();
  }

  void _onVisibilityChanged() {
    if (CallService.instance.isCalculatorVisibleNotifier.value) {
      _isVaultActive = false;
    }
    _updateAdsAllowedFlag();
    _reschedulePeriodicTimer();
  }

  /// Called when entering or leaving the unlocked Vault.
  void setVaultActive({required bool isUnlocked, required bool isDuressMode}) {
    _ensureListenersBound();
    _isVaultActive = isUnlocked;
    _isDuressMode = isDuressMode;
    if (!isUnlocked || isDuressMode) {
      _cancelPeriodicTimer();
      _disposeLoadedAds();
    }
    _syncState(SubscriptionService.instance.current);
  }

  void _syncState(SubscriptionPlan plan) {
    final canRunAds =
        _isVaultActive &&
        !_isDuressMode &&
        !plan.isPro &&
        plan.adsEnabled;

    if (!canRunAds) {
      _cancelPeriodicTimer();
      _disposeLoadedAds();
      _updateAdsAllowedFlag();
      return;
    }

    _updateAdsAllowedFlag();
    _reschedulePeriodicTimer();
    unawaited(_initSdkAndPreloadIfNeeded());
  }

  void _updateAdsAllowedFlag() {
    final plan = SubscriptionService.instance.current;
    final calcVisible = CallService.instance.isCalculatorVisibleNotifier.value;
    final callIdle = CallService.instance.state == CallState.idle;
    final allowed =
        _isVaultActive &&
        !_isDuressMode &&
        !plan.isPro &&
        plan.adsEnabled &&
        !calcVisible &&
        callIdle;
    debugPrint(
      '[ADS] Gate check -> allowed=$allowed '
      '(vault=$_isVaultActive, duress=$_isDuressMode, isPro=${plan.isPro}, '
      'adsEnabled=${plan.adsEnabled}, calcVisible=$calcVisible, callIdle=$callIdle)',
    );
    if (adsAllowedNotifier.value != allowed) {
      adsAllowedNotifier.value = allowed;
    }
    if (!allowed) {
      isBannerVisibleNotifier.value = false;
      setTopBannerHeight(0.0);
    }
  }

  bool get _canPresentAdsNow {
    final plan = SubscriptionService.instance.current;
    return !plan.isPro &&
        plan.adsEnabled &&
        _isVaultActive &&
        !_isDuressMode &&
        !_isPaywallVisible &&
        !CallService.instance.isCalculatorVisibleNotifier.value &&
        CallService.instance.state == CallState.idle &&
        !_isShowingInterstitial &&
        !_isShowingRewarded;
  }

  int _effectivePeriodicSeconds(SubscriptionPlan plan) {
    final raw = plan.adConfig.interstitialCooldownSeconds;
    if (raw <= 0) return 180;
    return raw.clamp(60, 86400);
  }

  void _cancelPeriodicTimer() {
    _periodicInterstitialTimer?.cancel();
    _periodicInterstitialTimer = null;
  }

  void _reschedulePeriodicTimer() {
    _cancelPeriodicTimer();
    final plan = SubscriptionService.instance.current;
    if (!_isVaultActive ||
        _isDuressMode ||
        _isPaywallVisible ||
        plan.isPro ||
        !plan.adsEnabled ||
        CallService.instance.isCalculatorVisibleNotifier.value ||
        CallService.instance.state != CallState.idle) {
      return;
    }

    final intervalSec = _effectivePeriodicSeconds(plan);
    var delaySec = intervalSec;
    if (_lastInterstitialShownAt != null) {
      final elapsed =
          DateTime.now().difference(_lastInterstitialShownAt!).inSeconds;
      delaySec = (intervalSec - elapsed).clamp(15, intervalSec);
    }

    _periodicInterstitialTimer = Timer(Duration(seconds: delaySec), () {
      _periodicInterstitialTimer = null;
      unawaited(_onPeriodicTimerFired());
    });
  }

  Future<void> _onPeriodicTimerFired() async {
    if (!_canPresentAdsNow) {
      _reschedulePeriodicTimer();
      return;
    }
    if (AppPreferences.isPresentingExternalOverlay ||
        AppPreferences.isPickerActive) {
      _scheduleShortPeriodicRetry();
      return;
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      _scheduleShortPeriodicRetry();
      return;
    }

    final ad = _interstitialAd;
    if (ad == null) {
      _preloadInterstitialIfNeeded();
      _scheduleShortPeriodicRetry();
      return;
    }

    _interstitialAd = null;
    await _presentInterstitialAd(ad, resetMessageCount: true);
    _reschedulePeriodicTimer();
  }

  void _scheduleShortPeriodicRetry() {
    _cancelPeriodicTimer();
    final plan = SubscriptionService.instance.current;
    if (!_isVaultActive || _isDuressMode || plan.isPro || !plan.adsEnabled) {
      return;
    }
    _periodicInterstitialTimer = Timer(const Duration(seconds: 30), () {
      _periodicInterstitialTimer = null;
      unawaited(_onPeriodicTimerFired());
    });
  }

  /// Ensures `MobileAds` is initialized (only for Free users in Vault).
  Future<bool> ensureSdkInitialized() async {
    if (kIsWeb) return false;
    if (!SubscriptionService.instance.adsEnabled ||
        !_isVaultActive ||
        _isDuressMode) {
      return false;
    }
    if (_initialized) return true;
    final existing = _initFuture;
    if (existing != null) return existing;

    final future = () async {
      try {
        await MobileAds.instance.initialize();
        _initialized = true;
        debugPrint('[ADS] MobileAds initialized for Free user inside Vault.');
        return true;
      } catch (e) {
        debugPrint('[ADS] MobileAds init failed (non-fatal): $e');
        return false;
      } finally {
        _initFuture = null;
      }
    }();
    _initFuture = future;
    return future;
  }

  Future<void> _initSdkAndPreloadIfNeeded() async {
    final ready = await ensureSdkInitialized();
    if (ready &&
        SubscriptionService.instance.adsEnabled &&
        _isVaultActive &&
        !_isDuressMode) {
      _preloadInterstitialIfNeeded();
      _preloadRewardedIfNeeded();
    }
  }

  void _preloadInterstitialIfNeeded() {
    if (kIsWeb ||
        !_initialized ||
        _isLoadingInterstitial ||
        _interstitialAd != null ||
        !SubscriptionService.instance.adsEnabled ||
        !_isVaultActive ||
        _isDuressMode ||
        interstitialAdUnitId.isEmpty) {
      return;
    }

    _isLoadingInterstitial = true;
    final completer = Completer<InterstitialAd?>();
    _interstitialLoadCompleter = completer;

    InterstitialAd.load(
      adUnitId: interstitialAdUnitId,
      request: contextlessRequest,
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _isLoadingInterstitial = false;
          if (_interstitialLoadCompleter == completer) {
            _interstitialLoadCompleter = null;
          }
          // Pro status or Vault state might have changed while ad was loading.
          if (!SubscriptionService.instance.adsEnabled ||
              !_isVaultActive ||
              _isDuressMode) {
            ad.dispose();
            if (!completer.isCompleted) completer.complete(null);
            return;
          }
          _interstitialAd = ad;
          debugPrint('[ADS] Interstitial preloaded.');
          if (!completer.isCompleted) completer.complete(ad);
        },
        onAdFailedToLoad: (error) {
          _isLoadingInterstitial = false;
          if (_interstitialLoadCompleter == completer) {
            _interstitialLoadCompleter = null;
          }
          _interstitialAd = null;
          debugPrint('[ADS] Interstitial failed to load (ignored): $error');
          if (!completer.isCompleted) completer.complete(null);
        },
      ),
    );
  }

  Future<InterstitialAd?> _acquireInterstitialWithTimeout(Duration timeout) async {
    final existing = _interstitialAd;
    if (existing != null) {
      _interstitialAd = null;
      return existing;
    }

    if (!_isLoadingInterstitial) {
      _preloadInterstitialIfNeeded();
    }

    final inFlight = _interstitialLoadCompleter;
    if (inFlight == null) return null;

    try {
      await inFlight.future.timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    }

    final loaded = _interstitialAd;
    if (loaded != null) {
      _interstitialAd = null;
      return loaded;
    }
    return null;
  }

  Future<bool> _presentInterstitialAd(
    InterstitialAd ad, {
    required bool resetMessageCount,
  }) async {
    FocusManager.instance.primaryFocus?.unfocus();
    _isShowingInterstitial = true;
    AppPreferences.isPresentingExternalOverlay = true;

    final completer = Completer<bool>();
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (_) {
        if (resetMessageCount) {
          _sentMessagesInSession = 0;
        }
        _lastInterstitialShownAt = DateTime.now();
      },
      onAdDismissedFullScreenContent: (dismissedAd) {
        dismissedAd.dispose();
        _isShowingInterstitial = false;
        AppPreferences.isPresentingExternalOverlay = false;
        _preloadInterstitialIfNeeded();
        _reschedulePeriodicTimer();
        if (!completer.isCompleted) completer.complete(true);
      },
      onAdFailedToShowFullScreenContent: (failedAd, error) {
        debugPrint('[ADS] Interstitial failed to show: $error');
        failedAd.dispose();
        _isShowingInterstitial = false;
        AppPreferences.isPresentingExternalOverlay = false;
        _preloadInterstitialIfNeeded();
        if (!completer.isCompleted) completer.complete(false);
      },
    );

    try {
      await ad.show();
    } catch (e) {
      debugPrint('[ADS] Interstitial show threw: $e');
      ad.dispose();
      _isShowingInterstitial = false;
      AppPreferences.isPresentingExternalOverlay = false;
      if (!completer.isCompleted) completer.complete(false);
    }

    return completer.future;
  }

  /// Counts a message sent by the user during the current Vault session.
  void recordMessageSent() {
    if (!SubscriptionService.instance.adsEnabled ||
        !_isVaultActive ||
        _isDuressMode) {
      return;
    }
    _sentMessagesInSession++;
    _preloadInterstitialIfNeeded();
  }

  void _preloadRewardedIfNeeded() {
    if (kIsWeb ||
        !_initialized ||
        _isLoadingRewarded ||
        _rewardedAd != null ||
        !SubscriptionService.instance.adsEnabled ||
        !_isVaultActive ||
        _isDuressMode ||
        rewardedAdUnitId.isEmpty) {
      return;
    }

    _isLoadingRewarded = true;
    final completer = Completer<RewardedAd?>();
    _rewardedLoadCompleter = completer;

    RewardedAd.load(
      adUnitId: rewardedAdUnitId,
      request: contextlessRequest,
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) {
          _isLoadingRewarded = false;
          if (_rewardedLoadCompleter == completer) {
            _rewardedLoadCompleter = null;
          }
          // Pro status or Vault state might have changed while ad was loading.
          if (!SubscriptionService.instance.adsEnabled ||
              !_isVaultActive ||
              _isDuressMode) {
            ad.dispose();
            if (!completer.isCompleted) completer.complete(null);
            return;
          }
          _rewardedAd = ad;
          debugPrint('[ADS] Rewarded ad preloaded.');
          if (!completer.isCompleted) completer.complete(ad);
        },
        onAdFailedToLoad: (error) {
          _isLoadingRewarded = false;
          if (_rewardedLoadCompleter == completer) {
            _rewardedLoadCompleter = null;
          }
          _rewardedAd = null;
          debugPrint('[ADS] Rewarded ad failed to load (ignored): $error');
          if (!completer.isCompleted) completer.complete(null);
        },
      ),
    );
  }

  Future<RewardedAd?> _acquireRewardedWithTimeout(Duration timeout) async {
    final existing = _rewardedAd;
    if (existing != null) {
      _rewardedAd = null;
      return existing;
    }

    if (!_isLoadingRewarded) {
      _preloadRewardedIfNeeded();
    }

    final inFlight = _rewardedLoadCompleter;
    if (inFlight == null) return null;

    try {
      await inFlight.future.timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    }

    final loaded = _rewardedAd;
    if (loaded != null) {
      _rewardedAd = null;
      return loaded;
    }
    return null;
  }

  Future<PreCallAdResult> _presentRewardedAd(RewardedAd ad) async {
    FocusManager.instance.primaryFocus?.unfocus();
    _isShowingRewarded = true;
    AppPreferences.isPresentingExternalOverlay = true;

    var earnedReward = false;
    final completer = Completer<PreCallAdResult>();

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (_) {
        _lastInterstitialShownAt = DateTime.now();
      },
      onAdDismissedFullScreenContent: (dismissedAd) async {
        // Brief yield so any concurrent onUserEarnedReward callback settles
        // before evaluating earnedReward.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        dismissedAd.dispose();
        _isShowingRewarded = false;
        AppPreferences.isPresentingExternalOverlay = false;
        _preloadRewardedIfNeeded();
        _reschedulePeriodicTimer();
        if (!completer.isCompleted) {
          completer.complete(
            earnedReward
                ? PreCallAdResult.proceed
                : PreCallAdResult.rewardNotEarned,
          );
        }
      },
      onAdFailedToShowFullScreenContent: (failedAd, error) {
        debugPrint('[ADS] Rewarded ad failed to show: $error');
        failedAd.dispose();
        _isShowingRewarded = false;
        AppPreferences.isPresentingExternalOverlay = false;
        _preloadRewardedIfNeeded();
        if (!completer.isCompleted) {
          completer.complete(PreCallAdResult.proceed);
        }
      },
    );

    try {
      await ad.show(
        onUserEarnedReward: (adWithoutView, reward) {
          earnedReward = true;
          debugPrint(
            '[ADS] Rewarded ad completed: amount=${reward.amount}, type=${reward.type}',
          );
        },
      );
    } catch (e) {
      debugPrint('[ADS] Rewarded ad show threw: $e');
      ad.dispose();
      _isShowingRewarded = false;
      AppPreferences.isPresentingExternalOverlay = false;
      if (!completer.isCompleted) {
        completer.complete(PreCallAdResult.proceed);
      }
    }

    return completer.future;
  }

  /// Shows a full-screen rewarded ad (Android & iOS) before initiating a voice or
  /// video call for Free (non-Pro) users, waiting until the ad completes so the
  /// call starts once the user earns the reward.
  ///
  /// - Returns [PreCallAdResult.rewardNotEarned] if a rewarded ad was shown and
  ///   dismissed early before the reward was earned.
  /// - Falls back to [showInterstitialBeforeCall] on platforms without a
  ///   rewarded ad unit configured.
  /// - Returns [PreCallAdResult.proceed] immediately for Pro users, in
  ///   Duress/Calculator mode, when already in a call, or when no ad can be
  ///   loaded within [loadTimeout] so calls are never permanently blocked.
  Future<PreCallAdResult> showRewardedBeforeCall({
    Duration loadTimeout = const Duration(milliseconds: 3500),
  }) async {
    if (!_canPresentAdsNow) return PreCallAdResult.proceed;
    if (kIsWeb) return PreCallAdResult.proceed;

    if (rewardedAdUnitId.isEmpty) {
      await showInterstitialBeforeCall();
      return PreCallAdResult.proceed;
    }

    final ready = await ensureSdkInitialized();
    if (!ready || !_canPresentAdsNow) return PreCallAdResult.proceed;

    final ad = await _acquireRewardedWithTimeout(loadTimeout);
    if (ad == null) {
      _preloadRewardedIfNeeded();
      return PreCallAdResult.proceed;
    }

    if (!_canPresentAdsNow) {
      ad.dispose();
      return PreCallAdResult.proceed;
    }

    return _presentRewardedAd(ad);
  }

  /// Shows a full-screen interstitial ad before initiating a voice or video
  /// call for non-Pro users, waiting until the ad closes before returning so the
  /// call starts immediately after the ad completes.
  ///
  /// Gracefully returns right away if the user is Pro, in Duress/Calculator,
  /// already in a call, or if no ad can be loaded within a short timeout so
  /// calls are never permanently blocked.
  Future<bool> showInterstitialBeforeCall({
    Duration loadTimeout = const Duration(milliseconds: 2500),
  }) async {
    if (!_canPresentAdsNow) return false;
    if (kIsWeb || interstitialAdUnitId.isEmpty) return false;

    final ready = await ensureSdkInitialized();
    if (!ready || !_canPresentAdsNow) return false;

    final ad = await _acquireInterstitialWithTimeout(loadTimeout);
    if (ad == null) {
      _preloadInterstitialIfNeeded();
      return false;
    }

    if (!_canPresentAdsNow) {
      ad.dispose();
      return false;
    }

    return _presentInterstitialAd(ad, resetMessageCount: false);
  }

  /// Attempts to show an interstitial at a natural break (e.g. exiting a chat),
  /// respecting `ad_config.interstitial_message_threshold` and
  /// `ad_config.interstitial_cooldown_seconds`.
  Future<bool> maybeShowInterstitialOnBreak() async {
    if (!_canPresentAdsNow) return false;
    final plan = SubscriptionService.instance.current;

    final threshold = plan.adConfig.interstitialMessageThreshold;
    final cooldownSec = plan.adConfig.interstitialCooldownSeconds;

    if (_sentMessagesInSession < threshold) {
      return false;
    }

    if (_lastInterstitialShownAt != null) {
      final elapsed =
          DateTime.now().difference(_lastInterstitialShownAt!).inSeconds;
      if (elapsed < cooldownSec) {
        return false;
      }
    }

    final ad = _interstitialAd;
    if (ad == null) {
      _preloadInterstitialIfNeeded();
      return false;
    }

    _interstitialAd = null;
    return _presentInterstitialAd(ad, resetMessageCount: true);
  }

  void _disposeLoadedAds() {
    _interstitialAd?.dispose();
    _interstitialAd = null;
    _isLoadingInterstitial = false;
    final pending = _interstitialLoadCompleter;
    _interstitialLoadCompleter = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete(null);
    }

    _rewardedAd?.dispose();
    _rewardedAd = null;
    _isLoadingRewarded = false;
    final pendingRewarded = _rewardedLoadCompleter;
    _rewardedLoadCompleter = null;
    if (pendingRewarded != null && !pendingRewarded.isCompleted) {
      pendingRewarded.complete(null);
    }

    _sentMessagesInSession = 0;
  }

  void dispose() {
    _cancelPeriodicTimer();
    _planSub?.cancel();
    _planSub = null;
    _listenersBound = false;
    _disposeLoadedAds();
  }
}
