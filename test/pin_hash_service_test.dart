import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/features/auth/domain/services/pin_hash_service.dart';

void main() {
  group('PinHashService', () {
    test('generateSalt produces 32 lowercase hex chars (16 random bytes)', () {
      final salt1 = PinHashService.generateSalt();
      final salt2 = PinHashService.generateSalt();

      expect(salt1.length, 32);
      expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(salt1), isTrue);
      expect(salt1, isNot(equals(salt2)));
    });

    test('hashPin matches known SHA-256 vector for sha256(salt + ":" + pin)', () {
      // echo -n "00112233445566778899aabbccddeeff:2580" | shasum -a 256
      const salt = '00112233445566778899aabbccddeeff';
      const pin = '2580';
      const expected =
          '6057030d875d5e082bc43724941d5706ef7778c4d5a133424ba27d4e5e25e7f8';

      final actual = PinHashService.hashPin(pin, salt);
      expect(actual, expected);
      expect(actual.length, 64);
      expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(actual), isTrue);
    });

    test('constantTimeEquals compares accurately across equal and unequal inputs', () {
      expect(PinHashService.constantTimeEquals('abcdef', 'abcdef'), isTrue);
      expect(PinHashService.constantTimeEquals('abcdef', 'abcdeg'), isFalse);
      expect(PinHashService.constantTimeEquals('abcdef', 'abcde'), isFalse);
      expect(PinHashService.constantTimeEquals('', ''), isTrue);
    });

    test('verifyPin returns true only for matching pin + salt', () {
      const salt = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';
      final hash = PinHashService.hashPin('7391', salt);

      expect(
        PinHashService.verifyPin('7391', expectedHash: hash, salt: salt),
        isTrue,
      );
      expect(
        PinHashService.verifyPin('1234', expectedHash: hash, salt: salt),
        isFalse,
      );
      expect(
        PinHashService.verifyPin('', expectedHash: hash, salt: salt),
        isFalse,
      );
    });
  });
}
