import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../chat/domain/services/server_api_service.dart';
import '../../../chat/domain/services/socket_chat_service.dart';
import '../models/subscription_plan.dart';

/// Single source of truth for the active user's plan (`subscription` 0/1),
/// 15-minute call quota, and server-driven ad configuration.
class SubscriptionService {
  SubscriptionService._();

  static final SubscriptionService instance = SubscriptionService._();

  static const String _prefsKeyPrefix = 'PREF_SUBSCRIPTION_PLAN_USER_';

  final ValueNotifier<SubscriptionPlan> planNotifier =
      ValueNotifier<SubscriptionPlan>(SubscriptionPlan.proFallback());

  final StreamController<SubscriptionPlan> _streamController =
      StreamController<SubscriptionPlan>.broadcast();

  Stream<SubscriptionPlan> get stream => _streamController.stream;

  SubscriptionPlan get current => planNotifier.value;

  bool get isPro => current.isPro;

  bool get adsEnabled => !current.isPro && current.adsEnabled;

  int? get remainingCallSeconds =>
      isPro ? null : current.callQuota.remainingSeconds;

  bool get hasCallQuotaRemaining =>
      isPro || remainingCallSeconds == null || remainingCallSeconds! > 0;

  bool _socketListenersBound = false;
  StreamSubscription<Map<String, dynamic>>? _socketSub;
  StreamSubscription<void>? _reconnectSub;
  Future<SubscriptionPlan?>? _inFlightRefresh;
  int? _activeUserId;

  /// Binds socket listeners and hydrates cached plan if available.
  Future<void> init({int? userId}) async {
    _bindSocketListeners();
    if (userId != null && userId > 0) {
      await hydrateForUser(userId);
    }
  }

  void _bindSocketListeners() {
    if (_socketListenersBound) return;
    _socketListenersBound = true;

    _socketSub = SocketChatService.instance.onSubscriptionUpdated.listen((
      payload,
    ) {
      debugPrint('[SUBSCRIPTION] Socket subscription_updated: $payload');
      applySocketUpdate(payload);
    });

    _reconnectSub = SocketChatService.instance.onReconnected.listen((_) {
      if (ServerApiService.instance.authToken != null) {
        unawaited(refreshStatus());
      }
    });
  }

  Future<void> hydrateForUser(int userId) async {
    _bindSocketListeners();
    _activeUserId = userId;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_prefsKeyPrefix$userId');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final restored = SubscriptionPlan.fromJson(
            Map<String, dynamic>.from(decoded),
          );
          _emit(restored);
        }
      }
    } catch (e) {
      debugPrint('[SUBSCRIPTION] Cache hydrate failed: $e');
    }
  }

  /// Applies a full or partial plan JSON payload (e.g. from auth responses or `/auth/me`).
  void applyFromJson(Map<String, dynamic> json, {int? userId}) {
    _bindSocketListeners();
    if (!SubscriptionPlan.containsPlanFields(json)) return;
    if (userId != null && userId > 0) {
      _activeUserId = userId;
    }
    final next = SubscriptionPlan.fromJson(
      json,
      fallbackAdConfig: current.adConfig,
      fallbackSource: current.subscriptionSource,
      fallbackFreeQuota: current.isPro ? null : current.callQuota,
      fallbackActiveSubscription: current.isPro
          ? current.activeSubscription
          : null,
    );
    _emit(next);
    unawaited(_persist(next));
  }

  /// Applies `subscription_updated` push payload (keeps existing `adConfig`
  /// since the socket push omits `ad_config`).
  void applySocketUpdate(Map<String, dynamic> payload) {
    final next = SubscriptionPlan.fromJson(
      payload,
      fallbackAdConfig: current.adConfig,
      fallbackSource: current.subscriptionSource,
      fallbackFreeQuota: current.isPro ? null : current.callQuota,
      fallbackActiveSubscription: current.isPro
          ? current.activeSubscription
          : null,
    );
    _emit(next);
    unawaited(_persist(next));
  }

  /// Applies an explicit parsed [SubscriptionPlan] (e.g. from `UserModel.plan`).
  void applyPlan(SubscriptionPlan plan, {int? userId}) {
    _bindSocketListeners();
    if (userId != null && userId > 0) {
      _activeUserId = userId;
    }
    _emit(plan);
    unawaited(_persist(plan));
  }

  /// Deducts elapsed connected call seconds locally for Free users so quota
  /// updates immediately after any voice/video call ends.
  void recordCallUsageLocally(int elapsedSeconds) {
    if (isPro || elapsedSeconds <= 0) return;
    final quota = current.callQuota;
    final limit = quota.limitSeconds > 0 ? quota.limitSeconds : 900;
    final currentRem = quota.remainingSeconds ?? limit;
    final nextRem = (currentRem - elapsedSeconds).clamp(0, limit);
    final nextUsed = (limit - nextRem).clamp(0, limit);
    final next = current.copyWith(
      callQuota: quota.copyWith(
        usedSeconds: nextUsed,
        limitSeconds: limit,
        remainingSeconds: nextRem,
      ),
    );
    _emit(next);
    unawaited(_persist(next));
  }

  /// Immediately marks remaining call seconds as 0 locally after a 402
  /// `CALL_QUOTA_EXCEEDED` response while server refresh runs.
  void markQuotaExhaustedLocally({int? limitSeconds}) {
    if (isPro) return;
    final limit = limitSeconds ?? current.callQuota.limitSeconds;
    final next = current.copyWith(
      callQuota: current.callQuota.copyWith(
        usedSeconds: limit,
        limitSeconds: limit,
        remainingSeconds: 0,
      ),
    );
    _emit(next);
    unawaited(_persist(next));
  }

  /// Refreshes the authoritative plan state from `GET /subscription/status`.
  Future<SubscriptionPlan?> refreshStatus() {
    _bindSocketListeners();
    if (ServerApiService.instance.authToken == null) {
      return Future.value(null);
    }
    final existing = _inFlightRefresh;
    if (existing != null) return existing;

    final future = () async {
      try {
        final plan = await ServerApiService.instance.getSubscriptionStatus();
        if (plan != null) {
          _emit(plan);
          unawaited(_persist(plan));
        }
        return plan;
      } finally {
        _inFlightRefresh = null;
      }
    }();
    _inFlightRefresh = future;
    return future;
  }

  void _emit(SubscriptionPlan plan) {
    if (planNotifier.value != plan) {
      planNotifier.value = plan;
    }
    if (!_streamController.isClosed) {
      _streamController.add(plan);
    }
  }

  Future<void> _persist(SubscriptionPlan plan) async {
    final uid = _activeUserId ?? ServerApiService.instance.currentUserId;
    if (uid == null || uid <= 0) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_prefsKeyPrefix$uid', jsonEncode(plan.toJson()));
    } catch (e) {
      debugPrint('[SUBSCRIPTION] Persist failed: $e');
    }
  }

  Future<void> clear({int? userId}) async {
    final uid = userId ?? _activeUserId;
    _activeUserId = null;
    final fallback = SubscriptionPlan.proFallback();
    _emit(fallback);
    if (uid != null && uid > 0) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('$_prefsKeyPrefix$uid');
      } catch (_) {}
    }
  }

  @visibleForTesting
  void resetForTesting([SubscriptionPlan? plan]) {
    planNotifier.value = plan ?? SubscriptionPlan.proFallback();
  }

  void dispose() {
    _socketSub?.cancel();
    _reconnectSub?.cancel();
    _socketSub = null;
    _reconnectSub = null;
    _socketListenersBound = false;
  }
}
