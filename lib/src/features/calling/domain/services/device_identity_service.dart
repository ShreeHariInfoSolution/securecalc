import 'package:uuid/uuid.dart';
import '../../../../core/config/app_preferences.dart';
import '../../../../core/storage/secure_storage_service.dart';
import '../../../../core/utils/app_logger.dart';

/// Reusable service responsible for maintaining a permanent unique Device ID (>= 16 chars)
/// backed by native Keychain (ThisDeviceOnly) / Android Keystore.
class DeviceIdentityService {
  DeviceIdentityService._internal();
  static final DeviceIdentityService instance =
      DeviceIdentityService._internal();

  String? _cachedDeviceId;

  /// Get or initialize the permanent system/hardware device identity.
  Future<String> getDeviceId() async {
    if (_cachedDeviceId != null && _cachedDeviceId!.length >= 16) {
      return _cachedDeviceId!;
    }

    // 1. Check SecureStorage first
    final secureId = await SecureStorageService.instance.read(
      SecureStorageService.keyDeviceKey,
    );
    if (secureId != null && secureId.length >= 16) {
      _cachedDeviceId = secureId;
      await AppPreferences.setDeviceId(secureId);
      return secureId;
    }

    // 2. Ask native platform (Widevine on Android / Keychain ThisDeviceOnly on iOS)
    final systemHardwareId = await AppPreferences.getSystemHardwareDeviceId();
    if (systemHardwareId != null && systemHardwareId.length >= 16) {
      _cachedDeviceId = systemHardwareId;
      await SecureStorageService.instance.write(
        SecureStorageService.keyDeviceKey,
        systemHardwareId,
      );
      await AppPreferences.setDeviceId(systemHardwareId);
      AppLogger.info(
        '[DEVICE] Native System Device ID initialized: $_cachedDeviceId',
      );
      return _cachedDeviceId!;
    }

    // 3. Fallback to legacy preference if >= 16 chars
    final existingId = AppPreferences.getDeviceIdSync();
    if (existingId != null && existingId.length >= 16) {
      _cachedDeviceId = existingId;
      await SecureStorageService.instance.write(
        SecureStorageService.keyDeviceKey,
        existingId,
      );
      AppLogger.info('[DEVICE] Existing Device ID found: $_cachedDeviceId');
      return _cachedDeviceId!;
    }

    return await createDeviceIdIfMissing();
  }

  /// Create a new device ID (>= 16 chars) if missing and persist it permanently.
  Future<String> createDeviceIdIfMissing() async {
    final newId = 'device_${const Uuid().v4().replaceAll('-', '')}';
    await SecureStorageService.instance.write(
      SecureStorageService.keyDeviceKey,
      newId,
    );
    await AppPreferences.setDeviceId(newId);
    _cachedDeviceId = newId;
    AppLogger.info('[DEVICE] Generated and saved new Device ID: $newId');
    return newId;
  }

  /// Initialize device ID on application startup.
  Future<String> initializeDeviceId() async {
    final id = await getDeviceId();
    AppLogger.info('[DEVICE] Current Device ID initialized: $id');
    return id;
  }
}
