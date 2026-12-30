import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/core/config/app_config.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/config/environment.dart';
import 'package:securecalc/src/core/storage/secure_storage_service.dart';
import 'package:securecalc/src/features/auth/domain/services/pin_hash_service.dart';
import 'package:securecalc/src/features/chat/domain/services/call_service.dart';

class _FakeMediaStreamTrack extends MediaStreamTrack {
  _FakeMediaStreamTrack({
    required this.id,
    required this.kind,
  });

  @override
  final String? id;

  @override
  final String? kind;

  @override
  bool enabled = true;

  @override
  String? get label => kind == 'video' ? 'Front Camera' : 'Microphone';

  @override
  bool? get muted => false;

  @override
  Future<void> dispose() async {}

  @override
  Future<void> stop() async {}
}

class _FakeMediaStream extends MediaStream {
  _FakeMediaStream(super.id, super.ownerTag, List<MediaStreamTrack> tracks)
      : _tracks = List<MediaStreamTrack>.from(tracks);

  final List<MediaStreamTrack> _tracks;

  @override
  bool? get active => true;

  @override
  Future<void> addTrack(MediaStreamTrack track, {bool addToNative = true}) async {
    _tracks.add(track);
  }

  @override
  Future<void> removeTrack(MediaStreamTrack track, {bool removeFromNative = true}) async {
    _tracks.remove(track);
  }

  @override
  List<MediaStreamTrack> getTracks() => List<MediaStreamTrack>.unmodifiable(_tracks);

  @override
  List<MediaStreamTrack> getAudioTracks() =>
      _tracks.where((t) => t.kind == 'audio').toList(growable: false);

  @override
  List<MediaStreamTrack> getVideoTracks() =>
      _tracks.where((t) => t.kind == 'video').toList(growable: false);

  @override
  Future<void> getMediaTracks() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    AppConfig.initialize(Environment.dev);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final salt = PinHashService.generateSalt();
    SecureStorageService.instance.enableInMemoryTestMode(
      initialValues: {
        SecureStorageService.keyDeviceKey: 'test_device_key_999999',
        SecureStorageService.keyPinSalt: salt,
        SecureStorageService.keyPinHash: PinHashService.hashPin('2580', salt),
        SecureStorageService.keyToken: 'test_jwt_token',
      },
    );
    await AppPreferences.init();
    CallService.instance.resetForTesting();
  });

  tearDown(() {
    CallService.instance.resetForTesting();
  });

  test('toggleCamera preserves hasFirstLocalFrame across off and on cycles', () {
    final audioTrack = _FakeMediaStreamTrack(id: 'a1', kind: 'audio');
    final videoTrack = _FakeMediaStreamTrack(id: 'v1', kind: 'video');
    final stream = _FakeMediaStream('s1', 'local', [audioTrack, videoTrack]);

    CallService.instance.setActiveVideoCallForTesting(
      callId: 42,
      localStream: stream,
      camOn: true,
      hasFirstLocalFrame: true,
    );

    // Turn camera off
    CallService.instance.toggleCamera();
    expect(CallService.instance.camOn, isFalse);
    expect(videoTrack.enabled, isFalse);
    expect(CallService.instance.hasFirstLocalFrame, isTrue);

    // Turn camera back on
    CallService.instance.toggleCamera();
    expect(CallService.instance.camOn, isTrue);
    expect(videoTrack.enabled, isTrue);
    expect(CallService.instance.hasFirstLocalFrame, isTrue);

    // Repeat cycle
    CallService.instance.toggleCamera();
    expect(CallService.instance.camOn, isFalse);
    expect(videoTrack.enabled, isFalse);
    CallService.instance.toggleCamera();
    expect(CallService.instance.camOn, isTrue);
    expect(videoTrack.enabled, isTrue);
    expect(CallService.instance.hasFirstLocalFrame, isTrue);
  });

  test('hold and unhold preserves hasFirstLocalFrame for video calls', () async {
    final audioTrack = _FakeMediaStreamTrack(id: 'a1', kind: 'audio');
    final videoTrack = _FakeMediaStreamTrack(id: 'v1', kind: 'video');
    final stream = _FakeMediaStream('s1', 'local', [audioTrack, videoTrack]);

    CallService.instance.setActiveVideoCallForTesting(
      callId: 43,
      localStream: stream,
      camOn: true,
      hasFirstLocalFrame: true,
    );

    await CallService.instance.handleNativeHoldChanged(true, fromCallKit: true);
    expect(CallService.instance.isOnHold, isTrue);
    expect(CallService.instance.camOn, isFalse);
    expect(videoTrack.enabled, isFalse);
    expect(CallService.instance.hasFirstLocalFrame, isTrue);

    await CallService.instance.handleNativeHoldChanged(false, fromCallKit: true);
    expect(CallService.instance.isOnHold, isFalse);
    expect(CallService.instance.camOn, isTrue);
    expect(videoTrack.enabled, isTrue);
    expect(CallService.instance.hasFirstLocalFrame, isTrue);
  });

  test('switchCallType to voice clears frame flags along with renderers', () async {
    final audioTrack = _FakeMediaStreamTrack(id: 'a1', kind: 'audio');
    final videoTrack = _FakeMediaStreamTrack(id: 'v1', kind: 'video');
    final stream = _FakeMediaStream('s1', 'local', [audioTrack, videoTrack]);

    CallService.instance.setActiveVideoCallForTesting(
      callId: 44,
      localStream: stream,
      camOn: true,
      hasFirstLocalFrame: true,
    );
    CallService.instance.hasFirstRemoteFrame = true;

    await CallService.instance.switchCallType(CallType.voice);
    expect(CallService.instance.callType, CallType.voice);
    expect(CallService.instance.camOn, isFalse);
    expect(videoTrack.enabled, isFalse);
    expect(CallService.instance.hasFirstLocalFrame, isFalse);
    expect(CallService.instance.hasFirstRemoteFrame, isFalse);
  });
}
