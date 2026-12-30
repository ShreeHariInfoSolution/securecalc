import 'dart:async';
import 'dart:convert';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import 'dart:io';

import 'package:securecalc/src/app.dart';
import 'package:securecalc/src/core/utils/app_toast.dart';
import 'package:securecalc/src/core/widgets/app_bottom_sheet.dart';
import 'call_kit_service.dart';
import 'local_chat_storage.dart';
import 'notification_readiness_service.dart';
import 'server_api_service.dart';
import 'socket_chat_service.dart';
import 'package:securecalc/src/features/calling/presentation/pages/call_history_view.dart';
import 'package:securecalc/src/features/subscription/domain/models/subscription_plan.dart';
import 'package:securecalc/src/features/subscription/domain/services/subscription_service.dart';

enum CallState { idle, outgoingRinging, incomingRinging, connecting, active, ended }

enum CallType { voice, video }

enum CallNetworkQuality { unknown, good, medium, poor }

enum AudioRoute { earpiece, speaker, bluetooth }

class AudioOutputOption {
  final String id;
  final String label;
  final String subtitle;
  final IconData icon;
  final AudioRoute route;
  final MediaDeviceInfo? rawDevice;

  const AudioOutputOption({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.route,
    this.rawDevice,
  });
}

class CallException implements Exception {
  final int status;
  final String message;
  final String? code;
  final Map<String, dynamic>? data;

  CallException(this.status, this.message, {this.code, this.data});

  bool get isQuotaExceeded =>
      code == 'CALL_QUOTA_EXCEEDED' ||
      (status == 402 && code != 'CALLEE_QUOTA_EXCEEDED');

  bool get isCalleeQuotaExceeded => code == 'CALLEE_QUOTA_EXCEEDED';

  @override
  String toString() => 'CallException($status${code != null ? '/$code' : ''}): $message';
}

class CallQuotaExceededEvent {
  final String message;
  final int? callId;
  const CallQuotaExceededEvent({required this.message, this.callId});
}

class CallEndInfo {
  final int callId;
  final int chatHeadId;
  final String status;
  final int? endedBy;
  final String? reason;
  CallEndInfo(this.callId, this.chatHeadId, this.status, this.endedBy, {this.reason});
}

class CallService extends ChangeNotifier {
  CallService._();
  static final CallService instance = CallService._();
  static const MethodChannel _nativeAudioChannel = MethodChannel('com.shis.securecalc/audio');

  // ---------- public state ----------
  CallState state = CallState.idle;
  CallType callType = CallType.voice;
  int? callId;
  int? chatHeadId;
  int? peerId;
  String peerName = 'Contact';
  String peerAvatar = '';
  String? pendingVideoSwitchCaller;
  String? endReasonMessage;
  bool isCaller = false;

  bool micOn = true;
  bool camOn = true;
  bool isOnHold = false;
  bool isRemoteOnHold = false;
  bool isUnholding = false;
  bool _micOnBeforeHold = true;
  bool _camOnBeforeHold = true;
  int? _audioConfiguredCallId;
  bool remoteAudioOn = true;
  bool remoteVideoOn = true;
  bool remoteIsFrontCamera = true;
  bool speakerOn = false;
  AudioRoute audioRoute = AudioRoute.speaker;
  AudioRoute requestedAudioRoute = AudioRoute.speaker;
  AudioRoute? userSelectedAudioRoute;
  String actualInputPort = '';
  String actualOutputPort = '';
  bool isRouteSwitching = false;

  String selectedAudioDeviceName = 'Speaker';
  String? selectedAudioDeviceId;
  List<MediaDeviceInfo> availableAudioDevices = [];

  final ValueNotifier<bool> isMinimizedNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isCalculatorVisibleNotifier = ValueNotifier<bool>(true);
  bool allowOverlayOverCalculator = false;
  bool inAppIncomingCallFallbackActive = false;
  bool isRequestingPermissions = false;
  bool _needsCameraRetryOnResume = false;
  Timer? _incomingVibrationTimer;

  DateTime? activeSince;
  Duration get duration =>
      activeSince == null ? Duration.zero : DateTime.now().difference(activeSince!);

  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  bool hasFirstLocalFrame = false;
  bool hasFirstRemoteFrame = false;
  bool isFrontCamera = true;
  double cameraZoomScale = 1.0;
  bool isUltraWideActive = false;
  String? _currentVideoDeviceId;
  String? get currentVideoDeviceId => _currentVideoDeviceId;

  CallNetworkQuality networkQuality = CallNetworkQuality.unknown;
  bool isReconnecting = false;
  bool isSocketConnected = true;
  int reconnectAttempt = 0;

  final ValueNotifier<int?> callRemainingSecondsNotifier = ValueNotifier<int?>(null);
  final ValueNotifier<int?> callQuotaWarningNotifier = ValueNotifier<int?>(null);

  final StreamController<CallEndInfo> _endCtrl = StreamController.broadcast();
  Stream<CallEndInfo> get onCallEnded => _endCtrl.stream;

  final StreamController<CallQuotaExceededEvent> _quotaExceededCtrl =
      StreamController<CallQuotaExceededEvent>.broadcast();
  Stream<CallQuotaExceededEvent> get onQuotaExceeded => _quotaExceededCtrl.stream;

  // ---------- internals ----------
  io.Socket? _socket;
  io.Socket? _listeningSocket;
  Function(dynamic)? _socketConnectListener;
  Function(dynamic)? _socketDisconnectListener;
  bool _inited = false;

  RTCPeerConnection? _pc;
  RTCDataChannel? _dc;
  MediaStream? _localStream;
  bool get hasLocalVideoFrame =>
      hasFirstLocalFrame ||
      localRenderer.renderVideo ||
      localRenderer.videoWidth > 0;
  bool get hasRemoteVideoFrame =>
      hasFirstRemoteFrame ||
      remoteRenderer.renderVideo ||
      remoteRenderer.videoWidth > 0;

  Future<void>? _prepared;
  final List<RTCIceCandidate> _iceBuffer = [];
  final List<Map<String, dynamic>> _pendingOutboundIce = [];
  bool _remoteDescSet = false;
  Timer? _tick;
  Timer? _quotaTick;
  Timer? _iceRestartGraceTimer;
  Timer? _iceRestartRetryTimer;
  Timer? _reconnectTimeoutTimer;
  Timer? _verifyTransportConnectedTimer;
  Timer? _postSocketReconnectTimer;
  bool _needsIceRestartOnSocketReconnect = false;
  bool _needsOfferResyncOnSocketReconnect = false;
  bool _socketHadDroppedDuringCall = false;
  bool _videoRecoveryPendingAfterReconnect = false;
  bool _isRestartingIce = false;
  bool _makingOffer = false;
  bool _lastLocalOfferEmitted = false;
  DateTime? _lastLocalOfferAt;
  DateTime? _disconnectedSince;
  DateTime? _lastCameraRefreshAt;
  int _lastOutboundVideoFrames = -1;
  int _stalledOutboundVideoChecks = 0;
  int _lastInboundVideoPackets = -1;
  int _lastInboundAudioPackets = -1;
  int _stalledInboundVideoChecks = 0;
  bool _isRefreshingLocalCamera = false;
  RTCPeerConnectionState? _latestPeerConnectionState;
  RTCIceConnectionState? _latestIceConnectionState;
  CallNetworkQuality _lastAppliedSenderQuality = CallNetworkQuality.unknown;
  List<dynamic> _lastIceServers = const [
    {'urls': 'stun:stun.l.google.com:19302'},
  ];

  @visibleForTesting
  Duration iceDisconnectGraceDelay = const Duration(milliseconds: 2500);
  @visibleForTesting
  Duration iceRestartRetryInterval = const Duration(seconds: 5);
  @visibleForTesting
  Duration reconnectTimeoutDuration = const Duration(seconds: 35);
  @visibleForTesting
  Duration transportConnectedVerifyDelay = const Duration(milliseconds: 450);
  @visibleForTesting
  Duration postSocketReconnectVerifyDelay = const Duration(milliseconds: 1200);
  @visibleForTesting
  Future<List<dynamic>> Function()? iceServersLoaderOverride;
  @visibleForTesting
  Future<Map<String, dynamic>> Function(String event, Map<String, dynamic> payload)?
      emitOverrideForTesting;
  @visibleForTesting
  VoidCallback? reconnectSocketOverrideForTesting;
  @visibleForTesting
  Future<MediaStream> Function()? cameraStreamLoaderOverrideForTesting;

  final Stopwatch _callQuotaStopwatch = Stopwatch();
  final Stopwatch _connectedStopwatch = Stopwatch();
  int? _callQuotaSeedSeconds;
  int? _inviteRemainingSeconds;
  bool _localQuotaTriggered = false;
  bool _warned60s = false;
  bool _warned30s = false;
  StreamSubscription<SubscriptionPlan>? _subscriptionSub;

  void _setupDataChannel(RTCDataChannel ch) {
    _dc = ch;
    ch.onDataChannelState = (s) {
      if (s == RTCDataChannelState.RTCDataChannelOpen) _sendFacing();
    };
    ch.onMessage = (m) {
      if (m.isBinary) return;
      try {
        final j = jsonDecode(m.text);
        if (j['t'] == 'front') {
          remoteIsFrontCamera = j['v'] == true;
          notifyListeners();
        }
      } catch (_) {}
    };
  }

  void _sendFacing() {
    final ch = _dc;
    if (ch == null || ch.state != RTCDataChannelState.RTCDataChannelOpen) return;
    ch.send(RTCDataChannelMessage(jsonEncode({'t': 'front', 'v': isFrontCamera})));
  }

  AudioPlayer? _ringtonePlayer;
  int _ringtoneToken = 0;

  bool _isUserSwitchingAudioRoute = false;

  String headsetName = '';
  String actualInputType = '';
  String actualOutputType = '';
  String activeDeviceUid = '';
  String activeDeviceName = '';
  String activeDeviceType = '';
  bool hasBluetoothDevice = false;
  List<Map<String, dynamic>> iosInputs = [];
  int _routeSwitchRequestId = 0;

  Future<Map<String, dynamic>?> _native(String method, [Map<String, dynamic>? args]) async {
    try {
      final res = await _nativeAudioChannel.invokeMethod(method, args);
      if (res is Map) {
        final m = Map<String, dynamic>.from(res);
        if (defaultTargetPlatform == TargetPlatform.iOS) {
          _applyNativeState(m);
        }
        return m;
      }
    } on MissingPluginException catch (e) {
      debugPrint('[AUDIO] channel missing: $method: $e');
    } catch (e) {
      debugPrint('[AUDIO_LOG ERROR] $method: $e');
    }
    return null;
  }

  Future<void> _configureIosAudio(CallType type) async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    await Helper.setAppleAudioConfiguration(AppleAudioConfiguration(
      appleAudioCategory: AppleAudioCategory.playAndRecord,
      appleAudioCategoryOptions: {
        AppleAudioCategoryOption.allowBluetooth,
        AppleAudioCategoryOption.allowBluetoothA2DP,
        AppleAudioCategoryOption.allowAirPlay,
        if (type == CallType.video) AppleAudioCategoryOption.defaultToSpeaker,
      },
      appleAudioMode: type == CallType.video
          ? AppleAudioMode.videoChat
          : AppleAudioMode.voiceChat,
    ));
  }

  void _applyNativeState(Map<String, dynamic> args) {
    actualInputPort = args['actualInputPort']?.toString() ?? actualInputPort;
    actualOutputPort = args['actualOutputPort']?.toString() ?? actualOutputPort;
    actualInputType = args['actualInputType']?.toString() ?? actualInputType;
    actualOutputType = args['actualOutputType']?.toString() ?? actualOutputType;
    activeDeviceUid = args['activeDeviceUid']?.toString() ?? activeDeviceUid;
    activeDeviceName = args['activeDeviceName']?.toString() ?? activeDeviceName;
    activeDeviceType = args['activeDeviceType']?.toString() ?? activeDeviceType;

    hasBluetoothDevice = args['hasBluetooth'] == true;
    headsetName = args['headsetName']?.toString() ?? '';
    iosInputs = ((args['inputs'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final nativeRouteStr = args['actualRoute']?.toString();
    if (nativeRouteStr == 'speaker') {
      audioRoute = AudioRoute.speaker;
      speakerOn = true;
    } else if (nativeRouteStr == 'earpiece') {
      audioRoute = AudioRoute.earpiece;
      speakerOn = false;
    } else if (nativeRouteStr == 'bluetooth') {
      audioRoute = AudioRoute.bluetooth;
      speakerOn = false;
      if (activeDeviceUid.isNotEmpty) {
        selectedAudioDeviceId = activeDeviceUid;
      }
    }
    notifyListeners();
  }

  void _initNativeAudioChannel() {
    _nativeAudioChannel.setMethodCallHandler((call) async {
      final Map<dynamic, dynamic> args = call.arguments is Map ? call.arguments : {};
      if (call.method == 'onAudioRouteChanged') {
        if (defaultTargetPlatform == TargetPlatform.iOS) {
          _applyNativeState(Map<String, dynamic>.from(args));
        }
      } else if (call.method == 'onCallHoldChanged') {
        final held = args['isOnHold'] == true;
        unawaited(handleNativeHoldChanged(held, fromCallKit: true));
      }
    });
  }

  Future<void> init() async {
    if (_inited) return;
    _inited = true;
    _initNativeAudioChannel();
    _subscriptionSub ??= SubscriptionService.instance.stream.listen(
      _onPlanChangedMidCall,
    );

    try {
      await localRenderer.initialize();
      await remoteRenderer.initialize();
      localRenderer.onFirstFrameRendered = () {
        hasFirstLocalFrame = true;
        notifyListeners();
      };
      localRenderer.onResize = () {
        if (!hasFirstLocalFrame && localRenderer.videoWidth > 0) {
          hasFirstLocalFrame = true;
          notifyListeners();
        }
      };
      localRenderer.addListener(_onLocalRendererValueChanged);
      remoteRenderer.onFirstFrameRendered = () {
        hasFirstRemoteFrame = true;
        notifyListeners();
      };
      remoteRenderer.onResize = () {
        if (!hasFirstRemoteFrame && remoteRenderer.videoWidth > 0) {
          hasFirstRemoteFrame = true;
          notifyListeners();
        }
      };
      remoteRenderer.addListener(_onRemoteRendererValueChanged);
    } catch (e) {
      debugPrint('[CALL] Error initializing video renderers: $e');
    }

    if (defaultTargetPlatform != TargetPlatform.iOS) {
      try {
        navigator.mediaDevices.ondevicechange = (event) async {
          debugPrint('[CALL] Media devices changed event received...');
          if (_isUserSwitchingAudioRoute || isRouteSwitching) {
            await refreshAudioDevices();
            return;
          }

          await refreshAudioDevices();
          if (isOnHold) return;

          if (userSelectedAudioRoute != null) {
            if (userSelectedAudioRoute == AudioRoute.bluetooth && !hasConnectedHeadphones) {
              userSelectedAudioRoute = null;
            } else {
              return;
            }
          }

          if (hasConnectedHeadphones && audioRoute != AudioRoute.bluetooth) {
            await setAudioRoute(AudioRoute.bluetooth, isUserAction: false);
          } else if (!hasConnectedHeadphones && audioRoute == AudioRoute.bluetooth) {
            final fallback = (callType == CallType.video) ? AudioRoute.speaker : AudioRoute.earpiece;
            await setAudioRoute(fallback, isUserAction: false);
          } else if (!hasConnectedHeadphones && callType == CallType.video && audioRoute != AudioRoute.speaker) {
            await setAudioRoute(AudioRoute.speaker, isUserAction: false);
          }
        };
      } catch (e) {
        debugPrint('[CALL] Error binding device change listener: $e');
      }
    }
  }

  Map<String, dynamic>? pendingUpgradeRequest;

  void attachSocket(io.Socket socket) {
    if (_listeningSocket != null) {
      if (_socketConnectListener != null) {
        _listeningSocket!.off('connect', _socketConnectListener);
      }
      if (_socketDisconnectListener != null) {
        _listeningSocket!.off('disconnect', _socketDisconnectListener);
      }
    }
    _socket = socket;
    _listeningSocket = socket;
    _socket!.off('incoming_call');
    _socket!.off('call_ringing');
    _socket!.off('call_accepted');
    _socket!.off('call_ended');
    _socket!.off('webrtc_signal');
    _socket!.off('call_media_state');
    _socket!.off('call_upgrade_requested');
    _socket!.off('call_upgrade_cancelled');
    _socket!.off('call_upgrade_rejected');
    _socket!.off('call_upgraded');
    _socket!.off('call_type_switched');

    _socket!.on('incoming_call', (d) => _guard(() => _onIncoming(_map(d))));
    _socket!.on('call_ringing', (d) => _guard(() => _onRinging(_map(d))));
    _socket!.on('call_accepted', (d) => _guard(() => _onAccepted(_map(d))));
    _socket!.on('call_ended', (d) => _guard(() => _onEnded(_map(d))));
    _socket!.on('webrtc_signal', (d) => _guard(() => _onSignal(_map(d))));
    _socket!.on('call_media_state', (d) => _guard(() => _onMediaState(_map(d))));
    _socket!.on('call_upgrade_requested', (d) => _guard(() => _onUpgradeRequested(_map(d))));
    _socket!.on('call_upgrade_cancelled', (d) => _guard(() => _onUpgradeCancelled(_map(d))));
    _socket!.on('call_upgrade_rejected', (d) => _guard(() => _onUpgradeRejected(_map(d))));
    _socket!.on('call_upgraded', (d) => _guard(() => _onUpgraded(_map(d))));
    _socket!.on('call_type_switched', (d) => _guard(() => _onCallTypeSwitched(_map(d))));

    _socketConnectListener = (_) => _guard(handleSocketConnected);
    _socketDisconnectListener = (_) => handleSocketDisconnected();
    _socket!.on('connect', _socketConnectListener!);
    _socket!.on('disconnect', _socketDisconnectListener!);

    if (socket.connected) {
      handleSocketConnected();
    } else {
      isSocketConnected = false;
    }
  }

  void _onLocalRendererValueChanged() {
    if (!hasFirstLocalFrame &&
        (localRenderer.value.renderVideo || localRenderer.value.width > 0)) {
      hasFirstLocalFrame = true;
      notifyListeners();
    }
  }

  void _onRemoteRendererValueChanged() {
    if (!hasFirstRemoteFrame &&
        (remoteRenderer.value.renderVideo || remoteRenderer.value.width > 0)) {
      hasFirstRemoteFrame = true;
      notifyListeners();
    }
  }

  void handleSocketDisconnected() {
    isSocketConnected = false;
    if (state == CallState.idle || state == CallState.ended) {
      return;
    }
    _socketHadDroppedDuringCall = true;
    debugPrint(
      '[CALL] Socket disconnected during call (state=$state, activeSince=$activeSince, peerState=$_latestPeerConnectionState, iceState=$_latestIceConnectionState)',
    );
    final pc = _pc;
    final id = callId;
    if (state == CallState.active && !_isMediaHealthy() && pc != null && id != null && !isOnHold) {
      _onTransportDisconnected(pc, id, immediateRestart: false);
    } else {
      notifyListeners();
    }
  }

  void handleSocketConnected() {
    final wasDisconnected = !isSocketConnected || _socketHadDroppedDuringCall;
    isSocketConnected = true;
    _socketHadDroppedDuringCall = false;
    if (state == CallState.idle || state == CallState.ended) {
      return;
    }
    debugPrint(
      '[CALL] Socket connected (wasDisconnected=$wasDisconnected, state=$state, needsIceRestart=$_needsIceRestartOnSocketReconnect, needsOfferResync=$_needsOfferResyncOnSocketReconnect)',
    );

    if (state == CallState.active || state == CallState.connecting) {
      _sendMediaState();
      _sendFacing();
    }

    final id = callId;
    final pc = _pc;
    if (id == null || pc == null) {
      notifyListeners();
      return;
    }

    if (!isOnHold) {
      if (_needsOfferResyncOnSocketReconnect && isCaller) {
        _needsOfferResyncOnSocketReconnect = false;
        _pendingOutboundIce.clear();
        unawaited(
          _createOfferAndSignal(
            pc,
            id,
            iceRestart: activeSince != null || _remoteDescSet || _needsIceRestartOnSocketReconnect,
            ackTimeout: const Duration(seconds: 6),
          ),
        );
      } else if (_needsIceRestartOnSocketReconnect ||
          isReconnecting ||
          _isPeerTransportUnhealthy()) {
        _needsIceRestartOnSocketReconnect = false;
        _pendingOutboundIce.clear();
        unawaited(_triggerIceRestart(pc, id));
      } else {
        if (_pendingOutboundIce.isNotEmpty) {
          _flushOutboundIce(id);
        }
        if (wasDisconnected && (state == CallState.active || _remoteDescSet)) {
          _schedulePostSocketReconnectVerify(pc, id);
        }
      }
    }
    notifyListeners();
  }

  void _clearVideoRenderers() {
    try {
      if (localRenderer.textureId != null) {
        localRenderer.srcObject = null;
      }
    } catch (_) {}
    try {
      if (remoteRenderer.textureId != null) {
        remoteRenderer.srcObject = null;
      }
    } catch (_) {}
  }

  void setupIncomingFromBackground({
    required int callId,
    required int chatHeadId,
    required int callerId,
    required CallType callType,
    required String callerName,
    String callerAvatar = '',
    bool inAppFallback = false,
  }) {
    _clearVideoRenderers();
    hasFirstLocalFrame = false;
    hasFirstRemoteFrame = false;
    if (_localStream != null) {
      _stopStream(_localStream!);
      _localStream = null;
    }
    _pendingSignals.clear();
    _iceBuffer.clear();
    endReasonMessage = null;
    this.callId = callId;
    this.chatHeadId = chatHeadId;
    peerId = callerId;
    this.callType = callType;
    peerName = callerName;
    if (callerAvatar.isNotEmpty) {
      peerAvatar = callerAvatar;
    }
    isCaller = false;
    isMinimizedNotifier.value = false;
    allowOverlayOverCalculator = true;
    inAppIncomingCallFallbackActive = inAppFallback;
    _setState(CallState.incomingRinging);
  }

  @visibleForTesting
  void resetForTesting() {
    allowOverlayOverCalculator = false;
    inAppIncomingCallFallbackActive = false;
    isRequestingPermissions = false;
    isCalculatorVisibleNotifier.value = true;
    iceDisconnectGraceDelay = const Duration(milliseconds: 2500);
    iceRestartRetryInterval = const Duration(seconds: 5);
    reconnectTimeoutDuration = const Duration(seconds: 35);
    transportConnectedVerifyDelay = const Duration(milliseconds: 450);
    postSocketReconnectVerifyDelay = const Duration(milliseconds: 1200);
    iceServersLoaderOverride = null;
    emitOverrideForTesting = null;
    reconnectSocketOverrideForTesting = null;
    cameraStreamLoaderOverrideForTesting = null;
    isSocketConnected = true;
    _cleanup(notifyEnd: null);
  }

  @visibleForTesting
  String optimizeSdpForTesting(String sdp) => _optimizeSdpQuality(sdp);

  @visibleForTesting
  void setActiveVideoCallForTesting({
    required int callId,
    MediaStream? localStream,
    bool camOn = true,
    bool hasFirstLocalFrame = true,
  }) {
    this.callId = callId;
    callType = CallType.video;
    _localStream = localStream;
    this.camOn = camOn;
    this.hasFirstLocalFrame = hasFirstLocalFrame;
    activeSince ??= DateTime.now();
    _setState(CallState.active);
  }

  @visibleForTesting
  Future<void> handleSignalForTesting(Map<String, dynamic> d) => _onSignal(d);

  @visibleForTesting
  Future<void> checkNetworkQualityForTesting() async {
    _statsCheckCounter = 1;
    await _checkNetworkQuality();
  }

  @visibleForTesting
  void attachPeerConnectionForTesting(
    RTCPeerConnection pc, {
    required int callId,
    CallType type = CallType.video,
    MediaStream? localStream,
    bool isCaller = true,
    bool active = true,
    bool remoteDescSet = true,
  }) {
    this.callId = callId;
    callType = type;
    _pc = pc;
    _localStream = localStream;
    this.isCaller = isCaller;
    _remoteDescSet = remoteDescSet;
    camOn = type == CallType.video;
    remoteVideoOn = type == CallType.video;
    hasFirstLocalFrame = camOn;
    hasFirstRemoteFrame = active && type == CallType.video;
    _latestPeerConnectionState = active
        ? RTCPeerConnectionState.RTCPeerConnectionStateConnected
        : RTCPeerConnectionState.RTCPeerConnectionStateConnecting;
    _latestIceConnectionState = active
        ? RTCIceConnectionState.RTCIceConnectionStateConnected
        : RTCIceConnectionState.RTCIceConnectionStateChecking;
    _bindPeerConnectionCallbacks(pc, callId);
    if (active) {
      activeSince ??= DateTime.now();
      _setState(CallState.active);
    } else {
      _setState(CallState.connecting);
    }
  }

  Future<void> handleAppResumed() async {
    if (state == CallState.idle || state == CallState.ended) return;
    await retryVideoTrackIfNeeded();
    if (!isOnHold) {
      if (callType == CallType.video && camOn) {
        for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
          t.enabled = true;
        }
        _attachLocalRendererIfNeeded();
      }
      unawaited(reapplyRoute());
    }
    if (emitOverrideForTesting == null) {
      SocketChatService.instance.connect(forceForCall: true);
    }
    final pc = _pc;
    final id = callId;
    if (pc != null && id != null && !isOnHold) {
      RTCIceConnectionState? iceState = _latestIceConnectionState;
      RTCPeerConnectionState? connState = _latestPeerConnectionState;
      try {
        iceState = await pc.getIceConnectionState() ?? iceState;
        connState = await pc.getConnectionState() ?? connState;
      } catch (_) {}
      _latestIceConnectionState = iceState;
      _latestPeerConnectionState = connState;
      if (_isPeerTransportUnhealthy() || isReconnecting) {
        _onTransportDisconnected(pc, id, immediateRestart: true);
      }
    }
  }

  Future<void> retryVideoTrackIfNeeded() async {
    if (!_needsCameraRetryOnResume) return;
    if (state != CallState.active && state != CallState.connecting) return;
    _needsCameraRetryOnResume = false;
    if (callType != CallType.video) return;
    final hasCam = await _ensureVideoTrack();
    if (hasCam) {
      camOn = true;
      for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
        t.enabled = true;
      }
      _attachLocalRendererIfNeeded();
      _sendMediaState();
      notifyListeners();
    }
  }

  void handleRemoteEndFromPush(int? endedCallId, {String? status, String? reason}) {
    if (state == CallState.idle) return;
    if (endedCallId != null && callId != null && endedCallId != callId) return;
    _onEnded({
      'call_id': callId ?? endedCallId ?? 0,
      'chat_head_id': chatHeadId ?? 0,
      'status': status ?? 'ended',
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    });
  }

  // =====================================================================
  // Public actions
  // =====================================================================

  Future<void> startCall({
    required int chatHeadId,
    required CallType type,
    String? name,
    String? avatar,
    int? peerUserId,
  }) async {
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(SystemChannels.textInput.invokeMethod('TextInput.hide'));

    await init();
    if (state != CallState.idle) throw CallException(409, 'You are already in a call');

    // Optional UX pre-check: at 0s remaining, skip dialing and show limit dialog.
    final sub = SubscriptionService.instance;
    if (!sub.isPro && sub.remainingCallSeconds == 0) {
      throw CallException(
        402,
        'Your 15-minute free call limit has been reached.',
        code: 'CALL_QUOTA_EXCEEDED',
        data: <String, dynamic>{
          'remaining_seconds': 0,
          'limit_seconds': sub.current.callQuota.limitSeconds,
        },
      );
    }

    _clearVideoRenderers();
    hasFirstLocalFrame = false;
    hasFirstRemoteFrame = false;
    if (_localStream != null) {
      _stopStream(_localStream!);
      _localStream = null;
    }

    if (!await _ensurePermissions(type)) {
      throw CallException(403, 'Microphone/camera permission is required');
    }

    _localQuotaTriggered = false;
    _inviteRemainingSeconds = null;

    peerName = name ?? peerName;
    peerAvatar = avatar ?? peerAvatar;
    peerId = peerUserId;

    final Map<String, dynamic> data;
    try {
      data = await _emit('call_invite', {
        'chat_head_id': chatHeadId,
        'call_type': type == CallType.video ? 'video' : 'voice',
      });
    } on CallException catch (ce) {
      if (ce.isQuotaExceeded) {
        final limit = _asInt(ce.data?['limit_seconds']);
        SubscriptionService.instance.markQuotaExhaustedLocally(limitSeconds: limit);
      }
      rethrow;
    }

    if (data.containsKey('remaining_seconds') ||
        data.containsKey('remainingSeconds')) {
      _inviteRemainingSeconds = _asInt(
        data['remaining_seconds'] ?? data['remainingSeconds'],
      );
    }

    callId = _asInt(data['call_id']);
    this.chatHeadId = chatHeadId;
    callType = type;
    isCaller = true;
    isMinimizedNotifier.value = false;
    await initializeDefaultAudioRoute(type, callId: callId);

    if (data['status'] == 'busy') {
      endReasonMessage = 'User is busy';
      _setState(CallState.ended);
      notifyListeners();
      Timer(const Duration(milliseconds: 2000), () {
        _cleanup(notifyEnd: null);
      });
      return;
    }

    // Caller stays on Connecting... until call_ringing socket event is received
    _setState(CallState.connecting);

    if (callId != null) {
      unawaited(
        CallKitService.instance.startOutgoingCall(
          callId: callId!,
          chatHeadId: chatHeadId,
          callerId: peerUserId ?? 0,
          callerName: peerName,
          callType: type == CallType.video ? 'video' : 'voice',
          avatar: peerAvatar,
        ),
      );
    }

    final id = callId!;
    _prepared = _prepare(id, type).catchError((e) {
      _failCall(id, 'prepare failed: $e');
    });
  }

  bool _isAccepting = false;

  Future<void> acceptCall() async {
    if (_isAccepting || state != CallState.incomingRinging || callId == null) return;
    _isAccepting = true;
    _localQuotaTriggered = false;
    _inviteRemainingSeconds = null;
    _stopRingtone();
    inAppIncomingCallFallbackActive = false;

    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(SystemChannels.textInput.invokeMethod('TextInput.hide'));

    try {
      SocketChatService.instance.connect(forceForCall: true);
      await init();
      final id = callId;
      if (id == null) return;

      if (!await _ensurePermissions(callType)) {
        await rejectCall();
        throw CallException(403, 'Microphone/camera permission is required');
      }

      _setState(CallState.connecting);
      _prepared = _prepare(id, callType);
      await _prepared;
      if (callId != id) return;

      try {
        final acceptData = await _emit('call_accept', {'call_id': id});
        _applyCallQuotaFromPayload(acceptData);
      } on CallException catch (ce) {
        if (ce.status == 409) {
          debugPrint('[CALL] call_accept returned 409 (already accepted on server): $ce');
          return;
        }
        if (ce.isQuotaExceeded) {
          final limit = _asInt(ce.data?['limit_seconds']);
          SubscriptionService.instance.markQuotaExhaustedLocally(limitSeconds: limit);
          unawaited(SubscriptionService.instance.refreshStatus());
          unawaited(CallKitService.instance.endCall(id.toString()));
          _cleanup(notifyEnd: null);
          _quotaExceededCtrl.add(
            CallQuotaExceededEvent(message: ce.message, callId: id),
          );
          return;
        }
        rethrow;
      }
    } catch (e) {
      final id = callId;
      debugPrint('[CALL] acceptCall warning/error (state=$state, id=$id): $e');
      if (id != null &&
          (state == CallState.incomingRinging || state == CallState.connecting)) {
        if (state == CallState.incomingRinging) {
          await _emit('call_reject', {'call_id': id}).catchError((_) => <String, dynamic>{});
        }
        if (e is CallException) {
          AppToast.show(e.message, isError: true);
        } else {
          AppToast.show('Could not connect call', isError: true);
        }
        if (callId == id) {
          _cleanup(notifyEnd: null);
        }
      }
      rethrow;
    } finally {
      _isAccepting = false;
    }
  }

  Future<void> rejectCall() async {
    if (state != CallState.incomingRinging || callId == null) return;
    _stopRingtone();
    inAppIncomingCallFallbackActive = false;
    final id = callId!;
    if (_socket != null && _socket!.connected) {
      await _emit('call_reject', {'call_id': id}).catchError((_) => <String, dynamic>{});
    } else {
      await ServerApiService.instance.rejectCallREST(id);
    }
    if (callId == id) _cleanup(notifyEnd: null);
  }

  Future<void> hangUp() async {
    _clearVideoRenderers();
    if (_localStream != null) {
      _stopStream(_localStream!);
      _localStream = null;
    }

    final id = callId;
    if (id == null) {
      _cleanup(notifyEnd: null);
      return;
    }
    try {
      if (state == CallState.outgoingRinging) {
        await _emit('call_cancel', {'call_id': id});
      } else if (state == CallState.incomingRinging) {
        await _emit('call_reject', {'call_id': id});
      } else {
        await _emit('call_end', {'call_id': id});
      }
    } catch (_) {}
    if (callId == id) _cleanup(notifyEnd: null);
  }

  void toggleMute() {
    if (isOnHold) return;
    micOn = !micOn;
    for (final t in _localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = micOn;
    }
    _sendMediaState();
    notifyListeners();
  }

  void _attachLocalRendererIfNeeded() {
    final stream = _localStream;
    if (stream == null || localRenderer.textureId == null) return;
    if (localRenderer.srcObject != stream) {
      hasFirstLocalFrame = false;
      localRenderer.srcObject = stream;
    }
  }

  Future<void> _enableMissingVideoTrack() async {
    final hasCam = await _ensureVideoTrack();
    if (!hasCam) return;
    camOn = true;
    for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = true;
    }
    _attachLocalRendererIfNeeded();
    _sendMediaState();
    notifyListeners();
  }

  void toggleCamera() {
    if (isOnHold) return;
    if (callType != CallType.video) {
      unawaited(switchCallType(CallType.video));
      return;
    }
    final tracks = _localStream?.getVideoTracks() ?? <MediaStreamTrack>[];
    if (!camOn &&
        tracks.isEmpty &&
        _localStream != null &&
        (state == CallState.active || state == CallState.connecting)) {
      unawaited(_enableMissingVideoTrack());
      return;
    }
    camOn = !camOn;
    // Keep hasFirstLocalFrame intact when toggling track.enabled: flutter_webrtc
    // only fires onFirstFrameRendered once per VideoTrack attachment, so clearing
    // it while keeping srcObject attached leaves the local preview stuck on "Camera Off".
    for (final t in tracks) {
      t.enabled = camOn;
    }
    if (camOn) {
      _attachLocalRendererIfNeeded();
    }
    _sendMediaState();
    notifyListeners();
  }

  Future<void> handleNativeHoldChanged(bool held, {bool fromCallKit = false}) async {
    if (state == CallState.idle || state == CallState.ended) return;

    if (held) {
      if (isOnHold) return;
      debugPrint('[CALL] Putting call on HOLD (fromCallKit=$fromCallKit)');
      _micOnBeforeHold = micOn;
      _camOnBeforeHold = camOn;
      isOnHold = true;
      micOn = false;
      for (final t in _localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
        t.enabled = false;
      }
      if (callType == CallType.video) {
        camOn = false;
        for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
          t.enabled = false;
        }
      }
      _sendMediaState();
      final id = callId;
      if (id != null) {
        unawaited(_emit('webrtc_signal', {
          'call_id': id,
          'type': 'call_hold',
          'data': {'hold': true},
        }).catchError((_) => <String, dynamic>{}));
      }
      notifyListeners();
    } else {
      if (!isOnHold && !isUnholding) return;
      await _resumeFromHold(triggerCallKitUnhold: !fromCallKit);
    }
  }

  void handleNativeMuteChanged(bool muted) {
    if (state == CallState.idle || state == CallState.ended) return;
    if (isOnHold) {
      _micOnBeforeHold = !muted;
      return;
    }
    if (micOn == !muted) return;
    micOn = !muted;
    for (final t in _localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = micOn;
    }
    _sendMediaState();
    notifyListeners();
  }

  Future<void> unholdCall() async {
    if (state == CallState.idle || state == CallState.ended) return;
    if (isUnholding) return;
    await _resumeFromHold(triggerCallKitUnhold: true);
  }

  Future<void> _resumeFromHold({required bool triggerCallKitUnhold}) async {
    if (state == CallState.idle || state == CallState.ended) return;
    isUnholding = true;
    notifyListeners();

    try {
      final id = callId;
      if (triggerCallKitUnhold && id != null && defaultTargetPlatform == TargetPlatform.iOS) {
        await CallKitService.instance.setCallOnHold(id, false);
      }

      await _native('unholdCall');
      if (defaultTargetPlatform != TargetPlatform.iOS) {
        try {
          await Helper.setMicrophoneMuted(false);
        } catch (_) {}
      }

      isOnHold = false;
      micOn = _micOnBeforeHold;
      for (final t in _localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
        t.enabled = micOn;
      }

      if (callType == CallType.video) {
        camOn = _camOnBeforeHold;
        for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
          t.enabled = camOn;
        }
        if (camOn) {
          _attachLocalRendererIfNeeded();
        }
      }

      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await Future.delayed(const Duration(milliseconds: 150));
        await _native('ensureAudioEnabled');
        await _native('reapplyRoute');
        await getAudioRouteInfo();
      } else {
        await Future.delayed(const Duration(milliseconds: 150));
        await refreshAudioDevices();
        await _applyPreferredActiveAndroidRoute();
        Future.delayed(const Duration(milliseconds: 400), () async {
          if (state == CallState.active && !isOnHold) {
            await refreshAudioDevices();
            await _applyPreferredActiveAndroidRoute();
          }
        });
      }

      _sendMediaState();
      if (id != null) {
        unawaited(_emit('webrtc_signal', {
          'call_id': id,
          'type': 'call_hold',
          'data': {'hold': false},
        }).catchError((_) => <String, dynamic>{}));
      }
      final pc = _pc;
      if (id != null && pc != null) {
        RTCIceConnectionState? iceState = _latestIceConnectionState;
        RTCPeerConnectionState? connState = _latestPeerConnectionState;
        try {
          iceState = await pc.getIceConnectionState() ?? iceState;
          connState = await pc.getConnectionState() ?? connState;
        } catch (_) {}
        _latestIceConnectionState = iceState;
        _latestPeerConnectionState = connState;
        if (_isPeerTransportUnhealthy() || _needsIceRestartOnSocketReconnect) {
          _onTransportDisconnected(pc, id, immediateRestart: true);
        }
      }
    } catch (e) {
      debugPrint('[CALL] _resumeFromHold error: $e');
    } finally {
      isUnholding = false;
      notifyListeners();
    }
  }

  Future<bool> _ensureVideoTrack() async {
    try {
      var cameraStatus = await Permission.camera.status;
      if (!cameraStatus.isGranted) {
        cameraStatus = await Permission.camera.request();
      }
      if (!cameraStatus.isGranted && !cameraStatus.isLimited) {
        if (cameraStatus.isPermanentlyDenied) {
          _showPermissionDialog(CallType.video);
        } else {
          AppToast.show('Camera permission is required for video call', isError: true);
        }
        return false;
      }

      var videoTracks = _localStream?.getVideoTracks() ?? <MediaStreamTrack>[];
      if (videoTracks.isEmpty) {
        final videoStream = await navigator.mediaDevices.getUserMedia({
          'audio': false,
          'video': {
            'facingMode': 'user',
            'width': {'ideal': 1280, 'max': 1280, 'min': 480},
            'height': {'ideal': 720, 'max': 720, 'min': 360},
            'frameRate': {'ideal': 24, 'max': 24, 'min': 15},
          },
        });
        if (videoStream.getVideoTracks().isNotEmpty) {
          final newTrack = videoStream.getVideoTracks().first;
          isFrontCamera = true;
          cameraZoomScale = 1.0;
          _localStream?.addTrack(newTrack);
          hasFirstLocalFrame = false;
          if (localRenderer.textureId != null) {
            localRenderer.srcObject = _localStream;
          }
          if (_pc != null) {
            await _pc!.addTrack(newTrack, _localStream!);
            final offer = await _pc!.createOffer();
            final id = callId;
            if (id != null) {
              await _setLocalDescriptionAndSignal(_pc!, offer, id);
            }
            await _optimizeSenderParameters(_pc!);
          }
        }
      } else {
        _attachLocalRendererIfNeeded();
      }
      return true;
    } catch (e) {
      debugPrint('[CALL] Ensure video track error: $e');
      return false;
    }
  }

  bool isUpgradeRequestPending = false;

  // 1. Emit call_upgrade_request (user presses video button on voice call screen)
  Future<void> requestVideoCallUpgrade() async {
    final id = callId;
    if (id == null || state != CallState.active) return;
    if (isUpgradeRequestPending) return;

    try {
      isUpgradeRequestPending = true;
      notifyListeners();
      AppToast.show('Requesting video call switch...');

      final payload = {'call_id': id};
      final ack = await _emit('call_upgrade_request', payload);
      debugPrint('[CALL] call_upgrade_request ack: $ack');
    } on CallException catch (e) {
      isUpgradeRequestPending = false;
      notifyListeners();
      debugPrint('[CALL] call_upgrade_request exception: $e');
      if (e.status == 409) {
        AppToast.show('Upgrade request already pending');
      } else {
        AppToast.show(e.message, isError: true);
      }
    } catch (e) {
      isUpgradeRequestPending = false;
      notifyListeners();
      debugPrint('[CALL] Video upgrade request error: $e');
    }
  }

  // 2. Emit call_upgrade_cancel
  Future<void> cancelVideoCallUpgrade() async {
    final id = callId;
    if (id == null) return;
    isUpgradeRequestPending = false;
    notifyListeners();
    await _emit('call_upgrade_cancel', {'call_id': id}).catchError((_) => <String, dynamic>{});
  }

  // 3. Emit call_upgrade_accept (other user accepts request on voice call screen)
  Future<void> acceptVideoCallUpgrade() async {
    final id = callId;
    pendingUpgradeRequest = null;
    isUpgradeRequestPending = false;

    // Immediately enable local camera and switch callType to video for accepting user
    final hasCam = await _ensureVideoTrack();
    if (hasCam) {
      callType = CallType.video;
      camOn = true;
      for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
        t.enabled = true;
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await _configureIosAudio(CallType.video);
        if (audioRoute == AudioRoute.earpiece) await setAudioRoute(AudioRoute.speaker);
        await _native('setCallType', {'isVideo': true});
      } else {
        await _native('setCallType', {'isVideo': true});
        if (audioRoute == AudioRoute.earpiece && !hasConnectedHeadphones) {
          await setAudioRoute(AudioRoute.speaker);
        }
      }
      _sendMediaState();
    }
    notifyListeners();

    if (id == null) return;

    try {
      debugPrint('[CALL] Accepting video upgrade request for call_id: $id');
      await _emit('call_upgrade_accept', {'call_id': id});
    } catch (e) {
      debugPrint('[CALL] acceptVideoCallUpgrade error: $e');
    }
  }

  // 4. Emit call_upgrade_reject (other user declines request on voice call screen)
  Future<void> rejectVideoCallUpgrade() async {
    final id = callId;
    pendingUpgradeRequest = null;
    isUpgradeRequestPending = false;
    notifyListeners();
    if (id == null) return;

    try {
      debugPrint('[CALL] Rejecting video upgrade request for call_id: $id');
      await _emit('call_upgrade_reject', {'call_id': id});
    } catch (e) {
      debugPrint('[CALL] rejectVideoCallUpgrade error: $e');
    }
  }

  // 5. Socket Listener: call_upgrade_requested
  void _onUpgradeRequested(Map<String, dynamic> d) {
    debugPrint('[CALL] call_upgrade_requested event received: $d');
    final incomingCallId = _asInt(d['call_id']) ?? _asInt(d['callId']) ?? _asInt(d['id']);
    if (incomingCallId != null && callId != null && incomingCallId != callId) return;

    pendingUpgradeRequest = d;
    notifyListeners();
  }

  // 6. Socket Listener: call_upgrade_cancelled
  void _onUpgradeCancelled(Map<String, dynamic> d) {
    debugPrint('[CALL] call_upgrade_cancelled event received: $d');
    if (_asInt(d['call_id']) != callId) return;
    pendingUpgradeRequest = null;
    isUpgradeRequestPending = false;
    notifyListeners();
  }

  // 7. Socket Listener: call_upgrade_rejected
  void _onUpgradeRejected(Map<String, dynamic> d) {
    debugPrint('[CALL] call_upgrade_rejected event received: $d');
    if (_asInt(d['call_id']) != callId) return;
    pendingUpgradeRequest = null;
    isUpgradeRequestPending = false;
    notifyListeners();

    final reason = d['reason']?.toString().toLowerCase();
    if (reason == 'timeout') {
      AppToast.show('No response', isError: true);
    } else {
      AppToast.show('Request declined');
    }
  }

  // 8. Socket Listener: call_upgraded
  void _onUpgraded(Map<String, dynamic> d) async {
    debugPrint('[CALL] call_upgraded event received: $d');
    if (_asInt(d['call_id']) != callId) return;

    pendingUpgradeRequest = null;
    isUpgradeRequestPending = false;

    final requestedBy = _asInt(d['requested_by']) ?? _asInt(d['from']);
    final myUserId = ServerApiService.instance.currentUserId;

    // Step 1: Both users turn on camera with getUserMedia / local video track
    final hasCam = await _ensureVideoTrack();
    if (!hasCam) {
      debugPrint('[CALL] Failed to initialize camera for video upgrade');
      return;
    }

    callType = CallType.video;
    camOn = true;
    for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = true;
    }

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await _configureIosAudio(CallType.video);
      if (audioRoute == AudioRoute.earpiece) await setAudioRoute(AudioRoute.speaker);
      await _native('setCallType', {'isVideo': true});
    } else {
      await _native('setCallType', {'isVideo': true});
      if (audioRoute == AudioRoute.earpiece && !hasConnectedHeadphones) {
        await setAudioRoute(AudioRoute.speaker);
      }
    }

    // Step 2: ONLY the requester creates offer and sends via webrtc_signal
    final isRequester = (requestedBy != null && myUserId != null && requestedBy == myUserId);
    if (isRequester || (requestedBy == null && isCaller)) {
      debugPrint('[CALL] I am the requester ($myUserId). Creating WebRTC offer for video upgrade...');
      if (_pc != null) {
        final offer = await _pc!.createOffer();
        final id = callId;
        if (id != null) {
          await _setLocalDescriptionAndSignal(_pc!, offer, id);
        }
      }
    } else {
      debugPrint('[CALL] I am the callee ($myUserId). Waiting for requester WebRTC offer...');
    }

    _sendMediaState();
    notifyListeners();
    AppToast.show('Call upgraded to Video');
  }

  Future<void> switchCallType(CallType newType) async {
    if (callType == newType) {
      if (newType == CallType.video && !camOn) {
        final hasCam = await _ensureVideoTrack();
        if (hasCam) {
          camOn = true;
          for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
            t.enabled = true;
          }
          _sendMediaState();
          notifyListeners();
        }
      }
      return;
    }

    if (newType == CallType.video) {
      final hasCam = await _ensureVideoTrack();
      if (hasCam) {
        callType = CallType.video;
        camOn = true;
        for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
          t.enabled = true;
        }
        if (defaultTargetPlatform == TargetPlatform.iOS) {
          await _configureIosAudio(CallType.video);
          if (audioRoute == AudioRoute.earpiece) await setAudioRoute(AudioRoute.speaker);
          await _native('setCallType', {'isVideo': true});
        } else {
          await _native('setCallType', {'isVideo': true});
          if (audioRoute == AudioRoute.earpiece && !hasConnectedHeadphones) {
            await setAudioRoute(AudioRoute.speaker);
          }
        }
        _sendMediaState();
        final id = callId;
        if (id != null) {
          _emit('call_type_switched', {
            'call_id': id,
            'call_type': 'video',
          }).catchError((_) => <String, dynamic>{});
        }
        notifyListeners();
      }
    } else {
      callType = CallType.voice;
      camOn = false;
      for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
        t.enabled = false;
      }
      try {
        localRenderer.srcObject = null;
        remoteRenderer.srcObject = null;
      } catch (_) {}
      hasFirstLocalFrame = false;
      hasFirstRemoteFrame = false;
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await _native('setCallType', {'isVideo': false});
      } else if (!hasConnectedHeadphones) {
        await setAudioRoute(AudioRoute.earpiece);
      }
      _sendMediaState();
      final id = callId;
      if (id != null) {
        _emit('call_type_switched', {
          'call_id': id,
          'call_type': 'voice',
        }).catchError((_) => <String, dynamic>{});
      }
      notifyListeners();
    }
  }

  Future<void> switchCamera() async {
    final tracks = _localStream?.getVideoTracks() ?? <MediaStreamTrack>[];
    if (tracks.isEmpty) return;

    try {
      await Helper.switchCamera(tracks.first);

      isFrontCamera = !isFrontCamera;
      isUltraWideActive = false;
      cameraZoomScale = 1.0;

      _sendMediaState();
      _sendFacing();

      final id = callId;
      if (id != null) {
        _emit('webrtc_signal', {
          'call_id': id,
          'type': 'camera_facing',
          'data': {'front': isFrontCamera},
        }).catchError((_) => <String, dynamic>{});
      }

      notifyListeners();
    } catch (e) {
      debugPrint('[CALL] Switch camera error: $e');
    }
  }

  Future<void> setCameraZoom(double scale) async {
    final clampedScale = scale.clamp(1.0, 5.0);
    if ((cameraZoomScale - clampedScale).abs() < 0.01) return;

    cameraZoomScale = clampedScale;
    notifyListeners();

    final tracks = _localStream?.getVideoTracks();
    if (tracks == null || tracks.isEmpty) return;
    final track = tracks.first;

    try {
      await Helper.setZoom(track, clampedScale);
    } catch (e) {
      debugPrint('[CALL] Native camera setZoom error: $e');
    }
  }

  Future<void> setSpeaker(bool on) async {
    await setAudioRoute(on ? AudioRoute.speaker : AudioRoute.earpiece, isUserAction: true);
  }

  bool get hasConnectedHeadset => hasConnectedHeadphones;

  bool _isBuiltInAudioDevice(MediaDeviceInfo d) {
    if (d.kind == 'audioinput') return true;

    final label = d.label.toLowerCase();
    final id = d.deviceId.toLowerCase();

    if (label.contains('speaker') ||
        label.contains('loudspeaker') ||
        label.contains('earpiece') ||
        label.contains('receiver') ||
        label.contains('phone') ||
        label.contains('built-in') ||
        label.contains('builtin') ||
        label.contains('microphone') ||
        id == 'speaker' ||
        id == 'earpiece' ||
        id == 'receiver' ||
        id == 'phone' ||
        id == 'microphone' ||
        id == 'built-in') {
      return true;
    }

    return false;
  }

  bool get hasConnectedHeadphones {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return hasBluetoothDevice || audioRoute == AudioRoute.bluetooth;
    }
    for (final d in availableAudioDevices) {
      if (d.kind == 'audiooutput' && !_isBuiltInAudioDevice(d)) {
        return true;
      }
    }
    return false;
  }

  String get connectedHeadsetName {
    if (activeDeviceName.isNotEmpty &&
        activeDeviceName != 'Speaker' &&
        activeDeviceName != 'Phone' &&
        activeDeviceName != 'Phone Earpiece' &&
        activeDeviceName != 'Receiver' &&
        activeDeviceName != 'Built-In Receiver' &&
        activeDeviceName != 'Built-In Speaker') {
      return activeDeviceName;
    }
    if (headsetName.isNotEmpty &&
        headsetName != 'Speaker' &&
        headsetName != 'Phone' &&
        headsetName != 'Phone Earpiece') {
      return headsetName;
    }
    for (final d in availableAudioDevices) {
      if (d.kind == 'audiooutput' && !_isBuiltInAudioDevice(d)) {
        return d.label.isNotEmpty ? d.label : 'Bluetooth Headset';
      }
    }
    if (actualOutputPort.isNotEmpty &&
        actualOutputPort != 'Unknown' &&
        actualOutputPort != 'Speaker' &&
        actualOutputPort != 'Receiver' &&
        actualOutputPort != 'Built-In Receiver' &&
        actualOutputPort != 'Built-In Speaker') {
      return actualOutputPort;
    }
    if (actualInputPort.isNotEmpty &&
        actualInputPort != 'Unknown' &&
        actualInputPort != 'Built-In Microphone' &&
        actualInputPort != 'iPhone Microphone') {
      return actualInputPort;
    }
    if (selectedAudioDeviceName.isNotEmpty &&
        selectedAudioDeviceName != 'Speaker' &&
        selectedAudioDeviceName != 'Phone' &&
        selectedAudioDeviceName != 'Phone Earpiece' &&
        selectedAudioDeviceName != 'Earpiece') {
      return selectedAudioDeviceName;
    }
    return 'Bluetooth Headset';
  }

  Future<void> refreshAudioDevices() async {
    try {
      final devices = await navigator.mediaDevices.enumerateDevices();
      availableAudioDevices = devices
          .where((d) => d.kind == 'audiooutput' || d.kind == 'audioinput')
          .toList();
      debugPrint('[AUDIO_LOG] Refreshed devices (${availableAudioDevices.length} total):');
      for (final d in availableAudioDevices) {
        debugPrint('[AUDIO_LOG]   - kind=${d.kind}, id="${d.deviceId}", label="${d.label}"');
      }
      notifyListeners();
    } catch (e) {
      debugPrint('[AUDIO_LOG ERROR] refreshAudioDevices error: $e');
    }
  }

  Future<void> selectAudioDevice(MediaDeviceInfo device) async {
    selectedAudioDeviceId = device.deviceId;
    final labelLower = device.label.toLowerCase();
    selectedAudioDeviceName = device.label.isNotEmpty ? device.label : 'Headset';

    try {
      if (labelLower.contains('speaker') || labelLower.contains('loudspeaker')) {
        await setAudioRoute(AudioRoute.speaker, deviceId: device.deviceId, isUserAction: true);
      } else if (labelLower.contains('earpiece') || labelLower.contains('receiver') || labelLower.contains('built-in')) {
        await setAudioRoute(AudioRoute.earpiece, deviceId: device.deviceId, isUserAction: true);
      } else {
        await setAudioRoute(AudioRoute.bluetooth, deviceId: device.deviceId, isUserAction: true);
      }
    } catch (e) {
      debugPrint('[CALL] Select audio device error: $e');
    }
    notifyListeners();
  }

  List<AudioOutputOption> getAvailableAudioOptions() {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final isVideo = callType == CallType.video;
      final list = <AudioOutputOption>[];

      // 1. External connected headphone / Bluetooth devices
      if (iosInputs.isNotEmpty) {
        for (final inp in iosInputs) {
          final name = inp['name']?.toString() ?? 'Headphones';
          final uid = inp['uid']?.toString() ?? 'bluetooth';
          final isCar = inp['isCar'] == true || name.toLowerCase().contains('car');
          list.add(AudioOutputOption(
            id: uid,
            label: name,
            subtitle: isCar ? 'CarPlay speaker & mic' : 'Headphone speaker & mic',
            icon: isCar ? CupertinoIcons.car : CupertinoIcons.headphones,
            route: AudioRoute.bluetooth,
          ));
        }
      } else if (hasConnectedHeadphones) {
        final name = connectedHeadsetName.isNotEmpty ? connectedHeadsetName : 'Headphones';
        final isCar = name.toLowerCase().contains('car') || activeDeviceType == 'CarAudio';
        list.add(AudioOutputOption(
          id: 'bluetooth',
          label: name,
          subtitle: isCar ? 'CarPlay speaker & mic' : 'Headphone speaker & mic',
          icon: isCar ? CupertinoIcons.car : CupertinoIcons.headphones,
          route: AudioRoute.bluetooth,
        ));
      }

      // 2. Phone earpiece ONLY for voice calls (NEVER for video calls)
      if (!isVideo) {
        list.add(const AudioOutputOption(
          id: 'earpiece',
          label: 'Phone Earpiece',
          subtitle: 'Phone receiver & mic',
          icon: CupertinoIcons.phone_fill,
          route: AudioRoute.earpiece,
        ));
      }

      // 3. Speaker
      list.add(const AudioOutputOption(
        id: 'speaker',
        label: 'Speaker',
        subtitle: 'Device speaker & mic',
        icon: CupertinoIcons.speaker_3_fill,
        route: AudioRoute.speaker,
      ));

      return list;
    }

    final List<AudioOutputOption> options = [];

    // Connected external headsets/Bluetooth devices (Android)
    final externalDevices = <MediaDeviceInfo>[];
    for (final d in availableAudioDevices) {
      if (d.kind == 'audiooutput' && !_isBuiltInAudioDevice(d)) {
        final cleanLabel = d.label.trim();
        final alreadyAdded = externalDevices.any((ex) {
          if (ex.deviceId.isNotEmpty && ex.deviceId == d.deviceId) return true;
          if (cleanLabel.isNotEmpty && ex.label.trim().toLowerCase() == cleanLabel.toLowerCase()) return true;
          return false;
        });

        if (!alreadyAdded) {
          externalDevices.add(d);
        }
      }
    }

    if (externalDevices.isNotEmpty) {
      for (final dev in externalDevices) {
        final displayName = dev.label.isNotEmpty ? dev.label : 'Headphones / Bluetooth';
        final isCar = displayName.toLowerCase().contains('car') || displayName.toLowerCase().contains('auto');
        options.add(
          AudioOutputOption(
            id: dev.deviceId.isNotEmpty ? dev.deviceId : 'bluetooth',
            label: displayName,
            subtitle: isCar ? 'CarPlay / Car speaker & mic' : 'Headphone speaker & mic',
            icon: isCar ? CupertinoIcons.car : CupertinoIcons.headphones,
            route: AudioRoute.bluetooth,
            rawDevice: dev,
          ),
        );
      }
    } else if (hasConnectedHeadphones) {
      final name = connectedHeadsetName.isNotEmpty ? connectedHeadsetName : 'Headphones / Bluetooth';
      final isCar = name.toLowerCase().contains('car') || name.toLowerCase().contains('auto');
      options.add(
        AudioOutputOption(
          id: 'bluetooth',
          label: name,
          subtitle: isCar ? 'CarPlay / Car speaker & mic' : 'Headphone speaker & mic',
          icon: isCar ? CupertinoIcons.car : CupertinoIcons.headphones,
          route: AudioRoute.bluetooth,
        ),
      );
    }

    // Phone earpiece ONLY for voice calls
    if (callType != CallType.video) {
      options.add(const AudioOutputOption(
        id: 'earpiece',
        label: 'Phone Earpiece',
        subtitle: 'Phone receiver & mic',
        icon: CupertinoIcons.phone_fill,
        route: AudioRoute.earpiece,
      ));
    }

    options.add(const AudioOutputOption(
      id: 'speaker',
      label: 'Speaker',
      subtitle: 'Device speaker & mic',
      icon: CupertinoIcons.speaker_3_fill,
      route: AudioRoute.speaker,
    ));

    return options;
  }

  bool isAudioOptionSelected(AudioOutputOption option) {
    if (option.route == AudioRoute.speaker) {
      return audioRoute == AudioRoute.speaker;
    }
    if (option.route == AudioRoute.earpiece) {
      return audioRoute == AudioRoute.earpiece;
    }
    if (option.route == AudioRoute.bluetooth) {
      if (audioRoute != AudioRoute.bluetooth) return false;
      if (defaultTargetPlatform == TargetPlatform.iOS && iosInputs.length > 1) {
        return option.label.toLowerCase() == activeDeviceName.toLowerCase() ||
            option.id == activeDeviceUid;
      }
      return true;
    }
    return false;
  }

  Future<void> selectAudioOption(AudioOutputOption option) async {
    debugPrint('[AUDIO_LOG] selectAudioOption tapped: id="${option.id}", label="${option.label}", route=${option.route}');
    selectedAudioDeviceId = option.id;
    selectedAudioDeviceName = option.label;
    await setAudioRoute(option.route, deviceId: option.id, deviceName: option.label, isUserAction: true);

    // For Bluetooth-to-Bluetooth switching the native SCO handoff takes ~400-800ms.
    // Schedule two refreshes so the UI reflects the confirmed native state.
    if (option.route == AudioRoute.bluetooth && defaultTargetPlatform == TargetPlatform.iOS) {
      Future.delayed(const Duration(milliseconds: 500), () async {
        if (state == CallState.active || state == CallState.connecting) {
          await getAudioRouteInfo();
        }
      });
      Future.delayed(const Duration(milliseconds: 1100), () async {
        if (state == CallState.active || state == CallState.connecting) {
          await getAudioRouteInfo();
        }
      });
    }
  }

  Future<Map<String, dynamic>> getAudioRouteInfo() async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return {};
    try {
      final res = await _nativeAudioChannel.invokeMethod('getAudioRouteInfo');
      if (res is Map) {
        final m = Map<String, dynamic>.from(res);
        _applyNativeState(m);
        return m;
      }
    } catch (e) {
      debugPrint('[AUDIO_LOG ERROR] getAudioRouteInfo error: $e');
    }
    return {};
  }

  Future<void> reapplyRoute() async {
    if (isOnHold) return;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await _native('reapplyRoute');
      return;
    }
    await _native('reapplyRoute');
    await refreshAudioDevices();
    await _applyPreferredActiveAndroidRoute();
  }

  Future<void> showSystemRoutePicker() async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await _nativeAudioChannel.invokeMethod('showRoutePicker');
    } catch (e) {
      debugPrint('[AUDIO_LOG ERROR] showRoutePicker: $e');
    }
  }

  Future<void> initializeDefaultAudioRoute(CallType type, {int? callId}) async {
    try {
      final targetCallId = callId ?? this.callId;
      if (targetCallId != null && _audioConfiguredCallId == targetCallId) {
        await reapplyRoute();
        return;
      }
      if (targetCallId != null) {
        _audioConfiguredCallId = targetCallId;
      }

      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await _configureIosAudio(type);
        final res = await _nativeAudioChannel.invokeMethod('configureCall', {
          'callType': type == CallType.video ? 'video' : 'voice',
          'callId': targetCallId,
        });
        if (res is Map) {
          _applyNativeState(Map<String, dynamic>.from(res));
        }
        notifyListeners();
        return;
      }

      await _native('configureCall', {
        'callType': type == CallType.video ? 'video' : 'voice',
        'callId': targetCallId,
      });

      for (int i = 0; i < 3; i++) {
        await refreshAudioDevices();
        if (hasConnectedHeadphones) break;
        await Future.delayed(const Duration(milliseconds: 120));
      }

      if (hasConnectedHeadphones) {
        await setAudioRoute(AudioRoute.bluetooth, isUserAction: false);
      } else if (type == CallType.video) {
        await setAudioRoute(AudioRoute.speaker, isUserAction: false);
      } else {
        await setAudioRoute(AudioRoute.earpiece, isUserAction: false);
      }
    } catch (e) {
      debugPrint('[AUDIO_LOG ERROR] Audio route init warning: $e');
    }
  }

  Future<void> _applyPreferredActiveAndroidRoute() async {
    if (defaultTargetPlatform == TargetPlatform.iOS || isOnHold) return;
    if (userSelectedAudioRoute != null) {
      if (userSelectedAudioRoute == AudioRoute.bluetooth && !hasConnectedHeadphones) {
        userSelectedAudioRoute = null;
      } else if (callType == CallType.video && userSelectedAudioRoute == AudioRoute.earpiece && !hasConnectedHeadphones) {
        await setAudioRoute(AudioRoute.speaker, isUserAction: false);
        return;
      } else {
        await setAudioRoute(
          userSelectedAudioRoute!,
          deviceId: selectedAudioDeviceId,
          isUserAction: false,
        );
        return;
      }
    }

    if (hasConnectedHeadphones) {
      await setAudioRoute(AudioRoute.bluetooth, deviceId: selectedAudioDeviceId, isUserAction: false);
    } else if (callType == CallType.video) {
      await setAudioRoute(AudioRoute.speaker, isUserAction: false);
    } else {
      await setAudioRoute(AudioRoute.earpiece, isUserAction: false);
    }
  }

  MediaDeviceInfo? get _builtInMicrophoneDevice {
    for (final d in availableAudioDevices) {
      if (d.kind == 'audioinput') {
        final label = d.label.toLowerCase();
        final id = d.deviceId.toLowerCase();
        if (label.contains('iphone microphone') ||
            label.contains('built-in') ||
            label.contains('microphone') ||
            id.contains('built-in') ||
            id.contains('microphone')) {
          return d;
        }
      }
    }
    return null;
  }

  MediaDeviceInfo? get _bluetoothMicrophoneDevice {
    for (final d in availableAudioDevices) {
      if (d.kind == 'audioinput') {
        final label = d.label.toLowerCase();
        final id = d.deviceId.toLowerCase();
        final isBuiltIn = label.contains('iphone microphone') ||
            label.contains('built-in') ||
            label.contains('receiver') ||
            label.contains('speaker') ||
            id.contains('built-in');
        if (!isBuiltIn) {
          return d;
        }
      }
    }
    return null;
  }

  Future<void> setAudioRoute(
    AudioRoute route, {
    String? deviceId,
    String? deviceName,
    bool isUserAction = false,
  }) async {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      _isUserSwitchingAudioRoute = true;
      isRouteSwitching = true;
      if (isUserAction) userSelectedAudioRoute = route;

      final routeStr = route == AudioRoute.speaker
          ? 'speaker'
          : (route == AudioRoute.earpiece ? 'earpiece' : 'bluetooth');

      try {
        final res = await _nativeAudioChannel.invokeMethod('setAudioRoute', {
          'route': routeStr,
          'portUid': deviceId ?? '',
          'name': deviceName ?? '',
        });
        if (res is Map) {
          _applyNativeState(Map<String, dynamic>.from(res));
        }
      } catch (e) {
        debugPrint('[AUDIO] iOS route error: $e');
      } finally {
        _isUserSwitchingAudioRoute = false;
        isRouteSwitching = false;
      }
      notifyListeners();
      return;
    }

    final effectiveRoute = (callType == CallType.video && route == AudioRoute.earpiece)
        ? AudioRoute.speaker
        : route;

    final requestId = ++_routeSwitchRequestId;
    debugPrint('[AUDIO_LOG] === setAudioRoute START [#$requestId]: target route=$effectiveRoute, deviceId=$deviceId, isUserAction=$isUserAction, current route=$audioRoute ===');

    _isUserSwitchingAudioRoute = true;
    isRouteSwitching = true;
    requestedAudioRoute = effectiveRoute;
    if (isUserAction) {
      userSelectedAudioRoute = effectiveRoute;
    }
    if (deviceId != null && deviceId.isNotEmpty) {
      selectedAudioDeviceId = deviceId;
    }

    try {
      // Android routing
      await refreshAudioDevices();
      final builtInMic = _builtInMicrophoneDevice;
      final bluetoothMic = _bluetoothMicrophoneDevice;

      if (effectiveRoute == AudioRoute.speaker) {
        speakerOn = true;
        selectedAudioDeviceName = 'Speaker';
        await Helper.setSpeakerphoneOn(true);
        try { await Helper.selectAudioOutput('speaker'); } catch (_) {}
        if (builtInMic != null && builtInMic.deviceId.isNotEmpty) {
          try { await Helper.selectAudioInput(builtInMic.deviceId); } catch (_) {}
        }
      } else if (effectiveRoute == AudioRoute.earpiece) {
        speakerOn = false;
        selectedAudioDeviceName = 'Phone';
        await Helper.setSpeakerphoneOn(false);
        if (builtInMic != null && builtInMic.deviceId.isNotEmpty) {
          try { await Helper.selectAudioInput(builtInMic.deviceId); } catch (_) {}
        }
        try { await Helper.selectAudioOutput('earpiece'); } catch (_) {}
      } else {
        speakerOn = false;
        String? targetOutputType =
            (deviceId == 'wired-headset' || deviceId == 'bluetooth') ? deviceId : null;
        if (targetOutputType == null) {
          for (final d in availableAudioDevices) {
            if (d.kind == 'audiooutput' && !_isBuiltInAudioDevice(d)) {
              if (d.deviceId == 'wired-headset' || d.deviceId == 'bluetooth') {
                targetOutputType = d.deviceId;
                break;
              }
            }
          }
        }
        targetOutputType ??= 'bluetooth';
        selectedAudioDeviceId = targetOutputType;
        selectedAudioDeviceName = (deviceId != null && deviceId.isNotEmpty && deviceId != 'bluetooth')
            ? _getLabelForDeviceId(deviceId)
            : connectedHeadsetName;
        await Helper.setSpeakerphoneOn(false);
        if (bluetoothMic != null && bluetoothMic.deviceId.isNotEmpty) {
          try { await Helper.selectAudioInput(bluetoothMic.deviceId); } catch (_) {}
        }
        try { await Helper.selectAudioOutput(targetOutputType); } catch (_) {}
      }
      audioRoute = effectiveRoute;
    } catch (e) {
      debugPrint('[AUDIO_LOG ERROR] Set audio route error [#$requestId]: $e');
    } finally {
      if (requestId == _routeSwitchRequestId) {
        isRouteSwitching = false;
        Future.delayed(const Duration(milliseconds: 600), () {
          _isUserSwitchingAudioRoute = false;
        });
      }
    }
    notifyListeners();
  }

  String _getLabelForDeviceId(String id) {
    for (final d in availableAudioDevices) {
      if (d.deviceId == id && d.label.isNotEmpty) return d.label;
    }
    return connectedHeadsetName;
  }

  void setMinimized(bool value) {
    if (!value) {
      FocusManager.instance.primaryFocus?.unfocus();
      unawaited(SystemChannels.textInput.invokeMethod('TextInput.hide'));
    }
    isMinimizedNotifier.value = value;
    notifyListeners();
  }

  // =====================================================================
  // Socket event handlers
  // =====================================================================

  Future<void> _onIncoming(Map<String, dynamic> d) async {
    final incomingCallId = _asInt(d['call_id']);
    if (incomingCallId == null) return;

    if (state != CallState.idle) {
      if (callId == incomingCallId) return; // Duplicate event
      // Busy in another call
      await _emit('call_reject', {'call_id': incomingCallId}).catchError((_) => <String, dynamic>{});
      return;
    }

    _clearVideoRenderers();
    hasFirstLocalFrame = false;
    hasFirstRemoteFrame = false;
    if (_localStream != null) {
      _stopStream(_localStream!);
      _localStream = null;
    }

    callId = incomingCallId;
    chatHeadId = _asInt(d['chat_head_id']);
    peerId = _asInt(d['caller_id']);
    callType = d['call_type'] == 'video' ? CallType.video : CallType.voice;
    isCaller = false;
    isMinimizedNotifier.value = false;

    // Immediately emit call_ringing so caller transitions from Connecting... to Ringing...
    unawaited(_emit('call_ringing', {'call_id': incomingCallId}).catchError((_) => <String, dynamic>{}));

    // Resolve caller name & avatar
    final convs = LocalChatStorage.instance.conversationsNotifier.value;
    final conv = convs.cast<dynamic>().firstWhere(
      (c) => c.id == chatHeadId.toString(),
      orElse: () => null,
    );
    if (conv != null && conv.name.isNotEmpty && !conv.name.startsWith('User #')) {
      peerName = conv.name;
      peerAvatar = conv.avatarUrl;
    } else if (peerId != null && peerId! > 0) {
      try {
        final user = await ServerApiService.instance.getUser(peerId!);
        if (user != null) {
          peerName = user.name.isNotEmpty ? user.name : (user.phone ?? user.email ?? 'Contact');
          peerAvatar = user.avatar ?? '';
        }
      } catch (_) {}
    }

    var useInAppFallback = false;
    if (Platform.isAndroid) {
      final readiness = await NotificationReadinessService.instance.refresh(force: true);
      if (callId != incomingCallId) return;
      useInAppFallback = readiness.isAndroidCallBlocked;
    }

    inAppIncomingCallFallbackActive = useInAppFallback;
    if (useInAppFallback) {
      allowOverlayOverCalculator = true;
    }
    _setState(CallState.incomingRinging);

    if (useInAppFallback) {
      _playRingtone(isOutgoing: false);
    } else if (callId != null && chatHeadId != null) {
      unawaited(
        CallKitService.instance.showIncomingCall(
          callId: callId!,
          chatHeadId: chatHeadId!,
          callerId: peerId ?? 0,
          callerName: peerName,
          callType: callType == CallType.video ? 'video' : 'voice',
          avatar: peerAvatar,
        ),
      );
    }
  }

  void _onRinging(Map<String, dynamic> d) {
    final incomingCallId = _asInt(d['call_id']);
    if (incomingCallId != null && callId == incomingCallId && isCaller) {
      if (state == CallState.connecting) {
        _setState(CallState.outgoingRinging);
      }
    }
  }

  String _optimizeSdpQuality(String sdp) {
    if (sdp.isEmpty) return sdp;
    final lines = sdp.split('\r\n');
    final newLines = <String>[];
    bool inVideoSection = false;
    bool inAudioSection = false;

    final h264Payloads = <String>[];
    final videoCodecPayloads = <String>{};
    final opusPayloads = <String>{};

    final rtpmapRegex = RegExp(r'^a=rtpmap:(\d+)\s+([^/\s]+)/');
    for (final line in lines) {
      final m = rtpmapRegex.firstMatch(line);
      if (m == null) continue;
      final pt = m.group(1)!;
      final codec = m.group(2)!.toUpperCase();
      if (codec == 'H264') {
        h264Payloads.add(pt);
        videoCodecPayloads.add(pt);
      } else if (codec == 'VP8' || codec == 'VP9' || codec == 'AV1') {
        videoCodecPayloads.add(pt);
      } else if (codec == 'OPUS') {
        opusPayloads.add(pt);
      }
    }

    final fmtpPtRegex = RegExp(r'^a=fmtp:(\d+)\s+');
    for (final line in lines) {
      if (line.startsWith('m=video')) {
        inVideoSection = true;
        inAudioSection = false;

        String mLine = line;
        if (h264Payloads.isNotEmpty) {
          final parts = line.split(' ');
          if (parts.length > 3) {
            final prefix = parts.sublist(0, 3);
            final pts = parts.sublist(3);
            final reordered = <String>[];
            for (final h in h264Payloads) {
              if (pts.contains(h)) reordered.add(h);
            }
            for (final p in pts) {
              if (!reordered.contains(p)) reordered.add(p);
            }
            mLine = '${prefix.join(' ')} ${reordered.join(' ')}';
          }
        }
        newLines.add(mLine);
        newLines.add('b=AS:4500');
        newLines.add('b=TIAS:4500000');
        continue;
      } else if (line.startsWith('m=audio')) {
        inAudioSection = true;
        inVideoSection = false;
        newLines.add(line);
        newLines.add('b=AS:128');
        newLines.add('b=TIAS:128000');
        continue;
      } else if (line.startsWith('m=')) {
        inVideoSection = false;
        inAudioSection = false;
      }

      if ((inVideoSection || inAudioSection) &&
          (line.startsWith('b=AS:') || line.startsWith('b=TIAS:'))) {
        continue;
      }

      if (inAudioSection && line.startsWith('a=fmtp:')) {
        final pt = fmtpPtRegex.firstMatch(line)?.group(1);
        if (pt != null &&
            opusPayloads.contains(pt) &&
            !line.contains('maxaveragebitrate=')) {
          newLines.add(
            '$line;stereo=1;sprop-stereo=1;useinbandfec=1;usedtx=1;cbr=0;maxaveragebitrate=128000;maxplaybackrate=48000;sprop-maxcapturerate=48000',
          );
        } else {
          newLines.add(line);
        }
        continue;
      }

      if (inVideoSection && line.startsWith('a=fmtp:')) {
        final pt = fmtpPtRegex.firstMatch(line)?.group(1);
        if (pt != null &&
            videoCodecPayloads.contains(pt) &&
            !line.contains('apt=') &&
            !line.contains('x-google-min-bitrate')) {
          newLines.add(
            '$line;x-google-min-bitrate=150;x-google-start-bitrate=800;x-google-max-bitrate=2500',
          );
        } else {
          newLines.add(line);
        }
        continue;
      }

      newLines.add(line);
    }
    return newLines.join('\r\n');
  }

  Future<bool> _createOfferAndSignal(
    RTCPeerConnection pc,
    int id, {
    bool iceRestart = false,
    Duration ackTimeout = const Duration(seconds: 10),
  }) async {
    if (callId != id || _pc != pc) return false;
    if (_makingOffer) return false;
    _makingOffer = true;
    try {
      if (iceRestart) {
        try {
          await pc.restartIce();
        } catch (e) {
          debugPrint('[CALL] restartIce warning: $e');
        }
      }
      final sigState = pc.signalingState ?? await pc.getSignalingState();
      if (sigState == RTCSignalingState.RTCSignalingStateHaveRemoteOffer ||
          sigState == RTCSignalingState.RTCSignalingStateHaveLocalPrAnswer) {
        return false;
      }
      final offer = await pc.createOffer();
      if (callId != id || _pc != pc) return false;
      return await _setLocalDescriptionAndSignal(
        pc,
        offer,
        id,
        ackTimeout: ackTimeout,
      );
    } catch (e) {
      debugPrint('[CALL] _createOfferAndSignal error: $e');
      if (!iceRestart && activeSince == null && !_remoteDescSet && isCaller) {
        _needsOfferResyncOnSocketReconnect = true;
      } else {
        _needsIceRestartOnSocketReconnect = true;
      }
      return false;
    } finally {
      _makingOffer = false;
    }
  }

  Future<bool> _setLocalDescriptionAndSignal(
    RTCPeerConnection pc,
    RTCSessionDescription desc,
    int id, {
    Duration ackTimeout = const Duration(seconds: 10),
  }) async {
    if (callId != id || _pc != pc) return false;
    final optimizedSdp = _optimizeSdpQuality(desc.sdp ?? '');
    final optimizedDesc = RTCSessionDescription(optimizedSdp, desc.type);
    await pc.setLocalDescription(optimizedDesc);

    await _optimizeSenderParameters(pc, quality: networkQuality);

    if (desc.type == 'offer') {
      _lastLocalOfferAt = DateTime.now();
      _lastLocalOfferEmitted = false;
    }

    if (!_canEmitImmediately()) {
      if (desc.type == 'offer') {
        if (activeSince == null && !_remoteDescSet && isCaller) {
          _needsOfferResyncOnSocketReconnect = true;
        } else {
          _needsIceRestartOnSocketReconnect = true;
        }
      }
      return false;
    }

    try {
      await _emit(
        'webrtc_signal',
        {
          'call_id': id,
          'type': desc.type,
          'data': {'sdp': optimizedDesc.sdp, 'type': optimizedDesc.type},
        },
        ackTimeout: ackTimeout,
      );
      if (desc.type == 'offer') {
        _lastLocalOfferEmitted = true;
        _lastLocalOfferAt = DateTime.now();
        _needsOfferResyncOnSocketReconnect = false;
      }
      return true;
    } on CallException catch (ce) {
      if (_isTerminalCallError(ce)) {
        _handleRemoteCallGone(id, message: ce.message);
        return false;
      }
      debugPrint('[CALL] Signal ${desc.type} emit failed (${ce.status}): ${ce.message}');
      if (desc.type == 'offer') {
        _lastLocalOfferEmitted = false;
        if (activeSince == null && !_remoteDescSet && isCaller) {
          _needsOfferResyncOnSocketReconnect = true;
        } else {
          _needsIceRestartOnSocketReconnect = true;
        }
      }
      if (ce.status == 408) {
        if (reconnectSocketOverrideForTesting != null) {
          reconnectSocketOverrideForTesting!.call();
        } else if (emitOverrideForTesting == null) {
          SocketChatService.instance.reconnectForCall();
        }
      }
      return false;
    } catch (e) {
      debugPrint('[CALL] Signal ${desc.type} emit error: $e');
      if (desc.type == 'offer') {
        _lastLocalOfferEmitted = false;
        _needsIceRestartOnSocketReconnect = true;
      }
      return false;
    }
  }

  Future<void> _optimizeSenderParameters(
    RTCPeerConnection pc, {
    CallNetworkQuality quality = CallNetworkQuality.good,
  }) async {
    try {
      final senders = await pc.getSenders();
      final effectiveQuality =
          quality == CallNetworkQuality.unknown ? CallNetworkQuality.good : quality;
      final videoMaxBitrate = switch (effectiveQuality) {
        CallNetworkQuality.poor => 450000,
        CallNetworkQuality.medium => 900000,
        CallNetworkQuality.good || CallNetworkQuality.unknown => 1800000,
      };
      final videoMinBitrate = switch (effectiveQuality) {
        CallNetworkQuality.poor => 100000,
        CallNetworkQuality.medium => 120000,
        CallNetworkQuality.good || CallNetworkQuality.unknown => 150000,
      };
      final videoMaxFps = switch (effectiveQuality) {
        CallNetworkQuality.poor => 15,
        CallNetworkQuality.medium => 20,
        CallNetworkQuality.good || CallNetworkQuality.unknown => 24,
      };
      final degradationPref = effectiveQuality == CallNetworkQuality.poor
          ? RTCDegradationPreference.BALANCED
          : RTCDegradationPreference.MAINTAIN_FRAMERATE;
      final audioMaxBitrate =
          effectiveQuality == CallNetworkQuality.poor ? 48000 : 128000;
      final audioMinBitrate =
          effectiveQuality == CallNetworkQuality.poor ? 16000 : 24000;

      for (final sender in senders) {
        if (sender.track?.kind == 'video') {
          try {
            final params = sender.parameters;
            params.degradationPreference = degradationPref;
            if (params.encodings != null && params.encodings!.isNotEmpty) {
              for (final encoding in params.encodings!) {
                encoding.active = true;
                encoding.maxBitrate = videoMaxBitrate;
                encoding.minBitrate = videoMinBitrate;
                encoding.maxFramerate = videoMaxFps;
                encoding.scaleResolutionDownBy = 1.0;
                encoding.networkPriority = RTCPriorityType.high;
              }
            }
            await sender.setParameters(params);
          } catch (e) {
            debugPrint('[CALL] video sender setParameters warning: $e');
          }
        } else if (sender.track?.kind == 'audio') {
          try {
            final params = sender.parameters;
            if (params.encodings != null && params.encodings!.isNotEmpty) {
              for (final encoding in params.encodings!) {
                encoding.active = true;
                encoding.maxBitrate = audioMaxBitrate;
                encoding.minBitrate = audioMinBitrate;
                encoding.networkPriority = RTCPriorityType.high;
              }
            }
            await sender.setParameters(params);
          } catch (e) {
            debugPrint('[CALL] audio sender setParameters warning: $e');
          }
        }
      }
      _lastAppliedSenderQuality = effectiveQuality;
    } catch (e) {
      debugPrint('[CALL] _optimizeSenderParameters error: $e');
    }
  }

  int _statsCheckCounter = 0;

  Future<void> _checkNetworkQuality() async {
    final pc = _pc;
    final id = callId;
    if (pc == null || id == null || (state != CallState.active && state != CallState.connecting)) {
      return;
    }
    if (++_statsCheckCounter % 2 != 0) return;

    try {
      if (!hasFirstRemoteFrame &&
          (remoteRenderer.renderVideo || remoteRenderer.videoWidth > 0)) {
        hasFirstRemoteFrame = true;
        notifyListeners();
      }
      if (!hasFirstLocalFrame &&
          (localRenderer.renderVideo || localRenderer.videoWidth > 0)) {
        hasFirstLocalFrame = true;
        notifyListeners();
      }

      if ((state == CallState.connecting || isReconnecting) && !isOnHold) {
        final liveConnState = await pc.getConnectionState();
        final liveIceState = await pc.getIceConnectionState();
        if (callId != id || _pc != pc) return;
        if (liveConnState != null) _latestPeerConnectionState = liveConnState;
        if (liveIceState != null) _latestIceConnectionState = liveIceState;

        final iceHealthy =
            liveIceState == RTCIceConnectionState.RTCIceConnectionStateConnected ||
                liveIceState == RTCIceConnectionState.RTCIceConnectionStateCompleted;
        final connConnected =
            liveConnState == RTCPeerConnectionState.RTCPeerConnectionStateConnected;
        final connDead =
            liveConnState == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
                liveConnState == RTCPeerConnectionState.RTCPeerConnectionStateClosed;
        if (connConnected || (iceHealthy && !connDead && _remoteDescSet)) {
          _onTransportConnected(pc, id);
          return;
        }
        if (isReconnecting &&
            _disconnectedSince != null &&
            DateTime.now().difference(_disconnectedSince!) >= reconnectTimeoutDuration) {
          _handlePermanentDisconnect(id);
          return;
        }
      }

      if (state != CallState.active) return;

      final reports = await pc.getStats();
      double? rtt;
      double? lossRatio;
      int? outboundVideoFrames;
      int? inboundVideoPackets;
      int? inboundAudioPackets;

      for (final report in reports) {
        final values = report.values;
        if (report.type == 'candidate-pair') {
          final pairState = values['state'];
          final nominated = values['nominated'];
          if (pairState == 'succeeded' ||
              pairState == 'in-progress' ||
              nominated == true ||
              nominated == 'true') {
            final crtt =
                values['currentRoundTripTime'] ?? values['roundTripTime'];
            if (crtt != null) {
              final val = double.tryParse(crtt.toString());
              if (val != null && val > 0) {
                rtt = val > 5 ? val / 1000.0 : val;
              }
            }
          }
        } else if (report.type == 'inbound-rtp' ||
            report.type == 'remote-inbound-rtp') {
          final kind = (values['kind'] ?? values['mediaType'])?.toString();
          final lost = int.tryParse(values['packetsLost']?.toString() ?? '');
          final received =
              int.tryParse(values['packetsReceived']?.toString() ?? '');
          if (lost != null && received != null && (received + lost) > 30) {
            lossRatio = lost / (received + lost);
          }
          if (report.type == 'inbound-rtp' && received != null) {
            if (kind == 'video') {
              inboundVideoPackets = (inboundVideoPackets ?? 0) + received;
            } else if (kind == 'audio') {
              inboundAudioPackets = (inboundAudioPackets ?? 0) + received;
            }
          }
        } else if (report.type == 'outbound-rtp') {
          final kind = (values['kind'] ?? values['mediaType'])?.toString();
          if (kind == 'video') {
            final frames = int.tryParse(values['framesSent']?.toString() ?? '') ??
                int.tryParse(values['packetsSent']?.toString() ?? '');
            if (frames != null) {
              outboundVideoFrames = (outboundVideoFrames ?? 0) + frames;
            }
          }
        }
      }

      CallNetworkQuality newQuality = CallNetworkQuality.good;
      if (rtt != null || lossRatio != null) {
        if ((rtt != null && rtt > 0.35) || (lossRatio != null && lossRatio > 0.08)) {
          newQuality = CallNetworkQuality.poor;
        } else if ((rtt != null && rtt > 0.18) ||
            (lossRatio != null && lossRatio > 0.03)) {
          newQuality = CallNetworkQuality.medium;
        } else {
          newQuality = CallNetworkQuality.good;
        }
      }

      if (networkQuality != newQuality) {
        networkQuality = newQuality;
        if (!isReconnecting && !isOnHold) {
          unawaited(_optimizeSenderParameters(pc, quality: newQuality));
        }
        notifyListeners();
      } else if (_lastAppliedSenderQuality != newQuality && !isReconnecting && !isOnHold) {
        unawaited(_optimizeSenderParameters(pc, quality: newQuality));
      }

      if (callType == CallType.video && !isReconnecting && !isOnHold) {
        _checkAndRecoverStalledVideo(
          pc,
          id,
          outboundVideoFrames: outboundVideoFrames,
          inboundVideoPackets: inboundVideoPackets,
          inboundAudioPackets: inboundAudioPackets,
        );
      }
    } catch (_) {}
  }

  void _checkAndRecoverStalledVideo(
    RTCPeerConnection pc,
    int id, {
    int? outboundVideoFrames,
    int? inboundVideoPackets,
    int? inboundAudioPackets,
  }) {
    if (camOn) {
      final videoTracks = _localStream?.getVideoTracks() ?? <MediaStreamTrack>[];
      final localTrackMuted =
          videoTracks.isNotEmpty && videoTracks.first.muted == true;
      final stalledFrames = outboundVideoFrames != null &&
          outboundVideoFrames <= _lastOutboundVideoFrames;
      if (localTrackMuted || stalledFrames) {
        _stalledOutboundVideoChecks++;
      } else {
        _stalledOutboundVideoChecks = 0;
      }
      if (outboundVideoFrames != null) {
        _lastOutboundVideoFrames = outboundVideoFrames;
      }
      if ((localTrackMuted && _stalledOutboundVideoChecks >= 2) ||
          _stalledOutboundVideoChecks >= 3) {
        _stalledOutboundVideoChecks = 0;
        unawaited(_recoverLocalVideoTrack(pc, id));
      }
    } else {
      _stalledOutboundVideoChecks = 0;
    }

    if (_videoRecoveryPendingAfterReconnect &&
        remoteVideoOn &&
        !isRemoteOnHold &&
        inboundAudioPackets != null &&
        inboundAudioPackets > _lastInboundAudioPackets &&
        inboundVideoPackets != null &&
        inboundVideoPackets <= _lastInboundVideoPackets) {
      _stalledInboundVideoChecks++;
      if (_stalledInboundVideoChecks >= 2) {
        _videoRecoveryPendingAfterReconnect = false;
        _stalledInboundVideoChecks = 0;
        unawaited(_recoverRemoteVideoStream(pc, id));
      }
    } else {
      _stalledInboundVideoChecks = 0;
    }
    if (inboundAudioPackets != null) {
      _lastInboundAudioPackets = inboundAudioPackets;
    }
    if (inboundVideoPackets != null) {
      _lastInboundVideoPackets = inboundVideoPackets;
    }
  }

  Future<void> _recoverLocalVideoTrack(RTCPeerConnection pc, int id) async {
    if (_isRefreshingLocalCamera || callId != id || _pc != pc || !camOn || isOnHold) {
      return;
    }
    final now = DateTime.now();
    if (_lastCameraRefreshAt != null &&
        now.difference(_lastCameraRefreshAt!).inSeconds < 12) {
      return;
    }
    _isRefreshingLocalCamera = true;
    _lastCameraRefreshAt = now;
    try {
      debugPrint('[CALL] Local video stalled/muted after reconnect; refreshing camera track...');
      final newStream = cameraStreamLoaderOverrideForTesting != null
          ? await cameraStreamLoaderOverrideForTesting!()
          : await navigator.mediaDevices.getUserMedia({
              'audio': false,
              'video': {
                'facingMode': isFrontCamera ? 'user' : 'environment',
                'width': {'ideal': 1280, 'max': 1280, 'min': 480},
                'height': {'ideal': 720, 'max': 720, 'min': 360},
                'frameRate': {'ideal': 24, 'max': 24, 'min': 15},
              },
            });
      if (callId != id || _pc != pc) {
        _stopStream(newStream);
        return;
      }
      final newTracks = newStream.getVideoTracks();
      if (newTracks.isEmpty) {
        _stopStream(newStream);
        return;
      }
      final newTrack = newTracks.first;
      newTrack.enabled = camOn;

      final oldTracks =
          List<MediaStreamTrack>.from(_localStream?.getVideoTracks() ?? const []);
      for (final old in oldTracks) {
        try {
          await _localStream?.removeTrack(old);
          await old.stop();
        } catch (_) {}
      }
      await _localStream?.addTrack(newTrack);

      final senders = await pc.getSenders();
      RTCRtpSender? videoSender;
      for (final sender in senders) {
        if (sender.track?.kind == 'video' || sender.senderId.contains('v')) {
          videoSender = sender;
          break;
        }
      }
      if (videoSender != null) {
        await videoSender.replaceTrack(newTrack);
      } else if (_localStream != null) {
        await pc.addTrack(newTrack, _localStream!);
      }

      if (localRenderer.textureId != null && _localStream != null) {
        try {
          await localRenderer.setSrcObject(stream: _localStream, trackId: newTrack.id);
        } catch (_) {
          localRenderer.srcObject = _localStream;
        }
      }
      await _optimizeSenderParameters(pc, quality: networkQuality);
      notifyListeners();
    } catch (e) {
      debugPrint('[CALL] _recoverLocalVideoTrack warning: $e');
    } finally {
      _isRefreshingLocalCamera = false;
    }
  }

  Future<void> _recoverRemoteVideoStream(RTCPeerConnection pc, int id) async {
    if (callId != id || _pc != pc || state != CallState.active || isOnHold) {
      return;
    }
    debugPrint('[CALL] Remote video stalled while audio flows; refreshing renderer & requesting keyframe...');
    try {
      final stream = remoteRenderer.srcObject;
      if (remoteRenderer.textureId != null && stream != null) {
        final vTracks = stream.getVideoTracks();
        if (vTracks.isNotEmpty) {
          try {
            await remoteRenderer.setSrcObject(stream: stream, trackId: vTracks.first.id);
          } catch (_) {
            remoteRenderer.srcObject = stream;
          }
        }
      }
    } catch (_) {}
    if (!_makingOffer && _canEmitImmediately()) {
      await _createOfferAndSignal(
        pc,
        id,
        iceRestart: false,
        ackTimeout: const Duration(seconds: 6),
      );
    }
  }

  Future<void> _onAccepted(Map<String, dynamic> d) async {
    if (_asInt(d['call_id']) != callId) return;
    _applyCallQuotaFromPayload(d);
    if (state != CallState.active) {
      _setState(CallState.connecting);
    }
    if (!isCaller) return;

    final id = callId!;
    await _prepared;
    final pc = _pc;
    if (pc == null || callId != id) return;

    await _createOfferAndSignal(pc, id, iceRestart: false);
  }

  void _applyCallQuotaFromPayload(Map<String, dynamic> d) {
    final hasKey =
        d.containsKey('remaining_seconds') || d.containsKey('remainingSeconds');
    if (!hasKey) return;
    final rawRemaining = d['remaining_seconds'] ?? d['remainingSeconds'];
    if (rawRemaining == null) {
      _clearCallCountdown();
      return;
    }
    final remaining = _asInt(rawRemaining);
    if (remaining == null) {
      _clearCallCountdown();
      return;
    }
    _seedCallCountdown(remaining);
  }

  void _seedCallCountdown(int remainingSeconds) {
    final clamped = remainingSeconds < 0 ? 0 : remainingSeconds;
    _callQuotaSeedSeconds = clamped;
    _warned60s = false;
    _warned30s = false;
    callQuotaWarningNotifier.value = null;
    _callQuotaStopwatch
      ..reset()
      ..start();
    _updateQuotaCountdownTick();
    _quotaTick?.cancel();
    _quotaTick = Timer.periodic(const Duration(seconds: 1), (_) {
      _updateQuotaCountdownTick();
    });
  }

  /// Ensures the 15-minute Free plan call countdown is running once a voice
  /// or video call becomes active, even if the socket accept payload omitted
  /// `remaining_seconds`.
  void ensureQuotaCountdownStarted() {
    final sub = SubscriptionService.instance;
    if (sub.isPro) {
      if (_callQuotaSeedSeconds != null) {
        _clearCallCountdown();
      }
      return;
    }
    if (_callQuotaSeedSeconds != null) return;
    final fallbackLimit = sub.current.callQuota.limitSeconds > 0
        ? sub.current.callQuota.limitSeconds
        : 900;
    final seed =
        _inviteRemainingSeconds ?? sub.remainingCallSeconds ?? fallbackLimit;
    _seedCallCountdown(seed);
  }

  void _updateQuotaCountdownTick() {
    final seed = _callQuotaSeedSeconds;
    if (seed == null) return;
    final left = (seed - _callQuotaStopwatch.elapsed.inSeconds).clamp(0, seed);
    if (callRemainingSecondsNotifier.value != left) {
      callRemainingSecondsNotifier.value = left;
    }
    if (left <= 60 && left > 30 && !_warned60s) {
      _warned60s = true;
      callQuotaWarningNotifier.value = 60;
    } else if (left <= 30 && left > 0 && !_warned30s) {
      _warned30s = true;
      callQuotaWarningNotifier.value = 30;
    }
    if (left <= 0 &&
        !_localQuotaTriggered &&
        state != CallState.idle &&
        state != CallState.ended &&
        !SubscriptionService.instance.isPro) {
      _localQuotaTriggered = true;
      unawaited(_handleLocalQuotaExceeded());
    }
  }

  Future<void> _handleLocalQuotaExceeded() async {
    final id = callId;
    final chId = chatHeadId;
    if (id == null || state == CallState.idle || state == CallState.ended) {
      return;
    }
    const msg = 'Your 15-minute free call limit has been reached.';
    endReasonMessage = msg;
    _setState(CallState.ended);

    _clearVideoRenderers();
    if (_localStream != null) {
      _stopStream(_localStream!);
      _localStream = null;
    }

    unawaited(
      _emit('call_end', {
        'call_id': id,
        'reason': 'quota_exceeded',
      }).catchError((_) => <String, dynamic>{}),
    );
    SubscriptionService.instance.markQuotaExhaustedLocally();
    unawaited(SubscriptionService.instance.refreshStatus());
    unawaited(CallKitService.instance.endCall(id.toString()));

    _cleanup(
      notifyEnd: CallEndInfo(
        id,
        chId ?? 0,
        'ended',
        null,
        reason: 'quota_exceeded',
      ),
    );
    _quotaExceededCtrl.add(
      CallQuotaExceededEvent(message: msg, callId: id),
    );
  }

  void _clearCallCountdown() {
    _quotaTick?.cancel();
    _quotaTick = null;
    _callQuotaStopwatch
      ..stop()
      ..reset();
    _callQuotaSeedSeconds = null;
    _warned60s = false;
    _warned30s = false;
    callRemainingSecondsNotifier.value = null;
    callQuotaWarningNotifier.value = null;
  }

  void _onPlanChangedMidCall(SubscriptionPlan plan) {
    if (state == CallState.idle || state == CallState.ended || callId == null) {
      return;
    }
    if (plan.isPro) {
      _clearCallCountdown();
      notifyListeners();
      return;
    }
    // User switched Pro -> Free mid-call and countdown was not showing yet.
    if (_callQuotaSeedSeconds == null && plan.callQuota.remainingSeconds != null) {
      final connectedElapsed =
          _connectedStopwatch.isRunning ? _connectedStopwatch.elapsed.inSeconds : 0;
      final remaining = (plan.callQuota.remainingSeconds! - connectedElapsed)
          .clamp(0, plan.callQuota.limitSeconds);
      _seedCallCountdown(remaining);
      notifyListeners();
    }
  }

  final List<Map<String, dynamic>> _pendingSignals = [];

  Future<void> _onSignal(Map<String, dynamic> d) async {
    if (_asInt(d['call_id']) != callId) return;
    final id = callId!;

    if (_prepared != null) {
      await _prepared;
    }

    final pc = _pc;
    if (pc == null || callId != id) {
      debugPrint('[CALL] Peer connection not ready for signal ${d['type']}. Queueing signal...');
      _pendingSignals.add(d);
      return;
    }

    await _processSignal(d, pc, id);
  }

  Future<void> _processPendingSignals() async {
    final pc = _pc;
    final id = callId;
    if (pc == null || id == null || _pendingSignals.isEmpty) return;

    final List<Map<String, dynamic>> toProcess = List.from(_pendingSignals);
    _pendingSignals.clear();

    for (final d in toProcess) {
      if (_asInt(d['call_id']) == id) {
        debugPrint('[CALL] Processing queued WebRTC signal: ${d['type']}');
        await _processSignal(d, pc, id);
      }
    }
  }

  Future<void> _processSignal(Map<String, dynamic> d, RTCPeerConnection pc, int id) async {
    final type = d['type'];
    final data = _map(d['data']);

    switch (type) {
      case 'offer':
        final sigState = pc.signalingState ?? await pc.getSignalingState();
        final offerCollision = _makingOffer ||
            (sigState != null && sigState != RTCSignalingState.RTCSignalingStateStable);
        if (offerCollision) {
          final glareWindowSeconds = activeSince != null ? 2 : 5;
          final recentConfirmedLocalOffer = _lastLocalOfferEmitted &&
              _lastLocalOfferAt != null &&
              DateTime.now().difference(_lastLocalOfferAt!).inSeconds < glareWindowSeconds;
          if (isCaller && recentConfirmedLocalOffer) {
            debugPrint('[CALL] Glare detected on caller with active local offer; ignoring colliding offer');
            return;
          }
          debugPrint('[CALL] Glare detected (isCaller=$isCaller, sigState=$sigState); rolling back local offer');
          try {
            await pc.setLocalDescription(RTCSessionDescription('', 'rollback'));
          } catch (e) {
            debugPrint('[CALL] Rollback warning: $e');
          }
        }
        _needsOfferResyncOnSocketReconnect = false;
        _pendingOutboundIce.clear();
        await pc.setRemoteDescription(RTCSessionDescription(data['sdp'], data['type']));
        _remoteDescSet = true;
        await _flushIce();
        final answer = await pc.createAnswer();
        await _setLocalDescriptionAndSignal(
          pc,
          answer,
          id,
          ackTimeout: isReconnecting ? const Duration(seconds: 6) : const Duration(seconds: 10),
        );
        break;

      case 'answer':
        final currentSigState = pc.signalingState ?? await pc.getSignalingState();
        if (currentSigState != null &&
            currentSigState != RTCSignalingState.RTCSignalingStateHaveLocalOffer &&
            currentSigState != RTCSignalingState.RTCSignalingStateHaveRemotePrAnswer) {
          debugPrint('[CALL] Ignoring answer in signalingState=$currentSigState');
          break;
        }
        await pc.setRemoteDescription(RTCSessionDescription(data['sdp'], data['type']));
        _remoteDescSet = true;
        await _flushIce();
        await _optimizeSenderParameters(pc, quality: networkQuality);
        break;

      case 'ice':
        final candidateData = _map(data['candidate'] is Map ? data['candidate'] : data);
        final candidateStr = candidateData['candidate'] ?? data['candidate'];
        final sdpMid = candidateData['sdpMid'] ?? data['sdpMid'];
        final sdpMLineIndex = _asInt(candidateData['sdpMLineIndex'] ?? data['sdpMLineIndex']);

        if (candidateStr != null) {
          final c = RTCIceCandidate(
            candidateStr.toString(),
            sdpMid?.toString(),
            sdpMLineIndex,
          );
          if (_remoteDescSet) {
            try {
              await pc.addCandidate(c);
            } catch (e) {
              debugPrint('[CALL] Error adding candidate: $e');
            }
          } else {
            _iceBuffer.add(c);
          }
        }
        break;

      case 'camera_facing':
        remoteIsFrontCamera = data['front'] == true;
        notifyListeners();
        break;

      case 'call_upgrade_requested':
      case 'request_video_switch':
      case 'video_switch_requested':
        _onUpgradeRequested(d);
        break;

      case 'call_upgraded':
      case 'video_switch_accepted':
        _onUpgraded(d);
        break;

      case 'call_upgrade_rejected':
      case 'video_switch_rejected':
        _onUpgradeRejected(d);
        break;

      case 'call_hold':
        isRemoteOnHold = data['hold'] == true;
        notifyListeners();
        break;
    }
  }

  void _onMediaState(Map<String, dynamic> d) {
    debugPrint('[CALL] media_state received: $d');
    if (_asInt(d['call_id']) != callId) return;
    if (d.containsKey('audio')) remoteAudioOn = d['audio'] == true;
    if (d.containsKey('video')) remoteVideoOn = d['video'] == true;
    if (d.containsKey('front')) remoteIsFrontCamera = d['front'] == true;
    if (d.containsKey('hold')) isRemoteOnHold = d['hold'] == true;
    notifyListeners();
  }

  void _onCallTypeSwitched(Map<String, dynamic> d) async {
    if (_asInt(d['call_id']) != callId) return;
    final typeStr = d['call_type']?.toString().toLowerCase();
    if (typeStr == 'video') {
      callType = CallType.video;
      final hasCam = await _ensureVideoTrack();
      if (hasCam) {
        camOn = true;
        for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
          t.enabled = true;
        }
        _sendMediaState();
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await _native('setCallType', {'isVideo': true});
      } else if (audioRoute == AudioRoute.earpiece && !hasConnectedHeadphones) {
        await setAudioRoute(AudioRoute.speaker);
      }
      notifyListeners();
    } else if (typeStr == 'voice') {
      callType = CallType.voice;
      camOn = false;
      for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
        t.enabled = false;
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        _native('setCallType', {'isVideo': false});
      } else {
        setAudioRoute(AudioRoute.earpiece);
      }
      notifyListeners();
    }
  }

  void _onEnded(Map<String, dynamic> d) {
    if (_asInt(d['call_id']) != callId) return;
    final statusStr = '${d['status']}'.toLowerCase();
    final reasonStr = d['reason']?.toString().toLowerCase();
    final isQuotaExceeded = reasonStr == 'quota_exceeded';

    _clearVideoRenderers();
    if (_localStream != null) {
      _stopStream(_localStream!);
      _localStream = null;
    }

    String message = 'Call ended';
    if (isQuotaExceeded) {
      final serverMsg = d['message']?.toString().trim();
      message = (serverMsg != null && serverMsg.isNotEmpty)
          ? serverMsg
          : '15-minute free call limit reached';
    } else if (statusStr == 'busy') {
      message = 'User is busy';
    } else if (statusStr == 'missed') {
      message = 'No answer';
    } else if (statusStr == 'rejected') {
      message = 'Call declined';
    } else if (statusStr == 'cancelled') {
      message = 'Call cancelled';
    }

    endReasonMessage = message;
    _setState(CallState.ended);
    notifyListeners();

    if (statusStr == 'missed' || statusStr == 'rejected' || statusStr == 'busy' || statusStr == 'cancelled') {
      CallHistoryViewState.onNewMissedCallReceived();
    }

    final endedCallId = callId;
    final endedChatHeadId = chatHeadId;

    if (isQuotaExceeded) {
      SubscriptionService.instance.markQuotaExhaustedLocally();
      unawaited(SubscriptionService.instance.refreshStatus());
      if (endedCallId != null) {
        unawaited(CallKitService.instance.endCall(endedCallId.toString()));
      }
      _cleanup(
        notifyEnd: CallEndInfo(
          endedCallId!,
          _asInt(d['chat_head_id']) ?? endedChatHeadId ?? 0,
          statusStr,
          _asInt(d['ended_by']),
          reason: reasonStr,
        ),
      );
      _quotaExceededCtrl.add(
        CallQuotaExceededEvent(message: message, callId: endedCallId),
      );
      return;
    }

    Timer(const Duration(milliseconds: 2200), () {
      if (callId == endedCallId) {
        _cleanup(
          notifyEnd: CallEndInfo(
            endedCallId!,
            _asInt(d['chat_head_id']) ?? endedChatHeadId ?? 0,
            statusStr,
            _asInt(d['ended_by']),
            reason: reasonStr,
          ),
        );
      }
    });
  }

  // =====================================================================
  // WebRTC setup
  // =====================================================================

  Future<void> _prepare(int id, CallType type) async {
    _clearVideoRenderers();
    camOn = type == CallType.video;
    remoteVideoOn = type == CallType.video;

    await _configureIosAudio(type);
    await initializeDefaultAudioRoute(type, callId: id);

    final ice = iceServersLoaderOverride != null
        ? await iceServersLoaderOverride!()
        : await ServerApiService.instance.getIceServers();
    _lastIceServers = List<dynamic>.from(ice);
    if (callId != id) return;

    MediaStream stream;
    try {
      stream = await navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
          'highpassFilter': true,
          'typingNoiseDetection': true,
        },
        'video': type == CallType.video
            ? {
                'facingMode': isFrontCamera ? 'user' : 'environment',
                'width': {'ideal': 1280, 'max': 1280, 'min': 480},
                'height': {'ideal': 720, 'max': 720, 'min': 360},
                'frameRate': {'ideal': 24, 'max': 24, 'min': 15},
              }
            : false,
      });
    } catch (e) {
      debugPrint('[CALL] Primary getUserMedia error: $e. Retrying with basic constraints...');
      try {
        stream = await navigator.mediaDevices.getUserMedia({
          'audio': {
            'echoCancellation': true,
            'noiseSuppression': true,
            'autoGainControl': true,
          },
          'video': type == CallType.video
              ? {
                  'facingMode': isFrontCamera ? 'user' : 'environment',
                  'width': {'ideal': 854, 'max': 854, 'min': 360},
                  'height': {'ideal': 480, 'max': 480, 'min': 270},
                  'frameRate': {'ideal': 24, 'max': 24, 'min': 15},
                }
              : false,
        });
      } catch (err) {
        debugPrint('[CALL] Secondary getUserMedia error: $err. Falling back to audio stream...');
        stream = await navigator.mediaDevices.getUserMedia({
          'audio': {
            'echoCancellation': true,
            'noiseSuppression': true,
            'autoGainControl': true,
          },
          'video': false,
        });
        camOn = false;
        if (type == CallType.video &&
            WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
          // Device likely answered from lock screen before unlock; retry camera on resume.
          _needsCameraRetryOnResume = true;
        } else {
          callType = CallType.voice;
        }
      }
    }

    if (callId != id) {
      _stopStream(stream);
      return;
    }
    _localStream = stream;
    localRenderer.srcObject = stream;
    micOn = true;
    camOn = type == CallType.video && stream.getVideoTracks().isNotEmpty;

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await initializeDefaultAudioRoute(type, callId: id);
    } else {
      try {
        await refreshAudioDevices();
        await _applyPreferredActiveAndroidRoute();
      } catch (e) {
        debugPrint('[CALL] Audio route setup warning: $e');
      }
    }

    final pc = await createPeerConnection({
      'iceServers': ice,
      'sdpSemantics': 'unified-plan',
    });
    if (callId != id) {
      await pc.close();
      _stopStream(stream);
      _localStream = null;
      return;
    }
    _pc = pc;
    _remoteDescSet = false;
    _iceBuffer.clear();

    pc.onDataChannel = (ch) => _setupDataChannel(ch);
    if (isCaller) {
      final ch = await pc.createDataChannel('meta', RTCDataChannelInit()..ordered = true);
      _setupDataChannel(ch);
    }

    _bindPeerConnectionCallbacks(pc, id);
    _startPeriodicStatsAndWatchdog();

    for (final t in stream.getTracks()) {
      await pc.addTrack(t, stream);
    }

    await _processPendingSignals();
  }

  void _startPeriodicStatsAndWatchdog() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      notifyListeners();
      unawaited(_checkNetworkQuality());
    });
  }

  void _bindPeerConnectionCallbacks(RTCPeerConnection pc, int id) {
    pc.onIceCandidate = (c) {
      if (c.candidate == null || callId != id || _pc != pc) return;
      final payload = {
        'call_id': id,
        'type': 'ice',
        'data': {
          'candidate': c.candidate,
          'sdpMid': c.sdpMid,
          'sdpMLineIndex': c.sdpMLineIndex,
        },
      };
      if (!_canEmitImmediately()) {
        if (_pendingOutboundIce.length < 24) {
          _pendingOutboundIce.add(payload);
        }
        return;
      }
      _emit('webrtc_signal', payload).catchError((_) => <String, dynamic>{});
    };

    pc.onTrack = (e) {
      if (callId != id || _pc != pc) return;
      if (e.streams.isNotEmpty) {
        final incomingStream = e.streams.first;
        try {
          if (remoteRenderer.textureId != null) {
            final streamChanged = remoteRenderer.srcObject?.id != incomingStream.id;
            if (streamChanged) {
              hasFirstRemoteFrame = false;
            }
            if (e.track.kind == 'video') {
              unawaited(
                remoteRenderer
                    .setSrcObject(stream: incomingStream, trackId: e.track.id)
                    .catchError((_) {
                  remoteRenderer.srcObject = incomingStream;
                }),
              );
            } else if (streamChanged) {
              remoteRenderer.srcObject = incomingStream;
            }
          }
        } catch (err) {
          debugPrint('[CALL] remoteRenderer attach warning: $err');
        }
        notifyListeners();
      }
    };

    pc.onIceConnectionState = (s) {
      if (callId != id || _pc != pc) return;
      _latestIceConnectionState = s;
      debugPrint('[CALL] ICE connection state -> $s (callId=$id, peerState=$_latestPeerConnectionState)');
      if (s == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          s == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _iceRestartGraceTimer?.cancel();
        _iceRestartGraceTimer = null;
        _iceRestartRetryTimer?.cancel();
        _iceRestartRetryTimer = null;
        if (_latestPeerConnectionState == null ||
            _latestPeerConnectionState == RTCPeerConnectionState.RTCPeerConnectionStateConnected ||
            (s == RTCIceConnectionState.RTCIceConnectionStateCompleted &&
                _latestPeerConnectionState != RTCPeerConnectionState.RTCPeerConnectionStateFailed &&
                _latestPeerConnectionState != RTCPeerConnectionState.RTCPeerConnectionStateClosed &&
                _latestPeerConnectionState != RTCPeerConnectionState.RTCPeerConnectionStateDisconnected)) {
          _onTransportConnected(pc, id);
        } else if (_latestPeerConnectionState != RTCPeerConnectionState.RTCPeerConnectionStateClosed &&
            _latestPeerConnectionState != RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          _scheduleVerifyTransportConnected(pc, id);
        }
      } else if (s == RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
        _verifyTransportConnectedTimer?.cancel();
        _verifyTransportConnectedTimer = null;
        if ((state == CallState.active || (state == CallState.connecting && _remoteDescSet)) && !isOnHold) {
          _onTransportDisconnected(pc, id, immediateRestart: false);
        }
      } else if (s == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _verifyTransportConnectedTimer?.cancel();
        _verifyTransportConnectedTimer = null;
        if ((state == CallState.active || (state == CallState.connecting && _remoteDescSet)) && !isOnHold) {
          _onTransportDisconnected(pc, id, immediateRestart: true);
        }
      }
    };

    pc.onConnectionState = (s) {
      if (callId != id || _pc != pc) return;
      _latestPeerConnectionState = s;
      debugPrint('[CALL] PeerConnection state -> $s (callId=$id, iceState=$_latestIceConnectionState)');
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _onTransportConnected(pc, id);
      } else if (s == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        _verifyTransportConnectedTimer?.cancel();
        _verifyTransportConnectedTimer = null;
        if ((state == CallState.active || (state == CallState.connecting && _remoteDescSet)) && !isOnHold) {
          _onTransportDisconnected(pc, id, immediateRestart: false);
        }
      } else if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _verifyTransportConnectedTimer?.cancel();
        _verifyTransportConnectedTimer = null;
        if (state == CallState.active || state == CallState.connecting) {
          if (!isOnHold) {
            _onTransportDisconnected(pc, id, immediateRestart: true);
          }
        }
      }
    };
  }

  void _scheduleVerifyTransportConnected(RTCPeerConnection pc, int id) {
    _verifyTransportConnectedTimer?.cancel();
    _verifyTransportConnectedTimer = Timer(transportConnectedVerifyDelay, () async {
      _verifyTransportConnectedTimer = null;
      if (callId != id || _pc != pc || state == CallState.idle || state == CallState.ended || isOnHold) {
        return;
      }
      RTCIceConnectionState? liveIce = _latestIceConnectionState;
      RTCPeerConnectionState? liveConn = _latestPeerConnectionState;
      try {
        liveIce = await pc.getIceConnectionState() ?? liveIce;
        liveConn = await pc.getConnectionState() ?? liveConn;
      } catch (_) {}
      if (callId != id || _pc != pc) return;
      if (liveConn != null) _latestPeerConnectionState = liveConn;
      if (liveIce != null) _latestIceConnectionState = liveIce;

      final iceConnected =
          liveIce == RTCIceConnectionState.RTCIceConnectionStateConnected ||
              liveIce == RTCIceConnectionState.RTCIceConnectionStateCompleted;
      final peerDead =
          liveConn == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
              liveConn == RTCPeerConnectionState.RTCPeerConnectionStateClosed;
      if (liveConn == RTCPeerConnectionState.RTCPeerConnectionStateConnected ||
          (iceConnected && !peerDead && (_remoteDescSet || state == CallState.active))) {
        _onTransportConnected(pc, id);
      }
    });
  }

  void _schedulePostSocketReconnectVerify(RTCPeerConnection pc, int id) {
    _postSocketReconnectTimer?.cancel();
    int? baselineInboundBytes;
    unawaited(() async {
      try {
        final reports = await pc.getStats();
        int total = 0;
        for (final r in reports) {
          if (r.type == 'inbound-rtp' || r.type == 'outbound-rtp') {
            final b = int.tryParse(r.values['bytesReceived']?.toString() ??
                    r.values['bytesSent']?.toString() ??
                    '') ??
                0;
            total += b;
          }
        }
        baselineInboundBytes = total;
      } catch (_) {}
    }());

    _postSocketReconnectTimer = Timer(postSocketReconnectVerifyDelay, () async {
      _postSocketReconnectTimer = null;
      if (callId != id || _pc != pc || state == CallState.idle || state == CallState.ended || isOnHold) {
        return;
      }
      RTCIceConnectionState? liveIce = _latestIceConnectionState;
      RTCPeerConnectionState? liveConn = _latestPeerConnectionState;
      int? currentBytes;
      try {
        liveIce = await pc.getIceConnectionState() ?? liveIce;
        liveConn = await pc.getConnectionState() ?? liveConn;
        final reports = await pc.getStats();
        int total = 0;
        for (final r in reports) {
          if (r.type == 'inbound-rtp' || r.type == 'outbound-rtp') {
            final b = int.tryParse(r.values['bytesReceived']?.toString() ??
                    r.values['bytesSent']?.toString() ??
                    '') ??
                0;
            total += b;
          }
        }
        currentBytes = total;
      } catch (_) {}
      if (callId != id || _pc != pc) return;
      if (liveIce != null) _latestIceConnectionState = liveIce;
      if (liveConn != null) _latestPeerConnectionState = liveConn;

      final mediaUnhealthy = _isPeerTransportUnhealthy() ||
          liveIce == RTCIceConnectionState.RTCIceConnectionStateChecking;
      final stalledTraffic = baselineInboundBytes != null &&
          currentBytes != null &&
          baselineInboundBytes! > 0 &&
          currentBytes <= baselineInboundBytes!;
      if (mediaUnhealthy || (state == CallState.active && stalledTraffic && !isRemoteOnHold)) {
        _onTransportDisconnected(pc, id, immediateRestart: true);
      }
    });
  }

  bool _isMediaHealthy() {
    final pState = _latestPeerConnectionState;
    final iState = _latestIceConnectionState;
    if (pState == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
        pState == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
        pState == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
      return false;
    }
    if (iState == RTCIceConnectionState.RTCIceConnectionStateDisconnected ||
        iState == RTCIceConnectionState.RTCIceConnectionStateFailed ||
        iState == RTCIceConnectionState.RTCIceConnectionStateClosed) {
      return false;
    }
    return pState == RTCPeerConnectionState.RTCPeerConnectionStateConnected ||
        iState == RTCIceConnectionState.RTCIceConnectionStateConnected ||
        iState == RTCIceConnectionState.RTCIceConnectionStateCompleted;
  }

  bool _isPeerTransportUnhealthy() {
    final pState = _latestPeerConnectionState;
    final iState = _latestIceConnectionState;
    return pState == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
        pState == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
        iState == RTCIceConnectionState.RTCIceConnectionStateDisconnected ||
        iState == RTCIceConnectionState.RTCIceConnectionStateFailed;
  }

  void _onTransportConnected(RTCPeerConnection pc, int id) {
    if (callId != id || _pc != pc) return;
    _iceRestartGraceTimer?.cancel();
    _iceRestartGraceTimer = null;
    _iceRestartRetryTimer?.cancel();
    _iceRestartRetryTimer = null;
    _reconnectTimeoutTimer?.cancel();
    _reconnectTimeoutTimer = null;
    _verifyTransportConnectedTimer?.cancel();
    _verifyTransportConnectedTimer = null;
    _postSocketReconnectTimer?.cancel();
    _postSocketReconnectTimer = null;

    final wasReconnecting = isReconnecting;
    isReconnecting = false;
    reconnectAttempt = 0;
    _disconnectedSince = null;
    _needsIceRestartOnSocketReconnect = false;
    _isRestartingIce = false;
    _stalledOutboundVideoChecks = 0;
    _stalledInboundVideoChecks = 0;

    if (wasReconnecting && callType == CallType.video) {
      _videoRecoveryPendingAfterReconnect = true;
      if (networkQuality == CallNetworkQuality.poor) {
        networkQuality = CallNetworkQuality.good;
      }
    }

    if (!isOnHold) {
      for (final t in _localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
        t.enabled = micOn;
      }
      if (callType == CallType.video) {
        for (final t in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
          t.enabled = camOn;
        }
        if (camOn) {
          _attachLocalRendererIfNeeded();
        }
      }
    }

    if (state != CallState.active) {
      activeSince ??= DateTime.now();
      if (!_connectedStopwatch.isRunning) {
        _connectedStopwatch.start();
      }
      _startPeriodicStatsAndWatchdog();
      _setState(CallState.active);
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        unawaited(_native('ensureAudioEnabled'));
        unawaited(_native('reapplyRoute'));
      }
    } else if (wasReconnecting) {
      if (_tick == null) {
        _startPeriodicStatsAndWatchdog();
      }
      if (defaultTargetPlatform == TargetPlatform.iOS && !isOnHold) {
        unawaited(_native('ensureAudioEnabled'));
        unawaited(_native('reapplyRoute'));
      } else if (!isOnHold) {
        _enforceActiveAudioRoute();
      }
    }

    _sendMediaState();
    _sendFacing();
    unawaited(_optimizeSenderParameters(pc, quality: networkQuality));
    notifyListeners();
  }

  void _onTransportDisconnected(
    RTCPeerConnection pc,
    int id, {
    required bool immediateRestart,
  }) {
    if (callId != id || _pc != pc || state == CallState.idle || state == CallState.ended || isOnHold) {
      return;
    }

    _disconnectedSince ??= DateTime.now();
    if (activeSince != null && !isReconnecting) {
      isReconnecting = true;
      notifyListeners();
    }

    _reconnectTimeoutTimer ??= Timer(reconnectTimeoutDuration, () {
      _reconnectTimeoutTimer = null;
      if (callId == id &&
          _pc == pc &&
          state != CallState.idle &&
          state != CallState.ended &&
          (_isPeerTransportUnhealthy() || isReconnecting || !isSocketConnected)) {
        debugPrint('[CALL] Reconnection timed out after ${reconnectTimeoutDuration.inSeconds}s. Ending call.');
        _handlePermanentDisconnect(id);
      }
    });

    if (immediateRestart) {
      _iceRestartGraceTimer?.cancel();
      _iceRestartGraceTimer = null;
      unawaited(_triggerIceRestart(pc, id));
    } else if (_iceRestartGraceTimer == null && !_isRestartingIce) {
      _iceRestartGraceTimer = Timer(iceDisconnectGraceDelay, () {
        _iceRestartGraceTimer = null;
        if (callId == id &&
            _pc == pc &&
            (state == CallState.active || state == CallState.connecting) &&
            !isOnHold &&
            (_isPeerTransportUnhealthy() || isReconnecting)) {
          unawaited(_triggerIceRestart(pc, id));
        }
      });
    }
  }

  Future<void> _triggerIceRestart(RTCPeerConnection pc, int id) async {
    if (callId != id || _pc != pc || state == CallState.idle || state == CallState.ended || isOnHold) {
      return;
    }
    if (_isRestartingIce || _makingOffer) {
      _scheduleIceRestartRetry(pc, id);
      return;
    }

    _isRestartingIce = true;
    reconnectAttempt++;
    if (activeSince != null && !isReconnecting) {
      isReconnecting = true;
    }
    notifyListeners();

    try {
      if (!_canEmitImmediately()) {
        _needsIceRestartOnSocketReconnect = true;
        if (emitOverrideForTesting == null) {
          SocketChatService.instance.connect(forceForCall: true);
        }
        _scheduleIceRestartRetry(pc, id);
        return;
      }

      List<dynamic> freshIce = _lastIceServers;
      try {
        freshIce = iceServersLoaderOverride != null
            ? await iceServersLoaderOverride!()
            : await ServerApiService.instance.getIceServers(
                timeout: const Duration(seconds: 4),
              );
        _lastIceServers = List<dynamic>.from(freshIce);
      } catch (_) {}

      if (callId != id || _pc != pc || state == CallState.idle || state == CallState.ended) {
        return;
      }

      try {
        await pc.setConfiguration({
          'iceServers': freshIce,
          'sdpSemantics': 'unified-plan',
        });
      } catch (e) {
        debugPrint('[CALL] setConfiguration during ICE restart warning: $e');
      }

      _pendingOutboundIce.clear();
      final sent = await _createOfferAndSignal(
        pc,
        id,
        iceRestart: true,
        ackTimeout: const Duration(seconds: 6),
      );
      if (!sent && callId == id && _pc == pc) {
        _needsIceRestartOnSocketReconnect = true;
      }
      if (callId == id &&
          _pc == pc &&
          state != CallState.idle &&
          state != CallState.ended &&
          (_isPeerTransportUnhealthy() || (isReconnecting && !_isMediaHealthy()))) {
        _scheduleIceRestartRetry(pc, id);
      }
    } finally {
      _isRestartingIce = false;
    }
  }

  void _scheduleIceRestartRetry(RTCPeerConnection pc, int id) {
    _iceRestartRetryTimer?.cancel();
    if (callId != id || _pc != pc || state == CallState.idle || state == CallState.ended) {
      return;
    }
    _iceRestartRetryTimer = Timer(iceRestartRetryInterval, () {
      _iceRestartRetryTimer = null;
      if (callId != id ||
          _pc != pc ||
          state == CallState.idle ||
          state == CallState.ended ||
          isOnHold) {
        return;
      }
      if (_needsIceRestartOnSocketReconnect ||
          _isPeerTransportUnhealthy() ||
          (isReconnecting && !_isMediaHealthy())) {
        unawaited(_triggerIceRestart(pc, id));
      }
    });
  }

  void _handlePermanentDisconnect(int id) {
    if (callId != id || state == CallState.idle || state == CallState.ended) {
      return;
    }
    _handleRemoteCallGone(id, message: 'Connection lost', reason: 'connection_lost');
  }

  void _handleRemoteCallGone(
    int id, {
    String message = 'Call ended',
    String reason = 'ended',
  }) {
    if (callId != id || state == CallState.idle || state == CallState.ended) {
      return;
    }
    final chId = chatHeadId ?? 0;
    endReasonMessage = message;
    _setState(CallState.ended);
    if (_canEmitImmediately()) {
      unawaited(
        _emit('call_end', {'call_id': id, 'reason': reason})
            .catchError((_) => <String, dynamic>{}),
      );
    }
    _cleanup(
      notifyEnd: CallEndInfo(id, chId, 'ended', null, reason: reason),
    );
  }

  bool _isTerminalCallError(CallException ce) {
    if (ce.status == 404 || ce.status == 410) return true;
    final msg = ce.message.toLowerCase();
    return msg.contains('ended') ||
        msg.contains('not found') ||
        msg.contains('not active') ||
        msg.contains('inactive');
  }

  bool _canEmitImmediately() {
    if (emitOverrideForTesting != null) return isSocketConnected;
    final socket = _socket ?? SocketChatService.instance.rawSocket;
    return socket != null && socket.connected;
  }

  void _flushOutboundIce(int id) {
    if (callId != id || _pendingOutboundIce.isEmpty || !_canEmitImmediately()) {
      return;
    }
    final toFlush = List<Map<String, dynamic>>.from(_pendingOutboundIce);
    _pendingOutboundIce.clear();
    for (final payload in toFlush) {
      if (_asInt(payload['call_id']) != id) continue;
      unawaited(_emit('webrtc_signal', payload).catchError((_) => <String, dynamic>{}));
    }
  }

  Future<void> _flushIce() async {
    final pc = _pc;
    if (pc == null) return;
    for (final c in List.of(_iceBuffer)) {
      try {
        await pc.addCandidate(c);
      } catch (e) {
        debugPrint('[CALL] Error adding candidate: $e');
      }
    }
    _iceBuffer.clear();
  }

  void _sendMediaState() {
    final id = callId;
    if (id == null) return;
    _sendFacing();
    if (!_canEmitImmediately()) return;
    _emit('call_media_state', {
      'call_id': id,
      'audio': micOn,
      'video': camOn,
      'front': isFrontCamera,
      'hold': isOnHold,
    }).catchError((_) => <String, dynamic>{});
  }

  void _playRingtone({required bool isOutgoing}) async {
    _stopRingtone();
    if (!isOutgoing && !inAppIncomingCallFallbackActive) {
      // System CallKit / Telecom handles native incoming ringtone cleanly without duplicate audio
      return;
    }
    if (!isOutgoing && inAppIncomingCallFallbackActive) {
      unawaited(HapticFeedback.heavyImpact());
      _incomingVibrationTimer = Timer.periodic(
        const Duration(milliseconds: 1400),
        (_) {
          if (state == CallState.incomingRinging && inAppIncomingCallFallbackActive) {
            unawaited(HapticFeedback.heavyImpact());
          } else {
            _incomingVibrationTimer?.cancel();
            _incomingVibrationTimer = null;
          }
        },
      );
    }
    final currentToken = ++_ringtoneToken;

    try {
      final player = AudioPlayer();
      _ringtonePlayer = player;

      if (defaultTargetPlatform != TargetPlatform.iOS) {
        await player.setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              stayAwake: true,
              contentType: AndroidContentType.music,
              usageType: AndroidUsageType.notificationRingtone,
              audioFocus: AndroidAudioFocus.gainTransient,
            ),
          ),
        );
      }
      // iOS: do NOT call setAudioContext. It rewrites the global AVAudioSession.

      if (_ringtoneToken != currentToken ||
          state == CallState.idle ||
          state == CallState.active ||
          state == CallState.connecting ||
          state == CallState.ended) {
        await player.stop();
        await player.dispose();
        if (_ringtonePlayer == player) _ringtonePlayer = null;
        return;
      }

      await player.setReleaseMode(ReleaseMode.loop);
      final soundFile = isOutgoing ? 'sounds/calling_ringtone.wav' : 'sounds/incoming_ringtone.wav';

      if (_ringtoneToken != currentToken ||
          state == CallState.idle ||
          state == CallState.active ||
          state == CallState.connecting ||
          state == CallState.ended) {
        await player.stop();
        await player.dispose();
        if (_ringtonePlayer == player) _ringtonePlayer = null;
        return;
      }

      try {
        await player.play(AssetSource(soundFile));
      } catch (_) {
        final fallback = isOutgoing ? 'sounds/sound_2.wav' : 'sounds/sound_1.wav';
        await player.play(AssetSource(fallback));
      }
    } catch (e) {
      debugPrint('[CALL] Ringtone exception: $e');
    }
  }

  void _stopRingtone() {
    _ringtoneToken++;
    _incomingVibrationTimer?.cancel();
    _incomingVibrationTimer = null;
    try {
      _ringtonePlayer?.stop();
      _ringtonePlayer?.dispose();
      _ringtonePlayer = null;
    } catch (_) {}
  }

  // =====================================================================
  // Helpers
  // =====================================================================

  void _cleanup({required CallEndInfo? notifyEnd}) {
    final hadConnectedCall = activeSince != null;
    final elapsedConnectedSeconds =
        (hadConnectedCall && _connectedStopwatch.isRunning)
            ? _connectedStopwatch.elapsed.inSeconds
            : 0;
    _stopRingtone();
    _tick?.cancel();
    _tick = null;
    _iceRestartGraceTimer?.cancel();
    _iceRestartGraceTimer = null;
    _iceRestartRetryTimer?.cancel();
    _iceRestartRetryTimer = null;
    _reconnectTimeoutTimer?.cancel();
    _reconnectTimeoutTimer = null;
    _verifyTransportConnectedTimer?.cancel();
    _verifyTransportConnectedTimer = null;
    _postSocketReconnectTimer?.cancel();
    _postSocketReconnectTimer = null;
    _clearCallCountdown();
    _inviteRemainingSeconds = null;
    _localQuotaTriggered = false;
    _connectedStopwatch
      ..stop()
      ..reset();

    _dc?.close();
    _dc = null;

    final pc = _pc;
    _pc = null;
    pc?.onIceCandidate = null;
    pc?.onTrack = null;
    pc?.onConnectionState = null;
    pc?.onIceConnectionState = null;
    pc?.close();

    final s = _localStream;
    _localStream = null;
    if (s != null) _stopStream(s);

    _clearVideoRenderers();
    hasFirstLocalFrame = false;
    hasFirstRemoteFrame = false;
    _prepared = null;
    _iceBuffer.clear();
    _pendingOutboundIce.clear();
    _pendingSignals.clear();
    _remoteDescSet = false;
    isReconnecting = false;
    reconnectAttempt = 0;
    _needsIceRestartOnSocketReconnect = false;
    _needsOfferResyncOnSocketReconnect = false;
    _socketHadDroppedDuringCall = false;
    _videoRecoveryPendingAfterReconnect = false;
    _isRestartingIce = false;
    _makingOffer = false;
    _lastLocalOfferEmitted = false;
    _lastLocalOfferAt = null;
    _disconnectedSince = null;
    _lastCameraRefreshAt = null;
    _lastOutboundVideoFrames = -1;
    _stalledOutboundVideoChecks = 0;
    _lastInboundVideoPackets = -1;
    _lastInboundAudioPackets = -1;
    _stalledInboundVideoChecks = 0;
    _isRefreshingLocalCamera = false;
    _latestPeerConnectionState = null;
    _latestIceConnectionState = null;
    _lastAppliedSenderQuality = CallNetworkQuality.unknown;

    final oldCallId = callId;
    final hadCall = oldCallId != null;

    if (oldCallId != null) {
      unawaited(CallKitService.instance.endCall(oldCallId.toString()));
    }

    callId = null;
    chatHeadId = null;
    peerId = null;
    networkQuality = CallNetworkQuality.unknown;
    _statsCheckCounter = 0;
    pendingVideoSwitchCaller = null;
    pendingUpgradeRequest = null;
    endReasonMessage = null;
    isCaller = false;
    isFrontCamera = true;
    remoteIsFrontCamera = true;
    activeSince = null;
    micOn = true;
    camOn = false;
    isOnHold = false;
    isRemoteOnHold = false;
    isUnholding = false;
    _micOnBeforeHold = true;
    _camOnBeforeHold = true;
    _audioConfiguredCallId = null;
    remoteAudioOn = true;
    remoteVideoOn = false;
    isMinimizedNotifier.value = false;
    allowOverlayOverCalculator = false;
    inAppIncomingCallFallbackActive = false;
    _needsCameraRetryOnResume = false;
    userSelectedAudioRoute = null;
    setKeepScreenOn(false);
    unawaited(_native('endCall'));

    if (hadCall) {
      _setState(CallState.ended);
      if (notifyEnd != null) _endCtrl.add(notifyEnd);
    }
    _setState(CallState.idle);
    SocketChatService.instance.disconnectIfNotAllowed();

    if (hadConnectedCall &&
        !SubscriptionService.instance.isPro &&
        elapsedConnectedSeconds > 0 &&
        notifyEnd?.reason != 'quota_exceeded') {
      SubscriptionService.instance.recordCallUsageLocally(
        elapsedConnectedSeconds,
      );
    }

    if (hadConnectedCall && ServerApiService.instance.authToken != null) {
      unawaited(SubscriptionService.instance.refreshStatus());
    }
  }

  void _failCall(int id, String why) {
    if (callId != id) return;
    debugPrint('[CALL] Call failed: $why');
    hangUp();
  }

  void _stopStream(MediaStream s) {
    for (final t in s.getTracks()) {
      t.stop();
    }
    s.dispose();
  }

  Future<bool> _ensurePermissions(CallType type) async {
    isRequestingPermissions = true;
    try {
      final perms = [Permission.microphone, if (type == CallType.video) Permission.camera];
      bool allGranted = true;
      bool permanentlyDenied = false;

      for (final p in perms) {
        var status = await p.status;
        if (!status.isGranted) {
          status = await p.request();
        }
        if (!status.isGranted && !status.isLimited) {
          allGranted = false;
        }
        if (status.isPermanentlyDenied) {
          permanentlyDenied = true;
        }
      }

      if (!allGranted) {
        if (permanentlyDenied) {
          _showPermissionDialog(type);
        } else {
          AppToast.show(
            type == CallType.video
                ? 'Camera & Microphone permission required for call'
                : 'Microphone permission required for call',
            isError: true,
          );
        }
        return false;
      }
      return true;
    } catch (e) {
      debugPrint('[CALL] Permission check error: $e');
      return true;
    } finally {
      isRequestingPermissions = false;
    }
  }

  void _showPermissionDialog(CallType type) {
    final navContext = navigatorKey.currentContext;
    if (navContext == null) return;
    final isVideo = type == CallType.video;

    unawaited(
      AppBottomSheet.showPermission(
        navContext,
        title:
            '${isVideo ? "Camera & Microphone" : "Microphone"} Permission Required',
        message:
            'This app requires ${isVideo ? "Camera and Microphone" : "Microphone"} permission to place or receive calls. Please grant permission in App Settings.',
        icon: isVideo ? CupertinoIcons.videocam_fill : CupertinoIcons.mic_fill,
        openSettingsLabel: 'Open Settings',
        onOpenSettings: openAppSettings,
      ),
    );
  }

  Future<Map<String, dynamic>> _emit(
    String event,
    Map<String, dynamic> payload, {
    Duration ackTimeout = const Duration(seconds: 10),
  }) async {
    if (emitOverrideForTesting != null) {
      return emitOverrideForTesting!(event, payload);
    }

    io.Socket? socket = _socket ?? SocketChatService.instance.rawSocket;

    if (socket == null || !socket.connected) {
      debugPrint('[CALL] Socket not connected for event $event. Connecting...');
      SocketChatService.instance.connect(forceForCall: true);

      final deadline = DateTime.now().add(const Duration(seconds: 7));
      while (DateTime.now().isBefore(deadline)) {
        socket = _socket ?? SocketChatService.instance.rawSocket;
        if (socket != null && socket.connected) {
          _socket = socket;
          attachSocket(socket);
          break;
        }
        await Future.delayed(const Duration(milliseconds: 150));
      }
    }

    if (socket == null || !socket.connected) {
      debugPrint('[CALL ERROR] Socket connection timeout for event $event');
      throw CallException(500, 'Socket not connected');
    }

    final c = Completer<Map<String, dynamic>>();
    socket.emitWithAck(event, payload, ack: (res) {
      final r = _map(res);
      final status = _asInt(r['status']) ?? 500;
      if (status >= 400) {
        final code = r['code']?.toString();
        final errData = r['data'] is Map ? _map(r['data']) : null;
        if (!c.isCompleted) {
          c.completeError(
            CallException(
              status,
              '${r['message'] ?? 'Server error'}',
              code: code,
              data: errData,
            ),
          );
        }
      } else {
        if (!c.isCompleted) c.complete(_map(r['data']));
      }
    });
    return c.future.timeout(
      ackTimeout,
      onTimeout: () => throw CallException(408, 'No response from server'),
    );
  }

  void _guard(FutureOr<void> Function() fn) {
    try {
      final r = fn();
      if (r is Future) {
        r.catchError((e) => debugPrint('[CALL] Handler error: $e'));
      }
    } catch (e) {
      debugPrint('[CALL] Handler error: $e');
    }
  }

  void _enforceActiveAudioRoute() {
    if (defaultTargetPlatform == TargetPlatform.iOS || isOnHold) return; // native owns iOS

    // Android path
    debugPrint('[AUDIO_LOG] Scheduling _enforceActiveAudioRoute (target route=$audioRoute, deviceId=$selectedAudioDeviceId)...');
    Future.delayed(const Duration(milliseconds: 250), () async {
      if (state == CallState.active && !isOnHold) {
        await refreshAudioDevices();
        await _applyPreferredActiveAndroidRoute();
      }
    });
    Future.delayed(const Duration(milliseconds: 700), () async {
      if (state == CallState.active && !isOnHold) {
        await refreshAudioDevices();
        await _applyPreferredActiveAndroidRoute();
      }
    });
  }

  static const MethodChannel _securityChannel = MethodChannel('com.shis.securecalc/security');

  Future<void> setKeepScreenOn(bool enable) async {
    try {
      debugPrint('[CALL] Setting keepScreenOn = $enable');
      await _securityChannel.invokeMethod('setKeepScreenOn', {'enable': enable});
    } catch (e) {
      debugPrint('[CALL] setKeepScreenOn error: $e');
    }
  }

  void _setState(CallState s) {
    state = s;
    if (s == CallState.outgoingRinging) {
      _playRingtone(isOutgoing: true);
      setKeepScreenOn(true);
    } else if (s == CallState.incomingRinging) {
      _playRingtone(isOutgoing: false);
      setKeepScreenOn(true);
    } else if (s == CallState.active) {
      _stopRingtone();
      ensureQuotaCountdownStarted();
      if (callId != null) {
        unawaited(CallKitService.instance.setCallConnected(callId!));
      }
      _enforceActiveAudioRoute();
      setKeepScreenOn(true);
    } else {
      _stopRingtone();
    }
    notifyListeners();
  }

  Map<String, dynamic> _map(dynamic v) =>
      v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

  int? _asInt(dynamic v) => v == null ? null : (v is int ? v : int.tryParse('$v'));
}
