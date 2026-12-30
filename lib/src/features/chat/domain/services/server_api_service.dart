import 'dart:async';
import 'dart:convert';
import '../../../../core/config/shared_chat_theme.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/location_share_model.dart';
import '../models/message_info_model.dart';
import '../models/server_models.dart';
import '../../../auth/domain/services/pin_hash_service.dart';
import 'chat_pin_cache.dart';
import 'e2e_crypto_service.dart';
import 'local_chat_storage.dart';
import 'package:securecalc/src/features/chat/domain/services/push_service.dart';
import 'package:securecalc/src/features/chat/domain/services/server_chat_manager.dart';
import 'socket_chat_service.dart';

import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/constants/api_constants.dart';
import 'package:securecalc/src/core/network/network_exceptions.dart';
import 'package:securecalc/src/core/storage/secure_storage_service.dart';
import 'package:securecalc/src/features/auth/domain/models/device_auth_models.dart';
import 'package:securecalc/src/features/calling/domain/services/device_identity_service.dart';
import 'package:securecalc/src/features/subscription/domain/models/iap_product.dart';
import 'package:securecalc/src/features/subscription/domain/models/subscription_plan.dart';
import 'package:securecalc/src/features/subscription/domain/services/iap_purchase_service.dart';
import 'package:securecalc/src/features/subscription/domain/services/subscription_service.dart';

class MultipartRequestWithProgress extends http.MultipartRequest {
  final void Function(int bytesSent, int totalBytes)? onProgress;

  MultipartRequestWithProgress(
    super.method,
    super.url, {
    this.onProgress,
  });

  @override
  http.ByteStream finalize() {
    final byteStream = super.finalize();
    if (onProgress == null) return byteStream;

    final total = contentLength;
    int bytesSent = 0;

    final transformer = StreamTransformer<List<int>, List<int>>.fromHandlers(
      handleData: (data, sink) {
        bytesSent += data.length;
        onProgress!(bytesSent, total);
        sink.add(data);
      },
    );

    return http.ByteStream(byteStream.transform(transformer));
  }
}

class PermanentDeleteResult {
  final bool success;
  final List<int> deletedIds;
  final List<String> errorMessages;

  PermanentDeleteResult({
    required this.success,
    required this.deletedIds,
    required this.errorMessages,
  });
}

/// Central REST API Service connecting Flutter client to https://synqerp.com/calculatorchat/api/
class ServerApiService {
  ServerApiService._();

  static final ServerApiService instance = ServerApiService._();

  static const String baseUrl = 'https://synqerp.com/calculatorchat/api';
  static const String _authTokenKey = 'PREF_SERVER_AUTH_TOKEN';
  static const String _authUserIdKey = 'PREF_SERVER_USER_ID';
  static const String _authUserKey = 'PREF_SERVER_USER';

  String? _authToken;
  int? _currentUserId;
  UserModel? _currentUser;
  List<dynamic> _cachedIceServers = <dynamic>[];

  String? get authToken => _authToken;

  int? get currentUserId => _currentUserId;

  UserModel? get currentUser => _currentUser;

  /// Restores saved authentication token and user ID from SecureStorage
  /// (with one-time migration from legacy SharedPreferences).
  Future<void> init() async {
    await SecureStorageService.instance.init();
    final prefs = await SharedPreferences.getInstance();

    String? token = SecureStorageService.instance.token;
    String? savedUser = SecureStorageService.instance.cachedUser;
    int? userId = prefs.getInt(_authUserIdKey);

    // One-time migration from legacy SharedPreferences token/user storage
    if (token == null || token.isEmpty) {
      final legacyToken = prefs.getString(_authTokenKey);
      if (legacyToken != null && legacyToken.isNotEmpty) {
        token = legacyToken;
        await SecureStorageService.instance.write(
          SecureStorageService.keyToken,
          legacyToken,
        );
      }
    }
    if (savedUser == null || savedUser.isEmpty) {
      final legacyUser = prefs.getString(_authUserKey);
      if (legacyUser != null && legacyUser.isNotEmpty) {
        savedUser = legacyUser;
        await SecureStorageService.instance.write(
          SecureStorageService.keyCachedUser,
          legacyUser,
        );
      }
    }

    _authToken = token;
    _currentUserId = userId;

    if (savedUser != null && savedUser.isNotEmpty) {
      try {
        _currentUser = UserModel.fromJson(jsonDecode(savedUser));
        if (_currentUser != null) {
          if (_currentUser!.id > 0) {
            _currentUserId = _currentUser!.id;
            await prefs.setInt(_authUserIdKey, _currentUserId!);
          }
          if (_currentUser!.name.isNotEmpty) {
            await AppPreferences.setDisplayName(_currentUser!.name);
          }
          if (_currentUser!.avatar != null &&
              _currentUser!.avatar!.isNotEmpty) {
            await AppPreferences.setProfileImagePath(_currentUser!.avatar!);
          }
        }
      } catch (_) {
        _currentUser = null;
      }
    }

    unawaited(
      PushService.instance.syncNativeSession(
        authToken: _authToken,
        userId: _currentUserId?.toString(),
        baseUrl: baseUrl,
      ),
    );
    SharedChatThemes.bind(_currentUserId, prefs);
    LocalChatStorage.instance.setAccountId(_currentUserId);
    if (_currentUser?.plan != null) {
      SubscriptionService.instance.applyPlan(
        _currentUser!.plan!,
        userId: _currentUserId,
      );
    } else {
      await SubscriptionService.instance.init(userId: _currentUserId);
    }
  }

  Future<void> saveSession(String token, int userId, {UserModel? user}) async {
    final prefs = await SharedPreferences.getInstance();
    final previousUserId = _currentUserId ?? prefs.getInt(_authUserIdKey);
    if (previousUserId != null && previousUserId != userId) {
      debugPrint(
        '[AUTH] Account switch detected ($previousUserId -> $userId). Isolating session...',
      );
      ServerChatManager.instance.clearSessionLockPin();
      SocketChatService.instance.disconnect();
      ServerChatManager.instance.activeChatId = null;
      IapPurchaseService.instance.clear();
      await LocalChatStorage.instance.clearChats();
    }

    _authToken = token;
    _currentUserId = userId;
    unawaited(
      PushService.instance.syncNativeSession(
        authToken: token,
        userId: userId.toString(),
        baseUrl: baseUrl,
      ),
    );
    _currentUser = user ?? _currentUser;
    SharedChatThemes.bind(userId, prefs);
    LocalChatStorage.instance.setAccountId(userId);
    await SecureStorageService.instance.write(
      SecureStorageService.keyToken,
      token,
    );
    await prefs.setInt(_authUserIdKey, userId);
    if (_currentUser != null) {
      final encodedUser = jsonEncode(_currentUser!.toJson());
      await SecureStorageService.instance.write(
        SecureStorageService.keyCachedUser,
        encodedUser,
      );
      if (_currentUser!.name.isNotEmpty) {
        await AppPreferences.setDisplayName(_currentUser!.name);
      }
      if (_currentUser!.avatar != null && _currentUser!.avatar!.isNotEmpty) {
        await AppPreferences.setProfileImagePath(_currentUser!.avatar!);
      }
    }
    // Remove legacy plaintext token/user keys once migrated
    await prefs.remove(_authTokenKey);
    await prefs.remove(_authUserKey);

    unawaited(ServerChatManager.instance.init());
    unawaited(PushService.instance.registerAfterLogin());
    if (_currentUser?.plan != null) {
      SubscriptionService.instance.applyPlan(
        _currentUser!.plan!,
        userId: userId,
      );
    } else {
      unawaited(SubscriptionService.instance.init(userId: userId));
    }
  }

  Future<void> clearSession() async {
    final prevUserId = _currentUserId;
    await PushService.instance.unregisterOnLogout();
    ServerChatManager.instance.clearSessionLockPin();
    await SecureStorageService.instance.remove(SecureStorageService.keyChatPin);
    _authToken = null;
    _currentUserId = null;
    unawaited(
      PushService.instance.syncNativeSession(
        authToken: null,
        userId: null,
        baseUrl: baseUrl,
      ),
    );
    _currentUser = null;
    _cachedIceServers = <dynamic>[];
    SharedChatThemes.bind(null, null);
    LocalChatStorage.instance.setAccountId(null);
    unawaited(SubscriptionService.instance.clear(userId: prevUserId));
    IapPurchaseService.instance.clear();
    await SecureStorageService.instance.remove(SecureStorageService.keyToken);
    await SecureStorageService.instance.remove(
      SecureStorageService.keyCachedUser,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_authTokenKey);
    await prefs.remove(_authUserIdKey);
    await prefs.remove(_authUserKey);
  }

  Map<String, String> _headers({bool requiresAuth = true}) {
    final map = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    if (requiresAuth && _authToken != null && _authToken!.isNotEmpty) {
      map['Authorization'] = 'Bearer $_authToken';
    }
    return map;
  }

  // ─── Health Checks ─────────────────────────────────────────────────────────

  Future<bool> checkStatus() async {
    try {
      final res = await http.get(
        Uri.parse('$baseUrl/status'),
        headers: _headers(requiresAuth: false),
      );
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[API] Status Error: $e');
      return false;
    }
  }

  Future<bool> checkDb() async {
    try {
      final res = await http.get(
        Uri.parse('$baseUrl/db'),
        headers: _headers(requiresAuth: false),
      );
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[API] DB Check Error: $e');
      return false;
    }
  }

  // ─── ICE Servers ───────────────────────────────────────────────────────────

  Future<List<dynamic>> getIceServers({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl/calls/ice'),
            headers: _headers(requiresAuth: true),
          )
          .timeout(timeout);
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        if (body is Map && body['data'] is Map) {
          final iceServers = body['data']['ice_servers'];
          if (iceServers is List && iceServers.isNotEmpty) {
            _cachedIceServers = List<dynamic>.from(iceServers);
            return List<dynamic>.from(_cachedIceServers);
          }
        }
      }
    } catch (e) {
      debugPrint('[API] Error fetching ICE servers: $e');
    }
    if (_cachedIceServers.isNotEmpty) {
      return List<dynamic>.from(_cachedIceServers);
    }
    return [
      {'urls': 'stun:stun.l.google.com:19302'},
    ];
  }

  /// Reject call via REST API (for background/killed state when socket is not open)
  Future<bool> rejectCallREST(int callId) async {
    try {
      final res = await http.post(
        Uri.parse('$baseUrl/calls/$callId/reject'),
        headers: _headers(requiresAuth: true),
      );
      debugPrint(
          '[API] Reject call REST status (${res.statusCode}): ${res.body}');
      return res.statusCode == 200 || res.statusCode == 204;
    } catch (e) {
      debugPrint('[API] Reject call REST error: $e');
      return false;
    }
  }

  // ─── Call History ──────────────────────────────────────────────────────────

  Future<CallHistoryPaginatedResponse> getCallHistoryPaginated({
    int? chatHeadId,
    int page = 1,
    int limit = 20,
  }) async {
    try {
      final queryParams = <String, String>{
        if (chatHeadId != null && chatHeadId > 0) 'chat_head_id': chatHeadId
            .toString(),
        'page': page.toString(),
        'limit': limit.toString(),
      };
      final uri = Uri.parse('$baseUrl/calls/history').replace(
        queryParameters: queryParams.isNotEmpty ? queryParams : null,
      );
      final res = await http.get(uri, headers: _headers());
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        if (json is Map) {
          return CallHistoryPaginatedResponse.fromJson(
              Map<String, dynamic>.from(json));
        }
      } else {
        debugPrint(
            '[API] Get Call History Failed (${res.statusCode}): ${res.body}');
      }
    } catch (e) {
      debugPrint('[API] Get Call History Error: $e');
    }
    return CallHistoryPaginatedResponse(
      items: [],
      page: page,
      limit: limit,
      total: 0,
      totalPages: 0,
      hasMore: false,
    );
  }

  Future<List<CallHistoryModel>> getCallHistory({
    int? chatHeadId,
    int page = 1,
    int limit = 30,
  }) async {
    final paginated = await getCallHistoryPaginated(
      chatHeadId: chatHeadId,
      page: page,
      limit: limit,
    );
    return paginated.items;
  }

  /// Deletes call history logs by IDs or clears all call history.
  /// `ids`: List of call history log IDs to delete.
  /// `clearAll`: Set to true to delete all call logs for current user.
  Future<bool> deleteCallHistory({
    List<int>? ids,
    bool clearAll = false,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/calls/history/delete');
      final Map<String, dynamic> bodyMap = {};
      if (clearAll) {
        bodyMap['all'] = true;
      } else if (ids != null && ids.isNotEmpty) {
        bodyMap['ids'] = ids;
      } else {
        return false;
      }

      final res = await http.delete(
        uri,
        headers: _headers(),
        body: jsonEncode(bodyMap),
      );

      if (res.statusCode == 200 || res.statusCode == 201) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map &&
            (decoded['status'] == 200 || decoded['success'] == true)) {
          return true;
        }
      } else {
        debugPrint('[API] Delete Call History Failed (${res.statusCode}): ${res
            .body}');
      }
    } catch (e) {
      debugPrint('[API] Delete Call History Error: $e');
    }
    return false;
  }

  // ─── Auth Endpoints ────────────────────────────────────────────────────────

  Future<AuthResponseModel> register({
    required String name,
    required String phone,
    required String email,
    required String password,
  }) async {
    final pubKey = E2eCryptoService.instance.generatePublicKey();
    final deviceId = await DeviceIdentityService.instance.getDeviceId();
    final body = {
      'name': name,
      'phone': phone,
      'email': email,
      'password': password,
      'public_key': pubKey,
      'encrypted_private_key': 'backup_enc_priv_key',
      'key_salt': 'salt_123',
      'key_iv': 'iv_123',
      'device_key': deviceId,
    };

    final res = await http.post(
      Uri.parse('$baseUrl/auth/register'),
      headers: _headers(requiresAuth: false),
      body: jsonEncode(body),
    );

    if (res.statusCode == 200 || res.statusCode == 201) {
      final json = jsonDecode(res.body);
      final auth = AuthResponseModel.fromJson(json);
      await saveSession(auth.token, auth.user.id, user: auth.user);
      return auth;
    } else {
      String cleanError = 'Registration failed';
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) {
          cleanError =
              decoded['message'] ??
                  decoded['error'] ??
                  decoded['msg'] ??
                  cleanError;
        }
      } catch (_) {}
      throw Exception(cleanError);
    }
  }

  Future<AuthResponseModel> login({
    required String phoneOrEmail,
    required String password,
  }) async {
    final deviceId = await DeviceIdentityService.instance.getDeviceId();
    final body = {
      if (phoneOrEmail.contains('@'))
        'email': phoneOrEmail
      else
        'phone': phoneOrEmail,
      'password': password,
      'device_key': deviceId,
    };

    final res = await http.post(
      Uri.parse('$baseUrl/auth/login'),
      headers: _headers(requiresAuth: false),
      body: jsonEncode(body),
    );

    if (res.statusCode == 200) {
      final json = jsonDecode(res.body);
      final auth = AuthResponseModel.fromJson(json);
      await saveSession(auth.token, auth.user.id, user: auth.user);
      return auth;
    } else {
      if (res.statusCode == 401 ||
          res.statusCode == 400 ||
          res.statusCode == 404) {
        throw Exception('Invalid phone, email, or password. Please try again.');
      }
      String cleanError = 'Invalid phone, email, or password. Please try again.';
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) {
          cleanError =
              decoded['message'] ??
                  decoded['error'] ??
                  decoded['msg'] ??
                  cleanError;
        }
      } catch (_) {}
      throw Exception(cleanError);
    }
  }

  String _extractErrorMessage(String body, String fallback) {
    if (body.isEmpty) return fallback;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        return (decoded['message'] ??
                decoded['error'] ??
                decoded['msg'] ??
                fallback)
            .toString();
      }
    } catch (_) {}
    return fallback;
  }

  String? _extractErrorCode(String body) {
    if (body.isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final raw = decoded['code'] ?? decoded['error_code'];
        if (raw != null && raw.toString().trim().isNotEmpty) {
          return raw.toString().trim();
        }
      }
    } catch (_) {}
    return null;
  }

  /// Checks whether [deviceKey] is registered and has a PIN configured.
  /// Called ONLY when local `pin_hash` is absent (fresh install / reinstall).
  Future<DeviceCheckResult> checkDevice(String deviceKey) async {
    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl${ApiConstants.checkDevice}'),
            headers: _headers(requiresAuth: false),
            body: jsonEncode({'device_key': deviceKey}),
          )
          .timeout(ApiConstants.connectTimeout);

      if (res.statusCode == 200 || res.statusCode == 201) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final parsed = DeviceCheckResult.fromJson(decoded);
        await _cacheAuthPins(decoded, parsed.user?.id);
        if (parsed.user?.plan != null) {
          SubscriptionService.instance.applyPlan(
            parsed.user!.plan!,
            userId: parsed.user!.id,
          );
        }
        debugPrint(
          '[PIN_DEBUG][ServerApi.checkDevice] HTTP ${res.statusCode} | '
          'isRegistered=${parsed.isRegistered}, hasPin=${parsed.hasPin}, '
          'pinHashLen=${parsed.pinHash?.length ?? 0}, pinSaltLen=${parsed.pinSalt?.length ?? 0}, '
          'hasDuress=${parsed.duressPinHash != null}, hasToken=${parsed.token != null}, '
          'userId=${parsed.user?.id}',
        );
        return parsed;
      }

      debugPrint(
        '[PIN_DEBUG][ServerApi.checkDevice] HTTP ${res.statusCode} error',
      );
      throw ApiException(
        statusCode: res.statusCode,
        message: _extractErrorMessage(res.body, 'Device verification failed.'),
      );
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw NetworkException(
        'Connection timed out. Please check your internet and try again.',
      );
    } on SocketException {
      throw NetworkException(
        'Connect to the internet to verify your device and continue.',
      );
    } catch (e) {
      if (e is NetworkException) rethrow;
      throw NetworkException('Unable to reach server. Please try again.');
    }
  }

  /// Registers a new device with its initial salted PIN hash.
  Future<AuthResponseModel> registerDevice({
    required String deviceKey,
    required String pinHash,
    required String pinSalt,
    String? duressPinHash,
  }) async {
    final pubKey = E2eCryptoService.instance.generatePublicKey();
    final body = <String, dynamic>{
      'device_key': deviceKey,
      'pin_hash': pinHash,
      'pin_salt': pinSalt,
      if (duressPinHash != null && duressPinHash.isNotEmpty)
        'duress_pin_hash': duressPinHash,
      'public_key': pubKey,
    };

    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl${ApiConstants.deviceRegister}'),
            headers: _headers(requiresAuth: false),
            body: jsonEncode(body),
          )
          .timeout(ApiConstants.connectTimeout);

      debugPrint(
        '[PIN_DEBUG][ServerApi.registerDevice] HTTP ${res.statusCode}',
      );
      if (res.statusCode == 200 || res.statusCode == 201) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final auth = AuthResponseModel.fromJson(decoded);
        await saveSession(auth.token, auth.user.id, user: auth.user);
        await _cacheAuthPins(decoded, auth.user.id);
        return auth;
      }

      throw ApiException(
        statusCode: res.statusCode,
        message: _extractErrorMessage(res.body, 'Device registration failed.'),
      );
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw NetworkException('Connection timed out. Please try again.');
    } on SocketException {
      throw NetworkException('No internet connection. Please try again.');
    } catch (e) {
      if (e is NetworkException) rethrow;
      throw NetworkException('Unable to complete registration.');
    }
  }

  /// Updates the user's PIN (or sets initial PIN for a legacy account).
  Future<bool> updatePin({
    String? currentPinHash,
    required String newPinHash,
    required String newPinSalt,
    String? newDuressPinHash,
    bool retryOn401Token = true,
  }) async {
    final body = <String, dynamic>{
      if (currentPinHash != null && currentPinHash.isNotEmpty)
        'current_pin_hash': currentPinHash,
      'new_pin_hash': newPinHash,
      'new_pin_salt': newPinSalt,
      'new_duress_pin_hash': ?newDuressPinHash,
    };

    try {
      final res = await http
          .put(
            Uri.parse('$baseUrl${ApiConstants.pin}'),
            headers: _headers(requiresAuth: true),
            body: jsonEncode(body),
          )
          .timeout(ApiConstants.connectTimeout);

      if (res.statusCode == 200 || res.statusCode == 201) {
        return true;
      }

      final msg = _extractErrorMessage(res.body, 'Failed to update PIN.');
      if (res.statusCode == 401 &&
          retryOn401Token &&
          !msg.toLowerCase().contains('pin') &&
          !msg.toLowerCase().contains('passcode')) {
        final refreshed = await refreshTokenSilentlyOn401();
        if (refreshed) {
          return await updatePin(
            currentPinHash: currentPinHash,
            newPinHash: newPinHash,
            newPinSalt: newPinSalt,
            newDuressPinHash: newDuressPinHash,
            retryOn401Token: false,
          );
        }
      }

      throw ApiException(statusCode: res.statusCode, message: msg);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw NetworkException('Connection timed out. Please try again.');
    } on SocketException {
      throw NetworkException('No internet connection. Please try again.');
    } catch (e) {
      if (e is NetworkException) rethrow;
      throw NetworkException('Unable to update PIN.');
    }
  }

  /// Sets or updates the duress/decoy PIN hash on the server.
  Future<bool> updateDuressPin({
    required String currentPinHash,
    required String duressPinHash,
    bool retryOn401Token = true,
  }) async {
    final body = {
      'current_pin_hash': currentPinHash,
      'duress_pin_hash': duressPinHash,
    };

    try {
      final res = await http
          .put(
            Uri.parse('$baseUrl${ApiConstants.duressPin}'),
            headers: _headers(requiresAuth: true),
            body: jsonEncode(body),
          )
          .timeout(ApiConstants.connectTimeout);

      if (res.statusCode == 200 || res.statusCode == 201) {
        return true;
      }

      final msg =
          _extractErrorMessage(res.body, 'Failed to update decoy PIN.');
      if (res.statusCode == 401 &&
          retryOn401Token &&
          !msg.toLowerCase().contains('pin') &&
          !msg.toLowerCase().contains('passcode')) {
        final refreshed = await refreshTokenSilentlyOn401();
        if (refreshed) {
          return await updateDuressPin(
            currentPinHash: currentPinHash,
            duressPinHash: duressPinHash,
            retryOn401Token: false,
          );
        }
      }

      throw ApiException(statusCode: res.statusCode, message: msg);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw NetworkException('Connection timed out. Please try again.');
    } on SocketException {
      throw NetworkException('No internet connection. Please try again.');
    } catch (e) {
      if (e is NetworkException) rethrow;
      throw NetworkException('Unable to update decoy PIN.');
    }
  }

  /// Permanently deletes the account and unbinds `device_key` on the backend.
  Future<bool> deleteAccount({bool retryOn401Token = true}) async {
    try {
      final res = await http
          .delete(
            Uri.parse('$baseUrl${ApiConstants.account}'),
            headers: _headers(requiresAuth: true),
          )
          .timeout(ApiConstants.connectTimeout);

      if (res.statusCode == 200 ||
          res.statusCode == 201 ||
          res.statusCode == 204) {
        return true;
      }

      if (res.statusCode == 401 && retryOn401Token) {
        final refreshed = await refreshTokenSilentlyOn401();
        if (refreshed) {
          return await deleteAccount(retryOn401Token: false);
        }
      }

      throw ApiException(
        statusCode: res.statusCode,
        message: _extractErrorMessage(
          res.body,
          'Failed to delete account on server.',
        ),
      );
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw NetworkException('Connection timed out. Please try again.');
    } on SocketException {
      throw NetworkException('No internet connection. Please try again.');
    } catch (e) {
      if (e is NetworkException) rethrow;
      throw NetworkException('Unable to delete account.');
    }
  }

  /// Silent 401 token refresh: ONLY executes when the device is already registered
  /// locally (`hasLocalPinSetup == true`) because `device-login` creates a user
  /// if none exists. Replaces `token` & `user` WITHOUT touching local PIN fields.
  Future<bool> refreshTokenSilentlyOn401() async {
    if (!SecureStorageService.instance.hasLocalPinSetup) {
      return false;
    }
    try {
      final deviceId = await DeviceIdentityService.instance.getDeviceId();
      if (deviceId.isEmpty) return false;
      await deviceLogin(deviceId, overwriteLocalPin: false);
      return _authToken != null && _authToken!.isNotEmpty;
    } catch (e) {
      debugPrint('[AUTH] Silent 401 token refresh failed: $e');
      return false;
    }
  }

  Future<AuthResponseModel> deviceLogin(
    String deviceKey, {
    bool overwriteLocalPin = false,
  }) async {
    final body = {'device_key': deviceKey};

    final res = await http
        .post(
          Uri.parse('$baseUrl${ApiConstants.deviceLogin}'),
          headers: _headers(requiresAuth: false),
          body: jsonEncode(body),
        )
        .timeout(ApiConstants.connectTimeout);

    if (res.statusCode == 200 || res.statusCode == 201) {
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final auth = AuthResponseModel.fromJson(json);
      await saveSession(auth.token, auth.user.id, user: auth.user);

      await _cacheAuthPins(json, auth.user.id);
      // Only populate PIN fields if explicitly allowed AND local PIN isn't already set
      if (overwriteLocalPin && !SecureStorageService.instance.hasLocalPinSetup) {
        final parsed = DeviceCheckResult.fromJson(json);
        if (parsed.hasPin &&
            parsed.pinHash != null &&
            parsed.pinSalt != null) {
          await AppPreferences.savePinCredentials(
            pinHash: parsed.pinHash!,
            pinSalt: parsed.pinSalt!,
            duressPinHash: parsed.duressPinHash ??
                PinHashService.defaultEmptyHash(parsed.pinHash!, parsed.pinSalt!),
          );
        }
      }
      return auth;
    } else {
      throw ApiException(
        statusCode: res.statusCode,
        message: _extractErrorMessage(res.body, 'Device login failed'),
      );
    }
  }

  /// Swaps/migrates device key on the server (`POST /api/auth/swap-device`).
  /// Transfers account data & PIN fields from [oldDeviceKey] to [newDeviceKey].
  Future<AuthResponseModel> swapDevice({
    required String oldDeviceKey,
    required String newDeviceKey,
  }) async {
    final body = {
      'old_device_key': oldDeviceKey,
      'new_device_key': newDeviceKey,
    };

    final res = await http
        .post(
          Uri.parse('$baseUrl${ApiConstants.swapDevice}'),
          headers: _headers(requiresAuth: false),
          body: jsonEncode(body),
        )
        .timeout(ApiConstants.connectTimeout);

    if (res.statusCode == 200 || res.statusCode == 201) {
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final checkResult = DeviceCheckResult.fromJson(json);

      if (checkResult.hasPin &&
          checkResult.pinHash != null &&
          checkResult.pinSalt != null) {
        await AppPreferences.savePinCredentials(
          pinHash: checkResult.pinHash!,
          pinSalt: checkResult.pinSalt!,
          duressPinHash: checkResult.duressPinHash ??
              PinHashService.defaultEmptyHash(checkResult.pinHash!, checkResult.pinSalt!),
        );
      }

      try {
        final auth = AuthResponseModel.fromJson(json);
        if (auth.token.isNotEmpty) {
          await saveSession(auth.token, auth.user.id, user: auth.user);
          await _cacheAuthPins(json, auth.user.id);
          return auth;
        }
      } catch (_) {}

      return await deviceLogin(newDeviceKey, overwriteLocalPin: true);
    } else {
      throw ApiException(
        statusCode: res.statusCode,
        message: _extractErrorMessage(res.body, 'Device backup restore failed'),
      );
    }
  }

  Future<UserModel?> getProfile({bool retryOn401Token = true}) async {
    try {
      final res = await http.get(
        Uri.parse('$baseUrl/auth/me'),
        headers: _headers(),
      );
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        final data = json['data'] is Map<String, dynamic> ? json['data'] : json;
        if (data is Map<String, dynamic>) {
          SubscriptionService.instance.applyFromJson(
            data,
            userId: _currentUserId,
          );
        }
        _currentUser = UserModel.fromJson(data);
        await SecureStorageService.instance.write(
          SecureStorageService.keyCachedUser,
          jsonEncode(_currentUser!.toJson()),
        );
        if (_currentUser!.name.isNotEmpty) {
          await AppPreferences.setDisplayName(_currentUser!.name);
        }
        if (_currentUser!.avatar != null && _currentUser!.avatar!.isNotEmpty) {
          await AppPreferences.setProfileImagePath(_currentUser!.avatar!);
        }
        return _currentUser;
      }
      if (res.statusCode == 401 && retryOn401Token) {
        final refreshed = await refreshTokenSilentlyOn401();
        if (refreshed) {
          return await getProfile(retryOn401Token: false);
        }
      }
    } catch (e) {
      debugPrint('[API] Get Profile Error: $e');
    }
    return null;
  }

  /// Fetches current user's subscription plan (`0` / `1`), call quota, and ad config.
  /// `GET /api/subscription/status`
  Future<SubscriptionPlan?> getSubscriptionStatus({
    bool retryOn401Token = true,
  }) async {
    try {
      final res = await http
          .get(
            Uri.parse('$baseUrl${ApiConstants.subscriptionStatus}'),
            headers: _headers(),
          )
          .timeout(ApiConstants.connectTimeout);

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) {
          final map = Map<String, dynamic>.from(decoded);
          final data = map['data'] is Map
              ? Map<String, dynamic>.from(map['data'] as Map)
              : map;
          return SubscriptionPlan.fromJson(
            data,
            fallbackAdConfig: SubscriptionService.instance.current.adConfig,
          );
        }
      }
      if (res.statusCode == 401 && retryOn401Token) {
        final refreshed = await refreshTokenSilentlyOn401();
        if (refreshed) {
          return await getSubscriptionStatus(retryOn401Token: false);
        }
      }
    } catch (e) {
      debugPrint('[API] Get Subscription Status Error: $e');
    }
    return null;
  }

  /// Fetches active store catalog plan IDs and legal URLs.
  /// `GET /api/subscription/plans`
  Future<SubscriptionPlansResponse?> getSubscriptionPlans({
    bool retryOn401Token = true,
  }) async {
    try {
      final res = await http
          .get(
            Uri.parse('$baseUrl${ApiConstants.subscriptionPlans}'),
            headers: _headers(),
          )
          .timeout(ApiConstants.connectTimeout);

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) {
          return SubscriptionPlansResponse.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }
      if (res.statusCode == 401 && retryOn401Token) {
        final refreshed = await refreshTokenSilentlyOn401();
        if (refreshed) {
          return await getSubscriptionPlans(retryOn401Token: false);
        }
      }
    } catch (e) {
      debugPrint('[API] Get Subscription Plans Error: $e');
    }
    return null;
  }

  /// Verifies a Google Play or App Store purchase with the backend ledger.
  /// `POST /api/subscription/verify`
  Future<SubscriptionPlan> verifySubscriptionPurchase(
    IapVerificationPayload payload, {
    bool retryOn401Token = true,
  }) async {
    final res = await http
        .post(
          Uri.parse('$baseUrl${ApiConstants.subscriptionVerify}'),
          headers: _headers(),
          body: jsonEncode(payload.toJson()),
        )
        .timeout(ApiConstants.connectTimeout);

    if (res.statusCode == 200 || res.statusCode == 201) {
      final decoded = jsonDecode(res.body);
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        final data = map['data'] is Map
            ? Map<String, dynamic>.from(map['data'] as Map)
            : map;
        return SubscriptionPlan.fromJson(
          data,
          fallbackAdConfig: SubscriptionService.instance.current.adConfig,
        );
      }
      throw ApiException(
        statusCode: res.statusCode,
        message: 'Unexpected response while verifying purchase.',
      );
    }

    if (res.statusCode == 401 && retryOn401Token) {
      final refreshed = await refreshTokenSilentlyOn401();
      if (refreshed) {
        return await verifySubscriptionPurchase(
          payload,
          retryOn401Token: false,
        );
      }
    }

    throw ApiException(
      statusCode: res.statusCode,
      code: _extractErrorCode(res.body),
      message: _extractErrorMessage(
        res.body,
        res.statusCode == 202
            ? 'Payment is pending confirmation.'
            : (res.statusCode == 409
                  ? 'This store subscription is already linked to a different account.'
                  : 'Could not verify your purchase right now. Please try again.'),
      ),
    );
  }

  /// Re-validates restored store purchase(s) with the backend.
  /// `POST /api/subscription/restore`
  Future<SubscriptionPlan?> restoreSubscriptionPurchases(
    List<IapVerificationPayload> payloads, {
    bool retryOn401Token = true,
  }) async {
    final res = await http
        .post(
          Uri.parse('$baseUrl${ApiConstants.subscriptionRestore}'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{
            'receipts': payloads.map((p) => p.toJson()).toList(),
            if (payloads.length == 1) ...payloads.first.toJson(),
          }),
        )
        .timeout(ApiConstants.connectTimeout);

    if (res.statusCode == 200 || res.statusCode == 201) {
      final decoded = jsonDecode(res.body);
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        final data = map['data'] is Map
            ? Map<String, dynamic>.from(map['data'] as Map)
            : map;
        if (SubscriptionPlan.containsPlanFields(data)) {
          return SubscriptionPlan.fromJson(
            data,
            fallbackAdConfig: SubscriptionService.instance.current.adConfig,
          );
        }
      }
      return null;
    }

    if (res.statusCode == 401 && retryOn401Token) {
      final refreshed = await refreshTokenSilentlyOn401();
      if (refreshed) {
        return await restoreSubscriptionPurchases(
          payloads,
          retryOn401Token: false,
        );
      }
    }

    throw ApiException(
      statusCode: res.statusCode,
      code: _extractErrorCode(res.body),
      message: _extractErrorMessage(
        res.body,
        res.statusCode == 409
            ? 'This store subscription is already linked to a different account.'
            : 'Could not restore purchases right now. Please try again.',
      ),
    );
  }

  /// Updates notification sound preference on server.
  /// PUT /auth/notification-sound
  Future<bool> updateNotificationSoundREST(String soundFileName) async {
    try {
      // Ensure file name ends with .wav
      String formattedFileName = soundFileName;
      if (!formattedFileName.endsWith('.wav')) {
        final dotIndex = formattedFileName.lastIndexOf('.');
        if (dotIndex != -1) {
          formattedFileName =
          '${formattedFileName.substring(0, dotIndex)}.wav';
        } else {
          formattedFileName = '$formattedFileName.wav';
        }
      }

      final body = {'sound': formattedFileName};
      final res = await http.put(
        Uri.parse('$baseUrl${ApiConstants.notificationSound}'),
        headers: _headers(),
        body: jsonEncode(body),
      );
      debugPrint(
        '[API] Notification sound update response (${res.statusCode}): ${res
            .body}',
      );
      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      debugPrint('[API] Notification sound update REST Error: $e');
      return false;
    }
  }

  /// Updates user profile on the server (`PUT /api/users/me`).
  Future<UserModel?> updateProfile({String? name, File? profileImage}) async {
    try {
      final uri = Uri.parse('$baseUrl/users/me');
      final request = http.MultipartRequest('PUT', uri);

      if (_authToken != null && _authToken!.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $_authToken';
      }

      if (name != null && name
          .trim()
          .isNotEmpty) {
        request.fields['name'] = name.trim();
      }

      if (profileImage != null && await profileImage.exists()) {
        final multipartFile = await http.MultipartFile.fromPath(
          'profile_image',
          profileImage.path,
        );
        request.files.add(multipartFile);
      }

      final streamedResponse = await request.send();
      final response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200 || response.statusCode == 201) {
        final decoded = jsonDecode(response.body);
        final data = decoded['data'] is Map<String, dynamic>
            ? decoded['data'] as Map<String, dynamic>
            : decoded is Map<String, dynamic>
            ? decoded
            : <String, dynamic>{};

        final updatedUser = UserModel.fromJson(data);
        _currentUser = updatedUser;

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_authUserKey, jsonEncode(updatedUser.toJson()));

        if (updatedUser.name.isNotEmpty) {
          await AppPreferences.setDisplayName(updatedUser.name);
        }
        if (updatedUser.avatar != null && updatedUser.avatar!.isNotEmpty) {
          await AppPreferences.setProfileImagePath(updatedUser.avatar!);
        }

        return updatedUser;
      } else {
        String cleanError = 'Failed to update profile (${response.statusCode})';
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map) {
            cleanError = decoded['message'] ?? decoded['error'] ?? cleanError;
          }
        } catch (_) {}
        throw Exception(cleanError);
      }
    } catch (e) {
      debugPrint('[API] Update Profile Error: $e');
      rethrow;
    }
  }

  /// Removes profile image on the server (`DELETE /api/users/me/avatar`).
  Future<UserModel?> deleteProfileImage() async {
    try {
      final uri = Uri.parse('$baseUrl/users/me/avatar');
      final res = await http.delete(
        uri,
        headers: _headers(),
      );

      if (res.statusCode == 200 || res.statusCode == 201) {
        final decoded = jsonDecode(res.body);
        final data = decoded['data'] is Map<String, dynamic>
            ? decoded['data'] as Map<String, dynamic>
            : decoded is Map<String, dynamic>
            ? decoded
            : <String, dynamic>{};

        final updatedUser = UserModel.fromJson(data);
        _currentUser = updatedUser;

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_authUserKey, jsonEncode(updatedUser.toJson()));

        await AppPreferences.setProfileImagePath('');

        return updatedUser;
      }
    } catch (e) {
      debugPrint('[API] Delete Profile Image Error: $e');
    }
    return null;
  }

  // ─── Users Endpoints ───────────────────────────────────────────────────────

  Future<List<UserModel>> searchUsers(String query) async {
    try {
      final url = Uri.parse('$baseUrl/users')
          .replace(queryParameters: {'q': query});
      final res = await http.get(url, headers: _headers());
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        final list = json['data'] is List ? json['data'] as List : [];
        return list.map((u) => UserModel.fromJson(u)).toList();
      }
    } catch (e) {
      debugPrint('[API] Search Users Error: $e');
    }
    return [];
  }

  /// Loads the registered user directory for group member selection.
  Future<List<UserModel>> getUsers() async {
    final firstPage = await getUsersPage(page: 1, limit: 20);
    final users = [...firstPage.users];
    for (var page = 2; page <= firstPage.totalPages; page++) {
      final nextPage = await getUsersPage(page: page, limit: firstPage.limit);
      users.addAll(nextPage.users);
    }
    return users;
  }

  Future<UserListPageModel> getUsersPage({
    int page = 1,
    int limit = 20,
    String query = '',
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/users/list').replace(
        queryParameters: {
          'page': page.toString(),
          'limit': limit.toString(),
          'q': query,
        },
      );
      final res = await http.get(uri, headers: _headers());
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        final data = decoded is Map ? decoded['data'] : null;
        final list = data is Map && data['users'] is List
            ? data['users'] as List
            : data is List
            ? data
            : const [];
        int readInt(dynamic value, int fallback) =>
            value is int
                ? value
                : int.tryParse(value?.toString() ?? '') ?? fallback;
        return UserListPageModel(
          users: list
              .whereType<Map>()
              .map(
                (user) => UserModel.fromJson(Map<String, dynamic>.from(user)),
          )
              .toList(),
          page: readInt(data is Map ? data['page'] : null, page),
          limit: readInt(data is Map ? data['limit'] : null, limit),
          total: readInt(data is Map ? data['total'] : null, list.length),
          totalPages: readInt(data is Map ? data['total_pages'] : null, 1),
        );
      }
      throw Exception('Unable to load user list. Please try again.');
    } catch (e) {
      debugPrint('[API] Get User List Error: $e');
      rethrow;
    }
  }

  Future<UserModel?> getUser(int id) async {
    try {
      final res = await http.get(
        Uri.parse('$baseUrl/users/$id'),
        headers: _headers(),
      );
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        final data = json['data'] is Map<String, dynamic>
            ? json['data'] as Map<String, dynamic>
            : json;
        return UserModel.fromJson(data);
      }
    } catch (e) {
      debugPrint('[API] Get User Error: $e');
    }
    return null;
  }

  // ─── Chats Endpoints ───────────────────────────────────────────────────────

  static const _themeHeaders = {'X-Chat-Theme-Version': '1'};

  Map<String, String> _chatHeaders() => {..._headers(), ..._themeHeaders};

  ServerChatListPageModel _cachePage(SharedChatThemes themes, ServerChatListPageModel page) {
    if (page.viewerId == 0 || themes.accountId == page.viewerId) {
      for (final chat in page.chats) {
        themes.apply(chat.id, chat.sharedTheme);
      }
    }
    return page;
  }

  void _cacheThemeResponse(SharedChatThemes themes, int chatId, String body) {
    if (body.isEmpty) return;
    try {
      final root = jsonDecode(body);
      if (root is! Map) return;
      final data = root['data'] ?? root;
      final item = data is Map ? data['chat'] ?? data : null;
      if (item is Map<String, dynamic>) {
        themes.apply(chatId, SharedChatTheme.fromJson(item));
      }
    } on FormatException {
      // Some legacy endpoints acknowledge the action without a JSON body.
    }
  }

  Future<ServerChatListPageModel> getChatsPage({
    int page = 1,
    int limit = 20,
  }) async {
    final themes = SharedChatThemes.active;
    try {
      final uri = Uri.parse('$baseUrl/chats')
          .replace(queryParameters: {'page': '$page', 'limit': '$limit'});
      debugPrint('[API] GET $uri');
      final res = await http.get(uri, headers: _chatHeaders());
      debugPrint('[API] GET $uri (${res.statusCode})');

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is List) {
          final chats = decoded
              .map(
                (c) =>
                ServerChatModel.fromJson(
                  c is Map<String, dynamic>
                      ? c
                      : Map<String, dynamic>.from(c as Map),
                ),
          )
              .toList();
          return _cachePage(themes, ServerChatListPageModel(
            page: page,
            limit: limit,
            total: chats.length,
            totalPages: 1,
            chats: chats,
          ));
        } else if (decoded is Map<String, dynamic>) {
          return _cachePage(themes, ServerChatListPageModel.fromJson(decoded));
        } else if (decoded is Map) {
          return _cachePage(themes, ServerChatListPageModel.fromJson(Map<String, dynamic>.from(decoded)));
        }
      }
      throw Exception('Unable to load chats. Please try again.');
    } catch (e) {
      debugPrint('[API] Get Chats Page Error (page=$page): $e');
      rethrow;
    }
  }

  Future<List<ServerChatModel>> getChats({int page = 1, int limit = 20}) async {
    try {
      final res = await getChatsPage(page: page, limit: limit);
      return res.chats;
    } catch (e) {
      debugPrint('[API] Get Chats Error: $e');
      return [];
    }
  }

  Future<ServerDeletedItemsResponse> getDeletedItemsPage({
    int page = 1,
    int limit = 20,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/chats/deleted').replace(
        queryParameters: {'type': 'all', 'page': '$page', 'limit': '$limit'},
      );
      debugPrint('[API] GET $uri');
      final res = await http.get(uri, headers: _chatHeaders());
      debugPrint('[API] GET $uri (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          return ServerDeletedItemsResponse.fromJson(decoded);
        } else if (decoded is Map) {
          return ServerDeletedItemsResponse.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }
      throw Exception('Unable to load deleted items.');
    } catch (e) {
      debugPrint('[API] Get Deleted Items Error: $e');
      rethrow;
    }
  }

  Future<ServerChatListPageModel> getDeletedChatsPage({
    int page = 1,
    int limit = 20,
  }) async {
    try {
      final res = await getDeletedItemsPage(page: page, limit: limit);
      return ServerChatListPageModel(
        page: res.page,
        limit: res.limit,
        total: res.chatsTotal,
        totalPages: res.chatsTotalPages,
        chats: res.chats,
      );
    } catch (e) {
      debugPrint('[API] Get Deleted Chats Error: $e');
      rethrow;
    }
  }

  Future<bool> recoverChat(int chatId) async {
    final themes = SharedChatThemes.active;
    try {
      final uri = Uri.parse('$baseUrl/chats/$chatId/recover');
      debugPrint('[API] POST $uri');
      final res = await http.post(uri, headers: _chatHeaders());
      debugPrint('[API] POST $uri (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200 || res.statusCode == 201) {
      _cacheThemeResponse(themes, chatId, res.body);
        await LocalChatStorage.instance.clearClearedAt(chatId.toString());
        unawaited(ServerChatManager.instance.syncChats());
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[API] Recover Chat Error ($chatId): $e');
      return false;
    }
  }

  /// Recovers a deleted message (`POST /api/messages/$messageId/recover`).
  Future<bool> recoverMessage(int messageId) async {
    try {
      final uri = Uri.parse('$baseUrl/messages/$messageId/recover');
      debugPrint('[API] POST $uri');
      final res = await http.post(uri, headers: _chatHeaders());
      debugPrint('[API] POST $uri (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200 || res.statusCode == 201) {
        unawaited(ServerChatManager.instance.syncChats());
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[API] Recover Message Error ($messageId): $e');
      return false;
    }
  }

  /// Permanently deletes messages (`DELETE /api/messages/permanent`).
  Future<PermanentDeleteResult> deleteMessagesPermanently(List<int> messageIds) async {
    if (messageIds.isEmpty) {
      return PermanentDeleteResult(success: true, deletedIds: [], errorMessages: []);
    }
    try {
      final uri = Uri.parse('$baseUrl/messages/permanent');
      final body = jsonEncode({'message_ids': messageIds});
      debugPrint('[API] DELETE $uri with body: $body');
      var res = await http.delete(uri, headers: _chatHeaders(), body: body);
      debugPrint('[API] DELETE $uri (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200 || res.statusCode == 201) {
        final List<int> deletedIds = [];
        final List<String> errorMessages = [];

        try {
          final decoded = jsonDecode(res.body);
          if (decoded is Map<String, dynamic> && decoded.containsKey('data')) {
            final data = decoded['data'];
            if (data is Map<String, dynamic>) {
              final deleted = data['deleted'];
              final failed = data['failed'];

              if (deleted is List) {
                for (final item in deleted) {
                  if (item is int) {
                    deletedIds.add(item);
                  } else if (item is String) {
                    final parsed = int.tryParse(item);
                    if (parsed != null) deletedIds.add(parsed);
                  } else if (item is Map) {
                    final idVal = item['message_id'] ?? item['id'];
                    if (idVal != null) {
                      final parsed = int.tryParse(idVal.toString());
                      if (parsed != null) deletedIds.add(parsed);
                    }
                  }
                }
              }

              if (failed is List) {
                for (final item in failed) {
                  if (item is Map && item.containsKey('error')) {
                    errorMessages.add(item['error'].toString());
                  } else if (item is String) {
                    errorMessages.add(item);
                  }
                }
              }
            }
          }
        } catch (e) {
          debugPrint('[API] Error parsing permanent delete response: $e');
        }

        // If server returned 200/201 and neither deleted nor failed lists were specified
        // (or failed was empty), assume all passed messageIds were deleted.
        if (deletedIds.isEmpty && errorMessages.isEmpty) {
          deletedIds.addAll(messageIds);
        }

        final overallSuccess = deletedIds.isNotEmpty;
        return PermanentDeleteResult(
          success: overallSuccess,
          deletedIds: deletedIds,
          errorMessages: errorMessages,
        );
      }

      // Fallback for single message ID if bulk endpoint returned status code other than 200/201
      if (messageIds.length == 1) {
        final singleId = messageIds.first;
        final fallbackUri = Uri.parse('$baseUrl/messages/$singleId/permanent');
        res = await http.delete(fallbackUri, headers: _chatHeaders());
        if (res.statusCode != 200 && res.statusCode != 201) {
          final legacyUri = Uri.parse('$baseUrl/messages/$singleId?type=permanent&delete_type=permanent');
          res = await http.delete(legacyUri, headers: _chatHeaders());
        }
        if (res.statusCode == 200 || res.statusCode == 201) {
          return PermanentDeleteResult(
            success: true,
            deletedIds: [singleId],
            errorMessages: [],
          );
        }
      }

      return PermanentDeleteResult(
        success: false,
        deletedIds: [],
        errorMessages: ['Failed to delete message(s) permanently (${res.statusCode})'],
      );
    } catch (e) {
      debugPrint('[API] Permanent Delete Messages Error ($messageIds): $e');
      return PermanentDeleteResult(
        success: false,
        deletedIds: [],
        errorMessages: ['Error deleting message(s): $e'],
      );
    }
  }

  /// Permanently deletes a single message (`DELETE /api/messages/permanent`).
  Future<bool> deleteMessagePermanently(int messageId) async {
    final result = await deleteMessagesPermanently([messageId]);
    return result.success;
  }

  /// Permanently deletes a chat (`DELETE /api/chats/$chatId/permanent`).
  Future<bool> deleteChatPermanently(int chatId) async {
    try {
      final uri = Uri.parse('$baseUrl/chats/$chatId/permanent');
      debugPrint('[API] DELETE $uri');
      final res = await http.delete(uri, headers: _chatHeaders());
      debugPrint('[API] DELETE $uri (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200 || res.statusCode == 201) {
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[API] Permanent Delete Chat Error ($chatId): $e');
      return false;
    }
  }

  Future<int> getUnreadCount() async {
    try {
      final res = await http.get(
        Uri.parse('$baseUrl/chats/unread-count'),
        headers: _chatHeaders(),
      );
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        final data = json['data'];
        if (data is Map && data.containsKey('unread')) {
          return data['unread'] as int;
        }
      }
    } catch (e) {
      debugPrint('[API] Unread Count Error: $e');
    }
    return 0;
  }

  Future<ServerChatModel> createDirectChat(int targetUserId) async {
    final themes = SharedChatThemes.active;
    final body = {'user_id': targetUserId};

    final url = '$baseUrl/chats/direct';
    debugPrint('[API] POST $url with body: ${jsonEncode(body)}');

    final res = await http.post(
      Uri.parse(url),
      headers: _chatHeaders(),
      body: jsonEncode(body),
    );

    debugPrint(
      '[API] Create Direct Chat Response (${res.statusCode}): ${res.body}',
    );

    if (res.statusCode == 200 || res.statusCode == 201) {
      final json = jsonDecode(res.body);
      final data = json['data'] is Map<String, dynamic>
          ? json['data'] as Map<String, dynamic>
          : (json is Map<String, dynamic> ? json : <String, dynamic>{});

      final chatHeadId =
      (data['chat_head_id'] ?? data['id'] ?? data['chat_id']) is int
          ? (data['chat_head_id'] ?? data['id'] ?? data['chat_id']) as int
          : int.tryParse(
        (data['chat_head_id'] ?? data['id'] ?? data['chat_id'])
            ?.toString() ??
            '',
      ) ??
          0;

      if (chatHeadId > 0) {
        _cacheThemeResponse(themes, chatHeadId, res.body);
        final details = await getChatDetails(chatHeadId);
        if (details != null) return details;
      }
      return ServerChatModel.fromJson(data);
    } else {
      debugPrint(
        '[API ERROR] Create Direct Chat Failed (${res.statusCode}): ${res
            .body}',
      );
      throw Exception('Unable to create direct chat. Please try again.');
    }
  }

  Future<ServerChatModel> createGroup({
    required String groupName,
    List<int>? memberIds,
    String? description,
    String joinMode = 'anyone',
    File? groupAvatarFile,
    String? groupAvatar,
  }) async {
    final url = '$baseUrl/chats/group';
    late final http.Response res;

    if (groupAvatarFile != null && await groupAvatarFile.exists()) {
      debugPrint('[API] POST $url (multipart) group=$groupName');
      final req = http.MultipartRequest('POST', Uri.parse(url));
      if (_authToken != null && _authToken!.isNotEmpty) {
        req.headers.addAll(_themeHeaders);
        req.headers['Authorization'] = 'Bearer $_authToken';
      }
      req.fields['group_name'] = groupName;
      req.fields['join_mode'] = joinMode;
      req.fields['member_ids'] = jsonEncode(memberIds ?? const <int>[]);
      if (description != null && description.trim().isNotEmpty) {
        req.fields['description'] = description.trim();
      }
      req.files.add(
        await http.MultipartFile.fromPath(
          'group_avatar',
          groupAvatarFile.path,
        ),
      );
      final streamed = await req.send();
      res = await http.Response.fromStream(streamed);
    } else {
      final body = <String, dynamic>{
        'group_name': groupName,
        'join_mode': joinMode,
        'member_ids': memberIds ?? const <int>[],
        if (description != null && description.trim().isNotEmpty)
          'description': description.trim(),
        if (groupAvatar != null) 'group_avatar': groupAvatar,
      };
      debugPrint('[API] POST $url with body: ${jsonEncode(body)}');
      res = await http.post(
        Uri.parse(url),
        headers: _chatHeaders(),
        body: jsonEncode(body),
      );
    }

    debugPrint('[API] Create Group Response (${res.statusCode}): ${res.body}');

    if (res.statusCode == 200 || res.statusCode == 201) {
      final json = jsonDecode(res.body);
      final data = json['data'] is Map<String, dynamic>
          ? json['data'] as Map<String, dynamic>
          : (json is Map<String, dynamic> ? json : <String, dynamic>{});

      final parsed = ServerChatModel.fromJson(data);
      if (parsed.members.isNotEmpty) {
        return parsed;
      }

      final chatHeadId = parsed.id;
      if (chatHeadId > 0) {
        final details = await getChatDetails(chatHeadId);
        if (details != null) {
          if (parsed.skippedUserIds.isEmpty) return details;
          return ServerChatModel(
            id: details.id,
            groupName: details.groupName,
            groupAvatar: details.groupAvatar,
            description: details.description,
            isGroup: details.isGroup,
            joinMode: details.joinMode,
            myRole: details.myRole,
            isCreator: details.isCreator,
            inviteCode: details.inviteCode,
            inviteUrl: details.inviteUrl,
            inviteWebUrl: details.inviteWebUrl,
            pendingRequestsCount: details.pendingRequestsCount,
            adminCount: details.adminCount,
            mediaCounts: details.mediaCounts,
            skippedUserIds: parsed.skippedUserIds,
            members: details.members,
            updatedAt: details.updatedAt,
            createdAt: details.createdAt,
            createdBy: details.createdBy,
            totalMembers: details.totalMembers,
            mediaTotal: details.mediaTotal,
            media: details.media,
            backgroundUrl: details.backgroundUrl,
            isBlocked: details.isBlocked,
            isLocked: details.isLocked,
          );
        }
      }
      return parsed;
    } else {
      debugPrint(
        '[API ERROR] Create Group Failed (${res.statusCode}): ${res.body}',
      );
      throw ApiException(
        statusCode: res.statusCode,
        code: _extractErrorCode(res.body),
        message: _extractErrorMessage(
          res.body,
          res.statusCode == 413
              ? 'Image too large'
              : 'Unable to create group. Please try again.',
        ),
      );
    }
  }

  Future<ServerChatModel?> getChatDetails(int chatId) async {
    final themes = SharedChatThemes.active;
    try {
      final res = await http.get(
        Uri.parse('$baseUrl/chats/$chatId'),
        headers: _chatHeaders(),
      );
      if (res.statusCode == 200) {
      _cacheThemeResponse(themes, chatId, res.body);
        final json = jsonDecode(res.body);
        final data = json['data'] is Map<String, dynamic> ? json['data'] : json;
        return ServerChatModel.fromJson(data);
      }
    } catch (e) {
      debugPrint('[API] Get Chat Details Error: $e');
    }
    return null;
  }

  Future<ServerChatModel> updateGroup({
    required int chatId,
    String? groupName,
    String? description,
    String? joinMode,
    File? groupAvatarFile,
    bool removeAvatar = false,
  }) async {
    final uri = Uri.parse('$baseUrl/chats/$chatId');
    late final http.Response res;

    if (groupAvatarFile != null && await groupAvatarFile.exists()) {
      final req = http.MultipartRequest('PATCH', uri);
      if (_authToken != null && _authToken!.isNotEmpty) {
        req.headers.addAll(_themeHeaders);
        req.headers['Authorization'] = 'Bearer $_authToken';
      }
      if (groupName != null) req.fields['group_name'] = groupName;
      if (description != null) req.fields['description'] = description;
      if (joinMode != null) req.fields['join_mode'] = joinMode;
      if (removeAvatar) req.fields['remove_avatar'] = 'true';
      req.files.add(
        await http.MultipartFile.fromPath(
          'group_avatar',
          groupAvatarFile.path,
        ),
      );
      final streamed = await req.send();
      res = await http.Response.fromStream(streamed);
    } else {
      final body = <String, dynamic>{
        if (groupName != null) 'group_name': groupName,
        if (description != null) 'description': description,
        if (joinMode != null) 'join_mode': joinMode,
        if (removeAvatar) 'remove_avatar': true,
      };
      res = await http.patch(
        uri,
        headers: _chatHeaders(),
        body: jsonEncode(body),
      );
    }

    if (res.statusCode == 200 || res.statusCode == 201) {
      final json = jsonDecode(res.body);
      final data = json['data'] is Map<String, dynamic>
          ? json['data'] as Map<String, dynamic>
          : (json is Map<String, dynamic> ? json : <String, dynamic>{});
      return ServerChatModel.fromJson(data);
    }

    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(
        res.body,
        res.statusCode == 413
            ? 'Image too large'
            : 'Failed to update group details.',
      ),
    );
  }

  Future<ServerChatModel?> deleteGroupAvatar(int chatId) async {
    final uri = Uri.parse('$baseUrl/chats/$chatId/avatar');
    final res = await http.delete(uri, headers: _chatHeaders());
    if (res.statusCode == 200 || res.statusCode == 204) {
      if (res.body.isEmpty) return await getChatDetails(chatId);
      final json = jsonDecode(res.body);
      final data = json['data'] is Map<String, dynamic>
          ? json['data'] as Map<String, dynamic>
          : null;
      if (data != null && (data['id'] != null || data['chat_head_id'] != null)) {
        return ServerChatModel.fromJson(data);
      }
      return await getChatDetails(chatId);
    }
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(res.body, 'Failed to remove group photo.'),
    );
  }

  Future<PaginatedMembersResponse> getGroupMembers(
    int chatId, {
    int page = 1,
    int limit = 50,
    String? search,
    String? role,
  }) async {
    final query = <String, String>{
      'page': '$page',
      'limit': '$limit',
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      if (role != null && role.trim().isNotEmpty) 'role': role.trim(),
    };
    final uri = Uri.parse('$baseUrl/chats/$chatId/members')
        .replace(queryParameters: query);
    final res = await http.get(uri, headers: _chatHeaders());
    if (res.statusCode == 200) {
      final decoded = jsonDecode(res.body);
      final data = decoded['data'] is Map
          ? Map<String, dynamic>.from(decoded['data'] as Map)
          : (decoded is Map<String, dynamic> ? decoded : <String, dynamic>{});
      final rawMembers = data['members'] ?? data['items'] ?? data['users'];
      final members = <UserModel>[];
      if (rawMembers is List) {
        for (final m in rawMembers) {
          if (m is Map) {
            members.add(UserModel.fromJson(Map<String, dynamic>.from(m)));
          }
        }
      }
      final pagination = data['pagination'] is Map
          ? PaginationMeta.fromJson(
              Map<String, dynamic>.from(data['pagination'] as Map),
            )
          : PaginationMeta(
              page: page,
              limit: limit,
              total: members.length,
              hasMore: false,
            );
      return PaginatedMembersResponse(
        members: members,
        pagination: pagination,
      );
    }
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(res.body, 'Failed to load members.'),
    );
  }

  Future<List<int>> addGroupMembersDetailed({
    required int chatId,
    required List<int> userIds,
  }) async {
    final res = await http.post(
      Uri.parse('$baseUrl/chats/$chatId/members'),
      headers: _chatHeaders(),
      body: jsonEncode({'user_ids': userIds}),
    );
    if (res.statusCode == 200 || res.statusCode == 201) {
      final decoded = jsonDecode(res.body);
      final data = decoded['data'] is Map
          ? Map<String, dynamic>.from(decoded['data'] as Map)
          : <String, dynamic>{};
      final rawAdded = data['added'];
      if (rawAdded is List) {
        return rawAdded
            .map((e) => e is int ? e : int.tryParse(e?.toString() ?? ''))
            .whereType<int>()
            .toList();
      }
      return userIds;
    }
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(res.body, 'Failed to add members.'),
    );
  }

  Future<bool> addGroupMembers({
    required int chatId,
    required List<int> userIds,
  }) async {
    try {
      await addGroupMembersDetailed(chatId: chatId, userIds: userIds);
      return true;
    } catch (e) {
      debugPrint('[API] Add Group Members Error: $e');
      return false;
    }
  }

  Future<void> updateGroupMemberRole({
    required int chatId,
    required int userId,
    required String role, // 'admin' | 'member'
  }) async {
    final res = await http.put(
      Uri.parse('$baseUrl/chats/$chatId/members/$userId/role'),
      headers: _chatHeaders(),
      body: jsonEncode({'role': role}),
    );
    if (res.statusCode == 200 || res.statusCode == 201) return;
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(res.body, 'Failed to update member role.'),
    );
  }

  Future<void> removeGroupMemberDetailed({
    required int chatId,
    required int userId,
  }) async {
    final res = await http.post(
      Uri.parse('$baseUrl/chats/$chatId/members/remove'),
      headers: _chatHeaders(),
      body: jsonEncode({'user_id': userId}),
    );
    if (res.statusCode == 200 || res.statusCode == 201 || res.statusCode == 204) {
      return;
    }
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(res.body, 'Failed to remove member.'),
    );
  }

  Future<bool> removeGroupMember({
    required int chatId,
    required int userId,
  }) async {
    try {
      await removeGroupMemberDetailed(chatId: chatId, userId: userId);
      return true;
    } catch (e) {
      debugPrint('[API] Remove Group Member Error: $e');
      return false;
    }
  }

  Future<void> leaveGroup(int chatId) async {
    final res = await http.post(
      Uri.parse('$baseUrl/chats/$chatId/leave'),
      headers: _chatHeaders(),
    );
    if (res.statusCode == 200 || res.statusCode == 201 || res.statusCode == 204) {
      return;
    }
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(res.body, 'Failed to leave group.'),
    );
  }

  Future<GroupJoinPreviewModel> previewGroupInvite(String code) async {
    final uri = Uri.parse('$baseUrl/chats/join/preview')
        .replace(queryParameters: {'code': code});
    final res = await http.get(uri, headers: _chatHeaders());
    if (res.statusCode == 200) {
      final decoded = jsonDecode(res.body);
      final data = decoded['data'] is Map
          ? Map<String, dynamic>.from(decoded['data'] as Map)
          : (decoded is Map<String, dynamic> ? decoded : <String, dynamic>{});
      return GroupJoinPreviewModel.fromJson(data);
    }
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(
        res.body,
        res.statusCode == 404
            ? 'This invite link is invalid or has expired'
            : 'Unable to load group invite.',
      ),
    );
  }

  Future<GroupJoinResultModel> joinGroupByCode(String code) async {
    final res = await http.post(
      Uri.parse('$baseUrl/chats/join'),
      headers: _chatHeaders(),
      body: jsonEncode({'code': code}),
    );
    if (res.statusCode == 200 ||
        res.statusCode == 201 ||
        res.statusCode == 202) {
      final decoded = jsonDecode(res.body);
      final data = decoded['data'] is Map
          ? Map<String, dynamic>.from(decoded['data'] as Map)
          : (decoded is Map<String, dynamic> ? decoded : <String, dynamic>{});
      return GroupJoinResultModel.fromJson(data);
    }
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(
        res.body,
        res.statusCode == 404
            ? 'This invite link is invalid or has expired'
            : 'Unable to join group.',
      ),
    );
  }

  Future<Map<String, String?>> resetGroupInvite(int chatId) async {
    final res = await http.post(
      Uri.parse('$baseUrl/chats/$chatId/invite/reset'),
      headers: _chatHeaders(),
    );
    if (res.statusCode == 200 || res.statusCode == 201) {
      final decoded = jsonDecode(res.body);
      final data = decoded['data'] is Map
          ? Map<String, dynamic>.from(decoded['data'] as Map)
          : (decoded is Map<String, dynamic> ? decoded : <String, dynamic>{});
      return {
        'invite_code': (data['invite_code'] ?? data['inviteCode'])?.toString(),
        'invite_url': (data['invite_url'] ?? data['inviteUrl'])?.toString(),
        'invite_web_url':
            (data['invite_web_url'] ?? data['inviteWebUrl'])?.toString(),
      };
    }
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(res.body, 'Failed to reset invite link.'),
    );
  }

  Future<GroupJoinRequestsPageModel> getJoinRequests(
    int chatId, {
    String status = 'pending',
    int page = 1,
    int limit = 30,
  }) async {
    final uri = Uri.parse('$baseUrl/chats/$chatId/join-requests').replace(
      queryParameters: {
        'status': status,
        'page': '$page',
        'limit': '$limit',
      },
    );
    final res = await http.get(uri, headers: _chatHeaders());
    if (res.statusCode == 200) {
      final decoded = jsonDecode(res.body);
      final data = decoded['data'] is Map
          ? Map<String, dynamic>.from(decoded['data'] as Map)
          : (decoded is Map<String, dynamic> ? decoded : <String, dynamic>{});
      final rawItems = data['items'] ?? data['requests'] ?? const [];
      final items = <GroupJoinRequestModel>[];
      if (rawItems is List) {
        for (final item in rawItems) {
          if (item is Map) {
            items.add(
              GroupJoinRequestModel.fromJson(Map<String, dynamic>.from(item)),
            );
          }
        }
      }
      final pagination = data['pagination'] is Map
          ? PaginationMeta.fromJson(
              Map<String, dynamic>.from(data['pagination'] as Map),
            )
          : PaginationMeta(
              page: page,
              limit: limit,
              total: items.length,
              hasMore: false,
            );
      return GroupJoinRequestsPageModel(items: items, pagination: pagination);
    }
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(
        res.body,
        'Failed to load join requests.',
      ),
    );
  }

  Future<void> approveJoinRequest({
    required int chatId,
    required int requestId,
  }) async {
    final res = await http.post(
      Uri.parse('$baseUrl/chats/$chatId/join-requests/$requestId/approve'),
      headers: _chatHeaders(),
    );
    if (res.statusCode == 200 || res.statusCode == 201) return;
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(res.body, 'Failed to approve request.'),
    );
  }

  Future<void> rejectJoinRequest({
    required int chatId,
    required int requestId,
  }) async {
    final res = await http.post(
      Uri.parse('$baseUrl/chats/$chatId/join-requests/$requestId/reject'),
      headers: _chatHeaders(),
    );
    if (res.statusCode == 200 || res.statusCode == 201) return;
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(res.body, 'Failed to reject request.'),
    );
  }

  Future<void> cancelMyJoinRequest(int chatId) async {
    final res = await http.delete(
      Uri.parse('$baseUrl/chats/$chatId/join-requests/me'),
      headers: _chatHeaders(),
    );
    if (res.statusCode == 200 || res.statusCode == 204) return;
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(res.body, 'Failed to cancel join request.'),
    );
  }

  Future<ChatMediaTabPageModel> getChatMediaTab(
    int chatId, {
    required String tab, // 'media' | 'documents' | 'links'
    int page = 1,
    int limit = 30,
  }) async {
    final uri = Uri.parse('$baseUrl/chats/$chatId/media').replace(
      queryParameters: {
        'tab': tab,
        'page': '$page',
        'limit': '$limit',
      },
    );
    final res = await http.get(uri, headers: _chatHeaders());
    if (res.statusCode == 200) {
      final decoded = jsonDecode(res.body);
      final data = decoded['data'] is Map
          ? Map<String, dynamic>.from(decoded['data'] as Map)
          : (decoded is Map<String, dynamic> ? decoded : <String, dynamic>{});
      return ChatMediaTabPageModel.fromJson(data);
    }
    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(res.body, 'Failed to load chat media.'),
    );
  }

  Future<bool> deleteGroup(int chatId) async {
    try {
      final res = await http.delete(
        Uri.parse('$baseUrl/chats/$chatId'),
        headers: _chatHeaders(),
      );
      return res.statusCode == 200 || res.statusCode == 204;
    } catch (e) {
      debugPrint('[API] Delete Group Error: $e');
      return false;
    }
  }

  Future<void> updateChatTheme(
    int chatId, {
    File? image,
    String? bubbleColor,
    bool removeBackground = false,
    bool resetBubbleColor = false,
  }) async {
    final themes = SharedChatThemes.active;
    final token = authToken;
    if (token == null || token.isEmpty || themes.accountId != currentUserId) {
      throw ApiException(statusCode: 401, message: 'Sign in to edit this chat.');
    }
    if ((image != null && removeBackground) ||
        (bubbleColor != null && resetBubbleColor) ||
        (bubbleColor != null && !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(bubbleColor)) ||
        (image == null && bubbleColor == null && !removeBackground && !resetBubbleColor)) {
      throw ApiException(statusCode: 400, message: 'Choose a valid theme change.');
    }
    final request = http.MultipartRequest(
      'PUT', Uri.parse('$baseUrl/chats/$chatId/background'),
    );
    request.headers.addAll({..._themeHeaders, 'Authorization': 'Bearer $token'});
    if (bubbleColor != null) request.fields['bubble_color'] = bubbleColor.toUpperCase();
    if (removeBackground) request.fields['remove_background'] = 'true';
    if (resetBubbleColor) request.fields['reset_bubble_color'] = 'true';
    const imageError = 'Choose a JPG, PNG or WEBP image.';
    if (image != null) {
      final type = switch (image.path.split('.').last.toLowerCase()) {
        'jpg' || 'jpeg' => 'jpeg',
        'png' => 'png',
        'webp' => 'webp',
        _ => throw ApiException(statusCode: 415, message: imageError),
      };
      request.files.add(await http.MultipartFile.fromPath(
        'background_image', image.path, contentType: http.MediaType('image', type),
      ));
    }
    final res = await request.send().then(http.Response.fromStream)
        .timeout(const Duration(seconds: 45));
    debugPrint('[API] PUT /chats/$chatId/background response status=${res.statusCode}, body=${res.body}');
    if (themes != SharedChatThemes.active) {
      throw ApiException(statusCode: 401, message: 'The active account changed.');
    }
    Map<String, dynamic> body = {};
    try {
      final json = jsonDecode(res.body);
      if (json is Map<String, dynamic>) body = json;
    } on FormatException {
      // A proxy may return plain text for upload errors.
    }
    if (res.statusCode != 200 && res.statusCode != 201) {
      final message = switch (res.statusCode) {
        409 => 'Shared themes are unavailable right now.',
        415 => imageError,
        403 when body['code'] == 'CHAT_BLOCKED' => 'Themes are disabled for blocked chats.',
        403 => 'You do not have permission to change this theme.',
        _ => _extractErrorMessage(res.body, 'Could not update the chat theme.'),
      };
      throw ApiException(statusCode: res.statusCode, message: message);
    }
    final data = body['data'];
    if (data is! Map<String, dynamic> || data['id'] != chatId ||
        data['theme_version'] is! int || body['success'] == false) {
      throw ApiException(statusCode: 502, message: 'Could not confirm the shared theme.');
    }
    final theme = SharedChatTheme.fromJson(data);
    if (theme.version == null ||
        (image != null && theme.backgroundUrl == null) ||
        (bubbleColor != null && theme.bubbleColor != bubbleColor.toUpperCase()) ||
        (removeBackground && (!data.containsKey('background_url') || data['background_url'] != null)) ||
        (resetBubbleColor && (!data.containsKey('bubble_color') || data['bubble_color'] != null))) {
      throw ApiException(statusCode: 502, message: 'The server did not confirm your changes.');
    }
    themes.apply(chatId, theme);
  }

  // ─── Messages Endpoints ────────────────────────────────────────────────────

  /// Fetches paginated chat messages from GET /chats/:chatId/messages?page={page}&limit={limit}
  Future<ServerMessagesPageModel> getMessagesPage(int chatId, {
    int page = 1,
    int limit = 20,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/chats/$chatId/messages')
          .replace(queryParameters: {'page': '$page', 'limit': '$limit'});
      debugPrint('[API] GET $uri');
      final res = await http.get(uri, headers: _chatHeaders());
      if (kDebugMode) {
        debugPrint('[API] GET $uri (${res.statusCode}) length=${res.bodyBytes.length}');
      }

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        final json = decoded is Map
            ? Map<String, dynamic>.from(decoded)
            : <String, dynamic>{};
        final data = json['data'] is Map
            ? Map<String, dynamic>.from(json['data'] as Map)
            : json;
        return ServerMessagesPageModel.fromJson(data);
      }
      throw Exception('Unable to load chat messages. Please try again.');
    } catch (e) {
      debugPrint('[API] Get Messages Page Error ($chatId, page=$page): $e');
      rethrow;
    }
  }

  Future<List<ServerMessageModel>> getMessages(int chatId, {
    int? limit,
    int? page,
    String? before,
  }) async {
    try {
      final res = await getMessagesPage(
        chatId,
        page: page ?? 1,
        limit: limit ?? 20,
      );
      return res.messages;
    } catch (e) {
      debugPrint('[API] Get Messages Error: $e');
      return [];
    }
  }

  Future<ServerMessageModel> sendMessageREST({
    required int chatId,
    required String message,
    File? file,
    String? filePath,
    String? fileName,
    String? fileType,
    int? replyToId,
    String? clientId,
    List<Map<String, String>>? links,
    void Function(int bytesSent, int totalBytes)? onProgress,
    Duration? timeout,
    bool retryOn401Token = true,
  }) async {
    final url = '$baseUrl/chats/$chatId/messages';

    if (file != null && await file.exists()) {
      debugPrint('[API] POST $url (Multipart File: ${file.path})');
      final req = MultipartRequestWithProgress(
        'POST',
        Uri.parse(url),
        onProgress: onProgress,
      );
      if (_authToken != null) {
        req.headers.addAll(_themeHeaders);
        req.headers['Authorization'] = 'Bearer $_authToken';
      }
      req.fields['message'] = message;
      if (replyToId != null) req.fields['reply_to_id'] = replyToId.toString();
      if (clientId != null) req.fields['client_id'] = clientId;
      if (fileType != null) req.fields['file_type'] = fileType;
      if (fileName != null) req.fields['file_name'] = fileName;
      if (links != null && links.isNotEmpty) {
        req.fields['links'] = jsonEncode(links);
      }

      req.files.add(
        await http.MultipartFile.fromPath(
          'file',
          file.path,
          filename: fileName ?? file.path.split(RegExp(r'[/\\]')).last,
        ),
      );

      final streamedRes = await req
          .send()
          .timeout(timeout ?? const Duration(seconds: 60));
      final res = await http.Response.fromStream(streamedRes)
          .timeout(const Duration(seconds: 30));

      debugPrint(
        '[API] Send Message with File Response (${res.statusCode}): ${res.body}',
      );

      if (res.statusCode == 401 && retryOn401Token) {
        final refreshed = await refreshTokenSilentlyOn401();
        if (refreshed) {
          return sendMessageREST(
            chatId: chatId,
            message: message,
            file: file,
            filePath: filePath,
            fileName: fileName,
            fileType: fileType,
            replyToId: replyToId,
            clientId: clientId,
            links: links,
            onProgress: onProgress,
            timeout: timeout,
            retryOn401Token: false,
          );
        }
      }

      if (res.statusCode == 200 || res.statusCode == 201) {
        final json = jsonDecode(res.body);
        final data = json['data'] is Map<String, dynamic>
            ? json['data'] as Map<String, dynamic>
            : (json is Map<String, dynamic> ? json : <String, dynamic>{});
        return ServerMessageModel.fromJson(data);
      } else {
        debugPrint(
          '[API ERROR] Send Message with File Failed (${res.statusCode}): ${res.body}',
        );
        throw ApiException(
          statusCode: res.statusCode,
          message: _extractErrorMessage(
            res.body,
            'Failed to send attachment. Please try again.',
          ),
        );
      }
    } else {
      final effectiveClientId =
          clientId ?? 'local_${DateTime.now().millisecondsSinceEpoch}';
      final body = {
        'message': message,
        'reply_to_id': replyToId,
        'client_id': effectiveClientId,
        if (filePath != null) 'file_path': filePath,
        if (fileName != null) 'file_name': fileName,
        if (fileType != null) 'file_type': fileType,
        if (links != null && links.isNotEmpty) 'links': links,
      };

      debugPrint('[API] POST $url with body: ${jsonEncode(body)}');

      final res = await http
          .post(
            Uri.parse(url),
            headers: _chatHeaders(),
            body: jsonEncode(body),
          )
          .timeout(timeout ?? const Duration(seconds: 12));

      debugPrint(
        '[API] Send Message Response (${res.statusCode}): ${res.body}',
      );

      if (res.statusCode == 401 && retryOn401Token) {
        final refreshed = await refreshTokenSilentlyOn401();
        if (refreshed) {
          return sendMessageREST(
            chatId: chatId,
            message: message,
            file: file,
            filePath: filePath,
            fileName: fileName,
            fileType: fileType,
            replyToId: replyToId,
            clientId: effectiveClientId,
            links: links,
            onProgress: onProgress,
            timeout: timeout,
            retryOn401Token: false,
          );
        }
      }

      if (res.statusCode == 200 || res.statusCode == 201) {
        final json = jsonDecode(res.body);
        final data = json['data'] is Map<String, dynamic>
            ? json['data'] as Map<String, dynamic>
            : (json is Map<String, dynamic> ? json : <String, dynamic>{});
        return ServerMessageModel.fromJson(data);
      } else {
        debugPrint(
          '[API ERROR] Send Message Failed (${res.statusCode}): ${res.body}',
        );
        throw ApiException(
          statusCode: res.statusCode,
          message: _extractErrorMessage(
            res.body,
            'Failed to send message. Please try again.',
          ),
        );
      }
    }
  }

  Future<Map<String, dynamic>?> markChatRead(
    int chatId, {
    bool retryOn401Token = true,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/chats/$chatId/read');
      var res = await http.post(uri, headers: _chatHeaders());
      if (res.statusCode == 404 || res.statusCode == 405) {
        res = await http.put(uri, headers: _chatHeaders());
      }
      if (res.statusCode == 401 && retryOn401Token) {
        final refreshed = await refreshTokenSilentlyOn401();
        if (refreshed) {
          return await markChatRead(chatId, retryOn401Token: false);
        }
      }
      if (res.statusCode == 200 || res.statusCode == 201) {
        final json = jsonDecode(res.body);
        return json is Map<String, dynamic> ? json : null;
      }
    } catch (e) {
      debugPrint('[API] Mark Chat Read Error: $e');
    }
    return null;
  }

  Future<bool> deleteChatREST(int chatId, {bool deleteChat = true}) async {
    try {
      final uri = Uri.parse('$baseUrl/chats/$chatId/messages').replace(
        queryParameters: deleteChat ? {'delete_chat': 'true'} : null,
      );
      final res = await http.delete(
        uri,
        headers: _chatHeaders(),
      );
      return res.statusCode == 200 || res.statusCode == 204;
    } catch (e) {
      debugPrint('[API] Delete Chat REST Error: $e');
      return false;
    }
  }

  Future<bool> clearChatREST(int chatId, {bool deleteChat = false}) async {
    return deleteChatREST(chatId, deleteChat: deleteChat);
  }

  Future<bool> editMessageREST({
    required int messageId,
    required String message,
  }) async {
    try {
      final body = {'message': message};
      final res = await http.put(
        Uri.parse('$baseUrl/messages/$messageId'),
        headers: _chatHeaders(),
        body: jsonEncode(body),
      );
      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      debugPrint('[API] Edit Message REST Error: $e');
      return false;
    }
  }

  Future<bool> deleteMessageREST(int messageId, {int type = 1}) async {
    try {
      final uri = Uri.parse(
          '$baseUrl/messages/$messageId?type=$type&delete_type=$type');
      final res = await http.delete(
        uri,
        headers: _chatHeaders(),
        body: jsonEncode({'type': type, 'delete_type': type}),
      );
      return res.statusCode == 200 || res.statusCode == 204;
    } catch (e) {
      debugPrint('[API] Delete Message REST Error: $e');
      return false;
    }
  }

  Future<bool> reactMessageREST({
    required int messageId,
    required String chatReact,
  }) async {
    try {
      // The API writes this value directly into a PostgreSQL JSON column.
      // Encode the emoji as a JSON string within the request JSON so the DB
      // receives a valid JSON value (matches the working Postman payload).
      final body = {'chat_react': jsonEncode(chatReact)};
      final res = await http.post(
        Uri.parse('$baseUrl/messages/$messageId/react'),
        headers: _chatHeaders(),
        body: jsonEncode(body),
      );
      debugPrint(
        '[API] React Message Response (${res.statusCode}): ${res.body}',
      );
      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      debugPrint('[API] React Message REST Error: $e');
      return false;
    }
  }

  /// Sets disappearing messages setting for a chat head.
  /// PUT /chats/:chatId/disappear
  Future<Map<String, dynamic>?> setDisappearingMessagesREST({
    required int chatId,
    required int disappearType,
  }) async {
    final themes = SharedChatThemes.active;
    try {
      final body = {'disappear_type': disappearType};
      final res = await http.put(
        Uri.parse('$baseUrl/chats/$chatId/disappear'),
        headers: _chatHeaders(),
        body: jsonEncode(body),
      );
      debugPrint('[API] Disappear Response (${res.statusCode}): ${res.body}');
      if (res.statusCode == 200 || res.statusCode == 201) {
      _cacheThemeResponse(themes, chatId, res.body);
        final json = jsonDecode(res.body);
        if (json is Map<String, dynamic>) return json;
      }
      return null;
    } catch (e) {
      debugPrint('[API] Disappear REST Error: $e');
      return null;
    }
  }

  /// Marks messages as delivered for a specific chat head.
  /// POST /chats/delivered
  Future<List<int>?> markDeliveredREST({
    required int chatId,
    int? messageId,
    bool retryOn401Token = true,
  }) async {
    try {
      final body = <String, dynamic>{
        'chat_head_id': chatId,
        'chat_id': chatId,
        'chatId': chatId,
        if (messageId != null && messageId > 0) 'message_id': messageId,
      };
      final res = await http.post(
        Uri.parse('$baseUrl${ApiConstants.delivered}'),
        headers: _chatHeaders(),
        body: jsonEncode(body),
      );
      debugPrint(
        '[API] Mark Delivered Response (${res.statusCode}): ${res.body}',
      );
      if (res.statusCode == 401 && retryOn401Token) {
        final refreshed = await refreshTokenSilentlyOn401();
        if (refreshed) {
          return await markDeliveredREST(
            chatId: chatId,
            messageId: messageId,
            retryOn401Token: false,
          );
        }
      }
      if (res.statusCode == 200 || res.statusCode == 201) {
        final json = jsonDecode(res.body);
        if (json is Map<String, dynamic>) {
          final data = json['data'];
          if (data is Map<String, dynamic> && data['delivered'] is List) {
            final list = (data['delivered'] as List)
                .map((e) => int.tryParse(e.toString()) ?? 0)
                .where((id) => id > 0)
                .toList();
            return list;
          }
        }
        return [];
      }
      return null;
    } catch (e) {
      debugPrint('[API] Mark Delivered REST Error: $e');
      return null;
    }
  }

  /// Saves or unsaves a message.
  /// PUT /chats/:chatId/messages/:messageId/save
  Future<bool> saveMessageREST({
    required int chatId,
    required int messageId,
    required bool isSaved,
  }) async {
    try {
      final body = {'is_saved': isSaved};
      final res = await http.put(
        Uri.parse('$baseUrl/chats/$chatId/messages/$messageId/save'),
        headers: _chatHeaders(),
        body: jsonEncode(body),
      );
      debugPrint(
        '[API] Save Message Response (${res.statusCode}): ${res.body}',
      );
      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      debugPrint('[API] Save Message REST Error: $e');
      return false;
    }
  }

  /// Fetches delivery & read receipts for a message.
  /// GET /chats/:chatId/messages/:messageId/info
  Future<MessageInfoModel> getMessageInfo({
    required int chatId,
    required int messageId,
    bool retryOn401Token = true,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl${ApiConstants.messageInfo(chatId, messageId)}');
      final res = await http
          .get(uri, headers: _chatHeaders())
          .timeout(ApiConstants.connectTimeout);

      if (res.statusCode == 200 || res.statusCode == 201) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          return MessageInfoModel.fromJson(decoded, chatId: chatId);
        }
        if (decoded is Map) {
          return MessageInfoModel.fromJson(
            Map<String, dynamic>.from(decoded),
            chatId: chatId,
          );
        }
        throw ApiException(
          statusCode: res.statusCode,
          message: 'Unexpected response format from server.',
        );
      }

      if (res.statusCode == 401 && retryOn401Token) {
        final refreshed = await refreshTokenSilentlyOn401();
        if (refreshed) {
          return await getMessageInfo(
            chatId: chatId,
            messageId: messageId,
            retryOn401Token: false,
          );
        }
      }

      throw ApiException(
        statusCode: res.statusCode,
        message: _extractErrorMessage(
          res.body,
          'Could not load message info.',
        ),
      );
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw NetworkException(
        'Connection timed out while loading message info.',
      );
    } on SocketException {
      throw NetworkException('No internet connection.');
    } catch (e) {
      if (e is NetworkException) rethrow;
      throw NetworkException('Unable to load message info.');
    }
  }

  // ─── Files Endpoints ───────────────────────────────────────────────────────

  /// Creates a folder in the vault (`POST /api/uploads/folder`).
  Future<UploadItemModel?> createFolder({
    required String name,
    required String folder,
    int? parentId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/uploads/folder');
      debugPrint('[API] POST $uri (Name: $name, Folder: $folder, ParentId: $parentId)');

      final bodyMap = <String, dynamic>{
        'name': name,
        'folder': folder,
      };
      if (parentId != null) {
        bodyMap['parent_id'] = parentId;
      }

      final res = await http.post(
        uri,
        headers: _headers(),
        body: jsonEncode(bodyMap),
      );

      debugPrint('[API] POST $uri (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200 || res.statusCode == 201) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) {
          final data = decoded['data'];
          if (data is Map<String, dynamic>) {
            return UploadItemModel.fromJson(data);
          }
        }
      }
    } catch (e) {
      debugPrint('[API] Create Folder Error: $e');
    }
    return null;
  }

  /// Renames an uploaded file or folder (`PUT /api/uploads/{id}`).
  Future<UploadItemModel?> renameUpload({
    required int id,
    required String newName,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/uploads/$id');
      debugPrint('[API] PUT $uri (NewName: $newName)');

      final res = await http.put(
        uri,
        headers: _headers(),
        body: jsonEncode({'name': newName}),
      );

      debugPrint('[API] PUT $uri (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) {
          final data = decoded['data'];
          if (data is Map<String, dynamic>) {
            return UploadItemModel.fromJson(data);
          }
        }
      }
    } catch (e) {
      debugPrint('[API] Rename Upload Error: $e');
    }
    return null;
  }

  /// Fetches paginated uploads for a given folder type ('image', 'video', 'audio', 'doc') and optional parentId.
  Future<UploadsResponseModel> getUploads({
    required String folder,
    int? parentId,
    int page = 1,
    int limit = 20,
  }) async {
    try {
      final queryParams = <String, String>{
        'folder': folder,
        'page': page.toString(),
        'limit': limit.toString(),
        't': '1',
      };
      if (parentId != null) {
        queryParams['parent_id'] = parentId.toString();
      }

      final uri = Uri.parse('$baseUrl/uploads').replace(
        queryParameters: queryParams,
      );

      debugPrint('[API] GET $uri');
      final res = await http.get(uri, headers: _headers());
      debugPrint('[API] GET $uri (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        final json = decoded is Map
            ? Map<String, dynamic>.from(decoded)
            : <String, dynamic>{};
        final data = json['data'] is Map
            ? Map<String, dynamic>.from(json['data'] as Map)
            : json;
        return UploadsResponseModel.fromJson(data, requestedFolder: folder);
      } else {
        throw Exception('Failed to load $folder files. Please try again.');
      }
    } catch (e) {
      debugPrint('[API] Get Uploads Error ($folder, parent: $parentId): $e');
      rethrow;
    }
  }

  Future<String?> uploadFile(
    File file, {
    int? parentId,
    String? folder,
    String? filename,
    void Function(int bytesSent, int totalBytes)? onProgress,
  }) async {
    final item = await uploadVaultFile(
      file,
      parentId: parentId,
      folder: folder,
      filename: filename,
      onProgress: onProgress,
    );
    return item?.filePath.isNotEmpty == true ? item!.filePath : item?.url;
  }

  /// Uploads a file to POST /upload and returns the parsed [UploadItemModel]
  Future<UploadItemModel?> uploadVaultFile(
    File file, {
    int? parentId,
    String? folder,
    String? filename,
    void Function(int bytesSent, int totalBytes)? onProgress,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/upload');
      debugPrint('[API] POST $uri (File: ${file.path}, parentId: $parentId, folder: $folder)');

      final req = MultipartRequestWithProgress(
        'POST',
        uri,
        onProgress: onProgress,
      );
      if (_authToken != null) {
        req.headers['Authorization'] = 'Bearer $_authToken';
      }
      if (parentId != null) {
        req.fields['parent_id'] = parentId.toString();
      } else {
        req.fields['parent_id'] = '0';
      }
      if (folder != null && folder.isNotEmpty) {
        req.fields['folder'] = folder;
      }
      req.files.add(
        await http.MultipartFile.fromPath(
          'file',
          file.path,
          filename: filename ?? file.path
              .split(RegExp(r'[/\\]'))
              .last,
        ),
      );

      final streamedRes = await req.send();
      final res = await http.Response.fromStream(streamedRes);

      debugPrint('[API] POST $uri (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200 || res.statusCode == 201) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) {
          final data = decoded['data'];
          if (data is Map<String, dynamic>) {
            return UploadItemModel.fromJson(data);
          }
          if (data is String && data.isNotEmpty) {
            return UploadItemModel(
              id: 0,
              filePath: data,
              folder: folder ?? '',
              fileName: filename ?? file.path
                  .split(RegExp(r'[/\\]'))
                  .last,
              fileType: '',
              fileSize: await file.length(),
              createdAt: DateTime.now().toIso8601String(),
              url: data,
            );
          }
        }
        debugPrint(
          '[API] Upload succeeded but response data unexpected: ${res.body}',
        );
      } else {
        debugPrint('[API] Upload failed (${res.statusCode}): ${res.body}');
      }
    } catch (e) {
      debugPrint('[API] Upload File Error: $e');
    }
    return null;
  }

  /// Deletes an uploaded file by ID or path
  Future<bool> deleteUploadFile(int id, {String? filePath}) async {
    try {
      final uri = Uri.parse('$baseUrl/uploads/$id');
      debugPrint('[API] DELETE $uri');

      var res = await http.delete(uri, headers: _headers());
      debugPrint('[API] DELETE $uri (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200 || res.statusCode == 204) return true;
      if (filePath != null && filePath.isNotEmpty) {
        final clean = filePath.replaceFirst(RegExp(r'^/+'), '');
        final fileUri = Uri.parse('$baseUrl/files/$clean');
        debugPrint('[API] DELETE $fileUri');

        res = await http.delete(fileUri, headers: _headers());
        debugPrint('[API] DELETE $fileUri (${res.statusCode}): ${res.body}');

        if (res.statusCode == 200 || res.statusCode == 204) return true;
      }
    } catch (e) {
      debugPrint('[API] Delete Upload File Error: $e');
    }
    return false;
  }

  /// Blocks a user (`POST /api/users/$userId/block`).
  Future<bool> blockUser(int userId) async {
    try {
      final uri = Uri.parse('$baseUrl/users/$userId/block');
      debugPrint('[API] POST $uri');
      final res = await http.post(uri, headers: _headers());
      debugPrint('[API] Block user response (${res.statusCode}): ${res.body}');
      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      debugPrint('[API] Block user error: $e');
      return false;
    }
  }

  /// Unblocks a user (`POST /api/users/$userId/unblock`).
  Future<bool> unblockUser(int userId) async {
    try {
      final uri = Uri.parse('$baseUrl/users/$userId/unblock');
      debugPrint('[API] POST $uri');
      final res = await http.post(uri, headers: _headers());
      debugPrint(
          '[API] Unblock user response (${res.statusCode}): ${res.body}');
      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      debugPrint('[API] Unblock user error: $e');
      return false;
    }
  }

  /// Fetches list of blocked users (`GET /api/users/blocked`).
  Future<List<UserModel>> getBlockedUsers() async {
    try {
      final uri = Uri.parse('$baseUrl/users/blocked');
      debugPrint('[API] GET $uri');
      final res = await http.get(uri, headers: _headers());
      debugPrint(
          '[API] Get blocked users response (${res.statusCode}): ${res.body}');
      if (res.statusCode == 200 || res.statusCode == 201) {
        final decoded = jsonDecode(res.body);
        final data = decoded['data'] is Map<String, dynamic>
            ? decoded['data'] as Map<String, dynamic>
            : <String, dynamic>{};
        final rawUsers = data['users'] ?? decoded['users'] ?? decoded['items'];
        if (rawUsers is List) {
          return rawUsers
              .whereType<Map<String, dynamic>>()
              .map((u) => UserModel.fromJson(u))
              .toList();
        }
      }
      return [];
    } catch (e) {
      debugPrint('[API] Get blocked users error: $e');
      return [];
    }
  }

  /// Hides profile from a user (`POST /api/users/$userId/unshow-profile`).
  Future<bool> hideProfileFromUser(int userId) async {
    try {
      final token = authToken;
      if (token == null) return false;
      final uri = Uri.parse('$baseUrl/users/$userId/unshow-profile');
      debugPrint('[API] POST $uri');
      final res = await http.post(uri, headers: _headers());
      debugPrint(
          '[API] Unshow profile response (${res.statusCode}): ${res.body}');
      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      debugPrint('[API] Unshow profile error: $e');
      return false;
    }
  }

  /// Shows profile to a user (`POST /api/users/$userId/show-profile`).
  Future<bool> showProfileToUser(int userId) async {
    try {
      final token = authToken;
      if (token == null) return false;
      final uri = Uri.parse('$baseUrl/users/$userId/show-profile');
      debugPrint('[API] POST $uri');
      final res = await http.post(uri, headers: _headers());
      debugPrint(
          '[API] Show profile response (${res.statusCode}): ${res.body}');
      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      debugPrint('[API] Show profile error: $e');
      return false;
    }
  }

  Future<void> _cacheAuthPins(Map<String, dynamic> json, int? user) async {
    if (user == null) return;
    final data = json['data'] is Map ? json['data'] as Map : json;
    final status = LockPinStatusModel.fromJson(json);
    if (status.supportsTokenOnly) await ChatPinCache.save(user, status);
    final local = SecureStorageService.instance;
    final hash = data['duress_pin_hash'] ??
        (data['is_default_duress_pin'] == true && local.hasLocalPinSetup
            ? PinHashService.defaultEmptyHash(local.pinHash!, local.pinSalt!)
            : null);
    if (user == currentUserId && local.pinSalt != null &&
        data['pin_salt'] == local.pinSalt && hash is String &&
        hash.length == 64 && hash != local.pinHash) {
      await AppPreferences.saveDuressPinHash(hash);
    }
  }

  LockPinStatusModel? get cachedLockPin => ChatPinCache.read(currentUserId);

  Future<LockPinStatusModel> getLockPinStatus({bool refresh = false}) async {
    final user = currentUserId;
    final cached = cachedLockPin;
    if (!refresh && cached != null) return cached;
    final uri = Uri.parse('$baseUrl/users/me/lock-pin/status');
    debugPrint('[API] GET $uri');
    final res = await http
        .get(uri, headers: _headers())
        .timeout(ApiConstants.connectTimeout);
    if (res.statusCode == 200 && user == currentUserId) {
      final status = LockPinStatusModel.fromJson(jsonDecode(res.body));
      if (user != null && status.supportsTokenOnly) {
        await ChatPinCache.save(user, status);
        return cachedLockPin ?? status;
      }
      return status;
    }

    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(
        res.body,
        'Unable to check locked chat PIN status.',
      ),
    );
  }

  Future<void> verifyLockPin(String pin) async {
    final user = currentUserId;
    final status = cachedLockPin;
    if (status?.canVerifyLocally == true) {
      await ChatPinCache.verify(user, pin);
      return;
    }
    if (status?.isLockedOut == true || status?.isDefault == true) {
      throw ApiException(statusCode: 403, message: 'Locked Chat PIN unavailable.');
    }
    // Legacy hashes can only be checked and upgraded by the server.
    final uri = Uri.parse('$baseUrl/users/me/lock-pin/verify');
    debugPrint('[API] POST $uri');
    final res = await http
        .post(
          uri,
          headers: _headers(),
          body: jsonEncode({'pin': pin}),
        )
        .timeout(ApiConstants.connectTimeout);
    if ((res.statusCode == 200 || res.statusCode == 201) && user == currentUserId) {
      final response = jsonDecode(res.body);
      final data = response is Map ? response['data'] : null;
      if (response is! Map || response['success'] == false ||
          response['verified'] == false || response['valid'] == false ||
          data == false || (data is Map && (data['verified'] == false || data['valid'] == false))) {
        throw ApiException(statusCode: 401, message: 'Incorrect Locked Chat PIN.');
      }
      final updated = await getLockPinStatus(refresh: true);
      if (updated.isDefault || updated.isLockedOut || user != currentUserId) {
        throw ApiException(statusCode: 403, message: 'Locked Chat PIN unavailable.');
      }
      if (updated.canVerifyLocally) await ChatPinCache.verify(user, pin);
      return;
    }

    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(
        res.body,
        res.statusCode == 429
            ? 'Too many incorrect PIN attempts. Please try again later.'
            : 'Incorrect Locked Chat PIN.',
      ),
    );
  }

  Future<void> setOrChangeLockPin({
    required String currentPin,
    required String newPin,
  }) async {
    final user = currentUserId;
    final salt = PinHashService.generateSalt();
    final hash = PinHashService.hashPin(newPin, salt);
    var current = cachedLockPin;
    if (current != null && current.hasCustomPin) {
      await verifyLockPin(currentPin);
      current = cachedLockPin;
    }
    final uri = Uri.parse('$baseUrl/users/me/lock-pin');
    debugPrint('[API] PUT $uri');
    final res = await http
        .put(
          uri,
          headers: _headers(),
          body: jsonEncode({
            if (current == null) ...{
              'current_pin': currentPin,
              'new_pin': newPin,
            } else ...{
              if (current.canVerifyLocally) 'current_pin_hash': current.hash
              else if (current.hasCustomPin) 'current_pin': currentPin,
              'new_pin_hash': hash,
              'new_pin_salt': salt,
            },
          }),
        )
        .timeout(ApiConstants.connectTimeout);
    if (res.statusCode == 200 || res.statusCode == 201) {
      if (current != null && user != null && currentUserId == user) {
        await ChatPinCache.save(user, LockPinStatusModel(isDefault: false, hash: hash, salt: salt));
      }
      return;
    }

    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(
        res.body,
        res.statusCode == 429
            ? 'Too many incorrect PIN attempts. Please try again later.'
            : 'Unable to update Locked Chat PIN.',
      ),
    );
  }

  Future<void> resetLockPin({required String appPinHash}) async {
    final user = currentUserId;
    final uri = Uri.parse('$baseUrl/users/me/lock-pin/reset');
    debugPrint('[API] POST $uri');
    final res = await http
        .post(
          uri,
          headers: _headers(),
          body: jsonEncode({'app_pin_hash': appPinHash}),
        )
        .timeout(ApiConstants.connectTimeout);
    if (res.statusCode == 200 || res.statusCode == 201) {
      if (user != null && currentUserId == user) {
        ServerChatManager.instance.clearSessionLockPin();
        if (cachedLockPin != null) {
          await ChatPinCache.save(user, const LockPinStatusModel(isDefault: true));
        }
      }
      return;
    }

    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(
        res.body,
        'Unable to reset Locked Chat PIN.',
      ),
    );
  }

  /// Fetches paginated locked chat list (`GET /api/chats/locked?page={page}&limit={limit}`)
  Future<ServerChatListPageModel> getLockedChats({
    required String pin,
    int page = 1,
    int limit = 20,
  }) async {
    final themes = SharedChatThemes.active;
    final uri = Uri.parse('$baseUrl/chats/locked').replace(
      queryParameters: {'page': '$page', 'limit': '$limit'},
    );
    debugPrint('[API] GET $uri');
    final status = await getLockPinStatus();
    if (status.supportsTokenOnly) await verifyLockPin(pin);
    final headers = {
      ..._chatHeaders(),
      if (!status.supportsTokenOnly) 'x-pin': pin,
    };
    final res = await http
        .get(uri, headers: headers)
        .timeout(ApiConstants.connectTimeout);
    debugPrint('[API] GET $uri (${res.statusCode})');

    if (res.statusCode == 200) {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) {
        return _cachePage(themes, ServerChatListPageModel.fromJson(decoded));
      } else if (decoded is Map) {
        return _cachePage(themes, ServerChatListPageModel.fromJson(Map<String, dynamic>.from(decoded)));
      }
    }

    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(
        res.body,
        res.statusCode == 429
            ? 'Too many incorrect PIN attempts. Please try again later.'
            : (res.statusCode == 401 || res.statusCode == 403
                ? 'Incorrect Locked Chat PIN.'
                : 'Unable to load locked chats.'),
      ),
    );
  }

  Future<bool> lockChat(int chatId, {required String pin}) async {
    final uri = Uri.parse('$baseUrl/chats/$chatId/lock');
    debugPrint('[API] POST $uri');
    final res = await http
        .post(
          uri,
          headers: _chatHeaders(),
          body: jsonEncode({if (cachedLockPin == null) 'pin': pin}),
        )
        .timeout(ApiConstants.connectTimeout);
    if (res.statusCode == 400 && res.body.contains('LOCK_PIN_NOT_SET')) {
      ServerChatManager.instance.clearSessionLockPin();
      final user = currentUserId;
      if (user != null) await ChatPinCache.save(user, const LockPinStatusModel(isDefault: true));
    }

    if (res.statusCode == 200 || res.statusCode == 201) {
      return true;
    }

    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(
        res.body,
        res.statusCode == 429
            ? 'Too many incorrect PIN attempts. Please try again later.'
            : 'Unable to lock chat.',
      ),
    );
  }

  Future<bool> unlockChat(int chatId, {required String pin}) async {
    final themes = SharedChatThemes.active;
    final status = await getLockPinStatus();
    if (status.supportsTokenOnly) await verifyLockPin(pin);
    final uri = Uri.parse('$baseUrl/chats/$chatId/unlock');
    debugPrint('[API] POST $uri');
    final res = await http
        .post(
          uri,
          headers: _chatHeaders(),
          body: jsonEncode({if (cachedLockPin == null) 'pin': pin}),
        )
        .timeout(ApiConstants.connectTimeout);
    debugPrint('[API] Unlock chat response (${res.statusCode})');

    if (res.statusCode == 200 || res.statusCode == 201) {
      _cacheThemeResponse(themes, chatId, res.body);
      return true;
    }

    throw ApiException(
      statusCode: res.statusCode,
      message: _extractErrorMessage(
        res.body,
        res.statusCode == 429
            ? 'Too many incorrect PIN attempts. Please try again later.'
            : 'Unable to unlock chat.',
      ),
    );
  }

  /// Shares location (`POST /api/locations/share`).
  Future<Map<String, dynamic>?> shareLocation({
    required int chatHeadId,
    required double latitude,
    required double longitude,
    double? accuracy,
    required bool isLive,
    int durationMinutes = 60,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/locations/share');
      final body = {
        'chat_head_id': chatHeadId,
        'latitude': latitude,
        'longitude': longitude,
        if (accuracy != null) 'accuracy': accuracy,
        'is_live': isLive,
        if (isLive) 'duration_minutes': durationMinutes,
      };
      debugPrint('[API] POST $uri body=$body');
      final res = await http.post(
        uri,
        headers: _headers(),
        body: jsonEncode(body),
      );
      debugPrint('[API] Share location response (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200 || res.statusCode == 201) {
        final data = jsonDecode(res.body);
        return data is Map<String, dynamic> ? data : null;
      }
      return null;
    } catch (e) {
      debugPrint('[API] Share location error: $e');
      return null;
    }
  }

  /// Updates live location (`PUT /api/locations/$locationId/update`).
  Future<bool> updateLiveLocation({
    required int locationId,
    required double latitude,
    required double longitude,
    double? accuracy,
    double? heading,
    double? speed,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/locations/$locationId/update');
      final body = {
        'location_id': locationId,
        'latitude': latitude,
        'longitude': longitude,
        if (accuracy != null) 'accuracy': accuracy,
        if (heading != null) 'heading': heading,
        if (speed != null) 'speed': speed,
      };
      debugPrint('[API] PUT $uri body=$body');
      final res = await http.put(
        uri,
        headers: _headers(),
        body: jsonEncode(body),
      );
      debugPrint('[API] Update location response (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200 || res.statusCode == 201) {
        return true;
      }
      if (res.statusCode == 410) {
        debugPrint('[API] Location share $locationId expired or ended (410)');
        return false;
      }
      return false;
    } catch (e) {
      debugPrint('[API] Update live location error ($locationId): $e');
      return false;
    }
  }

  /// Stops live location sharing (`POST /api/locations/$locationId/stop`).
  Future<bool> stopLiveLocation({required int locationId}) async {
    try {
      final uri = Uri.parse('$baseUrl/locations/$locationId/stop');
      final body = {'location_id': locationId};
      debugPrint('[API] POST $uri body=$body');
      final res = await http.post(
        uri,
        headers: _headers(),
        body: jsonEncode(body),
      );
      debugPrint('[API] Stop location response (${res.statusCode}): ${res.body}');

      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      debugPrint('[API] Stop live location error ($locationId): $e');
      return false;
    }
  }

  /// Gets active live locations for chat (`GET /api/locations/chat/$chatHeadId/active`).
  Future<List<LocationShareModel>> getActiveLiveLocations({
    required int chatHeadId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/locations/chat/$chatHeadId/active');
      debugPrint('[API] GET $uri');
      final res = await http.get(uri, headers: _headers());
      debugPrint('[API] Get active locations response (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        final list = (decoded is Map ? (decoded['data']?['locations'] ?? decoded['locations']) : decoded) as List?;
        if (list != null) {
          return list.map((item) => LocationShareModel.fromJson(item as Map<String, dynamic>)).toList();
        }
      }
      return [];
    } catch (e) {
      debugPrint('[API] Get active live locations error ($chatHeadId): $e');
      return [];
    }
  }

  /// Gets single location detail (`GET /api/locations/$locationId`).
  Future<LocationShareModel?> getLocationById({required int locationId}) async {
    try {
      final uri = Uri.parse('$baseUrl/locations/$locationId');
      debugPrint('[API] GET $uri');
      final res = await http.get(uri, headers: _headers());
      debugPrint('[API] Get location by ID response (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        final data = decoded is Map ? (decoded['data']?['location'] ?? decoded['location'] ?? decoded['data']) : decoded;
        if (data is Map<String, dynamic>) {
          return LocationShareModel.fromJson(data);
        }
      }
      return null;
    } catch (e) {
      debugPrint('[API] Get location error ($locationId): $e');
      return null;
    }
  }
}