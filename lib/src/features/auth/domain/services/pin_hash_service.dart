import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Cryptographic utility for salted PIN hashing and constant-time verification.
///
/// Format MUST match backend specification:
/// - `pin_salt`: 16 random bytes from `Random.secure()`, lowercase hex (32 chars)
/// - `pin_hash`: `sha256(utf8("${pin_salt}:${pin}"))`, lowercase hex (64 chars)
class PinHashService {
  PinHashService._();

  static const defaultEmptyPin = '4321';

  static String? defaultEmptyHash(String mainHash, String salt) {
    final hash = hashPin(defaultEmptyPin, salt);
    return constantTimeEquals(hash, mainHash.toLowerCase()) ? null : hash;
  }

  static final Random _secureRandom = Random.secure();

  /// Generates 16 cryptographically random bytes encoded as 32 lowercase hex chars.
  static String generateSalt() {
    final bytes = List<int>.generate(16, (_) => _secureRandom.nextInt(256));
    final buffer = StringBuffer();
    for (final b in bytes) {
      buffer.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  /// Computes `sha256(pin_salt + ":" + pin)` over UTF-8 as 64 lowercase hex chars.
  static String hashPin(String pin, String salt) {
    final payload = utf8.encode('$salt:$pin');
    return sha256.convert(payload).toString().toLowerCase();
  }

  /// Constant-time string comparison to avoid timing side-channels.
  static bool constantTimeEquals(String a, String b) {
    final bytesA = utf8.encode(a);
    final bytesB = utf8.encode(b);

    final maxLen = max(bytesA.length, bytesB.length);
    int diff = bytesA.length ^ bytesB.length;

    for (int i = 0; i < maxLen; i++) {
      final byteA = i < bytesA.length ? bytesA[i] : 0;
      final byteB = i < bytesB.length ? bytesB[i] : 0;
      diff |= byteA ^ byteB;
    }

    return diff == 0;
  }

  /// Verifies [inputPin] against [expectedHash] using [salt].
  static bool verifyPin(
    String inputPin, {
    required String? expectedHash,
    required String? salt,
  }) {
    final cleanHash = expectedHash?.trim();
    final cleanSalt = salt?.trim();
    if (inputPin.isEmpty ||
        cleanHash == null ||
        cleanHash.isEmpty ||
        cleanSalt == null ||
        cleanSalt.isEmpty) {
      return false;
    }
    final computed = hashPin(inputPin, cleanSalt);
    return constantTimeEquals(computed, cleanHash.toLowerCase());
  }
}
