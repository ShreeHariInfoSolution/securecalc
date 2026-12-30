import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../../core/network/network_exceptions.dart';
import '../../../chat/domain/services/server_api_service.dart';
import '../../../chat/domain/services/socket_chat_service.dart';
import '../models/iap_product.dart';
import '../models/subscription_plan.dart';
import 'subscription_service.dart';

/// Thin wrapper over platform store APIs so [IapPurchaseService] can be
/// exhaustively unit-tested without live Google Play / StoreKit channels.
abstract class IapStoreAdapter {
  Stream<List<PurchaseDetails>> get purchaseStream;
  Future<bool> isAvailable();
  Future<ProductDetailsResponse> queryProductDetails(Set<String> identifiers);
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam});
  Future<void> completePurchase(PurchaseDetails purchase);
  Future<void> restorePurchases({String? applicationUserName});
  Future<List<GooglePlayPurchaseDetails>> queryExistingAndroidSubscriptions();
  Future<bool> showManageSubscriptionsSheet();
}

/// Thin wrapper over backend & entitlement hooks for clean test isolation.
abstract class IapBackendAdapter {
  Future<SubscriptionPlansResponse?> getSubscriptionPlans();
  Future<SubscriptionPlan> verifyPurchase(IapVerificationPayload payload);
  Future<SubscriptionPlan?> restorePurchases(
    List<IapVerificationPayload> payloads,
  );
  Future<SubscriptionPlan?> refreshStatus();
  void applyPlan(SubscriptionPlan plan, {int? userId});
}

class _DefaultIapStoreAdapter implements IapStoreAdapter {
  InAppPurchase get _iap => InAppPurchase.instance;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => _iap.purchaseStream;

  @override
  Future<bool> isAvailable() => _iap.isAvailable();

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> identifiers) =>
      _iap.queryProductDetails(identifiers);

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) =>
      _iap.buyNonConsumable(purchaseParam: purchaseParam);

  @override
  Future<void> completePurchase(PurchaseDetails purchase) =>
      _iap.completePurchase(purchase);

  @override
  Future<void> restorePurchases({String? applicationUserName}) =>
      _iap.restorePurchases(applicationUserName: applicationUserName);

  @override
  Future<List<GooglePlayPurchaseDetails>>
  queryExistingAndroidSubscriptions() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const <GooglePlayPurchaseDetails>[];
    }
    try {
      final addition = _iap
          .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>();
      final past = await addition.queryPastPurchases();
      if (past.error != null) return const <GooglePlayPurchaseDetails>[];
      return past.pastPurchases
          .whereType<GooglePlayPurchaseDetails>()
          .where(
            (p) =>
                p.status == PurchaseStatus.purchased ||
                p.status == PurchaseStatus.restored,
          )
          .toList();
    } catch (e) {
      debugPrint('[IAP] queryExistingAndroidSubscriptions failed: $e');
      return const <GooglePlayPurchaseDetails>[];
    }
  }

  @override
  Future<bool> showManageSubscriptionsSheet() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return false;
    try {
      if (!InAppPurchaseStoreKitPlatform.isStoreKit2Enabled) return false;
      final addition = _iap
          .getPlatformAddition<InAppPurchaseStoreKitPlatformAddition>();
      await addition.showManageSubscriptions();
      return true;
    } catch (e) {
      debugPrint('[IAP] Native showManageSubscriptions failed: $e');
      return false;
    }
  }
}

class _DefaultIapBackendAdapter implements IapBackendAdapter {
  @override
  Future<SubscriptionPlansResponse?> getSubscriptionPlans() =>
      ServerApiService.instance.getSubscriptionPlans();

  @override
  Future<SubscriptionPlan> verifyPurchase(IapVerificationPayload payload) =>
      ServerApiService.instance.verifySubscriptionPurchase(payload);

  @override
  Future<SubscriptionPlan?> restorePurchases(
    List<IapVerificationPayload> payloads,
  ) => ServerApiService.instance.restoreSubscriptionPurchases(payloads);

  @override
  Future<SubscriptionPlan?> refreshStatus() =>
      SubscriptionService.instance.refreshStatus();

  @override
  void applyPlan(SubscriptionPlan plan, {int? userId}) =>
      SubscriptionService.instance.applyPlan(plan, userId: userId);
}

/// Manages the full Google Play Billing (Android) and StoreKit 2 / StoreKit 1
/// (iOS) subscription lifecycle inside the unlocked non-duress Vault.
class IapPurchaseService {
  IapPurchaseService._({
    IapStoreAdapter? storeAdapter,
    IapBackendAdapter? backendAdapter,
    this._platformOverride,
    this._restoreTimeout = const Duration(seconds: 7),
    this._overlayResumeResetDelay = const Duration(milliseconds: 2500),
  }) : _store = storeAdapter ?? _DefaultIapStoreAdapter(),
       _backend = backendAdapter ?? _DefaultIapBackendAdapter();

  static final IapPurchaseService instance = IapPurchaseService._();

  @visibleForTesting
  factory IapPurchaseService.forTesting({
    required IapStoreAdapter storeAdapter,
    required IapBackendAdapter backendAdapter,
    TargetPlatform platform = TargetPlatform.android,
    Duration restoreTimeout = const Duration(milliseconds: 200),
    Duration overlayResumeResetDelay = const Duration(milliseconds: 50),
  }) => IapPurchaseService._(
    storeAdapter: storeAdapter,
    backendAdapter: backendAdapter,
    platformOverride: platform,
    restoreTimeout: restoreTimeout,
    overlayResumeResetDelay: overlayResumeResetDelay,
  );

  static const Uuid _uuid = Uuid();

  final IapStoreAdapter _store;
  final IapBackendAdapter _backend;
  final TargetPlatform? _platformOverride;
  final Duration _restoreTimeout;
  final Duration _overlayResumeResetDelay;

  final ValueNotifier<IapState> stateNotifier = ValueNotifier<IapState>(
    const IapState(),
  );

  IapState get state => stateNotifier.value;

  TargetPlatform get _platform => _platformOverride ?? defaultTargetPlatform;
  bool get _isIOS => _platform == TargetPlatform.iOS;
  bool get _isAndroid => _platform == TargetPlatform.android;

  StreamSubscription<List<PurchaseDetails>>? _purchaseSub;
  StreamSubscription<void>? _reconnectSub;
  Timer? _restoreTimer;
  Timer? _overlayResetTimer;

  int? _activeUserId;
  bool _initialized = false;
  bool _isLoadingCatalog = false;
  bool _isRestoring = false;
  bool _awaitingOverlayReturn = false;
  int _restoreReceivedCount = 0;

  final Set<String> _verifyingKeys = <String>{};
  final Map<String, PurchaseDetails> _pendingRetryDetails =
      <String, PurchaseDetails>{};
  final List<PurchaseDetails> _restoredBatch = <PurchaseDetails>[];
  List<SubscriptionCatalogPlan> _catalogPlans = IapConfig.fallbackPlans;

  /// Deterministic RFC-4122 UUID v5 derived from [userId] for StoreKit 2
  /// `appAccountToken` and Android `obfuscatedAccountId` (no PII).
  static String accountTokenForUser(int userId) =>
      _uuid.v5(IapConfig.accountTokenNamespace, 'securecalc:user:$userId');

  /// Initializes the global `purchaseStream` listener once for the active
  /// non-duress authenticated Vault user.
  Future<void> init({required int userId}) async {
    if (kIsWeb || userId <= 0) return;

    if (_activeUserId != null && _activeUserId != userId) {
      clear();
    }
    _activeUserId = userId;

    if (!_initialized) {
      _initialized = true;
      _purchaseSub = _store.purchaseStream.listen(
        _onPurchaseUpdates,
        onDone: () {
          _purchaseSub?.cancel();
          _purchaseSub = null;
        },
        onError: (Object error) {
          debugPrint('[IAP] purchaseStream error: $error');
          _endExternalOverlay();
          _emit(
            state.copyWith(
              status: IapUiState.error,
              clearActiveProductId: true,
              message: _mapErrorMessage(error.toString()),
            ),
          );
        },
      );

      _reconnectSub = SocketChatService.instance.onReconnected.listen((_) {
        unawaited(retryPendingIfNeeded());
      });
    }

    if (!state.hasAttemptedLoad && !_isLoadingCatalog) {
      unawaited(loadCatalog());
    }
    unawaited(retryPendingIfNeeded());
  }

  /// Fetches catalog metadata from `GET /subscription/plans` (falling back to
  /// [IapConfig.fallbackPlans]) and queries localized prices from the store.
  Future<void> loadCatalog({bool forceRefresh = false}) async {
    if (kIsWeb) return;
    if (_isLoadingCatalog) return;
    if (!forceRefresh && state.hasAttemptedLoad && state.products.isNotEmpty) {
      return;
    }

    _isLoadingCatalog = true;
    _emit(
      state.copyWith(
        status: state.isBusy ? state.status : IapUiState.loadingProducts,
        clearMessage: !state.isBusy,
      ),
    );

    try {
      final remote = await _backend.getSubscriptionPlans();
      final plansResponse = remote ?? SubscriptionPlansResponse.fallback();
      _catalogPlans = plansResponse.plans;

      final available = await _store.isAvailable();
      if (!available) {
        _emit(
          state.copyWith(
            status: state.isBusy ? state.status : IapUiState.idle,
            storeAvailable: false,
            products: const <IapProduct>[],
            termsUrl: plansResponse.termsUrl,
            privacyUrl: plansResponse.privacyUrl,
            hasAttemptedLoad: true,
            message: 'In-app purchases are unavailable on this device right now.',
          ),
        );
        return;
      }

      final ids = _catalogPlans
          .map((p) => p.productIdForPlatform(isIOS: _isIOS))
          .toSet();
      final response = await _store.queryProductDetails(ids);

      if (response.notFoundIDs.isNotEmpty) {
        debugPrint('[IAP] Products not found in store: ${response.notFoundIDs}');
      }

      final normalized = _normalizeProducts(
        response.productDetails,
        _catalogPlans,
      );

      final String? loadError = response.error != null
          ? _mapErrorMessage(response.error!.message)
          : (normalized.isEmpty
                ? 'Subscription plans are temporarily unavailable. Please try again shortly.'
                : null);

      _emit(
        state.copyWith(
          status: state.isBusy
              ? state.status
              : (loadError != null && normalized.isEmpty
                    ? IapUiState.error
                    : IapUiState.idle),
          storeAvailable: true,
          products: normalized,
          termsUrl: plansResponse.termsUrl,
          privacyUrl: plansResponse.privacyUrl,
          hasAttemptedLoad: true,
          message: state.isBusy ? state.message : loadError,
          clearMessage: !state.isBusy && loadError == null,
        ),
      );
    } catch (e) {
      debugPrint('[IAP] loadCatalog error: $e');
      _emit(
        state.copyWith(
          status: state.isBusy ? state.status : IapUiState.error,
          hasAttemptedLoad: true,
          message: 'Unable to load subscription plans right now. Please try again.',
        ),
      );
    } finally {
      _isLoadingCatalog = false;
    }
  }

  /// Launches the native Google Play Billing or Apple StoreKit purchase sheet.
  Future<void> purchasePlan(IapProduct product) async {
    if (kIsWeb || state.isBusy) return;
    final uid = _activeUserId;
    if (uid == null || uid <= 0) {
      _emit(
        state.copyWith(
          status: IapUiState.error,
          message: 'Please sign in again before purchasing.',
        ),
      );
      return;
    }

    final accountToken = accountTokenForUser(uid);
    _emit(
      state.copyWith(
        status: IapUiState.purchasing,
        activeProductId: product.productId,
        clearMessage: true,
      ),
    );
    _beginExternalOverlay();

    try {
      final PurchaseParam param = await _buildPurchaseParam(
        product,
        accountToken: accountToken,
      );
      final launched = await _store.buyNonConsumable(purchaseParam: param);
      if (!launched) {
        _endExternalOverlay();
        _emit(
          state.copyWith(
            status: IapUiState.error,
            clearActiveProductId: true,
            message: 'Could not open the store checkout sheet. Please try again.',
          ),
        );
      }
    } catch (e) {
      debugPrint('[IAP] purchasePlan failed: $e');
      _endExternalOverlay();
      if (_isCancelError(e.toString())) {
        _emit(
          state.copyWith(
            status: IapUiState.idle,
            clearActiveProductId: true,
            clearMessage: true,
          ),
        );
      } else {
        _emit(
          state.copyWith(
            status: IapUiState.error,
            clearActiveProductId: true,
            message: _mapErrorMessage(e.toString()),
          ),
        );
      }
    }
  }

  /// Restores previous Apple / Google subscriptions for the signed-in account.
  Future<void> restorePurchases() async {
    if (kIsWeb || state.isBusy) return;
    final uid = _activeUserId;
    if (uid == null || uid <= 0) {
      _emit(
        state.copyWith(
          status: IapUiState.error,
          message: 'Please sign in again before restoring purchases.',
        ),
      );
      return;
    }

    _isRestoring = true;
    _restoreReceivedCount = 0;
    _restoredBatch.clear();
    _emit(
      state.copyWith(
        status: IapUiState.restoring,
        clearActiveProductId: true,
        clearMessage: true,
      ),
    );
    _beginExternalOverlay();

    _restoreTimer?.cancel();
    _restoreTimer = Timer(_restoreTimeout, () {
      if (!_isRestoring) return;
      unawaited(_finishRestoreTimeout());
    });

    try {
      await _store.restorePurchases(
        applicationUserName: accountTokenForUser(uid),
      );
      // On Android / StoreKit 2, restorePurchases completes quickly once past
      // purchases are queued onto purchaseStream; wait briefly for delivery.
      if (_isRestoring && _restoreReceivedCount == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } catch (e) {
      debugPrint('[IAP] restorePurchases failed: $e');
      _restoreTimer?.cancel();
      _isRestoring = false;
      _endExternalOverlay();
      _emit(
        state.copyWith(
          status: IapUiState.error,
          message: _mapErrorMessage(e.toString()),
        ),
      );
    }
  }

  /// Retries verification for any purchases that succeeded on the store while
  /// the backend was unreachable or offline.
  Future<void> retryPendingIfNeeded() async {
    if (!_initialized || _activeUserId == null || _pendingRetryDetails.isEmpty) {
      return;
    }
    final pending = _pendingRetryDetails.values.toList();
    for (final details in pending) {
      await _verifyAndComplete(details, isRestore: false);
    }
  }

  /// Notified by `app.dart` on `AppLifecycleState.resumed`.
  void onAppResumed() {
    if (_awaitingOverlayReturn) {
      // Delay clearing slightly so purchaseStream callbacks arriving right
      // after `resumed` still finish cleanly without racing the lock screen.
      _overlayResetTimer?.cancel();
      _overlayResetTimer = Timer(_overlayResumeResetDelay, () {
        if (_awaitingOverlayReturn &&
            state.status != IapUiState.verifying &&
            state.status != IapUiState.restoring) {
          _endExternalOverlay();
          if (state.status == IapUiState.purchasing) {
            _emit(
              state.copyWith(
                status: IapUiState.idle,
                clearActiveProductId: true,
              ),
            );
          }
        }
      });
    }
    unawaited(retryPendingIfNeeded());
  }

  /// Resets transient `success` / `error` status (e.g. when reopening paywall).
  void clearTransientMessage() {
    if (state.status == IapUiState.error ||
        state.status == IapUiState.success ||
        state.status == IapUiState.pending) {
      _emit(
        state.copyWith(
          status: IapUiState.idle,
          clearActiveProductId: true,
          clearMessage: true,
        ),
      );
    }
  }

  /// Opens native subscription management (StoreKit 2 sheet on iOS 15+, Play
  /// Store subscriptions URL on Android, web URL fallback elsewhere).
  Future<void> openManageSubscriptions() async {
    _beginExternalOverlay();
    try {
      if (_isIOS) {
        final openedNative = await _store.showManageSubscriptionsSheet();
        if (openedNative) return;
      }
      final url = _isIOS
          ? IapConfig.iosManageSubscriptionsUrl
          : IapConfig.androidManageSubscriptionsUrl;
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('[IAP] openManageSubscriptions error: $e');
    } finally {
      _overlayResetTimer?.cancel();
      _overlayResetTimer = Timer(_overlayResumeResetDelay, _endExternalOverlay);
    }
  }

  /// Opens a legal link (`Terms of Use` or `Privacy Policy`) safely without
  /// triggering the Calculator disguise lock.
  Future<bool> openExternalLegalUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) {
      return false;
    }
    _beginExternalOverlay();
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        _endExternalOverlay();
      }
      return launched;
    } catch (e) {
      debugPrint('[IAP] openExternalLegalUrl error: $e');
      _endExternalOverlay();
      return false;
    }
  }

  /// Clears user-scoped purchase state on logout or account switch.
  void clear() {
    _restoreTimer?.cancel();
    _restoreTimer = null;
    _overlayResetTimer?.cancel();
    _overlayResetTimer = null;
    _activeUserId = null;
    _isRestoring = false;
    _restoreReceivedCount = 0;
    _restoredBatch.clear();
    _verifyingKeys.clear();
    _pendingRetryDetails.clear();
    _catalogPlans = IapConfig.fallbackPlans;
    _endExternalOverlay();
    stateNotifier.value = const IapState();
  }

  @visibleForTesting
  void disposeForTesting() {
    clear();
    _purchaseSub?.cancel();
    _purchaseSub = null;
    _reconnectSub?.cancel();
    _reconnectSub = null;
    _initialized = false;
  }

  Future<PurchaseParam> _buildPurchaseParam(
    IapProduct product, {
    required String accountToken,
  }) async {
    if (_isAndroid && product.storeDetails is GooglePlayProductDetails) {
      ChangeSubscriptionParam? changeParam;
      final existing = await _store.queryExistingAndroidSubscriptions();
      GooglePlayPurchaseDetails? oldSub;
      for (final p in existing) {
        if (p.productID != product.productId) {
          oldSub = p;
          break;
        }
      }
      if (oldSub != null) {
        changeParam = ChangeSubscriptionParam(
          oldPurchaseDetails: oldSub,
          replacementMode: ReplacementMode.withTimeProration,
        );
      }
      return GooglePlayPurchaseParam(
        productDetails: product.storeDetails,
        applicationUserName: accountToken,
        offerToken: product.androidOfferToken,
        changeSubscriptionParam: changeParam,
      );
    }

    if (_isIOS && product.storeDetails is AppStoreProduct2Details) {
      return Sk2PurchaseParam(
        productDetails: product.storeDetails,
        applicationUserName: accountToken,
      );
    }

    return PurchaseParam(
      productDetails: product.storeDetails,
      applicationUserName: accountToken,
    );
  }

  Future<void> _onPurchaseUpdates(List<PurchaseDetails> updates) async {
    if (_activeUserId == null) return;

    for (final details in updates) {
      switch (details.status) {
        case PurchaseStatus.pending:
          _endExternalOverlay();
          _emit(
            state.copyWith(
              status: IapUiState.pending,
              activeProductId: details.productID,
              message:
                  'Payment pending store confirmation. Pro will unlock automatically once approved.',
            ),
          );
          break;

        case PurchaseStatus.canceled:
          _endExternalOverlay();
          if (_isRestoring) {
            _restoreTimer?.cancel();
            _isRestoring = false;
          }
          _emit(
            state.copyWith(
              status: IapUiState.idle,
              clearActiveProductId: true,
              clearMessage: true,
            ),
          );
          break;

        case PurchaseStatus.error:
          _endExternalOverlay();
          if (_isRestoring) {
            _restoreTimer?.cancel();
            _isRestoring = false;
          }
          final rawMsg = details.error?.message ?? details.error?.code ?? '';
          if (_isCancelError(rawMsg)) {
            _emit(
              state.copyWith(
                status: IapUiState.idle,
                clearActiveProductId: true,
                clearMessage: true,
              ),
            );
          } else {
            _emit(
              state.copyWith(
                status: IapUiState.error,
                clearActiveProductId: true,
                message: _mapErrorMessage(rawMsg),
              ),
            );
          }
          break;

        case PurchaseStatus.restored:
          if (_isRestoring) {
            _restoreReceivedCount++;
            _restoredBatch.add(details);
            _restoreTimer?.cancel();
            _restoreTimer = Timer(
              const Duration(milliseconds: 500),
              () => unawaited(_flushRestoreBatch()),
            );
          } else {
            await _verifyAndComplete(details, isRestore: true);
          }
          break;

        case PurchaseStatus.purchased:
          await _verifyAndComplete(details, isRestore: false);
          break;
      }
    }
  }

  Future<void> _flushRestoreBatch() async {
    if (!_isRestoring) return;
    _isRestoring = false;
    final batch = List<PurchaseDetails>.from(_restoredBatch);
    _restoredBatch.clear();

    if (batch.isEmpty) {
      await _finishRestoreWithStatusCheck();
      return;
    }

    _emit(
      state.copyWith(
        status: IapUiState.verifying,
        clearActiveProductId: true,
        clearMessage: true,
      ),
    );

    final uid = _activeUserId;
    final payloads = batch
        .map((d) => _buildVerificationPayload(d, userId: uid))
        .toList();

    try {
      final plan = await _backend.restorePurchases(payloads);
      for (final d in batch) {
        if (d.pendingCompletePurchase) {
          await _store.completePurchase(d);
        }
        _pendingRetryDetails.remove(_dedupeKey(d));
      }
      _endExternalOverlay();

      if (plan != null) {
        _backend.applyPlan(plan, userId: uid);
        if (plan.isPro) {
          _emit(
            state.copyWith(
              status: IapUiState.success,
              message: 'Pro subscription restored.',
            ),
          );
          return;
        }
      }
      await _finishRestoreWithStatusCheck();
    } on ApiException catch (e) {
      _endExternalOverlay();
      if (e.isReceiptConflict) {
        for (final d in batch) {
          if (d.pendingCompletePurchase) {
            await _store.completePurchase(d);
          }
          _pendingRetryDetails.remove(_dedupeKey(d));
        }
        _emit(
          state.copyWith(
            status: IapUiState.error,
            message:
                'This store subscription is already linked to a different account.',
          ),
        );
      } else {
        for (final d in batch) {
          _pendingRetryDetails[_dedupeKey(d)] = d;
        }
        _emit(
          state.copyWith(
            status: IapUiState.error,
            message: e.message,
          ),
        );
      }
    } catch (e) {
      debugPrint('[IAP] _flushRestoreBatch error: $e');
      _endExternalOverlay();
      for (final d in batch) {
        _pendingRetryDetails[_dedupeKey(d)] = d;
      }
      _emit(
        state.copyWith(
          status: IapUiState.error,
          message:
              'Could not verify restored purchases right now. We will retry automatically when back online.',
        ),
      );
    }
  }

  Future<void> _finishRestoreTimeout() async {
    if (!_isRestoring) return;
    if (_restoredBatch.isNotEmpty) {
      await _flushRestoreBatch();
      return;
    }
    _isRestoring = false;
    await _finishRestoreWithStatusCheck();
  }

  Future<void> _finishRestoreWithStatusCheck() async {
    try {
      final latest = await _backend.refreshStatus();
      _endExternalOverlay();
      if (latest != null && latest.isPro) {
        _emit(
          state.copyWith(
            status: IapUiState.success,
            clearActiveProductId: true,
            message: 'Pro subscription is active on your account.',
          ),
        );
      } else {
        _emit(
          state.copyWith(
            status: IapUiState.idle,
            clearActiveProductId: true,
            message: 'No active subscriptions found for this account.',
          ),
        );
      }
    } catch (_) {
      _endExternalOverlay();
      _emit(
        state.copyWith(
          status: IapUiState.error,
          clearActiveProductId: true,
          message: 'Could not check subscription status right now.',
        ),
      );
    }
  }

  Future<void> _verifyAndComplete(
    PurchaseDetails details, {
    required bool isRestore,
  }) async {
    final key = _dedupeKey(details);
    if (_verifyingKeys.contains(key)) return;
    _verifyingKeys.add(key);

    final uid = _activeUserId;
    _emit(
      state.copyWith(
        status: IapUiState.verifying,
        activeProductId: details.productID,
        clearMessage: true,
      ),
    );

    try {
      final payload = _buildVerificationPayload(details, userId: uid);
      final plan = isRestore
          ? (await _backend.restorePurchases([payload]) ??
                await _backend.refreshStatus())
          : await _backend.verifyPurchase(payload);

      if (plan != null) {
        _backend.applyPlan(plan, userId: uid);
      }

      if (details.pendingCompletePurchase) {
        await _store.completePurchase(details);
      }
      _pendingRetryDetails.remove(key);
      _endExternalOverlay();

      if (plan != null && plan.isPro) {
        _emit(
          state.copyWith(
            status: IapUiState.success,
            clearActiveProductId: true,
            message: isRestore
                ? 'Pro subscription restored.'
                : 'Welcome to Pro! All limits and ads are now removed.',
          ),
        );
      } else {
        _emit(
          state.copyWith(
            status: IapUiState.idle,
            clearActiveProductId: true,
            message: isRestore
                ? 'No active subscriptions found for this account.'
                : 'Purchase processed.',
          ),
        );
      }
    } on ApiException catch (e) {
      _endExternalOverlay();
      if (e.isPurchasePending) {
        _pendingRetryDetails[key] = details;
        _emit(
          state.copyWith(
            status: IapUiState.pending,
            activeProductId: details.productID,
            message:
                'Payment is pending confirmation. Pro will unlock automatically once approved.',
          ),
        );
      } else if (e.isReceiptConflict) {
        _pendingRetryDetails.remove(key);
        if (details.pendingCompletePurchase) {
          await _store.completePurchase(details);
        }
        _emit(
          state.copyWith(
            status: IapUiState.error,
            clearActiveProductId: true,
            message:
                'This store subscription is already linked to a different account.',
          ),
        );
      } else if (e.statusCode >= 500) {
        // Keep unacknowledged so store & retry queue recover cleanly.
        _pendingRetryDetails[key] = details;
        _emit(
          state.copyWith(
            status: IapUiState.error,
            clearActiveProductId: true,
            message:
                'Payment received, verifying with server. We will retry automatically.',
          ),
        );
      } else {
        _pendingRetryDetails.remove(key);
        _emit(
          state.copyWith(
            status: IapUiState.error,
            clearActiveProductId: true,
            message: e.message,
          ),
        );
      }
    } catch (e) {
      debugPrint('[IAP] Verification network error (kept pending): $e');
      // NEVER call completePurchase() before server confirms 200 OK.
      _pendingRetryDetails[key] = details;
      _endExternalOverlay();
      _emit(
        state.copyWith(
          status: IapUiState.error,
          clearActiveProductId: true,
          message:
              'Payment received. We will finish activating Pro automatically when you are back online.',
        ),
      );
    } finally {
      _verifyingKeys.remove(key);
    }
  }

  IapVerificationPayload _buildVerificationPayload(
    PurchaseDetails details, {
    int? userId,
  }) {
    final fallbackToken = userId != null && userId > 0
        ? accountTokenForUser(userId)
        : null;

    if (details is GooglePlayPurchaseDetails) {
      return IapVerificationPayload(
        platform: 'android',
        productId: details.productID,
        purchaseToken: details.billingClientPurchase.purchaseToken,
        transactionId: details.billingClientPurchase.orderId,
        verificationData: details.verificationData.serverVerificationData,
        appAccountToken: fallbackToken,
      );
    }

    if (details is SK2PurchaseDetails) {
      return IapVerificationPayload(
        platform: 'ios',
        productId: details.productID,
        transactionId: details.purchaseID,
        verificationData: details.verificationData.serverVerificationData,
        appAccountToken: details.appAccountToken ?? fallbackToken,
      );
    }

    if (details is AppStorePurchaseDetails) {
      return IapVerificationPayload(
        platform: 'ios',
        productId: details.productID,
        transactionId: details.purchaseID,
        verificationData: details.verificationData.serverVerificationData,
        appAccountToken: fallbackToken,
      );
    }

    return IapVerificationPayload(
      platform: _isIOS ? 'ios' : 'android',
      productId: details.productID,
      transactionId: details.purchaseID,
      purchaseToken: _isAndroid
          ? details.verificationData.serverVerificationData
          : null,
      verificationData: details.verificationData.serverVerificationData,
      appAccountToken: fallbackToken,
    );
  }

  List<IapProduct> _normalizeProducts(
    List<ProductDetails> rawProducts,
    List<SubscriptionCatalogPlan> catalogPlans,
  ) {
    final grouped = <String, List<ProductDetails>>{};
    for (final p in rawProducts) {
      grouped.putIfAbsent(p.id, () => <ProductDetails>[]).add(p);
    }

    final result = <IapProduct>[];
    for (final plan in catalogPlans) {
      final productId = plan.productIdForPlatform(isIOS: _isIOS);
      final matches = grouped[productId];
      if (matches == null || matches.isEmpty) continue;

      final built = _buildNormalizedProduct(matches, plan);
      result.add(built);
    }

    result.sort((a, b) {
      if (a.isYearly == b.isYearly) return 0;
      return a.isYearly ? -1 : 1;
    });
    return result;
  }

  IapProduct _buildNormalizedProduct(
    List<ProductDetails> matches,
    SubscriptionCatalogPlan plan,
  ) {
    if (_isAndroid && matches.any((m) => m is GooglePlayProductDetails)) {
      final googleMatches = matches.whereType<GooglePlayProductDetails>().toList();

      // Prefer offers belonging to configured base plan ID when available.
      final byBasePlan = googleMatches.where((m) {
        final idx = m.subscriptionIndex;
        final offers = m.productDetails.subscriptionOfferDetails;
        if (idx == null || offers == null || idx >= offers.length) return false;
        return offers[idx].basePlanId == plan.googleBasePlanId;
      }).toList();
      final candidates = byBasePlan.isNotEmpty ? byBasePlan : googleMatches;

      // Prefer eligible free trial / intro offer first, else standard base plan.
      GooglePlayProductDetails selected = candidates.first;
      SubscriptionOfferDetailsWrapper? selectedOffer;
      int bestRank = -1;
      for (final candidate in candidates) {
        final idx = candidate.subscriptionIndex;
        final offers = candidate.productDetails.subscriptionOfferDetails;
        final offer = (idx != null && offers != null && idx < offers.length)
            ? offers[idx]
            : null;
        final phases = offer?.pricingPhases ?? const <PricingPhaseWrapper>[];
        final isTrial =
            phases.length > 1 && phases.first.priceAmountMicros == 0;
        final isIntroDiscount =
            offer?.offerId != null && phases.length > 1 && !isTrial;
        final rank = isTrial ? 2 : (isIntroDiscount ? 1 : 0);
        if (rank > bestRank) {
          bestRank = rank;
          selected = candidate;
          selectedOffer = offer;
        }
      }

      final phases =
          selectedOffer?.pricingPhases ?? const <PricingPhaseWrapper>[];
      final recurringPhase = phases.isNotEmpty ? phases.last : null;
      final introPhase = phases.length > 1 ? phases.first : null;
      final hasFreeTrial =
          introPhase != null && introPhase.priceAmountMicros == 0;
      String? introText;
      if (introPhase != null && recurringPhase != null) {
        final periodText = _formatIsoPeriod(introPhase.billingPeriod);
        if (hasFreeTrial) {
          introText =
              '$periodText free, then ${recurringPhase.formattedPrice}/${plan.isYearly ? 'year' : 'month'}';
        } else {
          introText =
              '${introPhase.formattedPrice} for $periodText, then ${recurringPhase.formattedPrice}';
        }
      }

      final formattedPrice = recurringPhase?.formattedPrice ?? selected.price;
      final rawPrice = recurringPhase != null
          ? recurringPhase.priceAmountMicros / 1000000.0
          : selected.rawPrice;
      final currencyCode =
          recurringPhase?.priceCurrencyCode ?? selected.currencyCode;

      return IapProduct(
        productId: selected.id,
        title: plan.name,
        description: selected.description,
        formattedPrice: formattedPrice,
        currencyCode: currencyCode,
        currencySymbol: selected.currencySymbol,
        rawPrice: rawPrice,
        billingPeriod: plan.billingPeriod,
        badgeText: plan.badgeText,
        introOfferText: introText,
        hasFreeTrial: hasFreeTrial,
        storeDetails: selected,
        androidOfferToken: selected.offerToken,
        androidBasePlanId: selectedOffer?.basePlanId,
      );
    }

    final selected = matches.first;
    bool hasFreeTrial = false;
    String? introText;
    if (selected is AppStoreProduct2Details) {
      final offers = selected.sk2Product.subscription?.promotionalOffers ??
          const <SK2SubscriptionOffer>[];
      for (final offer in offers) {
        if (offer.type == SK2SubscriptionOfferType.introductory &&
            offer.paymentMode == SK2SubscriptionOfferPaymentMode.freeTrial) {
          hasFreeTrial = true;
          final unit = _formatSk2Period(offer.period, offer.periodCount);
          introText =
              '$unit free, then ${selected.price}/${plan.isYearly ? 'year' : 'month'}';
          break;
        }
      }
    }

    return IapProduct(
      productId: selected.id,
      title: plan.name,
      description: selected.description,
      formattedPrice: selected.price,
      currencyCode: selected.currencyCode,
      currencySymbol: selected.currencySymbol,
      rawPrice: selected.rawPrice,
      billingPeriod: plan.billingPeriod,
      badgeText: plan.badgeText,
      introOfferText: introText,
      hasFreeTrial: hasFreeTrial,
      storeDetails: selected,
    );
  }

  String _formatIsoPeriod(String iso) {
    final match = RegExp(r'^P(\d+)([DWMY])$').firstMatch(iso.toUpperCase());
    if (match == null) return iso;
    final count = int.tryParse(match.group(1) ?? '1') ?? 1;
    final unit = switch (match.group(2)) {
      'D' => count == 1 ? 'day' : 'days',
      'W' => count == 1 ? 'week' : 'weeks',
      'M' => count == 1 ? 'month' : 'months',
      'Y' => count == 1 ? 'year' : 'years',
      _ => '',
    };
    return '$count $unit'.trim();
  }

  String _formatSk2Period(SK2SubscriptionPeriod period, int periodCount) {
    final total = period.value * (periodCount > 0 ? periodCount : 1);
    final unit = switch (period.unit) {
      SK2SubscriptionPeriodUnit.day => total == 1 ? 'day' : 'days',
      SK2SubscriptionPeriodUnit.week => total == 1 ? 'week' : 'weeks',
      SK2SubscriptionPeriodUnit.month => total == 1 ? 'month' : 'months',
      SK2SubscriptionPeriodUnit.year => total == 1 ? 'year' : 'years',
    };
    return '$total $unit';
  }

  String _dedupeKey(PurchaseDetails details) {
    if (details is GooglePlayPurchaseDetails) {
      return 'android:${details.billingClientPurchase.purchaseToken}';
    }
    return '${_isIOS ? 'ios' : 'android'}:${details.purchaseID ?? details.productID}:${details.transactionDate ?? ''}';
  }

  void _beginExternalOverlay() {
    _overlayResetTimer?.cancel();
    _awaitingOverlayReturn = true;
    AppPreferences.isPresentingExternalOverlay = true;
  }

  void _endExternalOverlay() {
    _overlayResetTimer?.cancel();
    _overlayResetTimer = null;
    if (_awaitingOverlayReturn) {
      _awaitingOverlayReturn = false;
      AppPreferences.isPresentingExternalOverlay = false;
    }
  }

  bool _isCancelError(String raw) {
    final lower = raw.toLowerCase();
    return lower.contains('cancel') ||
        lower.contains('usercanceled') ||
        lower.contains('user_canceled');
  }

  String _mapErrorMessage(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('already') && lower.contains('own')) {
      return 'You already own this plan. Tap Restore Purchases to activate it.';
    }
    if (lower.contains('billing_unavailable') ||
        lower.contains('unavailable') ||
        lower.contains('storekit_no_response')) {
      return 'Store billing is currently unavailable. Please check your store account and try again.';
    }
    if (lower.contains('network') || lower.contains('connection')) {
      return 'Network error. Please check your internet connection and try again.';
    }
    if (lower.contains('declined') || lower.contains('payment')) {
      return 'Your payment could not be completed. Please try another payment method.';
    }
    return 'Purchase could not be completed right now. Please try again.';
  }

  void _emit(IapState next) {
    stateNotifier.value = next;
  }
}
