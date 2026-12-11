import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../../../core/theme/app_theme.dart';
import '../../domain/models/subscription_plan.dart';
import '../../domain/services/ad_manager_service.dart';
import '../../domain/services/subscription_service.dart';

/// Anchored adaptive banner ad shown ONLY at the bottom of the chat list
/// for Free (`ads_enabled == true && ad_config.banner_enabled == true`) users.
/// Collapses smoothly to 0px and disposes immediately if `isPro` flips true.
class VaultBannerAd extends StatefulWidget {
  final bool isDuressMode;

  const VaultBannerAd({super.key, this.isDuressMode = false});

  @override
  State<VaultBannerAd> createState() => _VaultBannerAdState();
}

class _VaultBannerAdState extends State<VaultBannerAd> {
  BannerAd? _bannerAd;
  BannerAd? _pendingAd;
  bool _isLoaded = false;
  bool _isLoading = false;
  int? _loadedWidth;
  int _retryAttempt = 0;
  Timer? _retryTimer;

  static const List<int> _retryDelaysSeconds = <int>[4, 8, 15, 30];

  @override
  void initState() {
    super.initState();
    SubscriptionService.instance.planNotifier.addListener(_onGateChanged);
    AdManagerService.instance.adsAllowedNotifier.addListener(_onGateChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncBannerLifecycle();
  }

  @override
  void dispose() {
    SubscriptionService.instance.planNotifier.removeListener(_onGateChanged);
    AdManagerService.instance.adsAllowedNotifier.removeListener(_onGateChanged);
    _disposeBanner();
    super.dispose();
  }

  void _onGateChanged() {
    if (!mounted) return;
    _syncBannerLifecycle();
  }

  bool get _shouldShow {
    if (widget.isDuressMode) return false;
    final plan = SubscriptionService.instance.current;
    return !plan.isPro &&
        plan.adsEnabled &&
        plan.adConfig.bannerEnabled &&
        AdManagerService.instance.adsAllowedNotifier.value;
  }

  void _syncBannerLifecycle() {
    if (!_shouldShow) {
      if (_bannerAd != null ||
          _pendingAd != null ||
          _isLoaded ||
          _isLoading ||
          _retryTimer != null) {
        _disposeBanner();
        if (mounted) setState(() {});
      }
      return;
    }

    final width = MediaQuery.sizeOf(context).width.truncate();
    if (width <= 0) return;

    if (_isLoaded && _bannerAd != null && _loadedWidth == width) return;
    if (_isLoading && _loadedWidth == width) return;

    unawaited(_loadAdaptiveBanner(width));
  }

  Future<void> _loadAdaptiveBanner(int width) async {
    final unitId = AdManagerService.bannerAdUnitId;
    if (unitId.isEmpty) return;

    _retryTimer?.cancel();
    _retryTimer = null;
    _disposeBanner(resetRetry: false);
    _isLoading = true;
    _loadedWidth = width;

    // Ensure MobileAds.instance.initialize() has completed before loading on iOS/Android.
    final sdkReady = await AdManagerService.instance.ensureSdkInitialized();
    if (!sdkReady || !mounted || !_shouldShow) {
      _isLoading = false;
      _loadedWidth = null;
      return;
    }

    AdSize? size = await AdSize.getLargeAnchoredAdaptiveBannerAdSize(width);
    size ??= AdSize.banner;
    if (!mounted || !_shouldShow) {
      _isLoading = false;
      _loadedWidth = null;
      return;
    }

    debugPrint(
      '[ADS] Loading banner ad unitId=$unitId size=${size.width}x${size.height}',
    );

    final ad = BannerAd(
      adUnitId: unitId,
      size: size,
      request: AdManagerService.contextlessRequest,
      listener: BannerAdListener(
        onAdLoaded: (loadedAd) {
          _isLoading = false;
          _pendingAd = null;
          _retryAttempt = 0;
          if (!mounted || !_shouldShow) {
            loadedAd.dispose();
            return;
          }
          debugPrint('[ADS] Banner ad loaded successfully.');
          AdManagerService.instance.isBannerVisibleNotifier.value = true;
          setState(() {
            _bannerAd = loadedAd as BannerAd;
            _isLoaded = true;
          });
        },
        onAdFailedToLoad: (failedAd, error) {
          _isLoading = false;
          _pendingAd = null;
          _loadedWidth = null;
          failedAd.dispose();
          debugPrint(
            '[ADS] Banner failed to load (code=${error.code}, domain=${error.domain}): ${error.message}',
          );
          AdManagerService.instance.isBannerVisibleNotifier.value = false;
          if (mounted) {
            if (_isLoaded || _bannerAd != null) {
              setState(() {
                _bannerAd = null;
                _isLoaded = false;
              });
            }
            _scheduleRetry();
          }
        },
      ),
    );

    _pendingAd = ad;
    await ad.load();
  }

  void _scheduleRetry() {
    if (!mounted || !_shouldShow) return;
    if (_retryAttempt >= _retryDelaysSeconds.length) return;
    final delaySec = _retryDelaysSeconds[_retryAttempt];
    _retryAttempt++;
    _retryTimer?.cancel();
    _retryTimer = Timer(Duration(seconds: delaySec), () {
      _retryTimer = null;
      if (mounted && _shouldShow) {
        _syncBannerLifecycle();
      }
    });
  }

  void _disposeBanner({bool resetRetry = true}) {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (resetRetry) {
      _retryAttempt = 0;
    }
    _pendingAd?.dispose();
    _pendingAd = null;
    _bannerAd?.dispose();
    _bannerAd = null;
    _isLoaded = false;
    _isLoading = false;
    _loadedWidth = null;
    AdManagerService.instance.isBannerVisibleNotifier.value = false;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ValueListenableBuilder<SubscriptionPlan>(
      valueListenable: SubscriptionService.instance.planNotifier,
      builder: (context, plan, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: AdManagerService.instance.adsAllowedNotifier,
          builder: (context, allowed, _) {
            final visible =
                !widget.isDuressMode &&
                !plan.isPro &&
                plan.adsEnabled &&
                plan.adConfig.bannerEnabled &&
                allowed &&
                _isLoaded &&
                _bannerAd != null;

            return AnimatedSize(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              child: visible
                  ? Container(
                      width: double.infinity,
                      padding: EdgeInsets.only(bottom: bottomInset),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF141416)
                            : const Color(0xFFF6F6FA),
                        border: Border(
                          top: BorderSide(
                            color: AppTheme.listDivider(isDark),
                            width: 0.6,
                          ),
                        ),
                      ),
                      child: Center(
                        child: SizedBox(
                          width: _bannerAd!.size.width.toDouble(),
                          height: _bannerAd!.size.height.toDouble(),
                          child: AdWidget(ad: _bannerAd!),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            );
          },
        );
      },
    );
  }
}
