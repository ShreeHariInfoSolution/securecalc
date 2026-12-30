import 'package:flutter/foundation.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../../core/network/network_exceptions.dart';
import '../../../../core/storage/secure_storage_service.dart';
import '../../../calling/domain/services/device_identity_service.dart';
import '../../../chat/domain/models/server_models.dart';
import '../../../chat/domain/services/local_chat_storage.dart';
import '../../../chat/domain/services/server_api_service.dart';
import '../../../chat/domain/services/server_chat_manager.dart';
import '../models/device_auth_models.dart';
import 'pin_hash_service.dart';
import 'pin_throttle_service.dart';

/// Abstraction over network/storage operations so [AuthRepository] is
/// cleanly decoupled and unit-testable.
abstract class AuthGateway {
  bool get hasLocalPinSetup;
  bool get hasDuressPin;
  String? get cachedPinHash;
  String? get cachedDuressHash;
  String? get cachedPinSalt;
  String? get authToken;
  String? getLegacyPasscode();
  String? getLegacyDuressPasscode();
  Future<void> clearLegacyPasscodes();

  Future<String> getDeviceId();
  Future<DeviceCheckResult> checkDevice(String deviceKey);
  Future<AuthResponseModel> registerDevice({
    required String deviceKey,
    required String pinHash,
    required String pinSalt,
  });
  Future<bool> updatePin({
    String? currentPinHash,
    required String newPinHash,
    required String newPinSalt,
    String? newDuressPinHash,
  });
  Future<bool> updateDuressPin({
    required String currentPinHash,
    required String duressPinHash,
  });
  Future<bool> deleteAccount();

  Future<void> saveSession(String token, int userId, {UserModel? user});
  Future<void> savePinCredentials({
    required String pinHash,
    required String pinSalt,
    String? duressPinHash,
  });
  Future<void> saveDuressPinHash(String duressPinHash);
  Future<void> setHasConsented(bool value);
  Future<void> wipeAllLocalExceptDeviceKey();
}

class DefaultAuthGateway implements AuthGateway {
  DefaultAuthGateway();

  @override
  bool get hasLocalPinSetup => SecureStorageService.instance.hasLocalPinSetup;

  @override
  bool get hasDuressPin => AppPreferences.hasDuressPin;

  @override
  String? get cachedPinHash => SecureStorageService.instance.pinHash;

  @override
  String? get cachedDuressHash => SecureStorageService.instance.duressPinHash;

  @override
  String? get cachedPinSalt => SecureStorageService.instance.pinSalt;

  @override
  String? get authToken => ServerApiService.instance.authToken;

  @override
  String? getLegacyPasscode() => AppPreferences.getLegacyPasscode();

  @override
  String? getLegacyDuressPasscode() => AppPreferences.getLegacyDuressPasscode();

  @override
  Future<void> clearLegacyPasscodes() => AppPreferences.clearLegacyPasscodes();

  @override
  Future<String> getDeviceId() => DeviceIdentityService.instance.getDeviceId();

  @override
  Future<DeviceCheckResult> checkDevice(String deviceKey) =>
      ServerApiService.instance.checkDevice(deviceKey);

  @override
  Future<AuthResponseModel> registerDevice({
    required String deviceKey,
    required String pinHash,
    required String pinSalt,
  }) =>
      ServerApiService.instance.registerDevice(
        deviceKey: deviceKey,
        pinHash: pinHash,
        pinSalt: pinSalt,
      );

  @override
  Future<bool> updatePin({
    String? currentPinHash,
    required String newPinHash,
    required String newPinSalt,
    String? newDuressPinHash,
  }) =>
      ServerApiService.instance.updatePin(
        currentPinHash: currentPinHash,
        newPinHash: newPinHash,
        newPinSalt: newPinSalt,
        newDuressPinHash: newDuressPinHash,
      );

  @override
  Future<bool> updateDuressPin({
    required String currentPinHash,
    required String duressPinHash,
  }) =>
      ServerApiService.instance.updateDuressPin(
        currentPinHash: currentPinHash,
        duressPinHash: duressPinHash,
      );

  @override
  Future<bool> deleteAccount() => ServerApiService.instance.deleteAccount();

  @override
  Future<void> saveSession(String token, int userId, {UserModel? user}) =>
      ServerApiService.instance.saveSession(token, userId, user: user);

  @override
  Future<void> savePinCredentials({
    required String pinHash,
    required String pinSalt,
    String? duressPinHash,
  }) =>
      AppPreferences.savePinCredentials(
        pinHash: pinHash,
        pinSalt: pinSalt,
        duressPinHash: duressPinHash,
      );

  @override
  Future<void> saveDuressPinHash(String duressPinHash) =>
      AppPreferences.saveDuressPinHash(duressPinHash);

  @override
  Future<void> setHasConsented(bool value) =>
      AppPreferences.setHasConsented(value);

  @override
  Future<void> wipeAllLocalExceptDeviceKey() async {
    await ServerChatManager.instance.logout();
    await LocalChatStorage.instance.clearChats();
    await AppPreferences.wipeAllExceptDeviceKey();
    await PinThrottleService.instance.resetOnSuccess();
  }
}

/// Central repository orchestrating launch verification, PIN setup,
/// legacy install migration, PIN updates, duress PIN, and account deletion.
class AuthRepository {
  AuthRepository({AuthGateway? gateway})
      : _gateway = gateway ?? DefaultAuthGateway();

  static final AuthRepository instance = AuthRepository();

  final AuthGateway _gateway;

  /// Migrates installs upgrading from old builds that stored plain-text
  /// `PREF_SECRET_PASSCODE` in SharedPreferences.
  Future<void> migrateLegacyInstallIfNeeded() async {
    if (_gateway.hasLocalPinSetup) return;

    final legacyPin = _gateway.getLegacyPasscode()?.trim();
    if (legacyPin == null || legacyPin.isEmpty) return;

    // If the old build was still using the insecure default '1234',
    // discard it so the user is forced through the Set PIN flow.
    if (legacyPin == '1234') {
      await _gateway.clearLegacyPasscodes();
      return;
    }

    // Only auto-migrate via PUT /auth/pin if a legacy auth token exists;
    // otherwise check-device will handle legacy account recovery cleanly.
    final token = _gateway.authToken;
    if (token == null || token.isEmpty) {
      return;
    }

    try {
      final salt = PinHashService.generateSalt();
      final pinHash = PinHashService.hashPin(legacyPin, salt);

      final updated = await _gateway.updatePin(
        currentPinHash: null,
        newPinHash: pinHash,
        newPinSalt: salt,
      );
      if (!updated) return;

      String? duressHash = PinHashService.defaultEmptyHash(pinHash, salt);
      final legacyDuress = _gateway.getLegacyDuressPasscode()?.trim();
      if (legacyDuress != null &&
          legacyDuress.isNotEmpty &&
          legacyDuress != '4321' &&
          legacyDuress != legacyPin) {
        final candidateDuressHash = PinHashService.hashPin(legacyDuress, salt);
        try {
          final duressUpdated = await _gateway.updateDuressPin(
            currentPinHash: pinHash,
            duressPinHash: candidateDuressHash,
          );
          if (duressUpdated) {
            duressHash = candidateDuressHash;
          }
        } catch (e) {
          debugPrint('[AuthMigration] Legacy duress migration skipped: $e');
        }
      }

      await _gateway.savePinCredentials(
        pinHash: pinHash,
        pinSalt: salt,
        duressPinHash: duressHash,
      );
      await _gateway.setHasConsented(true);
      await _gateway.clearLegacyPasscodes();
    } catch (e) {
      debugPrint('[AuthMigration] Legacy PIN migration deferred: $e');
    }
  }

  /// Resolves the initial app screen without calling the API when local
  /// `pin_hash` & `pin_salt` are already cached.
  Future<AuthBootstrapState> resolveLaunchState() async {
    await migrateLegacyInstallIfNeeded();

    // Fast path: local pin_hash exists -> direct to Calculator, ZERO API calls
    if (_gateway.hasLocalPinSetup) {
      if (!_gateway.hasDuressPin) {
        final hash = PinHashService.defaultEmptyHash(
          _gateway.cachedPinHash!, _gateway.cachedPinSalt!,
        );
        if (hash != null) await _gateway.saveDuressPinHash(hash);
      }
      debugPrint(
        '[PIN_DEBUG][AuthRepository] resolveLaunchState: fast-path -> calculator '
        '(pinHashLen=${_gateway.cachedPinHash?.length ?? 0}, pinSaltLen=${_gateway.cachedPinSalt?.length ?? 0})',
      );
      return const AuthBootstrapState.calculator();
    }

    try {
      final deviceKey = await _gateway.getDeviceId();
      final prefix =
          deviceKey.length > 8 ? deviceKey.substring(0, 8) : deviceKey;
      debugPrint(
        '[PIN_DEBUG][AuthRepository] resolveLaunchState: calling checkDevice '
        '(deviceKeyLen=${deviceKey.length}, prefix=$prefix...)',
      );
      final check = await _gateway.checkDevice(deviceKey);

      return await _applyDeviceCheckResult(check);
    } on ApiException catch (e) {
      debugPrint(
        '[PIN_DEBUG][AuthRepository] checkDevice ApiException: '
        'status=${e.statusCode}, msg=${e.message}',
      );
      if (e.isRateLimited) {
        return AuthBootstrapState.rateLimited(e.message);
      }
      return AuthBootstrapState.offlineRetry(e.message);
    } on NetworkException catch (e) {
      debugPrint(
        '[PIN_DEBUG][AuthRepository] checkDevice NetworkException: ${e.message}',
      );
      return AuthBootstrapState.offlineRetry(e.message);
    } catch (e) {
      debugPrint('[PIN_DEBUG][AuthRepository] resolveLaunchState error: $e');
      return const AuthBootstrapState.offlineRetry();
    }
  }

  Future<AuthBootstrapState> _applyDeviceCheckResult(
    DeviceCheckResult check,
  ) async {
    debugPrint(
      '[PIN_DEBUG][AuthRepository] _applyDeviceCheckResult: '
      'isRegistered=${check.isRegistered}, hasPin=${check.hasPin}, '
      'pinHashLen=${check.pinHash?.length ?? 0}, pinSaltLen=${check.pinSalt?.length ?? 0}, '
      'hasDuress=${check.duressPinHash != null}, hasToken=${check.token != null}, '
      'userId=${check.user?.id}',
    );

    if (!check.isRegistered) {
      return const AuthBootstrapState.pinSetup(PinSetupMode.newDevice);
    }

    if (check.hasPin && check.pinHash != null && check.pinSalt != null) {
      await _gateway.savePinCredentials(
        pinHash: check.pinHash!,
        pinSalt: check.pinSalt!,
        duressPinHash: check.duressPinHash ??
            PinHashService.defaultEmptyHash(check.pinHash!, check.pinSalt!),
      );
      if (check.token != null && check.token!.isNotEmpty) {
        await _gateway.saveSession(
          check.token!,
          check.user?.id ?? 0,
          user: check.user,
        );
      }
      await _gateway.setHasConsented(true);
      await _gateway.clearLegacyPasscodes();
      return const AuthBootstrapState.calculator();
    }

    // Legacy user (is_registered: true, has_pin: false)
    if (check.token != null && check.token!.isNotEmpty) {
      await _gateway.saveSession(
        check.token!,
        check.user?.id ?? 0,
        user: check.user,
      );
    }
    return const AuthBootstrapState.pinSetup(PinSetupMode.legacySetPin);
  }

  /// Completes PIN setup for either a brand-new device or a legacy user.
  /// Returns the next [AuthBootstrapState] (normally `calculator`).
  Future<AuthBootstrapState> completePinSetup({
    required String pin,
    required PinSetupMode mode,
  }) async {
    final salt = PinHashService.generateSalt();
    if (pin == PinHashService.defaultEmptyPin) {
      throw Exception('4321 is reserved for the fake PIN that opens an empty chat list.');
    }
    final pinHash = PinHashService.hashPin(pin, salt);
    final emptyHash = PinHashService.defaultEmptyHash(pinHash, salt);
    debugPrint(
      '[PIN_DEBUG][AuthRepository] completePinSetup: mode=$mode, '
      'pinLen=${pin.length}, saltLen=${salt.length}, hashLen=${pinHash.length}',
    );

    if (mode == PinSetupMode.newDevice) {
      final deviceKey = await _gateway.getDeviceId();
      try {
        await _gateway.registerDevice(
          deviceKey: deviceKey,
          pinHash: pinHash,
          pinSalt: salt,
        );
        await _gateway.savePinCredentials(pinHash: pinHash, pinSalt: salt, duressPinHash: emptyHash);
        await _gateway.setHasConsented(true);
        await _gateway.clearLegacyPasscodes();
        debugPrint(
          '[PIN_DEBUG][AuthRepository] registerDevice succeeded -> '
          'hasLocalPinSetup=${_gateway.hasLocalPinSetup}',
        );
        return const AuthBootstrapState.calculator();
      } on ApiException catch (e) {
        debugPrint(
          '[PIN_DEBUG][AuthRepository] registerDevice ApiException: '
          'status=${e.statusCode}, isConflict=${e.isConflict}, msg=${e.message}',
        );
        if (e.isConflict) {
          // 409: Device already registered concurrently -> re-run check-device
          final check = await _gateway.checkDevice(deviceKey);
          return _applyDeviceCheckResult(check);
        }
        rethrow;
      }
    } else {
      // Legacy user: PUT /auth/pin without current_pin_hash
      await _gateway.updatePin(
        currentPinHash: null,
        newPinHash: pinHash,
        newPinSalt: salt,
      );
      await _gateway.savePinCredentials(pinHash: pinHash, pinSalt: salt, duressPinHash: emptyHash);
      await _gateway.setHasConsented(true);
      await _gateway.clearLegacyPasscodes();
      debugPrint(
        '[PIN_DEBUG][AuthRepository] legacy updatePin succeeded -> '
        'hasLocalPinSetup=${_gateway.hasLocalPinSetup}',
      );
      return const AuthBootstrapState.calculator();
    }
  }

  /// Changes the real Vault PIN. Updates local secure storage ONLY after 200 OK.
  /// Custom empty passcodes must be re-entered to rotate both hashes together.
  Future<void> changePin({
    required String currentPin,
    required String newPin,
    String? currentDuressPin,
  }) async {
    final storedHash = _gateway.cachedPinHash;
    final storedSalt = _gateway.cachedPinSalt;
    if (storedHash == null || storedSalt == null) {
      throw Exception('Vault PIN is not configured on this device.');
    }

    if (!PinHashService.verifyPin(
      currentPin,
      expectedHash: storedHash,
      salt: storedSalt,
    )) {
      throw Exception('Current passcode is incorrect.');
    }

    if (currentPin == newPin) {
      throw Exception('New passcode must be different from current passcode.');
    }

    if (newPin == PinHashService.defaultEmptyPin) {
      throw Exception('4321 is reserved for the fake PIN that opens an empty chat list.');
    }
    final existing = _gateway.cachedDuressHash;
    final isDefault = existing == null || PinHashService.verifyPin(
      PinHashService.defaultEmptyPin, expectedHash: existing, salt: storedSalt,
    );
    final emptyPin = isDefault ? PinHashService.defaultEmptyPin : currentDuressPin;
    if (emptyPin == null || emptyPin.isEmpty || (!isDefault &&
        !PinHashService.verifyPin(emptyPin, expectedHash: existing, salt: storedSalt))) {
      throw Exception('Enter your current fake PIN.');
    }
    if (emptyPin == newPin) {
      throw Exception('The vault passcodes must be different.');
    }

    final newSalt = PinHashService.generateSalt();
    final newHash = PinHashService.hashPin(newPin, newSalt);
    final newDuressHash = PinHashService.hashPin(emptyPin, newSalt);
    await _gateway.updatePin(
      currentPinHash: storedHash,
      newPinHash: newHash,
      newPinSalt: newSalt,
      newDuressPinHash: newDuressHash,
    );

    await _gateway.savePinCredentials(
      pinHash: newHash,
      pinSalt: newSalt,
      duressPinHash: newDuressHash,
    );
  }

  /// Sets or updates the duress/decoy PIN hashed with the current `pin_salt`.
  Future<void> setDuressPin({
    required String currentRealPin,
    required String newDuressPin,
  }) async {
    final storedHash = _gateway.cachedPinHash;
    final storedSalt = _gateway.cachedPinSalt;
    if (storedHash == null || storedSalt == null) {
      throw Exception('Real Vault PIN must be set first.');
    }

    if (!PinHashService.verifyPin(
      currentRealPin,
      expectedHash: storedHash,
      salt: storedSalt,
    )) {
      throw Exception('Current real passcode is incorrect.');
    }

    if (newDuressPin == currentRealPin) {
      throw Exception('Fake PIN cannot be the same as your real passcode.');
    }

    final duressHash = PinHashService.hashPin(newDuressPin, storedSalt);

    await _gateway.updateDuressPin(
      currentPinHash: storedHash,
      duressPinHash: duressHash,
    );

    await _gateway.saveDuressPinHash(duressHash);
  }

  /// Deletes the account on the server first; wipes local data (except `device_key`)
  /// ONLY after the server confirms deletion.
  Future<void> deleteAccount() async {
    await _gateway.deleteAccount();
    await _gateway.wipeAllLocalExceptDeviceKey();
  }
}
