import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../chat/domain/services/call_service.dart';
import '../models/subscription_plan.dart';
import 'subscription_service.dart';

/// Manages AdMob initialization, banner unit IDs, and interstitial pacing for
/// Free (`subscription == 0`) users only.
///
/// Hard rules enforced here:
/// - Never initialize MobileAds for Pro users (`subscription == 1`).
/// - Never initialize or show ads on Calculator, Duress, or Call screens.
/// - Never pass chat text, contact names, or identifiers to AdRequest.
/// - Dispose loaded ads the instant `isPro` flips true.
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

  /// Contextless ad request so E2E chat data never touches the Ad SDK.
  static const AdRequest contextlessRequest = AdRequest();

  final ValueNotifier<bool> adsAllowedNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isBannerVisibleNotifier = ValueNotifier<bool>(false);

  bool _initialized = false;
  Future<bool>? _initFuture;
  bool _isVaultActive = false;
  bool _isDuressMode = false;
  bool _listenersBound = false;

  InterstitialAd? _interstitialAd;
  bool _isLoadingInterstitial = false;
  bool _isShowingInterstitial = false;
  int _sentMessagesInSession = 0;
  DateTime? _lastInterstitialShownAt;

  StreamSubscription<SubscriptionPlan>? _planSub;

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

  void _onCallStateChanged() {
    _updateAdsAllowedFlag();
  }

  void _onVisibilityChanged() {
    if (CallService.instance.isCalculatorVisibleNotifier.value) {
      _isVaultActive = false;
    }
    _updateAdsAllowedFlag();
  }

  /// Called when entering or leaving the unlocked Vault.
  void setVaultActive({required bool isUnlocked, required bool isDuressMode}) {
    _ensureListenersBound();
    _isVaultActive = isUnlocked;
    _isDuressMode = isDuressMode;
    if (!isUnlocked || isDuressMode) {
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
      _disposeLoadedAds();
      _updateAdsAllowedFlag();
      return;
    }

    _updateAdsAllowedFlag();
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
    }
  }

  void _preloadInterstitialIfNeeded() {
    if (!_initialized ||
        _isLoadingInterstitial ||
        _interstitialAd != null ||
        !SubscriptionService.instance.adsEnabled ||
        !_isVaultActive ||
        _isDuressMode ||
        interstitialAdUnitId.isEmpty) {
      return;
    }

    _isLoadingInterstitial = true;
    InterstitialAd.load(
      adUnitId: interstitialAdUnitId,
      request: contextlessRequest,
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _isLoadingInterstitial = false;
          // Pro status might have changed while ad was loading.
          if (!SubscriptionService.instance.adsEnabled ||
              !_isVaultActive ||
              _isDuressMode) {
            ad.dispose();
            return;
          }
          _interstitialAd = ad;
          debugPrint('[ADS] Interstitial preloaded.');
        },
        onAdFailedToLoad: (error) {
          _isLoadingInterstitial = false;
          _interstitialAd = null;
          debugPrint('[ADS] Interstitial failed to load (ignored): $error');
        },
      ),
    );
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

  /// Attempts to show an interstitial at a natural break (e.g. exiting a chat),
  /// respecting `ad_config.interstitial_message_threshold` and
  /// `ad_config.interstitial_cooldown_seconds`.
  Future<bool> maybeShowInterstitialOnBreak() async {
    final plan = SubscriptionService.instance.current;
    if (plan.isPro || !plan.adsEnabled) return false;
    if (!_isVaultActive || _isDuressMode) return false;
    if (CallService.instance.isCalculatorVisibleNotifier.value) return false;
    if (CallService.instance.state != CallState.idle) return false;
    if (_isShowingInterstitial) return false;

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
    _isShowingInterstitial = true;
    AppPreferences.isPresentingExternalOverlay = true;

    final completer = Completer<bool>();
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (_) {
        _sentMessagesInSession = 0;
        _lastInterstitialShownAt = DateTime.now();
      },
      onAdDismissedFullScreenContent: (dismissedAd) {
        dismissedAd.dispose();
        _isShowingInterstitial = false;
        AppPreferences.isPresentingExternalOverlay = false;
        _preloadInterstitialIfNeeded();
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

  void _disposeLoadedAds() {
    _interstitialAd?.dispose();
    _interstitialAd = null;
    _isLoadingInterstitial = false;
    _sentMessagesInSession = 0;
  }

  void dispose() {
    _planSub?.cancel();
    _planSub = null;
    _listenersBound = false;
    _disposeLoadedAds();
  }
}
