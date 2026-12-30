import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/core/config/app_config.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/config/environment.dart';
import 'package:securecalc/src/core/storage/secure_storage_service.dart';
import 'package:securecalc/src/features/auth/domain/services/pin_hash_service.dart';
import 'package:securecalc/src/features/chat/domain/services/call_service.dart';
import 'package:securecalc/src/features/chat/presentation/pages/video_call_page.dart';
import 'package:securecalc/src/features/chat/presentation/pages/voice_call_page.dart';

class _FakeMediaStreamTrack extends MediaStreamTrack {
  _FakeMediaStreamTrack({required this.id, required this.kind});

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

class _FakeDtmfSender extends RTCDTMFSender {
  @override
  Future<bool> canInsertDtmf() async => false;

  @override
  Future<void> insertDTMF(String tones, {int duration = 100, int interToneGap = 70}) async {}
}

class _FakeRtpSender extends RTCRtpSender {
  _FakeRtpSender({
    required this.senderId,
    required this.track,
    required this.parameters,
  });

  @override
  final String senderId;

  @override
  MediaStreamTrack? track;

  @override
  RTCRtpParameters parameters;
  final List<RTCRtpParameters> appliedParameters = [];
  int replaceTrackCalls = 0;

  @override
  bool get ownsTrack => true;

  @override
  RTCDTMFSender get dtmfSender => _FakeDtmfSender();

  @override
  Future<bool> setParameters(RTCRtpParameters parameters) async {
    this.parameters = parameters;
    appliedParameters.add(parameters);
    return true;
  }

  @override
  Future<void> replaceTrack(MediaStreamTrack? track) async {
    this.track = track;
    replaceTrackCalls++;
  }

  @override
  Future<void> setTrack(MediaStreamTrack? track, {bool takeOwnership = true}) async {}

  @override
  Future<List<StatsReport>> getStats() async => const [];

  @override
  Future<void> setStreams(List<MediaStream> streams) async {}

  @override
  Future<void> dispose() async {}
}

class _FakePeerConnection implements RTCPeerConnection {
  _FakePeerConnection({List<RTCRtpSender>? senders})
      : _senders = senders ?? <RTCRtpSender>[];

  @override
  Function(RTCSignalingState state)? onSignalingState;
  @override
  Function(RTCPeerConnectionState state)? onConnectionState;
  @override
  Function(RTCIceGatheringState state)? onIceGatheringState;
  @override
  Function(RTCIceConnectionState state)? onIceConnectionState;
  @override
  Function(RTCIceCandidate candidate)? onIceCandidate;
  @override
  Function(MediaStream stream)? onAddStream;
  @override
  Function(MediaStream stream)? onRemoveStream;
  @override
  Function(MediaStream stream, MediaStreamTrack track)? onAddTrack;
  @override
  Function(MediaStream stream, MediaStreamTrack track)? onRemoveTrack;
  @override
  Function(RTCDataChannel channel)? onDataChannel;
  @override
  Function()? onRenegotiationNeeded;
  @override
  Function(RTCTrackEvent event)? onTrack;

  final List<RTCRtpSender> _senders;
  RTCSignalingState? _signalingState = RTCSignalingState.RTCSignalingStateStable;
  RTCPeerConnectionState? _connectionState =
      RTCPeerConnectionState.RTCPeerConnectionStateConnected;
  RTCIceConnectionState? _iceConnectionState =
      RTCIceConnectionState.RTCIceConnectionStateConnected;
  Map<String, dynamic> _configuration = <String, dynamic>{};

  int restartIceCalls = 0;
  int setConfigurationCalls = 0;
  final List<RTCSessionDescription> setLocalDescriptions = [];
  final List<RTCSessionDescription> setRemoteDescriptions = [];
  final List<RTCIceCandidate> addedCandidates = [];
  List<StatsReport> statsReports = <StatsReport>[];
  bool closed = false;

  void emitIceState(RTCIceConnectionState next) {
    _iceConnectionState = next;
    onIceConnectionState?.call(next);
  }

  void emitConnectionState(RTCPeerConnectionState next) {
    _connectionState = next;
    onConnectionState?.call(next);
  }

  void setSignalingStateForTest(RTCSignalingState next) {
    _signalingState = next;
  }

  @override
  RTCSignalingState? get signalingState => _signalingState;

  @override
  Future<RTCSignalingState?> getSignalingState() async => _signalingState;

  @override
  RTCIceGatheringState? get iceGatheringState =>
      RTCIceGatheringState.RTCIceGatheringStateComplete;

  @override
  Future<RTCIceGatheringState?> getIceGatheringState() async =>
      iceGatheringState;

  @override
  RTCIceConnectionState? get iceConnectionState => _iceConnectionState;

  @override
  Future<RTCIceConnectionState?> getIceConnectionState() async =>
      _iceConnectionState;

  @override
  RTCPeerConnectionState? get connectionState => _connectionState;

  @override
  Future<RTCPeerConnectionState?> getConnectionState() async =>
      _connectionState;

  @override
  Map<String, dynamic> get getConfiguration => _configuration;

  @override
  Future<void> setConfiguration(Map<String, dynamic> configuration) async {
    setConfigurationCalls++;
    _configuration = Map<String, dynamic>.from(configuration);
  }

  @override
  Future<void> restartIce() async {
    restartIceCalls++;
  }

  @override
  Future<RTCSessionDescription> createOffer([
    Map<String, dynamic>? constraints,
  ]) async {
    return RTCSessionDescription('v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n', 'offer');
  }

  @override
  Future<RTCSessionDescription> createAnswer([
    Map<String, dynamic>? constraints,
  ]) async {
    return RTCSessionDescription('v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n', 'answer');
  }

  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {
    setLocalDescriptions.add(description);
    if (description.type == 'offer') {
      _signalingState = RTCSignalingState.RTCSignalingStateHaveLocalOffer;
    } else if (description.type == 'answer' || description.type == 'rollback') {
      _signalingState = RTCSignalingState.RTCSignalingStateStable;
    }
  }

  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {
    setRemoteDescriptions.add(description);
    if (description.type == 'offer') {
      _signalingState = RTCSignalingState.RTCSignalingStateHaveRemoteOffer;
    } else if (description.type == 'answer') {
      _signalingState = RTCSignalingState.RTCSignalingStateStable;
    }
  }

  @override
  Future<void> addCandidate(RTCIceCandidate candidate) async {
    addedCandidates.add(candidate);
  }

  @override
  Future<List<StatsReport>> getStats([MediaStreamTrack? track]) async =>
      statsReports;

  @override
  Future<List<RTCRtpSender>> getSenders() async => _senders;

  @override
  Future<List<RTCRtpSender>> get senders => getSenders();

  @override
  Future<void> addStream(MediaStream stream) async {}

  @override
  Future<void> removeStream(MediaStream stream) async {}

  @override
  Future<RTCSessionDescription?> getLocalDescription() async =>
      setLocalDescriptions.isEmpty ? null : setLocalDescriptions.last;

  @override
  Future<RTCSessionDescription?> getRemoteDescription() async =>
      setRemoteDescriptions.isEmpty ? null : setRemoteDescriptions.last;

  @override
  List<MediaStream?> getLocalStreams() => const [];

  @override
  List<MediaStream?> getRemoteStreams() => const [];

  @override
  Future<RTCDataChannel> createDataChannel(
    String label,
    RTCDataChannelInit dataChannelDict,
  ) {
    throw UnimplementedError();
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<void> dispose() async {}

  @override
  RTCDTMFSender createDtmfSender(MediaStreamTrack track) => _FakeDtmfSender();

  @override
  Future<List<RTCRtpReceiver>> getReceivers() async => const [];

  @override
  Future<List<RTCRtpReceiver>> get receivers => getReceivers();

  @override
  Future<List<RTCRtpTransceiver>> getTransceivers() async => const [];

  @override
  Future<List<RTCRtpTransceiver>> get transceivers => getTransceivers();

  @override
  Future<RTCRtpSender> addTrack(
    MediaStreamTrack track, [
    MediaStream? stream,
  ]) async {
    final sender = _FakeRtpSender(
      senderId: 'sender_${track.id}',
      track: track,
      parameters: RTCRtpParameters(encodings: [RTCRtpEncoding()]),
    );
    _senders.add(sender);
    return sender;
  }

  @override
  Future<bool> removeTrack(RTCRtpSender sender) async => _senders.remove(sender);

  @override
  Future<RTCRtpTransceiver> addTransceiver({
    MediaStreamTrack? track,
    RTCRtpMediaType? kind,
    RTCRtpTransceiverInit? init,
  }) {
    throw UnimplementedError();
  }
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
        SecureStorageService.keyDeviceKey: 'test_device_key_reconnect',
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

  _FakePeerConnection createAttachedVideoCall({
    int callId = 101,
    bool isCaller = true,
    List<Map<String, dynamic>>? emittedEvents,
    _FakeRtpSender? videoSender,
    _FakeRtpSender? audioSender,
  }) {
    final audioTrack = _FakeMediaStreamTrack(id: 'a1', kind: 'audio');
    final videoTrack = _FakeMediaStreamTrack(id: 'v1', kind: 'video');
    final localStream = _FakeMediaStream('s_local', 'local', [audioTrack, videoTrack]);

    final vSender = videoSender ??
        _FakeRtpSender(
          senderId: 'vs1',
          track: videoTrack,
          parameters: RTCRtpParameters(encodings: [RTCRtpEncoding()]),
        );
    final aSender = audioSender ??
        _FakeRtpSender(
          senderId: 'as1',
          track: audioTrack,
          parameters: RTCRtpParameters(encodings: [RTCRtpEncoding()]),
        );

    final pc = _FakePeerConnection(senders: [aSender, vSender]);

    CallService.instance.iceDisconnectGraceDelay = const Duration(milliseconds: 50);
    CallService.instance.iceRestartRetryInterval = const Duration(milliseconds: 200);
    CallService.instance.reconnectTimeoutDuration = const Duration(seconds: 4);
    CallService.instance.iceServersLoaderOverride = () async => [
          {'urls': 'stun:stun.example.com:3478'},
        ];
    CallService.instance.emitOverrideForTesting = (event, payload) async {
      emittedEvents?.add({'event': event, 'payload': payload});
      return <String, dynamic>{'status': 200, 'data': <String, dynamic>{}};
    };

    CallService.instance.attachPeerConnectionForTesting(
      pc,
      callId: callId,
      type: CallType.video,
      localStream: localStream,
      isCaller: isCaller,
      active: true,
    );
    return pc;
  }

  group('CallService reconnection & slow-network recovery', () {
    test('socket disconnect keeps active video call alive when peer media is healthy, and reconnect re-syncs media state', () {
      final emitted = <Map<String, dynamic>>[];
      createAttachedVideoCall(emittedEvents: emitted);

      CallService.instance.handleSocketDisconnected();
      expect(CallService.instance.isSocketConnected, isFalse);
      expect(CallService.instance.state, CallState.active);
      expect(CallService.instance.isReconnecting, isFalse);
      expect(CallService.instance.hasFirstRemoteFrame, isTrue);

      emitted.clear();
      CallService.instance.handleSocketConnected();
      expect(CallService.instance.isSocketConnected, isTrue);
      expect(
        emitted.any((e) => e['event'] == 'call_media_state'),
        isTrue,
      );
    });

    test('brief ICE Disconnected that self-recovers before grace timer does NOT trigger ICE restart', () async {
      final emitted = <Map<String, dynamic>>[];
      final pc = createAttachedVideoCall(emittedEvents: emitted);
      CallService.instance.iceDisconnectGraceDelay = const Duration(milliseconds: 120);

      pc.emitIceState(RTCIceConnectionState.RTCIceConnectionStateDisconnected);
      expect(CallService.instance.isReconnecting, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 30));
      pc.emitIceState(RTCIceConnectionState.RTCIceConnectionStateConnected);
      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateConnected);

      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(pc.restartIceCalls, 0);
      expect(CallService.instance.isReconnecting, isFalse);
      expect(CallService.instance.reconnectAttempt, 0);
    });

    test('sustained ICE Disconnected triggers ICE restart offer and clears reconnecting on recovery', () async {
      final emitted = <Map<String, dynamic>>[];
      final pc = createAttachedVideoCall(emittedEvents: emitted);
      CallService.instance.iceDisconnectGraceDelay = const Duration(milliseconds: 40);

      pc.emitIceState(RTCIceConnectionState.RTCIceConnectionStateDisconnected);
      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateDisconnected);
      expect(CallService.instance.isReconnecting, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(pc.restartIceCalls, greaterThanOrEqualTo(1));
      expect(pc.setConfigurationCalls, greaterThanOrEqualTo(1));
      expect(
        emitted.any(
          (e) =>
              e['event'] == 'webrtc_signal' &&
              e['payload']['type'] == 'offer',
        ),
        isTrue,
      );

      await CallService.instance.handleSignalForTesting({
        'call_id': 101,
        'type': 'answer',
        'data': {
          'sdp': 'v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n',
          'type': 'answer',
        },
      });
      pc.emitIceState(RTCIceConnectionState.RTCIceConnectionStateCompleted);
      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateConnected);

      expect(CallService.instance.isReconnecting, isFalse);
      expect(CallService.instance.reconnectAttempt, 0);
      expect(CallService.instance.state, CallState.active);
    });

    test('PeerConnection Failed does NOT hang up call; triggers immediate ICE restart and recovers', () async {
      final emitted = <Map<String, dynamic>>[];
      final pc = createAttachedVideoCall(emittedEvents: emitted);

      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(CallService.instance.state, CallState.active);
      expect(CallService.instance.isReconnecting, isTrue);
      expect(pc.closed, isFalse);
      expect(pc.restartIceCalls, greaterThanOrEqualTo(1));
      expect(
        emitted.any(
          (e) =>
              e['event'] == 'webrtc_signal' &&
              e['payload']['type'] == 'offer',
        ),
        isTrue,
      );

      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateConnected);
      expect(CallService.instance.isReconnecting, isFalse);
      expect(CallService.instance.state, CallState.active);
    });

    test('both socket and ICE drop (offline -> online) queues ICE restart and auto-executes on socket reconnect', () async {
      final emitted = <Map<String, dynamic>>[];
      final pc = createAttachedVideoCall(emittedEvents: emitted);

      // Network dies completely: socket disconnects and ICE fails
      CallService.instance.handleSocketDisconnected();
      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(CallService.instance.isReconnecting, isTrue);
      // Should wait for socket reconnect rather than emitting offer offline
      expect(
        emitted.where(
          (e) =>
              e['event'] == 'webrtc_signal' &&
              e['payload']['type'] == 'offer',
        ),
        isEmpty,
      );

      // Network returns -> socket reconnects
      CallService.instance.handleSocketConnected();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(pc.restartIceCalls, greaterThanOrEqualTo(1));
      expect(
        emitted.any(
          (e) =>
              e['event'] == 'webrtc_signal' &&
              e['payload']['type'] == 'offer',
        ),
        isTrue,
      );

      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateConnected);
      expect(CallService.instance.isReconnecting, isFalse);
      expect(CallService.instance.state, CallState.active);
    });

    test('glare during simultaneous ICE restart rolls back polite peer and answers incoming offer', () async {
      final emitted = <Map<String, dynamic>>[];
      final pc = createAttachedVideoCall(isCaller: false, emittedEvents: emitted);
      pc.setSignalingStateForTest(RTCSignalingState.RTCSignalingStateHaveLocalOffer);

      await CallService.instance.handleSignalForTesting({
        'call_id': 101,
        'type': 'offer',
        'data': {
          'sdp': 'v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n',
          'type': 'offer',
        },
      });

      expect(
        pc.setLocalDescriptions.any((d) => d.type == 'rollback'),
        isTrue,
      );
      expect(
        pc.setRemoteDescriptions.any((d) => d.type == 'offer'),
        isTrue,
      );
      expect(
        emitted.any(
          (e) =>
              e['event'] == 'webrtc_signal' &&
              e['payload']['type'] == 'answer',
        ),
        isTrue,
      );
    });

    test('408 ack timeout recycles stale socket and triggers ICE restart after reconnect', () async {
      final emitted = <Map<String, dynamic>>[];
      final pc = createAttachedVideoCall(emittedEvents: emitted);
      var socketRecycleCount = 0;
      CallService.instance.reconnectSocketOverrideForTesting = () {
        socketRecycleCount++;
      };
      var failFirstOffer = true;
      CallService.instance.emitOverrideForTesting = (event, payload) async {
        emitted.add({'event': event, 'payload': payload});
        if (event == 'webrtc_signal' &&
            payload['type'] == 'offer' &&
            failFirstOffer) {
          failFirstOffer = false;
          throw CallException(408, 'No response from server');
        }
        return <String, dynamic>{'status': 200, 'data': <String, dynamic>{}};
      };

      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(socketRecycleCount, 1);

      // Reconnected socket completes recovery offer
      emitted.clear();
      CallService.instance.handleSocketConnected();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(
        emitted.any(
          (e) =>
              e['event'] == 'webrtc_signal' &&
              e['payload']['type'] == 'offer',
        ),
        isTrue,
      );
    });

    test('terminal 404 from server during ICE restart ends call cleanly instead of looping', () async {
      final endedEvents = <CallEndInfo>[];
      final sub = CallService.instance.onCallEnded.listen(endedEvents.add);
      addTearDown(sub.cancel);

      final pc = createAttachedVideoCall();
      CallService.instance.emitOverrideForTesting = (event, payload) async {
        if (event == 'webrtc_signal' && payload['type'] == 'offer') {
          throw CallException(404, 'Call already ended');
        }
        return <String, dynamic>{'status': 200, 'data': <String, dynamic>{}};
      };

      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(CallService.instance.state, CallState.idle);
      expect(endedEvents, hasLength(1));
    });

    test('continuous disconnect past reconnectTimeoutDuration cleans up with connection_lost', () async {
      final endedEvents = <CallEndInfo>[];
      final sub = CallService.instance.onCallEnded.listen(endedEvents.add);
      addTearDown(sub.cancel);

      final pc = createAttachedVideoCall();
      CallService.instance.reconnectTimeoutDuration = const Duration(milliseconds: 100);
      CallService.instance.iceRestartRetryInterval = const Duration(milliseconds: 400);

      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 180));

      expect(CallService.instance.state, CallState.idle);
      expect(endedEvents, hasLength(1));
      expect(endedEvents.first.reason, 'connection_lost');
    });

    test('slow network quality adapts sender video bitrate/fps and restores on good network', () async {
      final vTrack = _FakeMediaStreamTrack(id: 'v1', kind: 'video');
      final aTrack = _FakeMediaStreamTrack(id: 'a1', kind: 'audio');
      final vSender = _FakeRtpSender(
        senderId: 'vs1',
        track: vTrack,
        parameters: RTCRtpParameters(encodings: [RTCRtpEncoding()]),
      );
      final aSender = _FakeRtpSender(
        senderId: 'as1',
        track: aTrack,
        parameters: RTCRtpParameters(encodings: [RTCRtpEncoding()]),
      );
      final pc = createAttachedVideoCall(videoSender: vSender, audioSender: aSender);

      pc.statsReports = [
        StatsReport('cp1', 'candidate-pair', 1.0, {
          'state': 'succeeded',
          'nominated': true,
          'currentRoundTripTime': 0.55,
        }),
        StatsReport('in1', 'inbound-rtp', 1.0, {
          'packetsLost': 20,
          'packetsReceived': 100,
        }),
      ];

      await CallService.instance.checkNetworkQualityForTesting();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(CallService.instance.networkQuality, CallNetworkQuality.poor);
      expect(vSender.parameters.encodings!.first.maxBitrate, 450000);
      expect(vSender.parameters.encodings!.first.maxFramerate, 15);
      expect(vSender.parameters.encodings!.first.scaleResolutionDownBy, 1.0);
      expect(
        vSender.parameters.degradationPreference,
        RTCDegradationPreference.BALANCED,
      );

      pc.statsReports = [
        StatsReport('cp1', 'candidate-pair', 2.0, {
          'state': 'succeeded',
          'nominated': true,
          'currentRoundTripTime': 0.04,
        }),
        StatsReport('in1', 'inbound-rtp', 2.0, {
          'packetsLost': 0,
          'packetsReceived': 500,
        }),
      ];

      await CallService.instance.checkNetworkQualityForTesting();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(CallService.instance.networkQuality, CallNetworkQuality.good);
      expect(vSender.parameters.encodings!.first.maxBitrate, 1800000);
      expect(vSender.parameters.encodings!.first.maxFramerate, 24);
      expect(vSender.parameters.encodings!.first.scaleResolutionDownBy, 1.0);
    });

    test('ICE Connected promotes Connecting call to Active even if peerConnectionState stays Connecting', () async {
      final audioTrack = _FakeMediaStreamTrack(id: 'a1', kind: 'audio');
      final videoTrack = _FakeMediaStreamTrack(id: 'v1', kind: 'video');
      final localStream = _FakeMediaStream('s_local', 'local', [audioTrack, videoTrack]);
      final pc = _FakePeerConnection();

      CallService.instance.transportConnectedVerifyDelay =
          const Duration(milliseconds: 35);
      CallService.instance.emitOverrideForTesting = (event, payload) async {
        return <String, dynamic>{'status': 200, 'data': <String, dynamic>{}};
      };

      CallService.instance.attachPeerConnectionForTesting(
        pc,
        callId: 301,
        type: CallType.video,
        localStream: localStream,
        isCaller: true,
        active: false,
        remoteDescSet: true,
      );

      expect(CallService.instance.state, CallState.connecting);

      pc.emitIceState(RTCIceConnectionState.RTCIceConnectionStateConnected);
      await Future<void>.delayed(const Duration(milliseconds: 70));

      expect(CallService.instance.state, CallState.active);
      expect(CallService.instance.isReconnecting, isFalse);
    });

    test('ICE Connected after Reconnect clears isReconnecting and stops retry thrashing when peerConnectionState lags', () async {
      final emitted = <Map<String, dynamic>>[];
      final pc = createAttachedVideoCall(emittedEvents: emitted);
      CallService.instance.transportConnectedVerifyDelay =
          const Duration(milliseconds: 35);
      CallService.instance.iceRestartRetryInterval =
          const Duration(milliseconds: 70);

      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateFailed);
      pc.emitIceState(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final restartsAfterFailure = pc.restartIceCalls;
      expect(restartsAfterFailure, greaterThanOrEqualTo(1));

      // ICE reaches Connected while PeerConnectionState moves to Connecting
      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateConnecting);
      pc.emitIceState(RTCIceConnectionState.RTCIceConnectionStateConnected);
      await Future<void>.delayed(const Duration(milliseconds: 140));

      expect(CallService.instance.isReconnecting, isFalse);
      expect(CallService.instance.state, CallState.active);
      expect(pc.restartIceCalls, restartsAfterFailure);
    });

    test('optimizeSdpForTesting preserves RTX apt= fmtp intact and deduplicates b=AS/b=TIAS across renegotiations', () {
      const rawSdp = 'v=0\r\n'
          'm=audio 9 UDP/TLS/RTP/SAVPF 111 126\r\n'
          'b=AS:128\r\n'
          'b=TIAS:128000\r\n'
          'a=rtpmap:111 opus/48000/2\r\n'
          'a=fmtp:111 minptime=10;useinbandfec=1\r\n'
          'a=rtpmap:126 telephone-event/8000\r\n'
          'a=fmtp:126 0-15\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 96 97\r\n'
          'b=AS:4500\r\n'
          'b=TIAS:4500000\r\n'
          'a=rtpmap:96 H264/90000\r\n'
          'a=fmtp:96 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f\r\n'
          'a=rtpmap:97 rtx/90000\r\n'
          'a=fmtp:97 apt=96\r\n';

      final firstPass = CallService.instance.optimizeSdpForTesting(rawSdp);
      final secondPass = CallService.instance.optimizeSdpForTesting(firstPass);

      expect('b=AS:4500'.allMatches(secondPass).length, 1);
      expect('b=TIAS:4500000'.allMatches(secondPass).length, 1);
      expect('b=AS:128'.allMatches(secondPass).length, 1);
      expect(secondPass, contains('a=fmtp:97 apt=96\r\n'));
      expect(secondPass, isNot(contains('apt=96;x-google-min-bitrate')));
      expect(secondPass, contains('a=fmtp:126 0-15\r\n'));
      expect(secondPass, isNot(contains('0-15;stereo=1')));
      expect(secondPass, contains('a=fmtp:96 '));
      expect(secondPass, contains('x-google-min-bitrate=150'));
    });

    test('quick socket disconnect then reconnect with stalled RTP traffic triggers ICE restart automatically', () async {
      final emitted = <Map<String, dynamic>>[];
      final pc = createAttachedVideoCall(emittedEvents: emitted);
      CallService.instance.postSocketReconnectVerifyDelay =
          const Duration(milliseconds: 50);

      pc.statsReports = [
        StatsReport('in1', 'inbound-rtp', 1.0, {
          'kind': 'video',
          'bytesReceived': 10240,
        }),
      ];

      // Brief disconnect & reconnect while cached ICE state still looks Connected
      CallService.instance.handleSocketDisconnected();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      emitted.clear();
      CallService.instance.handleSocketConnected();

      // Wait for post-reconnect probe window while bytesReceived stays frozen at 10240
      await Future<void>.delayed(const Duration(milliseconds: 90));

      expect(pc.restartIceCalls, greaterThanOrEqualTo(1));
      expect(
        emitted.any(
          (e) =>
              e['event'] == 'webrtc_signal' &&
              e['payload']['type'] == 'offer',
        ),
        isTrue,
      );
    });

    test('stalled outbound and inbound video after reconnect triggers track refresh and keyframe renegotiation', () async {
      final emitted = <Map<String, dynamic>>[];
      final vTrack = _FakeMediaStreamTrack(id: 'v_old', kind: 'video');
      final aTrack = _FakeMediaStreamTrack(id: 'a1', kind: 'audio');
      final vSender = _FakeRtpSender(
        senderId: 'vs1',
        track: vTrack,
        parameters: RTCRtpParameters(encodings: [RTCRtpEncoding()]),
      );
      final aSender = _FakeRtpSender(
        senderId: 'as1',
        track: aTrack,
        parameters: RTCRtpParameters(encodings: [RTCRtpEncoding()]),
      );
      final pc = createAttachedVideoCall(
        emittedEvents: emitted,
        videoSender: vSender,
        audioSender: aSender,
      );
      final replacementTrack = _FakeMediaStreamTrack(id: 'v_new', kind: 'video');
      CallService.instance.cameraStreamLoaderOverrideForTesting = () async =>
          _FakeMediaStream('s_cam_new', 'local', [replacementTrack]);

      // Simulate disconnect -> reconnect recovery transition
      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      emitted.clear();
      pc.emitIceState(RTCIceConnectionState.RTCIceConnectionStateConnected);
      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateConnected);

      // Audio packets increase cleanly, while outbound & inbound video remain stuck at 0
      for (var i = 1; i <= 4; i++) {
        pc.statsReports = [
          StatsReport('out_v', 'outbound-rtp', i.toDouble(), {
            'kind': 'video',
            'framesSent': 0,
          }),
          StatsReport('in_a', 'inbound-rtp', i.toDouble(), {
            'kind': 'audio',
            'packetsReceived': 100 * i,
          }),
          StatsReport('in_v', 'inbound-rtp', i.toDouble(), {
            'kind': 'video',
            'packetsReceived': 0,
          }),
        ];
        await CallService.instance.checkNetworkQualityForTesting();
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }

      expect(vSender.replaceTrackCalls, greaterThanOrEqualTo(1));
      expect(vSender.track?.id, 'v_new');
      expect(
        emitted.any(
          (e) =>
              e['event'] == 'webrtc_signal' &&
              e['payload']['type'] == 'offer',
        ),
        isTrue,
      );
    });
  });

  group('Call UI reconnecting feedback', () {
    testWidgets('VideoCallPage shows non-blocking Reconnecting banner and Weak Net badge cleanly', (WidgetTester tester) async {
      final pc = createAttachedVideoCall();

      await tester.pumpWidget(
        const MaterialApp(
          home: VideoCallPage(),
        ),
      );
      await tester.pump();

      pc.emitIceState(RTCIceConnectionState.RTCIceConnectionStateDisconnected);
      await tester.pump();

      expect(find.text('Reconnecting video & audio…'), findsOneWidget);
      expect(find.text('Reconnecting…'), findsAtLeastNWidgets(1));

      pc.emitIceState(RTCIceConnectionState.RTCIceConnectionStateConnected);
      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateConnected);
      await tester.pump();

      expect(find.text('Reconnecting video & audio…'), findsNothing);

      pc.statsReports = [
        StatsReport('cp1', 'candidate-pair', 1.0, {
          'state': 'succeeded',
          'nominated': true,
          'currentRoundTripTime': 0.55,
        }),
      ];
      await CallService.instance.checkNetworkQualityForTesting();
      await tester.pump();
      expect(find.text('Weak Net'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      CallService.instance.resetForTesting();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('VoiceCallPage displays Reconnecting status when transport disconnects', (WidgetTester tester) async {
      final audioTrack = _FakeMediaStreamTrack(id: 'a1', kind: 'audio');
      final stream = _FakeMediaStream('s1', 'local', [audioTrack]);
      final pc = _FakePeerConnection();

      CallService.instance.attachPeerConnectionForTesting(
        pc,
        callId: 202,
        type: CallType.voice,
        localStream: stream,
        active: true,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: VoiceCallPage(),
        ),
      );
      await tester.pump();

      expect(find.textContaining('HD Audio'), findsOneWidget);

      pc.emitConnectionState(RTCPeerConnectionState.RTCPeerConnectionStateDisconnected);
      await tester.pump();

      expect(find.textContaining('Reconnecting…'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      CallService.instance.resetForTesting();
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
