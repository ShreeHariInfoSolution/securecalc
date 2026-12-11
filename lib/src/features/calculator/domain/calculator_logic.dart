import 'package:flutter/foundation.dart';

import '../../../core/config/app_preferences.dart';
import '../../auth/domain/models/device_auth_models.dart';

/// Trigger action resulting from calculator passcode evaluation.
enum CalculatorTrigger { none, vault, duress, throttled }

/// Callback signature for evaluating calculator input against configured PIN hashes.
typedef PasscodeEvaluator = PasscodeMatchResult Function(String input);

/// Core mathematical and passcode evaluation engine for the calculator.
class CalculatorLogic {
  CalculatorLogic({
    PasscodeEvaluator? passcodeEvaluator,
    this.onFailedPinAttempt,
  }) : _passcodeEvaluator =
           passcodeEvaluator ?? AppPreferences.evaluatePasscode;

  final PasscodeEvaluator _passcodeEvaluator;
  final VoidCallback? onFailedPinAttempt;

  String _displayValue = '0';
  String _expression = '';
  double? _firstOperand;
  String? _operator;
  bool _shouldResetDisplayOnNextInput = false;
  bool _isEnteringNumber = false;
  bool _hadMathOperatorSinceClear = false;
  bool _countedFailedAttemptForCurrentEntry = false;

  String get displayValue => _displayValue;
  String get expression => _expression;
  String? get activeOperator =>
      _shouldResetDisplayOnNextInput ? _operator : null;
  String? get rawOperator => _operator;
  bool get isStandaloneEntry => !_hadMathOperatorSinceClear && _operator == null;
  String get clearButtonLabel =>
      (_displayValue != '0' || _isEnteringNumber) ? 'C' : 'AC';

  /// Processes button presses and returns the [CalculatorTrigger] action.
  CalculatorTrigger input(String symbol) {
    if (symbol == 'AC') {
      clearAll();
      return CalculatorTrigger.none;
    } else if (symbol == 'C') {
      _clearEntry();
      return CalculatorTrigger.none;
    } else if (symbol == '⌫' || symbol == 'backspace') {
      backspace();
      return CalculatorTrigger.none;
    } else if (symbol == '=') {
      final match = _evaluateCurrentDisplay();
      if (match != CalculatorTrigger.none) {
        return match;
      }
      _calculateResult();
      return CalculatorTrigger.none;
    } else if (['+', '-', '×', '÷'].contains(symbol)) {
      _hadMathOperatorSinceClear = true;
      _setOperator(symbol);
      return CalculatorTrigger.none;
    } else if (symbol == '%') {
      _hadMathOperatorSinceClear = true;
      _applyPercentage();
      return CalculatorTrigger.none;
    } else if (symbol == '+/-') {
      _hadMathOperatorSinceClear = true;
      _toggleSign();
      return CalculatorTrigger.none;
    } else if (symbol == '.') {
      _appendDecimal();
      return CalculatorTrigger.none;
    } else if (RegExp(r'^\d$').hasMatch(symbol)) {
      // Digit key input: only standalone numeric entries can count as PIN attempts
      _appendDigit(symbol);
      if (!_hadMathOperatorSinceClear && _operator == null) {
        final match = _evaluateCurrentDisplay();
        if (match == CalculatorTrigger.none) {
          _recordFailedAttemptIfStandalonePin();
        }
        return match;
      }
      return CalculatorTrigger.none;
    } else {
      return CalculatorTrigger.none;
    }
  }

  CalculatorTrigger _evaluateCurrentDisplay() {
    if (_displayValue.length < 4) return CalculatorTrigger.none;
    final result = _passcodeEvaluator(_displayValue);
    switch (result) {
      case PasscodeMatchResult.vault:
        return CalculatorTrigger.vault;
      case PasscodeMatchResult.duress:
        return CalculatorTrigger.duress;
      case PasscodeMatchResult.throttled:
        return CalculatorTrigger.throttled;
      case PasscodeMatchResult.none:
        return CalculatorTrigger.none;
    }
  }

  void _recordFailedAttemptIfStandalonePin() {
    if (!_countedFailedAttemptForCurrentEntry &&
        !_hadMathOperatorSinceClear &&
        _operator == null &&
        _isEnteringNumber &&
        _displayValue.length >= 4 &&
        RegExp(r'^\d+$').hasMatch(_displayValue)) {
      _countedFailedAttemptForCurrentEntry = true;
      onFailedPinAttempt?.call();
    }
  }

  void backspace() {
    if (_shouldResetDisplayOnNextInput) return;
    if (_displayValue == 'Error') {
      _displayValue = '0';
      _isEnteringNumber = false;
      _countedFailedAttemptForCurrentEntry = false;
      return;
    }
    if (_displayValue.length > 1) {
      if (_displayValue.length == 2 && _displayValue.startsWith('-')) {
        _displayValue = '0';
        _isEnteringNumber = false;
      } else {
        _displayValue = _displayValue.substring(0, _displayValue.length - 1);
      }
    } else {
      _displayValue = '0';
      _isEnteringNumber = false;
    }
    if (_displayValue.length < 4) {
      _countedFailedAttemptForCurrentEntry = false;
    }
  }

  void clearAll() {
    _displayValue = '0';
    _expression = '';
    _firstOperand = null;
    _operator = null;
    _shouldResetDisplayOnNextInput = false;
    _isEnteringNumber = false;
    _hadMathOperatorSinceClear = false;
    _countedFailedAttemptForCurrentEntry = false;
  }

  void _clearEntry() {
    _displayValue = '0';
    _isEnteringNumber = false;
    _countedFailedAttemptForCurrentEntry = false;
    if (_operator == null) {
      _hadMathOperatorSinceClear = false;
    }
  }

  void _appendDigit(String digit) {
    if (_shouldResetDisplayOnNextInput) {
      _displayValue = digit;
      _shouldResetDisplayOnNextInput = false;
      _isEnteringNumber = true;
      _countedFailedAttemptForCurrentEntry = false;
      return;
    }

    if (!_isEnteringNumber) {
      // First keystroke starting from idle '0' state replaces the idle display
      _displayValue = digit;
      _shouldResetDisplayOnNextInput = false;
      _isEnteringNumber = true;
      _countedFailedAttemptForCurrentEntry = false;
      return;
    }

    // Actively typing - allows multiple zeros e.g. 0044, 0404, 000
    if (_displayValue.length < 12) {
      _displayValue += digit;
    }
  }

  void _appendDecimal() {
    if (_shouldResetDisplayOnNextInput || !_isEnteringNumber) {
      _displayValue = '0.';
      _shouldResetDisplayOnNextInput = false;
      _isEnteringNumber = true;
      return;
    }
    if (!_displayValue.contains('.')) {
      _displayValue += '.';
      _isEnteringNumber = true;
    }
  }

  void _toggleSign() {
    if (_displayValue == '0') return;
    if (_displayValue.startsWith('-')) {
      _displayValue = _displayValue.substring(1);
    } else {
      _displayValue = '-$_displayValue';
    }
  }

  void _applyPercentage() {
    final val = double.tryParse(_displayValue);
    if (val != null) {
      _displayValue = _formatNumber(val / 100);
      _isEnteringNumber = false;
    }
  }

  void _setOperator(String op) {
    final currentVal = double.tryParse(_displayValue);
    if (currentVal != null) {
      if (_firstOperand != null &&
          _operator != null &&
          !_shouldResetDisplayOnNextInput) {
        _calculateResult();
        _firstOperand = double.tryParse(_displayValue);
      } else {
        _firstOperand = currentVal;
      }
    }
    _operator = op;
    _expression = '${_formatNumber(_firstOperand ?? 0)} $op';
    _shouldResetDisplayOnNextInput = true;
    _isEnteringNumber = false;
  }

  void _calculateResult() {
    if (_firstOperand == null || _operator == null) return;
    final secondOperand = double.tryParse(_displayValue);
    if (secondOperand == null) return;

    double result = 0;
    switch (_operator) {
      case '+':
        result = _firstOperand! + secondOperand;
        break;
      case '-':
        result = _firstOperand! - secondOperand;
        break;
      case '×':
        result = _firstOperand! * secondOperand;
        break;
      case '÷':
        if (secondOperand == 0) {
          _displayValue = 'Error';
          _expression = '';
          _firstOperand = null;
          _operator = null;
          _shouldResetDisplayOnNextInput = true;
          _isEnteringNumber = false;
          return;
        }
        result = _firstOperand! / secondOperand;
        break;
    }

    _expression =
        '${_formatNumber(_firstOperand!)} $_operator ${_formatNumber(secondOperand)} =';
    _displayValue = _formatNumber(result);
    _firstOperand = null;
    _operator = null;
    _shouldResetDisplayOnNextInput = true;
    _isEnteringNumber = false;
  }

  String _formatNumber(double number) {
    if (number.isInfinite || number.isNaN) return 'Error';
    if (number == number.roundToDouble()) {
      return number.toInt().toString();
    }
    String str = number.toStringAsFixed(6);
    while (str.contains('.') && (str.endsWith('0') || str.endsWith('.'))) {
      str = str.substring(0, str.length - 1);
    }
    return str;
  }
}
