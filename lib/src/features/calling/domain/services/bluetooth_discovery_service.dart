typedef OnBluetoothDeviceDiscovered = void Function(String deviceId);
typedef OnBluetoothDeviceLost = void Function(String deviceId);

/// Service for discovering nearby devices.
/// Bluetooth discovery is disabled as external hardware and BLE are not used.
class BluetoothDiscoveryService {
  BluetoothDiscoveryService._internal();
  static final BluetoothDiscoveryService instance =
      BluetoothDiscoveryService._internal();

  bool _isDiscovering = false;
  OnBluetoothDeviceDiscovered? onDeviceDiscovered;
  OnBluetoothDeviceLost? onDeviceLost;

  bool get isDiscovering => _isDiscovering;

  Future<void> startDiscovery({required String currentDeviceId}) async {
    // Bluetooth discovery is intentionally disabled.
    _isDiscovering = false;
  }

  Future<void> stopDiscovery() async {
    _isDiscovering = false;
  }
}
