import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/location_share_model.dart';
import '../models/server_models.dart';
import 'e2e_crypto_service.dart';
import 'local_chat_storage.dart';
import 'package:securecalc/src/features/chat/domain/services/push_service.dart';
import 'package:securecalc/src/features/chat/domain/services/server_chat_manager.dart';
import 'socket_chat_service.dart';

import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/constants/api_constants.dart';
import 'package:securecalc/src/features/calling/domain/services/device_identity_service.dart';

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

  String? get authToken => _authToken;

  int? get currentUserId => _currentUserId;

  UserModel? get currentUser => _currentUser;

  /// Restores saved authentication token and user ID from SharedPreferences.
  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _authToken = prefs.getString(_authTokenKey);
    _currentUserId = prefs.getInt(_authUserIdKey);
    unawaited(
      PushService.instance.syncNativeSession(
        authToken: _authToken,
        userId: _currentUserId?.toString(),
        baseUrl: baseUrl,
      ),
    );
    LocalChatStorage.instance.setAccountId(_currentUserId);
    final savedUser = prefs.getString(_authUserKey);
    if (savedUser != null) {
      try {
        _currentUser = UserModel.fromJson(jsonDecode(savedUser));
        if (_currentUser != null) {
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
  }

  Future<void> saveSession(String token, int userId, {UserModel? user}) async {
    final prefs = await SharedPreferences.getInstance();
    final previousUserId = _currentUserId ?? prefs.getInt(_authUserIdKey);
    if (previousUserId != null && previousUserId != userId) {
      debugPrint(
        '[AUTH] Account switch detected ($previousUserId -> $userId). Isolating session...',
      );
      SocketChatService.instance.disconnect();
      ServerChatManager.instance.activeChatId = null;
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
    LocalChatStorage.instance.setAccountId(userId);
    await prefs.setString(_authTokenKey, token);
    await prefs.setInt(_authUserIdKey, userId);
    if (_currentUser != null) {
      await prefs.setString(_authUserKey, jsonEncode(_currentUser!.toJson()));
      if (_currentUser!.name.isNotEmpty) {
        await AppPreferences.setDisplayName(_currentUser!.name);
      }
      if (_currentUser!.avatar != null && _currentUser!.avatar!.isNotEmpty) {
        await AppPreferences.setProfileImagePath(_currentUser!.avatar!);
      }
    }
    unawaited(ServerChatManager.instance.init());
    unawaited(PushService.instance.registerAfterLogin());
  }

  Future<void> clearSession() async {
    await PushService.instance.unregisterOnLogout();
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
    LocalChatStorage.instance.setAccountId(null);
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

  Future<List<dynamic>> getIceServers() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/calls/ice'),
        headers: _headers(requiresAuth: true),
      );
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        if (body is Map && body['data'] is Map) {
          final iceServers = body['data']['ice_servers'];
          if (iceServers is List && iceServers.isNotEmpty) {
            return iceServers;
          }
        }
      }
    } catch (e) {
      debugPrint('[API] Error fetching ICE servers: $e');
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

  Future<AuthResponseModel> deviceLogin(String deviceKey) async {
    final body = {'device_key': deviceKey};

    final res = await http.post(
      Uri.parse('$baseUrl/auth/device-login'),
      headers: _headers(requiresAuth: false),
      body: jsonEncode(body),
    );

    if (res.statusCode == 200 || res.statusCode == 201) {
      final json = jsonDecode(res.body);
      final auth = AuthResponseModel.fromJson(json);
      await saveSession(auth.token, auth.user.id, user: auth.user);
      return auth;
    } else {
      String cleanError = 'Device login failed';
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

  /// Swaps/migrates device key on the server (`POST /api/auth/swap-device`).
  /// Transfers account data from [oldDeviceKey] to [newDeviceKey] and saves the session.
  Future<AuthResponseModel> swapDevice({
    required String oldDeviceKey,
    required String newDeviceKey,
  }) async {
    final body = {
      'old_device_key': oldDeviceKey,
      'new_device_key': newDeviceKey,
    };

    final res = await http.post(
      Uri.parse('$baseUrl/auth/swap-device'),
      headers: _headers(requiresAuth: false),
      body: jsonEncode(body),
    );

    if (res.statusCode == 200 || res.statusCode == 201) {
      final json = jsonDecode(res.body);
      AuthResponseModel auth;
      try {
        auth = AuthResponseModel.fromJson(json);
        if (auth.token.isNotEmpty) {
          await saveSession(auth.token, auth.user.id, user: auth.user);
          return auth;
        }
      } catch (_) {}

      // Fallback: If swap endpoint returns success status without full token, call deviceLogin with new key
      auth = await deviceLogin(newDeviceKey);
      return auth;
    } else {
      String cleanError = 'Device backup restore failed';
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

  Future<UserModel?> getProfile() async {
    try {
      final res = await http.get(
        Uri.parse('$baseUrl/auth/me'),
        headers: _headers(),
      );
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        final data = json['data'] is Map<String, dynamic> ? json['data'] : json;
        _currentUser = UserModel.fromJson(data);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_authUserKey, jsonEncode(_currentUser!.toJson()));
        if (_currentUser!.name.isNotEmpty) {
          await AppPreferences.setDisplayName(_currentUser!.name);
        }
        if (_currentUser!.avatar != null && _currentUser!.avatar!.isNotEmpty) {
          await AppPreferences.setProfileImagePath(_currentUser!.avatar!);
        }
        return _currentUser;
      }
    } catch (e) {
      debugPrint('[API] Get Profile Error: $e');
    }
    return null;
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

  Future<ServerChatListPageModel> getChatsPage({
    int page = 1,
    int limit = 20,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/chats')
          .replace(queryParameters: {'page': '$page', 'limit': '$limit'});
      debugPrint('[API] GET $uri');
      final res = await http.get(uri, headers: _headers());
      debugPrint('[API] GET $uri (${res.statusCode}): ${res.body}');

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
          return ServerChatListPageModel(
            page: page,
            limit: limit,
            total: chats.length,
            totalPages: 1,
            chats: chats,
          );
        } else if (decoded is Map<String, dynamic>) {
          return ServerChatListPageModel.fromJson(decoded);
        } else if (decoded is Map) {
          return ServerChatListPageModel.fromJson(
            Map<String, dynamic>.from(decoded),
          );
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
      final res = await http.get(uri, headers: _headers());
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
    try {
      final uri = Uri.parse('$baseUrl/chats/$chatId/recover');
      debugPrint('[API] POST $uri');
      final res = await http.post(uri, headers: _headers());
      debugPrint('[API] POST $uri (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200 || res.statusCode == 201) {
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
      final res = await http.post(uri, headers: _headers());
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
      var res = await http.delete(uri, headers: _headers(), body: body);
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
        res = await http.delete(fallbackUri, headers: _headers());
        if (res.statusCode != 200 && res.statusCode != 201) {
          final legacyUri = Uri.parse('$baseUrl/messages/$singleId?type=permanent&delete_type=permanent');
          res = await http.delete(legacyUri, headers: _headers());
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
      final res = await http.delete(uri, headers: _headers());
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
        headers: _headers(),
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
    final body = {'user_id': targetUserId};

    final url = '$baseUrl/chats/direct';
    debugPrint('[API] POST $url with body: ${jsonEncode(body)}');

    final res = await http.post(
      Uri.parse(url),
      headers: _headers(),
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
    String? groupAvatar,
  }) async {
    final body = {
      'group_name': groupName,
      'member_ids': memberIds ?? [],
      if (groupAvatar != null) 'group_avatar': groupAvatar,
    };

    final url = '$baseUrl/chats/group';
    debugPrint('[API] POST $url with body: ${jsonEncode(body)}');

    final res = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode(body),
    );

    debugPrint('[API] Create Group Response (${res.statusCode}): ${res.body}');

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
        final details = await getChatDetails(chatHeadId);
        if (details != null) return details;
      }
      return ServerChatModel.fromJson(data);
    } else {
      debugPrint(
        '[API ERROR] Create Group Failed (${res.statusCode}): ${res.body}',
      );
      throw Exception('Unable to create group. Please try again.');
    }
  }

  Future<ServerChatModel?> getChatDetails(int chatId) async {
    try {
      final res = await http.get(
        Uri.parse('$baseUrl/chats/$chatId'),
        headers: _headers(),
      );
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        final data = json['data'] is Map<String, dynamic> ? json['data'] : json;
        return ServerChatModel.fromJson(data);
      }
    } catch (e) {
      debugPrint('[API] Get Chat Details Error: $e');
    }
    return null;
  }

  Future<bool> addGroupMembers({
    required int chatId,
    required List<int> userIds,
  }) async {
    try {
      final body = {'user_ids': userIds};
      final res = await http.post(
        Uri.parse('$baseUrl/chats/$chatId/members'),
        headers: _headers(),
        body: jsonEncode(body),
      );
      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      debugPrint('[API] Add Group Members Error: $e');
      return false;
    }
  }

  Future<bool> removeGroupMember({
    required int chatId,
    required int userId,
  }) async {
    try {
      final body = {'user_id': userId};
      final res = await http.post(
        Uri.parse('$baseUrl/chats/$chatId/members/remove'),
        headers: _headers(),
        body: jsonEncode(body),
      );
      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      debugPrint('[API] Remove Group Member Error: $e');
      return false;
    }
  }

  Future<bool> deleteGroup(int chatId) async {
    try {
      final res = await http.delete(
        Uri.parse('$baseUrl/chats/$chatId'),
        headers: _headers(),
      );
      return res.statusCode == 200 || res.statusCode == 204;
    } catch (e) {
      debugPrint('[API] Delete Group Error: $e');
      return false;
    }
  }

  Future<String?> uploadChatBackground(int chatId, File image) async {
    try {
      final uri = Uri.parse('$baseUrl/chats/$chatId/background');
      final request = http.MultipartRequest('PUT', uri);

      if (_authToken != null && _authToken!.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $_authToken';
      }

      final multipartFile = await http.MultipartFile.fromPath(
        'background_image',
        image.path,
      );
      request.files.add(multipartFile);

      final streamedResponse = await request.send();
      final response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200 || response.statusCode == 201) {
        final decoded = jsonDecode(response.body);
        final data = decoded['data'] is Map ? decoded['data'] : decoded;
        return data['background_url']?.toString();
      } else {
        throw Exception('Failed to update background image. Please try again.');
      }
    } catch (e) {
      debugPrint('[API] Upload Chat Background Error: $e');
      return null;
    }
  }

  Future<bool> removeChatBackground(int chatId) async {
    try {
      final uri = Uri.parse('$baseUrl/chats/$chatId/background');
      final response = await http.delete(uri, headers: _headers());

      if (response.statusCode == 200 || response.statusCode == 204) {
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[API] Remove Chat Background Error: $e');
      return false;
    }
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
      final res = await http.get(uri, headers: _headers());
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
    void Function(int bytesSent, int totalBytes)? onProgress,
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
        req.headers['Authorization'] = 'Bearer $_authToken';
      }
      req.fields['message'] = message;
      if (replyToId != null) req.fields['reply_to_id'] = replyToId.toString();
      if (clientId != null) req.fields['client_id'] = clientId;
      if (fileType != null) req.fields['file_type'] = fileType;
      if (fileName != null) req.fields['file_name'] = fileName;

      req.files.add(
        await http.MultipartFile.fromPath(
          'file',
          file.path,
          filename: fileName ?? file.path
              .split(RegExp(r'[/\\]'))
              .last,
        ),
      );

      final streamedRes = await req.send();
      final res = await http.Response.fromStream(streamedRes);

      debugPrint(
        '[API] Send Message with File Response (${res.statusCode}): ${res
            .body}',
      );

      if (res.statusCode == 200 || res.statusCode == 201) {
        final json = jsonDecode(res.body);
        final data = json['data'] is Map<String, dynamic>
            ? json['data'] as Map<String, dynamic>
            : (json is Map<String, dynamic> ? json : <String, dynamic>{});
        return ServerMessageModel.fromJson(data);
      } else {
        debugPrint(
          '[API ERROR] Send Message with File Failed (${res.statusCode}): ${res
              .body}',
        );
        throw Exception('Failed to send attachment. Please try again.');
      }
    } else {
      final body = {
        'message': message,
        'reply_to_id': replyToId,
        'client_id':
        clientId ?? 'local_${DateTime
            .now()
            .millisecondsSinceEpoch}',
        if (filePath != null) 'file_path': filePath,
        if (fileName != null) 'file_name': fileName,
        if (fileType != null) 'file_type': fileType,
      };

      debugPrint('[API] POST $url with body: ${jsonEncode(body)}');

      final res = await http.post(
        Uri.parse(url),
        headers: _headers(),
        body: jsonEncode(body),
      );

      debugPrint(
        '[API] Send Message Response (${res.statusCode}): ${res.body}',
      );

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
        throw Exception('Failed to send message. Please try again.');
      }
    }
  }

  Future<Map<String, dynamic>?> markChatRead(int chatId) async {
    try {
      final res = await http.post(
        Uri.parse('$baseUrl/chats/$chatId/read'),
        headers: _headers(),
      );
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
        headers: _headers(),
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
        headers: _headers(),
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
        headers: _headers(),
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
        headers: _headers(),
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
    try {
      final body = {'disappear_type': disappearType};
      final res = await http.put(
        Uri.parse('$baseUrl/chats/$chatId/disappear'),
        headers: _headers(),
        body: jsonEncode(body),
      );
      debugPrint('[API] Disappear Response (${res.statusCode}): ${res.body}');
      if (res.statusCode == 200 || res.statusCode == 201) {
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
        headers: _headers(),
        body: jsonEncode(body),
      );
      debugPrint(
        '[API] Mark Delivered Response (${res.statusCode}): ${res.body}',
      );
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
        headers: _headers(),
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

  /// Fetches paginated locked chat list (`GET /api/chats/locked?page={page}&limit={limit}`).
  Future<ServerChatListPageModel> getLockedChats({
    int page = 1,
    int limit = 20,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/chats/locked').replace(
        queryParameters: {'page': '$page', 'limit': '$limit'},
      );
      debugPrint('[API] GET $uri');
      final res = await http.get(uri, headers: _headers());
      debugPrint('[API] GET $uri (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          return ServerChatListPageModel.fromJson(decoded);
        } else if (decoded is Map) {
          return ServerChatListPageModel.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }
      throw Exception('Unable to load locked chats.');
    } catch (e) {
      debugPrint('[API] Get Locked Chats Error: $e');
      rethrow;
    }
  }

  /// Locks a chat (`POST /api/chats/$chatId/lock`).
  Future<bool> lockChat(int chatId) async {
    try {
      final uri = Uri.parse('$baseUrl/chats/$chatId/lock');
      debugPrint('[API] POST $uri');
      final res = await http.post(uri, headers: _headers());
      debugPrint('[API] Lock chat response (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200 || res.statusCode == 201) {
        unawaited(ServerChatManager.instance.syncChats());
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[API] Lock chat error ($chatId): $e');
      return false;
    }
  }

  /// Unlocks a chat (`POST /api/chats/$chatId/unlock`).
  Future<bool> unlockChat(int chatId) async {
    try {
      final uri = Uri.parse('$baseUrl/chats/$chatId/unlock');
      debugPrint('[API] POST $uri');
      final res = await http.post(uri, headers: _headers());
      debugPrint('[API] Unlock chat response (${res.statusCode}): ${res.body}');

      if (res.statusCode == 200 || res.statusCode == 201) {
        unawaited(ServerChatManager.instance.syncChats());
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[API] Unlock chat error ($chatId): $e');
      return false;
    }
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