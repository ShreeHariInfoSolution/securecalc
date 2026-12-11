import 'package:flutter/foundation.dart';

import '../../domain/models/device_auth_models.dart';
import '../../domain/services/auth_repository.dart';

/// State controller for the app launch / device registration bootstrap flow.
class AuthBootstrapController extends ChangeNotifier {
  AuthBootstrapController({AuthRepository? repository})
      : _repository = repository ?? AuthRepository.instance;

  final AuthRepository _repository;

  AuthBootstrapState _state = const AuthBootstrapState.checking();
  AuthBootstrapState get state => _state;

  bool _isResolving = false;

  Future<void> initialize() async {
    if (_isResolving) return;
    _isResolving = true;
    _state = const AuthBootstrapState.checking();
    notifyListeners();

    try {
      _state = await _repository.resolveLaunchState();
    } finally {
      _isResolving = false;
      notifyListeners();
    }
  }

  Future<void> retry() => initialize();
}
