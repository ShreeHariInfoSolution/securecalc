import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/core/storage/secure_storage_service.dart';
import 'package:securecalc/src/features/auth/domain/services/pin_throttle_service.dart';

void main() {
  group('PinThrottleService 3-attempt staged cooldowns', () {
    late int fakeNowMs;

    setUp(() {
      fakeNowMs = 1_700_000_000_000;
      SecureStorageService.instance.enableInMemoryTestMode();
      PinThrottleService.instance.configureForTesting(
        nowMsProvider: () => fakeNowMs,
      );
    });

    test('3 wrong -> 10s, actions during timer do nothing, then 30s -> 1m -> 2m', () async {
      final throttle = PinThrottleService.instance;

      // Round 1: 3 wrong attempts -> 10s lockout
      await throttle.recordFailedAttempt();
      expect(throttle.isLockedOut, isFalse);
      expect(throttle.failedAttempts, 1);

      await throttle.recordFailedAttempt();
      expect(throttle.isLockedOut, isFalse);
      expect(throttle.failedAttempts, 2);

      await throttle.recordFailedAttempt();
      expect(throttle.isLockedOut, isTrue);
      expect(throttle.remainingLockout.inSeconds, 10);
      expect(throttle.failedAttempts, 0);
      expect(throttle.lockoutStage, 1);

      // Actions during the 10s timer must do NOTHING
      fakeNowMs += 4000; // 4s elapsed, 6s left
      await throttle.recordFailedAttempt();
      await throttle.recordFailedAttempt();
      await throttle.recordFailedAttempt();
      expect(throttle.isLockedOut, isTrue);
      expect(throttle.remainingLockout.inSeconds, 6);
      expect(throttle.failedAttempts, 0);
      expect(throttle.lockoutStage, 1);

      // After 10s expires -> works again with 3 fresh attempts
      fakeNowMs += 6000;
      expect(throttle.isLockedOut, isFalse);

      // Round 2: 3 wrong attempts -> 30s lockout
      await throttle.recordFailedAttempt();
      await throttle.recordFailedAttempt();
      expect(throttle.isLockedOut, isFalse);
      await throttle.recordFailedAttempt();
      expect(throttle.isLockedOut, isTrue);
      expect(throttle.remainingLockout.inSeconds, 30);
      expect(throttle.lockoutStage, 2);

      // After 30s -> Round 3: 3 wrong attempts -> 1 minute (60s)
      fakeNowMs += 30_000;
      expect(throttle.isLockedOut, isFalse);
      await throttle.recordFailedAttempt();
      await throttle.recordFailedAttempt();
      await throttle.recordFailedAttempt();
      expect(throttle.isLockedOut, isTrue);
      expect(throttle.remainingLockout.inSeconds, 60);
      expect(throttle.lockoutStage, 3);

      // After 60s -> Round 4: 3 wrong attempts -> 2 minutes (120s)
      fakeNowMs += 60_000;
      expect(throttle.isLockedOut, isFalse);
      await throttle.recordFailedAttempt();
      await throttle.recordFailedAttempt();
      await throttle.recordFailedAttempt();
      expect(throttle.isLockedOut, isTrue);
      expect(throttle.remainingLockout.inSeconds, 120);
      expect(throttle.lockoutStage, 3);

      // After 120s -> Round 5 stays capped at 2 minutes (120s)
      fakeNowMs += 120_000;
      expect(throttle.isLockedOut, isFalse);
      await throttle.recordFailedAttempt();
      await throttle.recordFailedAttempt();
      await throttle.recordFailedAttempt();
      expect(throttle.isLockedOut, isTrue);
      expect(throttle.remainingLockout.inSeconds, 120);

      // Success after expiry resets everything back to stage 0
      fakeNowMs += 120_000;
      expect(throttle.isLockedOut, isFalse);
      await throttle.resetOnSuccess();
      expect(throttle.failedAttempts, 0);
      expect(throttle.lockoutStage, 0);
      expect(throttle.isLockedOut, isFalse);
    });

    test('Migrates and clears legacy un-staged lockout state without pin_lockout_stage', () {
      SecureStorageService.instance.enableInMemoryTestMode(
        initialValues: {
          SecureStorageService.keyFailedAttempts: '15',
          SecureStorageService.keyLockoutUntilMs: '${fakeNowMs + 293_000}',
        },
      );
      PinThrottleService.instance.configureForTesting(
        nowMsProvider: () => fakeNowMs,
      );
      PinThrottleService.instance.hydrateFromStorage();

      expect(PinThrottleService.instance.isLockedOut, isFalse);
      expect(PinThrottleService.instance.failedAttempts, 0);
      expect(PinThrottleService.instance.lockoutStage, 0);
    });
  });
}
