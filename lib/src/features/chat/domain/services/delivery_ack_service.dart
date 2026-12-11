import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../../core/constants/api_constants.dart';
import 'server_api_service.dart';

/// Deduplicated, resilient delivery ACK service (`POST /api/chats/delivered`).
///
/// Ensures recipient devices confirm message delivery reliably from foreground
/// sockets, foreground FCM, background FCM isolates, and `GET /api/chats` catch-up,
/// without hammering the backend on duplicate triggers.
class DeliveryAckService {
  DeliveryAckService._();

  static final DeliveryAckService instance = DeliveryAckService._();

  final Map<String, Future<bool>> _inFlight = <String, Future<bool>>{};
  final LinkedHashMap<String, DateTime> _recentAcks =
      LinkedHashMap<String, DateTime>();

  static const Duration _dedupWindow = Duration(seconds: 12);
  static const int _maxRecentEntries = 300;

  String _key(int chatId, int? messageId) => '$chatId:${messageId ?? 0}';

  void _pruneRecent(DateTime now) {
    while (_recentAcks.length > _maxRecentEntries) {
      _recentAcks.remove(_recentAcks.keys.first);
    }
    _recentAcks.removeWhere((_, ts) => now.difference(ts) > _dedupWindow);
  }

  /// Reports delivery for [chatId] (and optional [messageId]) using the active
  /// [ServerApiService] session (with automatic `401` silent refresh).
  Future<bool> ackDelivered({
    required int chatId,
    int? messageId,
    bool force = false,
  }) async {
    if (chatId <= 0) return false;
    final key = _key(chatId, messageId);
    final now = DateTime.now();
    _pruneRecent(now);

    if (!force) {
      final lastAck = _recentAcks[key];
      if (lastAck != null && now.difference(lastAck) < _dedupWindow) {
        return true;
      }
      final existing = _inFlight[key];
      if (existing != null) {
        return existing;
      }
    }

    final future = _executeForegroundAck(chatId: chatId, messageId: messageId);
    _inFlight[key] = future;
    try {
      final ok = await future;
      if (ok) {
        _recentAcks[key] = DateTime.now();
      }
      return ok;
    } finally {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    }
  }

  Future<bool> _executeForegroundAck({
    required int chatId,
    int? messageId,
  }) async {
    const delays = <Duration>[
      Duration.zero,
      Duration(milliseconds: 500),
      Duration(milliseconds: 1500),
    ];

    for (var attempt = 0; attempt < delays.length; attempt++) {
      if (delays[attempt] > Duration.zero) {
        await Future<void>.delayed(delays[attempt]);
      }
      final res = await ServerApiService.instance.markDeliveredREST(
        chatId: chatId,
        messageId: messageId,
      );
      if (res != null) {
        return true;
      }
    }
    return false;
  }

  /// Standalone delivery ACK for background FCM isolates where UI/app session
  /// may not be mounted. Refreshes JWT once via `/auth/device-login` on `401`
  /// when [deviceKey] is supplied.
  ///
  /// Returns the refreshed token (if refreshed), or `null` if unchanged.
  Future<({bool success, String? refreshedToken})> ackInBackground({
    required String baseUrl,
    required String authToken,
    required int chatId,
    int? messageId,
    String? deviceKey,
  }) async {
    if (chatId <= 0 || authToken.isEmpty) {
      return (success: false, refreshedToken: null);
    }

    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final uri = Uri.parse('$cleanBase${ApiConstants.delivered}');
    final payload = <String, dynamic>{
      'chat_head_id': chatId,
      'chat_id': chatId,
      'chatId': chatId,
      if (messageId != null && messageId > 0) 'message_id': messageId,
    };

    var token = authToken;
    String? refreshedToken;
    var attemptedRefresh = false;

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await http
            .post(
              uri,
              headers: <String, String>{
                'Content-Type': 'application/json',
                'Accept': 'application/json',
                'Authorization': 'Bearer $token',
              },
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 7));

        debugPrint(
          '[DeliveryAckService BG] POST /chats/delivered status=${res.statusCode} chatId=$chatId msgId=$messageId',
        );

        if (res.statusCode >= 200 && res.statusCode < 300) {
          return (success: true, refreshedToken: refreshedToken);
        }

        if (res.statusCode == 401 &&
            !attemptedRefresh &&
            deviceKey != null &&
            deviceKey.isNotEmpty) {
          attemptedRefresh = true;
          final nextToken = await _refreshTokenInBackground(
            cleanBase: cleanBase,
            deviceKey: deviceKey,
          );
          if (nextToken != null && nextToken.isNotEmpty) {
            token = nextToken;
            refreshedToken = nextToken;
            continue;
          }
          return (success: false, refreshedToken: null);
        }

        if (res.statusCode >= 400 && res.statusCode < 500) {
          return (success: false, refreshedToken: refreshedToken);
        }
      } catch (e) {
        debugPrint('[DeliveryAckService BG] Attempt $attempt failed: $e');
      }

      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }

    return (success: false, refreshedToken: refreshedToken);
  }

  Future<String?> _refreshTokenInBackground({
    required String cleanBase,
    required String deviceKey,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$cleanBase${ApiConstants.deviceLogin}'),
            headers: const <String, String>{
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode(<String, dynamic>{'device_key': deviceKey}),
          )
          .timeout(const Duration(seconds: 6));

      if (res.statusCode == 200 || res.statusCode == 201) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) {
          final data = decoded['data'] is Map ? decoded['data'] as Map : decoded;
          final token = data['token']?.toString().trim();
          if (token != null && token.isNotEmpty) {
            return token;
          }
        }
      }
    } catch (e) {
      debugPrint('[DeliveryAckService BG] Silent token refresh failed: $e');
    }
    return null;
  }

  @visibleForTesting
  void clearForTesting() {
    _inFlight.clear();
    _recentAcks.clear();
  }
}
