import 'package:flutter/foundation.dart';

import '../../../../core/network/network_exceptions.dart';
import '../../domain/models/device_auth_models.dart';
import '../../domain/services/auth_repository.dart';

/// State controller for first-time PIN setup (`newDevice` & `legacySetPin`).
class PinSetupController extends ChangeNotifier {
  PinSetupController({
    required this.mode,
    AuthRepository? repository,
  }) : _repository = repository ?? AuthRepository.instance;

  final PinSetupMode mode;
  final AuthRepository _repository;

  bool _isSubmitting = false;
  bool _acceptedTerms = false;
  String? _errorMessage;

  bool get isSubmitting => _isSubmitting;
  bool get acceptedTerms => _acceptedTerms;
  String? get errorMessage => _errorMessage;

  void setAcceptedTerms(bool value) {
    _acceptedTerms = value;
    if (_errorMessage != null) _errorMessage = null;
    notifyListeners();
  }

  void clearError() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    notifyListeners();
  }

  /// Validates inputs and submits the PIN to the backend.
  /// Returns the resulting [AuthBootstrapState] on success, or `null` on validation/API error.
  Future<AuthBootstrapState?> submit({
    required String pin,
    required String confirmPin,
  }) async {
    final cleanPin = pin.trim();
    final cleanConfirm = confirmPin.trim();

    if (cleanPin.length < 4 || cleanPin.length > 8) {
      _errorMessage = 'PIN must be between 4 and 8 digits.';
      notifyListeners();
      return null;
    }

    if (!RegExp(r'^\d+$').hasMatch(cleanPin)) {
      _errorMessage = 'PIN must contain numbers only.';
      notifyListeners();
      return null;
    }

    if (cleanPin == '4321') {
      _errorMessage = '4321 is reserved for the fake PIN that opens an empty chat list.';
      notifyListeners();
      return null;
    }

    if (cleanPin != cleanConfirm) {
      _errorMessage = 'PIN and Confirm PIN do not match.';
      notifyListeners();
      return null;
    }

    if (!_acceptedTerms) {
      _errorMessage = 'Please accept the Privacy Policy & Terms to continue.';
      notifyListeners();
      return null;
    }

    _isSubmitting = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final result = await _repository.completePinSetup(
        pin: cleanPin,
        mode: mode,
      );
      return result;
    } on ApiException catch (e) {
      if (e.isRateLimited) {
        _errorMessage =
            'Too many attempts. Please wait a minute and try again.';
      } else {
        _errorMessage = e.message;
      }
      return null;
    } on NetworkException catch (e) {
      _errorMessage = e.message;
      return null;
    } catch (e) {
      _errorMessage = e.toString().replaceFirst('Exception: ', '');
      return null;
    } finally {
      _isSubmitting = false;
      notifyListeners();
    }
  }
}
