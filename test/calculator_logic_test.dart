import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/features/auth/domain/models/device_auth_models.dart';
import 'package:securecalc/src/features/auth/domain/services/pin_hash_service.dart';
import 'package:securecalc/src/features/calculator/domain/calculator_logic.dart';

void main() {
  group('CalculatorLogic Zero, Passcode, Duress & Throttle Tests', () {
    late String activePinHash;
    late String activeDuressHash;
    late String salt;
    late bool lockedOut;
    late int failedAttempts;
    late CalculatorLogic logic;

    void setPasscode(String pin, {String? duress}) {
      salt = PinHashService.generateSalt();
      activePinHash = PinHashService.hashPin(pin, salt);
      activeDuressHash =
          duress != null ? PinHashService.hashPin(duress, salt) : '';
    }

    setUp(() {
      lockedOut = false;
      failedAttempts = 0;
      setPasscode('9876', duress: '4321');
      logic = CalculatorLogic(
        passcodeEvaluator: (input) {
          if (lockedOut) return PasscodeMatchResult.throttled;
          if (PinHashService.verifyPin(
            input,
            expectedHash: activePinHash,
            salt: salt,
          )) {
            return PasscodeMatchResult.vault;
          }
          if (PinHashService.verifyPin(
            input,
            expectedHash: activeDuressHash,
            salt: salt,
          )) {
            return PasscodeMatchResult.duress;
          }
          return PasscodeMatchResult.none;
        },
        onFailedPinAttempt: () {
          failedAttempts++;
        },
      );
    });

    test('Allows typing 0044 and triggers vault passcode', () {
      setPasscode('0044');

      expect(logic.input('0'), CalculatorTrigger.none);
      expect(logic.displayValue, '0');

      expect(logic.input('0'), CalculatorTrigger.none);
      expect(logic.displayValue, '00');

      expect(logic.input('4'), CalculatorTrigger.none);
      expect(logic.displayValue, '004');

      expect(logic.input('4'), CalculatorTrigger.vault);
      expect(logic.displayValue, '0044');
    });

    test('Allows typing 0404 and triggers vault passcode', () {
      setPasscode('0404');

      expect(logic.input('0'), CalculatorTrigger.none);
      expect(logic.input('4'), CalculatorTrigger.none);
      expect(logic.input('0'), CalculatorTrigger.none);
      expect(logic.input('4'), CalculatorTrigger.vault);
      expect(logic.displayValue, '0404');
    });

    test('Triggers duress vault for duress passcode', () {
      expect(logic.input('4'), CalculatorTrigger.none);
      expect(logic.input('3'), CalculatorTrigger.none);
      expect(logic.input('2'), CalculatorTrigger.none);
      expect(logic.input('1'), CalculatorTrigger.duress);
    });

    test('Default 1234 does NOT unlock vault and counts once on the 4th digit only', () {
      expect(logic.input('1'), CalculatorTrigger.none);
      expect(logic.input('2'), CalculatorTrigger.none);
      expect(logic.input('3'), CalculatorTrigger.none);
      expect(failedAttempts, 0);

      expect(logic.input('4'), CalculatorTrigger.none);
      expect(failedAttempts, 1);

      // Additional digits in same entry and = / C / AC must NOT add counts
      expect(logic.input('5'), CalculatorTrigger.none);
      expect(logic.input('='), CalculatorTrigger.none);
      expect(logic.input('C'), CalculatorTrigger.none);
      expect(logic.input('AC'), CalculatorTrigger.none);
      expect(failedAttempts, 1);
    });

    test('Throttled state blocks unlock and behaves as normal calculator', () {
      lockedOut = true;
      expect(logic.input('9'), CalculatorTrigger.none);
      expect(logic.input('8'), CalculatorTrigger.none);
      expect(logic.input('7'), CalculatorTrigger.none);
      expect(logic.input('6'), CalculatorTrigger.throttled);
      expect(failedAttempts, 0);
    });

    test('Other keys (=, C, AC, operators, backspace) never count as failed PIN attempts', () {
      logic.input('5');
      logic.input('0');
      logic.input('+');
      logic.input('6');
      logic.input('=');
      expect(logic.displayValue, '56');
      expect(failedAttempts, 0);

      logic.input('C');
      logic.input('AC');
      logic.input('⌫');
      logic.input('%');
      logic.input('+/-');
      logic.input('.');
      expect(failedAttempts, 0);
    });

    test('Normal numbers still replace idle 0', () {
      expect(logic.displayValue, '0');
      expect(logic.clearButtonLabel, 'AC');

      logic.input('5');
      expect(logic.displayValue, '5');
      expect(logic.clearButtonLabel, 'C');

      logic.input('9');
      expect(logic.displayValue, '59');
    });

    test('Backspace on multiple zeros works correctly', () {
      logic.input('0');
      logic.input('0');
      logic.input('4');
      expect(logic.displayValue, '004');

      logic.input('⌫');
      expect(logic.displayValue, '00');

      logic.input('⌫');
      expect(logic.displayValue, '0');

      logic.input('⌫');
      expect(logic.displayValue, '0');
      expect(logic.clearButtonLabel, 'AC');
    });

    test('Mathematical operations work with leading zero numbers', () {
      logic.input('0');
      logic.input('0');
      logic.input('4');
      logic.input('4');
      expect(logic.displayValue, '0044');

      logic.input('+');
      logic.input('6');
      expect(logic.displayValue, '6');

      logic.input('=');
      expect(logic.displayValue, '50');
    });

    test('Only digit entries count; pressing = then C/AC on same wrong PIN adds 0', () {
      logic.input('1');
      logic.input('2');
      logic.input('3');
      logic.input('4');
      expect(failedAttempts, 1);

      logic.input('=');
      logic.input('C');
      expect(failedAttempts, 1);

      logic.input('5');
      logic.input('6');
      logic.input('7');
      logic.input('8');
      expect(failedAttempts, 2);

      logic.input('AC');
      expect(failedAttempts, 2);
    });

    test('Clearing or typing while throttled does NOT record failed attempts', () {
      lockedOut = true;
      logic.input('1');
      logic.input('2');
      logic.input('3');
      logic.input('4');
      logic.input('=');
      logic.input('C');
      expect(failedAttempts, 0);
    });
  });
}
