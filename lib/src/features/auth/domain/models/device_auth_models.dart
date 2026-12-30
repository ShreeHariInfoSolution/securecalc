import '../../../chat/domain/models/server_models.dart';

/// Modes for the PIN setup screen.
enum PinSetupMode {
  /// Brand-new device_key not yet registered on backend -> POST /auth/device-register
  newDevice,

  /// Legacy account registered on backend without pin_hash -> PUT /auth/pin (no current_pin_hash)
  legacySetPin,
}

/// High-level launch state machine phases.
enum AuthBootstrapPhase {
  checking,
  calculator,
  pinSetup,
  offlineRetry,
  rateLimited,
}

/// Immutable state emitted by [AuthBootstrapController].
class AuthBootstrapState {
  final AuthBootstrapPhase phase;
  final PinSetupMode pinSetupMode;
  final String? errorMessage;

  const AuthBootstrapState({
    required this.phase,
    this.pinSetupMode = PinSetupMode.newDevice,
    this.errorMessage,
  });

  const AuthBootstrapState.checking()
      : this(phase: AuthBootstrapPhase.checking);

  const AuthBootstrapState.calculator()
      : this(phase: AuthBootstrapPhase.calculator);

  const AuthBootstrapState.pinSetup(PinSetupMode mode)
      : this(phase: AuthBootstrapPhase.pinSetup, pinSetupMode: mode);

  const AuthBootstrapState.offlineRetry([String? message])
      : this(
          phase: AuthBootstrapPhase.offlineRetry,
          errorMessage: message ??
              'Connect to the internet to verify your device setup and continue.',
        );

  const AuthBootstrapState.rateLimited([String? message])
      : this(
          phase: AuthBootstrapPhase.rateLimited,
          errorMessage: message ??
              'Too many attempts. Please wait a moment and try again.',
        );
}

/// Typed response model for `POST /auth/check-device` (and PIN fields on `device-login` / `swap-device`).
class DeviceCheckResult {
  final bool isRegistered;
  final bool hasPin;
  final String? pinHash;
  final String? pinSalt;
  final String? duressPinHash;
  final bool? isDefaultDuressPin;
  final String? token;
  final UserModel? user;

  const DeviceCheckResult({
    required this.isRegistered,
    required this.hasPin,
    this.pinHash,
    this.pinSalt,
    this.duressPinHash,
    this.isDefaultDuressPin,
    this.token,
    this.user,
  });

  factory DeviceCheckResult.fromJson(Map<String, dynamic> json) {
    final data = json['data'] is Map<String, dynamic>
        ? json['data'] as Map<String, dynamic>
        : json;

    final rawRegistered = data['is_registered'] ?? data['isRegistered'];
    final isRegistered = rawRegistered == true ||
        rawRegistered == 1 ||
        rawRegistered == 'true' ||
        rawRegistered == '1';

    final pinHash = (data['pin_hash'] ?? data['pinHash'])?.toString().trim();
    final pinSalt = (data['pin_salt'] ?? data['pinSalt'])?.toString().trim();
    final duressPinHash =
        (data['duress_pin_hash'] ?? data['duressPinHash'])?.toString().trim();

    final rawHasPin = data['has_pin'] ?? data['hasPin'];
    final bool hasPin = rawHasPin == true ||
        rawHasPin == 1 ||
        rawHasPin == 'true' ||
        rawHasPin == '1' ||
        (pinHash != null &&
            pinHash.isNotEmpty &&
            pinHash != 'null' &&
            pinSalt != null &&
            pinSalt.isNotEmpty &&
            pinSalt != 'null');

    final token = data['token']?.toString().trim();
    UserModel? user;
    if (data['user'] is Map) {
      user = UserModel.fromJson(Map<String, dynamic>.from(data['user']));
    }

    return DeviceCheckResult(
      isRegistered: isRegistered,
      hasPin: hasPin,
      pinHash: (pinHash != null && pinHash.isNotEmpty && pinHash != 'null')
          ? pinHash
          : null,
      pinSalt: (pinSalt != null && pinSalt.isNotEmpty && pinSalt != 'null')
          ? pinSalt
          : null,
      isDefaultDuressPin: switch (data['is_default_duress_pin']) {
        true || 1 || '1' || 'true' => true,
        false || 0 || '0' || 'false' => false,
        _ => null,
      },
      duressPinHash: (duressPinHash != null &&
              duressPinHash.isNotEmpty &&
              duressPinHash != 'null')
          ? duressPinHash
          : null,
      token: (token != null && token.isNotEmpty && token != 'null')
          ? token
          : null,
      user: user,
    );
  }
}

/// Result returned when evaluating calculator digits against local PIN hashes.
enum PasscodeMatchResult {
  none,
  vault,
  duress,
  throttled,
}
