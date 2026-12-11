import 'package:flutter/foundation.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../../core/network/network_exceptions.dart';
import '../../domain/services/auth_repository.dart';

/// State controller for Personal Settings security actions:
/// - Change Real Vault PIN (with optional duress PIN re-hash sync)
/// - Change / Set Duress (Decoy) PIN
/// - Delete Account & Data
class PinSettingsController extends ChangeNotifier {
  PinSettingsController({AuthRepository? repository})
      : _repository = repository ?? AuthRepository.instance;

  final AuthRepository _repository;

  bool _isUpdatingPin = false;
  bool _isUpdatingDuress = false;
  bool _isDeletingAccount = false;

  bool get isUpdatingPin => _isUpdatingPin;
  bool get isUpdatingDuress => _isUpdatingDuress;
  bool get isDeletingAccount => _isDeletingAccount;
  bool get hasDuressPin => AppPreferences.hasDuressPin;

  Future<String?> changePin({
    required String currentPin,
    required String newPin,
    String? currentDuressPin,
  }) async {
    final cleanCurrent = currentPin.trim();
    final cleanNew = newPin.trim();
    final cleanDuress = currentDuressPin?.trim();

    if (cleanCurrent.isEmpty) {
      return 'Please enter your current passcode.';
    }
    if (cleanNew.length < 4 || cleanNew.length > 8) {
      return 'New passcode must be between 4 and 8 digits.';
    }
    if (!RegExp(r'^\d+$').hasMatch(cleanNew)) {
      return 'Passcode must contain numbers only.';
    }
    if (cleanDuress != null &&
        cleanDuress.isNotEmpty &&
        !RegExp(r'^\d+$').hasMatch(cleanDuress)) {
      return 'Decoy passcode must contain numbers only.';
    }

    _isUpdatingPin = true;
    notifyListeners();

    try {
      await _repository.changePin(
        currentPin: cleanCurrent,
        newPin: cleanNew,
        currentDuressPin: cleanDuress,
      );
      return null;
    } on ApiException catch (e) {
      if (e.isRateLimited) {
        return 'Too many PIN attempts. Please wait and try again.';
      }
      if (e.isUnauthorized) {
        return 'Current passcode is incorrect.';
      }
      return e.message;
    } on NetworkException catch (e) {
      return e.message;
    } catch (e) {
      return e.toString().replaceFirst('Exception: ', '');
    } finally {
      _isUpdatingPin = false;
      notifyListeners();
    }
  }

  Future<String?> updateDuressPin({
    required String currentRealPin,
    required String newDuressPin,
  }) async {
    final cleanReal = currentRealPin.trim();
    final cleanDuress = newDuressPin.trim();

    if (cleanReal.isEmpty) {
      return 'Please enter your current real passcode.';
    }
    if (cleanDuress.length < 4 || cleanDuress.length > 8) {
      return 'Decoy passcode must be between 4 and 8 digits.';
    }
    if (!RegExp(r'^\d+$').hasMatch(cleanDuress)) {
      return 'Decoy passcode must contain numbers only.';
    }

    _isUpdatingDuress = true;
    notifyListeners();

    try {
      await _repository.setDuressPin(
        currentRealPin: cleanReal,
        newDuressPin: cleanDuress,
      );
      return null;
    } on ApiException catch (e) {
      if (e.isRateLimited) {
        return 'Too many attempts. Please wait and try again.';
      }
      if (e.isUnauthorized) {
        return 'Current real passcode is incorrect.';
      }
      return e.message;
    } on NetworkException catch (e) {
      return e.message;
    } catch (e) {
      return e.toString().replaceFirst('Exception: ', '');
    } finally {
      _isUpdatingDuress = false;
      notifyListeners();
    }
  }

  Future<String?> deleteAccount() async {
    _isDeletingAccount = true;
    notifyListeners();

    try {
      await _repository.deleteAccount();
      return null;
    } on ApiException catch (e) {
      return e.message;
    } on NetworkException catch (e) {
      return e.message;
    } catch (e) {
      return e.toString().replaceFirst('Exception: ', '');
    } finally {
      _isDeletingAccount = false;
      notifyListeners();
    }
  }
}
