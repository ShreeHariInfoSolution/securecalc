import 'dart:convert';

import '../../../../core/network/network_exceptions.dart';
import '../../../../core/storage/secure_storage_service.dart';
import '../../../auth/domain/services/pin_hash_service.dart';
import '../models/server_models.dart';

/// The secure store hydrates at startup. Never persist the entered digits.
class ChatPinCache {
  static final _store = SecureStorageService.instance;
  static const _key = SecureStorageService.keyChatPin;

  static Map<String, dynamic>? _state(int? user) {
    if (user == null) return null;
    try {
      final data = jsonDecode(_store.readSync(_key) ?? 'null');
      if (data is Map<String, dynamic> && data['user'] == user) return data;
    } on FormatException {
      return null;
    }
    return null;
  }

  static LockPinStatusModel? read(int? user) {
    final data = _state(user);
    if (data == null) return null;
    data['is_locked_out'] =
        (data['until'] as int) > DateTime.now().millisecondsSinceEpoch;
    return LockPinStatusModel.fromJson(data);
  }

  static Future<void> save(int user, LockPinStatusModel status) async {
    final old = _state(user);
    final same =
        old != null && old['lock_pin_hash'] == status.hash && !status.isDefault;
    final now = DateTime.now().millisecondsSinceEpoch;
    final serverUntil = status.isLockedOut
        ? DateTime.tryParse(status.lockedUntil ?? '')?.millisecondsSinceEpoch ??
              now + (status.retryAfterSeconds ?? 900) * 1000
        : 0;
    final previous = same ? old['until'] as int : 0;
    await _store.write(
      _key,
      jsonEncode({
        'user': user,
        'is_lock_pin_set': !status.isDefault,
        'needs_online_verify': status.needsOnlineVerify,
        'lock_pin_hash': status.isDefault ? null : status.hash,
        'lock_pin_salt': status.isDefault ? null : status.salt,
        'failed_attempts':
            same && (old['failed_attempts'] as int) > status.failedAttempts
            ? old['failed_attempts']
            : status.failedAttempts,
        'until': previous > serverUntil ? previous : serverUntil,
      }),
    );
  }

  static Future<void> verify(int? user, String pin) async {
    final status = read(user);
    if (status == null || !status.canVerifyLocally) {
      throw ApiException(
        statusCode: 403,
        message: 'Locked Chat PIN is unavailable.',
      );
    }
    if (status.isLockedOut) {
      throw ApiException(
        statusCode: 429,
        message: 'Too many attempts. Try again later.',
      );
    }
    final valid = PinHashService.verifyPin(
      pin,
      expectedHash: status.hash,
      salt: status.salt,
    );
    if (!valid || status.failedAttempts != 0) {
      final data = _state(user)!;
      final failures = valid ? 0 : status.failedAttempts + 1;
      data['failed_attempts'] = failures;
      if (failures >= 5) {
        data['until'] = DateTime.now().millisecondsSinceEpoch + 900000;
        data['failed_attempts'] = 0;
      }
      await _store.write(_key, jsonEncode(data));
    }
    if (!valid) {
      throw ApiException(
        statusCode: 401,
        message: 'Incorrect Locked Chat PIN.',
      );
    }
  }
}
