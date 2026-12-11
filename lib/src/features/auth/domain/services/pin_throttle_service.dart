import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../core/storage/secure_storage_service.dart';

/// Local brute-force protection for the calculator keypad.
///
/// Cooldown schedule per 3 wrong attempts:
/// - 3 wrong attempts -> 10 seconds
/// - 3 more wrong attempts -> 30 seconds
/// - 3 more wrong attempts -> 1 minute (60s)
/// - 3 more wrong attempts -> 2 minutes (120s, capped)
///
/// While a timer is active (`isLockedOut == true`), any additional taps/attempts
/// do nothing (attempts do not accumulate and the timer is not extended).
class PinThrottleService {
  PinThrottleService._();

  static final PinThrottleService instance = PinThrottleService._();

  static const int maxAttemptsPerRound = 3;
  static const List<Duration> cooldownStages = [
    Duration(seconds: 10),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
  ];

  int _failedAttempts = 0;
  int _lockoutStage = 0;
  int _lockoutUntilMs = 0;
  int Function() _nowMs = () => DateTime.now().millisecondsSinceEpoch;

  @visibleForTesting
  void configureForTesting({int Function()? nowMsProvider}) {
    _failedAttempts = 0;
    _lockoutStage = 0;
    _lockoutUntilMs = 0;
    _nowMs = nowMsProvider ?? () => DateTime.now().millisecondsSinceEpoch;
  }

  void hydrateFromStorage() {
    final rawAttempts = SecureStorageService.instance.readSync(
      SecureStorageService.keyFailedAttempts,
    );
    final rawStage = SecureStorageService.instance.readSync(
      SecureStorageService.keyLockoutStage,
    );
    final rawLockout = SecureStorageService.instance.readSync(
      SecureStorageService.keyLockoutUntilMs,
    );

    _failedAttempts = int.tryParse(rawAttempts ?? '') ?? 0;
    _lockoutStage = (int.tryParse(rawStage ?? '') ?? 0)
        .clamp(0, cooldownStages.length - 1);
    _lockoutUntilMs = int.tryParse(rawLockout ?? '') ?? 0;

    // One-time migration from legacy un-staged throttle state (e.g. failedAttempts=15)
    // so devices upgrading from the previous build are not stuck on old long lockouts.
    if (rawStage == null && (_failedAttempts >= maxAttemptsPerRound || _lockoutUntilMs > 0)) {
      debugPrint(
        '[PIN_DEBUG][PinThrottle] clearing legacy un-staged throttle '
        '(oldAttempts=$_failedAttempts, oldLockoutUntilMs=$_lockoutUntilMs)',
      );
      _failedAttempts = 0;
      _lockoutStage = 0;
      _lockoutUntilMs = 0;
      unawaited(SecureStorageService.instance.remove(
        SecureStorageService.keyFailedAttempts,
      ));
      unawaited(SecureStorageService.instance.remove(
        SecureStorageService.keyLockoutUntilMs,
      ));
    } else if (_lockoutUntilMs > 0 && _nowMs() >= _lockoutUntilMs) {
      _lockoutUntilMs = 0;
    }

    debugPrint(
      '[PIN_DEBUG][PinThrottle] hydrated: failedAttemptsInRound=$_failedAttempts, '
      'lockoutStage=$_lockoutStage, isLockedOut=$isLockedOut, '
      'remainingSec=${remainingLockout.inSeconds}',
    );
  }

  int get failedAttempts => _failedAttempts;
  int get lockoutStage => _lockoutStage;

  bool get isLockedOut {
    if (_lockoutUntilMs <= 0) return false;
    if (_nowMs() < _lockoutUntilMs) return true;
    _lockoutUntilMs = 0;
    return false;
  }

  Duration get remainingLockout {
    if (!isLockedOut) return Duration.zero;
    final diffMs = _lockoutUntilMs - _nowMs();
    return Duration(milliseconds: diffMs > 0 ? diffMs : 0);
  }

  /// Records a failed standalone PIN attempt.
  /// No-ops while already locked out so actions during a cooldown do nothing.
  Future<void> recordFailedAttempt() async {
    if (isLockedOut) {
      debugPrint(
        '[PIN_DEBUG][PinThrottle] recordFailedAttempt ignored while locked out '
        '(remainingSec=${remainingLockout.inSeconds})',
      );
      return;
    }

    _failedAttempts += 1;
    Duration cooldown = Duration.zero;

    if (_failedAttempts >= maxAttemptsPerRound) {
      final stageIndex = _lockoutStage.clamp(0, cooldownStages.length - 1);
      cooldown = cooldownStages[stageIndex];
      _lockoutUntilMs = _nowMs() + cooldown.inMilliseconds;
      _failedAttempts = 0;
      if (_lockoutStage < cooldownStages.length - 1) {
        _lockoutStage += 1;
      }
    }

    debugPrint(
      '[PIN_DEBUG][PinThrottle] recordFailedAttempt: '
      'failedAttemptsInRound=$_failedAttempts, nextStage=$_lockoutStage, '
      'cooldownSec=${cooldown.inSeconds}, isLockedOut=$isLockedOut',
    );

    await SecureStorageService.instance.write(
      SecureStorageService.keyFailedAttempts,
      _failedAttempts.toString(),
    );
    await SecureStorageService.instance.write(
      SecureStorageService.keyLockoutStage,
      _lockoutStage.toString(),
    );
    await SecureStorageService.instance.write(
      SecureStorageService.keyLockoutUntilMs,
      _lockoutUntilMs.toString(),
    );
  }

  Future<void> resetOnSuccess() async {
    if (_failedAttempts == 0 && _lockoutStage == 0 && _lockoutUntilMs == 0) {
      return;
    }
    _failedAttempts = 0;
    _lockoutStage = 0;
    _lockoutUntilMs = 0;
    debugPrint('[PIN_DEBUG][PinThrottle] resetOnSuccess');
    await SecureStorageService.instance.remove(
      SecureStorageService.keyFailedAttempts,
    );
    await SecureStorageService.instance.remove(
      SecureStorageService.keyLockoutStage,
    );
    await SecureStorageService.instance.remove(
      SecureStorageService.keyLockoutUntilMs,
    );
  }
}
