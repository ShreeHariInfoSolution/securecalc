import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Platform-backed secure storage service:
/// - iOS: Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`)
/// - Android: AndroidKeyStore AES-256-GCM encrypted preferences
///
/// Maintains an in-memory cache hydrated at startup so synchronous checks
/// (like calculator PIN verification and launch routing) run in <1ms offline.
class SecureStorageService {
  SecureStorageService._();

  static final SecureStorageService instance = SecureStorageService._();

  static const MethodChannel _channel = MethodChannel(
    'com.shis.securecalc/security',
  );

  static const String keyDeviceKey = 'device_key';
  static const String keyPinHash = 'pin_hash';
  static const String keyPinSalt = 'pin_salt';
  static const String keyDuressPinHash = 'duress_pin_hash';
  static const String keyChatPin = 'chat_pin_state';
  static const String keyToken = 'token';
  static const String keyCachedUser = 'cached_user';
  static const String keyFailedAttempts = 'pin_failed_attempts';
  static const String keyLockoutStage = 'pin_lockout_stage';
  static const String keyLockoutUntilMs = 'pin_lockout_until_ms';

  static const List<String> _allTrackedKeys = [
    keyDeviceKey,
    keyChatPin,
    keyPinHash,
    keyPinSalt,
    keyDuressPinHash,
    keyToken,
    keyCachedUser,
    keyFailedAttempts,
    keyLockoutStage,
    keyLockoutUntilMs,
  ];

  static const List<String> _wipeOnDeleteKeys = [
    keyChatPin,
    keyPinHash,
    keyPinSalt,
    keyDuressPinHash,
    keyToken,
    keyCachedUser,
    keyFailedAttempts,
    keyLockoutStage,
    keyLockoutUntilMs,
  ];

  final Map<String, String> _cache = <String, String>{};
  bool _initialized = false;
  bool _inMemoryOnly = false;

  bool get isInitialized => _initialized;

  @visibleForTesting
  void enableInMemoryTestMode({Map<String, String>? initialValues}) {
    _inMemoryOnly = true;
    _initialized = true;
    _cache.clear();
    if (initialValues != null) {
      _cache.addAll(initialValues);
    }
  }

  /// Hydrates all tracked secure keys into the in-memory cache on app startup.
  Future<void> init() async {
    if (_inMemoryOnly) {
      _initialized = true;
      return;
    }

    for (final key in _allTrackedKeys) {
      try {
        final value = await _channel.invokeMethod<String>(
          'secureStorageGet',
          {'key': key},
        );
        if (value != null && value.isNotEmpty) {
          _cache[key] = value;
        } else {
          _cache.remove(key);
        }
      } catch (e) {
        debugPrint('[PIN_DEBUG][SecureStorage] Failed reading key=$key: $e');
      }
    }
    _initialized = true;
    debugPrint(
      '[PIN_DEBUG][SecureStorage] init complete: '
      'hasDeviceKey=${(_cache[keyDeviceKey]?.isNotEmpty ?? false)} (len=${_cache[keyDeviceKey]?.length ?? 0}), '
      'hasPinHash=${(_cache[keyPinHash]?.isNotEmpty ?? false)} (len=${_cache[keyPinHash]?.length ?? 0}), '
      'hasPinSalt=${(_cache[keyPinSalt]?.isNotEmpty ?? false)} (len=${_cache[keyPinSalt]?.length ?? 0}), '
      'hasDuressHash=${(_cache[keyDuressPinHash]?.isNotEmpty ?? false)}, '
      'hasToken=${(_cache[keyToken]?.isNotEmpty ?? false)}, '
      'failedAttempts=${_cache[keyFailedAttempts] ?? "0"}, '
      'lockoutStage=${_cache[keyLockoutStage] ?? "0"}, '
      'lockoutUntilMs=${_cache[keyLockoutUntilMs] ?? "0"}',
    );
  }

  String? readSync(String key) => _cache[key];

  Future<String?> read(String key) async {
    if (_cache.containsKey(key)) return _cache[key];
    if (_inMemoryOnly) return null;
    try {
      final value = await _channel.invokeMethod<String>(
        'secureStorageGet',
        {'key': key},
      );
      if (value != null && value.isNotEmpty) {
        _cache[key] = value;
        return value;
      }
    } catch (e) {
      debugPrint('[PIN_DEBUG][SecureStorage] read($key) error: $e');
    }
    return null;
  }

  Future<void> write(String key, String value) async {
    _cache[key] = value;
    debugPrint('[PIN_DEBUG][SecureStorage] write key=$key len=${value.length}');
    if (_inMemoryOnly) return;
    try {
      await _channel.invokeMethod('secureStorageSet', {
        'key': key,
        'value': value,
      });
    } catch (e) {
      debugPrint('[PIN_DEBUG][SecureStorage] write($key) error: $e');
    }
  }

  Future<void> remove(String key) async {
    _cache.remove(key);
    debugPrint('[PIN_DEBUG][SecureStorage] remove key=$key');
    if (_inMemoryOnly) return;
    try {
      await _channel.invokeMethod('secureStorageRemove', {'key': key});
    } catch (e) {
      debugPrint('[PIN_DEBUG][SecureStorage] remove($key) error: $e');
    }
  }

  /// Wipes PIN, auth token, cached user, and throttle counters while
  /// preserving `device_key`.
  Future<void> clearAuthAndPinKeepingDeviceKey() async {
    for (final key in _wipeOnDeleteKeys) {
      _cache.remove(key);
    }
    debugPrint(
      '[PIN_DEBUG][SecureStorage] clearAuthAndPinKeepingDeviceKey '
      '(hasDeviceKey=${_cache[keyDeviceKey]?.isNotEmpty ?? false})',
    );
    if (_inMemoryOnly) return;
    try {
      await _channel.invokeMethod('secureStorageClearKeys', {
        'keys': _wipeOnDeleteKeys,
      });
    } catch (e) {
      debugPrint(
        '[PIN_DEBUG][SecureStorage] clearAuthAndPinKeepingDeviceKey error: $e',
      );
    }
  }

  /// Convenience accessors
  bool get hasLocalPinSetup {
    final hash = _cache[keyPinHash];
    final salt = _cache[keyPinSalt];
    return hash != null && hash.isNotEmpty && salt != null && salt.isNotEmpty;
  }

  String? get deviceKey => _cache[keyDeviceKey];
  String? get pinHash => _cache[keyPinHash];
  String? get pinSalt => _cache[keyPinSalt];
  String? get duressPinHash => _cache[keyDuressPinHash];
  String? get token => _cache[keyToken];
  String? get cachedUser => _cache[keyCachedUser];
}
