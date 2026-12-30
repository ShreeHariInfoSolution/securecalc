import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/core/network/network_exceptions.dart';
import 'package:securecalc/src/core/storage/secure_storage_service.dart';
import 'package:securecalc/src/features/auth/domain/models/device_auth_models.dart';
import 'package:securecalc/src/features/auth/domain/services/auth_repository.dart';
import 'package:securecalc/src/features/auth/domain/services/pin_hash_service.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';

class _FakeAuthGateway implements AuthGateway {
  String deviceId = 'device_1234567890abcdef';
  String? pinHash;
  String? pinSalt;
  String? duressPinHash;
  String? token;
  UserModel? cachedUser;
  String? legacyPin;
  String? legacyDuress;
  bool consented = false;

  int checkDeviceCalls = 0;
  int registerDeviceCalls = 0;
  int updatePinCalls = 0;
  int updateDuressPinCalls = 0;
  String? submittedDuressHash;
  int deleteAccountCalls = 0;

  Future<DeviceCheckResult> Function(String deviceKey)? onCheckDevice;
  Future<AuthResponseModel> Function(
    String deviceKey,
    String pinHash,
    String pinSalt,
  )? onRegisterDevice;
  Future<bool> Function(
    String? currentPinHash,
    String newPinHash,
    String newPinSalt,
  )? onUpdatePin;
  Future<bool> Function(String currentPinHash, String duressPinHash)?
      onUpdateDuressPin;
  Future<bool> Function()? onDeleteAccount;

  @override
  bool get hasLocalPinSetup =>
      pinHash != null &&
      pinHash!.isNotEmpty &&
      pinSalt != null &&
      pinSalt!.isNotEmpty;

  @override
  bool get hasDuressPin => duressPinHash != null && duressPinHash!.isNotEmpty;

  @override
  String? get cachedPinHash => pinHash;

  @override
  String? get cachedDuressHash => duressPinHash;

  @override
  String? get cachedPinSalt => pinSalt;

  @override
  String? get authToken => token;

  @override
  String? getLegacyPasscode() => legacyPin;

  @override
  String? getLegacyDuressPasscode() => legacyDuress;

  @override
  Future<void> clearLegacyPasscodes() async {
    legacyPin = null;
    legacyDuress = null;
  }

  @override
  Future<String> getDeviceId() async => deviceId;

  @override
  Future<DeviceCheckResult> checkDevice(String deviceKey) async {
    checkDeviceCalls++;
    if (onCheckDevice != null) {
      return onCheckDevice!(deviceKey);
    }
    return const DeviceCheckResult(isRegistered: false, hasPin: false);
  }

  @override
  Future<AuthResponseModel> registerDevice({
    required String deviceKey,
    required String pinHash,
    required String pinSalt,
  }) async {
    registerDeviceCalls++;
    if (onRegisterDevice != null) {
      return onRegisterDevice!(deviceKey, pinHash, pinSalt);
    }
    return AuthResponseModel(
      token: 'tok_new',
      user: UserModel(id: 1, name: 'User #1'),
    );
  }

  @override
  Future<bool> updatePin({
    String? currentPinHash,
    required String newPinHash,
    required String newPinSalt,
    String? newDuressPinHash,
  }) async {
    updatePinCalls++;
    submittedDuressHash = newDuressPinHash;
    if (onUpdatePin != null) {
      return onUpdatePin!(currentPinHash, newPinHash, newPinSalt);
    }
    return true;
  }

  @override
  Future<bool> updateDuressPin({
    required String currentPinHash,
    required String duressPinHash,
  }) async {
    updateDuressPinCalls++;
    if (onUpdateDuressPin != null) {
      return onUpdateDuressPin!(currentPinHash, duressPinHash);
    }
    return true;
  }

  @override
  Future<bool> deleteAccount() async {
    deleteAccountCalls++;
    if (onDeleteAccount != null) {
      return onDeleteAccount!();
    }
    return true;
  }

  @override
  Future<void> saveSession(String t, int userId, {UserModel? user}) async {
    token = t;
    cachedUser = user;
  }

  @override
  Future<void> savePinCredentials({
    required String pinHash,
    required String pinSalt,
    String? duressPinHash,
  }) async {
    this.pinHash = pinHash;
    this.pinSalt = pinSalt;
    this.duressPinHash = duressPinHash;
  }

  @override
  Future<void> saveDuressPinHash(String hash) async {
    duressPinHash = hash;
  }

  @override
  Future<void> setHasConsented(bool value) async {
    consented = value;
  }

  @override
  Future<void> wipeAllLocalExceptDeviceKey() async {
    pinHash = null;
    pinSalt = null;
    duressPinHash = null;
    token = null;
    cachedUser = null;
    consented = false;
  }
}

void main() {
  late _FakeAuthGateway gateway;
  late AuthRepository repo;

  setUp(() {
    SecureStorageService.instance.enableInMemoryTestMode();
    gateway = _FakeAuthGateway();
    repo = AuthRepository(gateway: gateway);
  });

  test('empty vault default survives a main PIN change', () async {
    await repo.completePinSetup(pin: '2580', mode: PinSetupMode.newDevice);
    expect(gateway.duressPinHash, PinHashService.hashPin('4321', gateway.pinSalt!));
    await repo.changePin(currentPin: '2580', newPin: '7744');
    expect(gateway.duressPinHash, PinHashService.hashPin('4321', gateway.pinSalt!));
    expect(gateway.submittedDuressHash, gateway.duressPinHash);
  });

  test('existing main PIN collision keeps the real vault accessible', () async {
    gateway.pinSalt = PinHashService.generateSalt();
    gateway.pinHash = PinHashService.hashPin('4321', gateway.pinSalt!);
    await repo.resolveLaunchState();
    expect(gateway.duressPinHash, isNull);
    await expectLater(repo.completePinSetup(pin: '4321', mode: PinSetupMode.newDevice), throwsException);
  });

  test('custom empty PIN must be verified before rotating the salt', () async {
    gateway.pinSalt = PinHashService.generateSalt();
    gateway.pinHash = PinHashService.hashPin('2580', gateway.pinSalt!);
    gateway.duressPinHash = PinHashService.hashPin('1357', gateway.pinSalt!);
    await expectLater(repo.changePin(currentPin: '2580', newPin: '7744',
        currentDuressPin: '5555'), throwsException);
    expect(gateway.updatePinCalls, 0);
  });

  test('Offline normal launch: local pin_hash exists -> Calculator with 0 API calls', () async {
    gateway.pinSalt = PinHashService.generateSalt();
    gateway.pinHash = PinHashService.hashPin('2580', gateway.pinSalt!);

    final state = await repo.resolveLaunchState();
    expect(state.phase, AuthBootstrapPhase.calculator);
    expect(gateway.checkDeviceCalls, 0);
  });

  test('Fresh install: check-device -> not registered -> pinSetup -> device-register', () async {
    gateway.onCheckDevice = (_) async => const DeviceCheckResult(
          isRegistered: false,
          hasPin: false,
        );

    final launchState = await repo.resolveLaunchState();
    expect(launchState.phase, AuthBootstrapPhase.pinSetup);
    expect(launchState.pinSetupMode, PinSetupMode.newDevice);
    expect(gateway.checkDeviceCalls, 1);

    final afterSetup = await repo.completePinSetup(
      pin: '7744',
      mode: launchState.pinSetupMode,
    );
    expect(afterSetup.phase, AuthBootstrapPhase.calculator);
    expect(gateway.registerDeviceCalls, 1);
    expect(gateway.hasLocalPinSetup, isTrue);
    expect(
      PinHashService.verifyPin(
        '7744',
        expectedHash: gateway.pinHash,
        salt: gateway.pinSalt,
      ),
      isTrue,
    );
  });

  test('Reinstall: check-device returns saved PIN -> saves locally & opens Calculator', () async {
    final oldSalt = PinHashService.generateSalt();
    final oldHash = PinHashService.hashPin('9090', oldSalt);
    gateway.onCheckDevice = (_) async => DeviceCheckResult(
          isRegistered: true,
          hasPin: true,
          pinHash: oldHash,
          pinSalt: oldSalt,
          token: 'restored_tok',
          user: UserModel(id: 42, name: 'User #42'),
        );

    final state = await repo.resolveLaunchState();
    expect(state.phase, AuthBootstrapPhase.calculator);
    expect(gateway.pinHash, oldHash);
    expect(gateway.pinSalt, oldSalt);
    expect(gateway.token, 'restored_tok');
    expect(gateway.consented, isTrue);
  });

  test('Offline reinstall: check-device network error -> offlineRetry (NOT setup)', () async {
    gateway.onCheckDevice = (_) async {
      throw NetworkException('No internet');
    };

    final state = await repo.resolveLaunchState();
    expect(state.phase, AuthBootstrapPhase.offlineRetry);
    expect(gateway.hasLocalPinSetup, isFalse);
  });

  test('409 Conflict on device-register -> re-runs check-device and recovers', () async {
    final existingSalt = PinHashService.generateSalt();
    final existingHash = PinHashService.hashPin('6543', existingSalt);

    gateway.onRegisterDevice = (_, _, _) async {
      throw ApiException(statusCode: 409, message: 'Already registered');
    };
    gateway.onCheckDevice = (_) async => DeviceCheckResult(
          isRegistered: true,
          hasPin: true,
          pinHash: existingHash,
          pinSalt: existingSalt,
          token: 'tok_409',
          user: UserModel(id: 9, name: 'User #9'),
        );

    final next = await repo.completePinSetup(
      pin: '1111',
      mode: PinSetupMode.newDevice,
    );
    expect(next.phase, AuthBootstrapPhase.calculator);
    expect(gateway.checkDeviceCalls, 1);
    expect(gateway.pinHash, existingHash);
  });

  test('Legacy user (is_registered: true, has_pin: false) sets PIN via PUT /auth/pin', () async {
    gateway.onCheckDevice = (_) async => DeviceCheckResult(
          isRegistered: true,
          hasPin: false,
          token: 'legacy_tok',
          user: UserModel(id: 7, name: 'Legacy'),
        );

    final launchState = await repo.resolveLaunchState();
    expect(launchState.phase, AuthBootstrapPhase.pinSetup);
    expect(launchState.pinSetupMode, PinSetupMode.legacySetPin);

    String? capturedCurrentHash = 'should_be_null';
    gateway.onUpdatePin = (currentHash, newHash, newSalt) async {
      capturedCurrentHash = currentHash;
      return true;
    };

    final afterSetup = await repo.completePinSetup(
      pin: '5522',
      mode: PinSetupMode.legacySetPin,
    );
    expect(afterSetup.phase, AuthBootstrapPhase.calculator);
    expect(gateway.updatePinCalls, 1);
    expect(capturedCurrentHash, isNull);
  });

  test('Migrating existing install: pushes custom old PIN via PUT /auth/pin; discards 1234', () async {
    gateway.legacyPin = '8181';
    gateway.token = 'old_tok';

    final state = await repo.resolveLaunchState();
    expect(state.phase, AuthBootstrapPhase.calculator);
    expect(gateway.updatePinCalls, 1);
    expect(gateway.checkDeviceCalls, 0);
    expect(gateway.legacyPin, isNull);

    // Now test old default 1234 -> forced to Set PIN
    final gateway2 = _FakeAuthGateway()
      ..legacyPin = '1234'
      ..token = 'old_tok'
      ..onCheckDevice = (_) async => DeviceCheckResult(
            isRegistered: true,
            hasPin: false,
            token: 'old_tok',
          );
    final repo2 = AuthRepository(gateway: gateway2);
    final state2 = await repo2.resolveLaunchState();
    expect(state2.phase, AuthBootstrapPhase.pinSetup);
    expect(state2.pinSetupMode, PinSetupMode.legacySetPin);
    expect(gateway2.legacyPin, isNull);
  });

  test('Change PIN: wrong server 401 keeps local storage unchanged; valid updates + resyncs duress', () async {
    final oldSalt = PinHashService.generateSalt();
    final oldHash = PinHashService.hashPin('2468', oldSalt);
    gateway.pinSalt = oldSalt;
    gateway.pinHash = oldHash;
    gateway.duressPinHash = PinHashService.hashPin('1357', oldSalt);

    gateway.onUpdatePin = (_, _, _) async {
      throw ApiException(statusCode: 401, message: 'Wrong PIN');
    };

    await expectLater(
      repo.changePin(currentPin: '2468', newPin: '9999', currentDuressPin: '1357'),
      throwsA(isA<ApiException>()),
    );
    expect(gateway.pinHash, oldHash);
    expect(gateway.pinSalt, oldSalt);

    gateway.onUpdatePin = (_, _, _) async => true;
    await repo.changePin(
      currentPin: '2468',
      newPin: '9999',
      currentDuressPin: '1357',
    );
    expect(gateway.pinHash, isNot(equals(oldHash)));
    expect(gateway.updateDuressPinCalls, 0);
    expect(gateway.submittedDuressHash, gateway.duressPinHash);
    expect(
      PinHashService.verifyPin(
        '9999',
        expectedHash: gateway.pinHash,
        salt: gateway.pinSalt,
      ),
      isTrue,
    );
    expect(
      PinHashService.verifyPin(
        '1357',
        expectedHash: gateway.duressPinHash,
        salt: gateway.pinSalt,
      ),
      isTrue,
    );
  });

  test('Duress PIN rejects matching real PIN and hashes with current pin_salt', () async {
    final salt = PinHashService.generateSalt();
    gateway.pinSalt = salt;
    gateway.pinHash = PinHashService.hashPin('2468', salt);

    await expectLater(
      repo.setDuressPin(currentRealPin: '2468', newDuressPin: '2468'),
      throwsException,
    );

    await repo.setDuressPin(currentRealPin: '2468', newDuressPin: '4321');
    expect(gateway.updateDuressPinCalls, 1);
    expect(
      PinHashService.verifyPin(
        '4321',
        expectedHash: gateway.duressPinHash,
        salt: salt,
      ),
      isTrue,
    );
  });

  test('Delete Account: preserves local data on error; wipes except device_key on success', () async {
    final salt = PinHashService.generateSalt();
    gateway.pinSalt = salt;
    gateway.pinHash = PinHashService.hashPin('2468', salt);
    gateway.token = 'tok';

    gateway.onDeleteAccount = () async {
      throw NetworkException('Offline');
    };
    await expectLater(repo.deleteAccount(), throwsA(isA<NetworkException>()));
    expect(gateway.hasLocalPinSetup, isTrue);
    expect(gateway.token, 'tok');

    gateway.onDeleteAccount = () async => true;
    await repo.deleteAccount();
    expect(gateway.hasLocalPinSetup, isFalse);
    expect(gateway.token, isNull);
    expect(await gateway.getDeviceId(), 'device_1234567890abcdef');

    // Subsequent launch runs first-launch flow
    gateway.onCheckDevice = (_) async => const DeviceCheckResult(
          isRegistered: false,
          hasPin: false,
        );
    final nextLaunch = await repo.resolveLaunchState();
    expect(nextLaunch.phase, AuthBootstrapPhase.pinSetup);
    expect(nextLaunch.pinSetupMode, PinSetupMode.newDevice);
  });
}
