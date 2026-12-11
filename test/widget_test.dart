import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/app.dart';
import 'package:securecalc/src/core/config/app_config.dart';
import 'package:securecalc/src/core/config/environment.dart';
import 'package:securecalc/src/core/storage/secure_storage_service.dart';
import 'package:securecalc/src/features/auth/domain/services/pin_hash_service.dart';

void main() {
  testWidgets('App renders calculator page when local PIN is configured', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);

    final salt = PinHashService.generateSalt();
    SecureStorageService.instance.enableInMemoryTestMode(
      initialValues: {
        SecureStorageService.keyDeviceKey: 'test_device_key_123456',
        SecureStorageService.keyPinSalt: salt,
        SecureStorageService.keyPinHash: PinHashService.hashPin('2580', salt),
      },
    );
    AppConfig.initialize(Environment.dev);

    await tester.pumpWidget(const SynqChatApp());

    expect(find.text('AC'), findsOneWidget);
  });
}
