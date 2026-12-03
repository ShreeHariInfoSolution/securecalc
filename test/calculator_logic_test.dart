import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/features/calculator/domain/calculator_logic.dart';

void main() {
  group('CalculatorLogic Zero and Passcode Tests', () {
    late CalculatorLogic logic;

    setUp(() {
      logic = CalculatorLogic();
      CalculatorLogic.secretPasscode = '1234';
      CalculatorLogic.duressPasscode = '4321';
    });

    test('Allows typing 0044 and triggers vault passcode', () {
      CalculatorLogic.secretPasscode = '0044';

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
      CalculatorLogic.secretPasscode = '0404';

      expect(logic.input('0'), CalculatorTrigger.none);
      expect(logic.displayValue, '0');

      expect(logic.input('4'), CalculatorTrigger.none);
      expect(logic.displayValue, '04');

      expect(logic.input('0'), CalculatorTrigger.none);
      expect(logic.displayValue, '040');

      expect(logic.input('4'), CalculatorTrigger.vault);
      expect(logic.displayValue, '0404');
    });

    test('Allows typing 000 and triggers vault passcode', () {
      CalculatorLogic.secretPasscode = '000';

      expect(logic.input('0'), CalculatorTrigger.none);
      expect(logic.displayValue, '0');

      expect(logic.input('0'), CalculatorTrigger.none);
      expect(logic.displayValue, '00');

      expect(logic.input('0'), CalculatorTrigger.vault);
      expect(logic.displayValue, '000');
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
      // 0044 + 6 = 50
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
  });
}
