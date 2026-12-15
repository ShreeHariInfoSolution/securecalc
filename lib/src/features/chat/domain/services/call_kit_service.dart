import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_callkit_incoming/entities/android_params.dart';
import 'package:flutter_callkit_incoming/entities/call_event.dart';
import 'package:flutter_callkit_incoming/entities/call_kit_params.dart';
import 'package:flutter_callkit_incoming/entities/ios_params.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';

import 'call_service.dart';
import 'server_api_service.dart';
import 'socket_chat_service.dart';

String formatCallUuid(dynamic rawCallId) {
  if (rawCallId == null) return '00000000-0000-0000-0000-000000000000';
  final str = rawCallId.toString().trim();
  if (str.isEmpty) return '00000000-0000-0000-0000-000000000000';
  if (RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(str)) {
    return str;
  }
  final numId = int.tryParse(str) ?? str.hashCode;
  final hex = numId.abs().toRadixString(16).padLeft(12, '0');
  final safeHex = hex.length > 12 ? hex.substring(hex.length - 12) : hex;
  return '00000000-0000-0000-0000-$safeHex';
}

class CallKitService {
  CallKitService._();
  static final CallKitService instance = CallKitService._();
  static const MethodChannel _securityChannel = MethodChannel('com.shis.securecalc/security');

  final Set<String> _processedCallIds = {};
  bool _listenerInitialized = false;
  String? _pendingVoipToken;
  void Function(String token)? _onVoipTokenUpdated;

  void Function(String token)? get onVoipTokenUpdated => _onVoipTokenUpdated;
  set onVoipTokenUpdated(void Function(String token)? listener) {
    _onVoipTokenUpdated = listener;
    final pending = _pendingVoipToken;
    if (listener != null && pending != null && pending.isNotEmpty) {
      _pendingVoipToken = null;
      listener(pending);
    }
  }

  String? get pendingVoipToken => _pendingVoipToken;

  @visibleForTesting
  void handleVoipTokenForTesting(String token) {
    final trimmed = token.trim();
    if (trimmed.isEmpty) return;
    final cb = _onVoipTokenUpdated;
    if (cb != null) {
      _pendingVoipToken = null;
      cb(trimmed);
    } else {
      _pendingVoipToken = trimmed;
    }
  }

  @visibleForTesting
  void resetVoipTokenForTesting() {
    _pendingVoipToken = null;
    _onVoipTokenUpdated = null;
  }

  void _handleCallAccept(int callId, Map<String, dynamic> extra) {
    if (CallService.instance.callId == callId &&
        (CallService.instance.state == CallState.connecting ||
            CallService.instance.state == CallState.active)) {
      debugPrint('[CallKit] Call $callId is already connecting or active.');
      return;
    }

    final chatHeadId = int.tryParse(extra['chat_head_id']?.toString() ?? '0') ?? 0;
    final callerId = int.tryParse(extra['caller_id']?.toString() ?? '0') ?? 0;
    final rawType = extra['call_type']?.toString() ?? extra['type']?.toString();
    final isVideo = rawType == 'video' || rawType == '1' || extra['type'] == 1;
    final callerName = extra['caller_name']?.toString() ?? extra['nameCaller']?.toString() ?? 'Contact';
    final callerAvatar = (extra['avatar'] ?? extra['caller_avatar'])?.toString() ?? '';

    debugPrint('[CallKit] Processing call acceptance for callId: $callId (isVideo: $isVideo)');

    CallService.instance.allowOverlayOverCalculator = true;

    // Connect socket immediately for incoming call signaling
    SocketChatService.instance.connect(forceForCall: true);

    if (CallService.instance.callId == callId &&
        CallService.instance.state == CallState.incomingRinging) {
      if (callerAvatar.isNotEmpty && CallService.instance.peerAvatar.isEmpty) {
        CallService.instance.peerAvatar = callerAvatar;
      }
      CallService.instance.setMinimized(false);
      unawaited(CallService.instance.acceptCall().catchError((e) {
        debugPrint('[CallKit] acceptCall failed: $e');
      }));
      return;
    }

    // Setup call service for incoming background accept
    CallService.instance.setupIncomingFromBackground(
      callId: callId,
      chatHeadId: chatHeadId,
      callerId: callerId,
      callType: isVideo ? CallType.video : CallType.voice,
      callerName: callerName,
      callerAvatar: callerAvatar,
    );

    // Ensure call screen is shown full screen
    CallService.instance.setMinimized(false);

    // Trigger acceptance
    unawaited(CallService.instance.acceptCall().catchError((e) {
      debugPrint('[CallKit] acceptCall failed: $e');
    }));
  }

  int? _parseCallId(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    final direct = int.tryParse(str);
    if (direct != null && direct > 0) return direct;
    final uuidMatch = RegExp(
      r'^00000000-0000-0000-0000-([0-9a-fA-F]{12})$',
    ).firstMatch(str);
    if (uuidMatch != null) {
      final decoded = int.tryParse(uuidMatch.group(1)!, radix: 16);
      if (decoded != null && decoded > 0) return decoded;
    }
    return null;
  }

  bool handleNativeAcceptedCall(Map<String, dynamic> rawArgs) {
    final extra = rawArgs['extra'] is Map
        ? Map<String, dynamic>.from(rawArgs['extra'] as Map)
        : rawArgs;
    final callId = _parseCallId(
      extra['call_id'] ?? extra['callId'] ?? rawArgs['call_id'] ?? rawArgs['callId'] ?? rawArgs['id'],
    );
    if (callId == null) return false;
    _handleCallAccept(callId, extra);
    return true;
  }

  void _handleCallStart(Map<String, dynamic> extra) {
    if (CallService.instance.state != CallState.idle) {
      final rawType = extra['call_type']?.toString() ?? extra['type']?.toString();
      final isVideo = rawType == 'video' || rawType == '1' || extra['type'] == 1;
      if (isVideo) {
        debugPrint('[CallKit] Upgrading active call to video from native CallKit request');
        unawaited(CallService.instance.switchCallType(CallType.video));
      }
      return;
    }

    final chatHeadId = int.tryParse(extra['chat_head_id']?.toString() ?? '0') ?? 0;
    final callerId = int.tryParse(extra['caller_id']?.toString() ?? extra['peer_user_id']?.toString() ?? '0') ?? 0;
    final rawType = extra['call_type']?.toString() ?? extra['type']?.toString();
    final isVideo = rawType == 'video' || rawType == '1' || extra['type'] == 1;
    final name = extra['caller_name']?.toString() ?? extra['nameCaller']?.toString() ?? 'Contact';
    final avatar = extra['avatar']?.toString() ?? '';

    if (chatHeadId > 0) {
      debugPrint('[CallKit] Processing native call start for chatHeadId: $chatHeadId (isVideo: $isVideo)');
      unawaited(CallService.instance.startCall(
        chatHeadId: chatHeadId,
        type: isVideo ? CallType.video : CallType.voice,
        name: name,
        avatar: avatar,
        peerUserId: callerId > 0 ? callerId : null,
      ));
    }
  }

  Future<bool> _tryProcessActiveCalls() async {
    final calls = await FlutterCallkitIncoming.activeCalls();
    if (calls is List && calls.isNotEmpty) {
      for (final call in calls) {
        if (call is Map) {
          final isAccepted = call['isAccepted'] == true || call['accepted'] == true;
          final extra = call['extra'] is Map
              ? Map<String, dynamic>.from(call['extra'] as Map)
              : Map<String, dynamic>.from(call);
          final callId = _parseCallId(extra['call_id'] ?? extra['callId'] ?? call['id']);

          if (callId != null && isAccepted) {
            debugPrint('[CallKit] Found initial active accepted call on cold start: $callId');
            _handleCallAccept(callId, extra);
            return true;
          }
        }
      }
    }
    return false;
  }

  Future<bool> _tryConsumeNativePendingAcceptedCall() async {
    if (!Platform.isIOS && !Platform.isAndroid) return false;
    final pending = await _securityChannel.invokeMethod<dynamic>('consumePendingAcceptedCall');
    if (pending is Map) {
      final raw = Map<String, dynamic>.from(pending);
      if (handleNativeAcceptedCall(raw)) {
        debugPrint('[CallKit] Processed native pending accepted call on cold start');
        return true;
      }
    }
    return false;
  }

  Future<void> checkAndProcessInitialCall() async {
    try {
      if (await _tryProcessActiveCalls()) return;
      if (await _tryConsumeNativePendingAcceptedCall()) return;

      // On Android, TransparentActivity launches MainActivity concurrently with
      // sending the broadcast that persists isAccepted in SharedPreferences.
      // Re-check briefly in case the receiver finished right after initial launch.
      if (Platform.isAndroid) {
        await Future.delayed(const Duration(milliseconds: 350));
        if (CallService.instance.state == CallState.idle) {
          if (await _tryProcessActiveCalls()) return;
          await _tryConsumeNativePendingAcceptedCall();
        }
      }
    } catch (e) {
      debugPrint('[CallKit ERROR] Error checking initial active calls on cold start: $e');
    }
  }

  void initListener({void Function(Map<String, dynamic> data)? onAcceptNavigation}) {
    if (_listenerInitialized) return;
    _listenerInitialized = true;

    FlutterCallkitIncoming.onEvent.listen((CallEvent? event) async {
      if (event == null) return;
      debugPrint('[CallKit] Event received: ${event.event}, body: ${event.body}');

      final body = event.body is Map ? Map<String, dynamic>.from(event.body as Map) : <String, dynamic>{};
      final extra = body['extra'] is Map
          ? Map<String, dynamic>.from(body['extra'] as Map)
          : body;

      final callId = _parseCallId(extra['call_id'] ?? extra['callId'] ?? body['id']);

      switch (event.event) {
        case Event.actionDidUpdateDevicePushTokenVoip:
          final voipToken = (body['deviceTokenVoIP'] ?? body['token'])?.toString().trim();
          if (voipToken != null && voipToken.isNotEmpty) {
            debugPrint('[CallKit] VoIP token received via event (len=${voipToken.length})');
            final cb = _onVoipTokenUpdated;
            if (cb != null) {
              _pendingVoipToken = null;
              cb(voipToken);
            } else {
              _pendingVoipToken = voipToken;
            }
          }
          break;

        case Event.actionCallAccept:
          debugPrint('[CallKit] Call accepted by user for callId: $callId');
          if (callId != null) {
            _handleCallAccept(callId, extra);
            if (onAcceptNavigation != null) {
              onAcceptNavigation(extra);
            }
          }
          break;

        case Event.actionCallStart:
        case Event.actionCallCallback:
        case Event.actionCallCustom:
          debugPrint('[CallKit] Call action received natively for callId: $callId');
          _handleCallStart(extra);
          break;

        case Event.actionCallDecline:
          debugPrint('[CallKit] Call declined by user for callId: $callId');
          if (callId != null) {
            if (CallService.instance.state != CallState.idle &&
                CallService.instance.callId == callId) {
              unawaited(CallService.instance.rejectCall());
            } else {
              unawaited(ServerApiService.instance.rejectCallREST(callId));
            }
          }
          await endCall(callId?.toString() ?? '');
          break;

        case Event.actionCallEnded:
        case Event.actionCallTimeout:
          debugPrint('[CallKit] Call ended/timed out for callId: $callId');
          if (_matchesActiveCall(callId, body['id']) &&
              CallService.instance.state != CallState.idle) {
            unawaited(CallService.instance.hangUp());
          }
          break;

        case Event.actionCallToggleHold:
          final isOnHold = body['isOnHold'] == true;
          debugPrint('[CallKit] CallKit toggle hold=$isOnHold for callId: $callId');
          if (_matchesActiveCall(callId, body['id']) &&
              CallService.instance.state != CallState.idle) {
            unawaited(CallService.instance.handleNativeHoldChanged(isOnHold, fromCallKit: true));
          }
          break;

        case Event.actionCallToggleMute:
          final isMuted = body['isMuted'] == true;
          debugPrint('[CallKit] CallKit toggle mute=$isMuted for callId: $callId');
          if (_matchesActiveCall(callId, body['id']) &&
              CallService.instance.state != CallState.idle) {
            CallService.instance.handleNativeMuteChanged(isMuted);
          }
          break;

        case Event.actionCallToggleAudioSession:
          final isActivate = body['isActivate'] != false;
          debugPrint('[CallKit] Audio session toggle event received (isActivate=$isActivate) for callId: $callId');
          if (isActivate) {
            unawaited(CallService.instance.reapplyRoute());
          }
          break;

        default:
          break;
      }
    });

    unawaited(checkAndProcessInitialCall());
  }

  bool _matchesActiveCall(int? parsedCallId, dynamic bodyId) {
    final activeId = CallService.instance.callId;
    if (activeId == null) return false;
    if (parsedCallId != null && parsedCallId == activeId) return true;
    final bodyIdStr = bodyId?.toString().trim().toLowerCase() ?? '';
    if (bodyIdStr.isNotEmpty && bodyIdStr == formatCallUuid(activeId).toLowerCase()) {
      return true;
    }
    return false;
  }

  Future<void> showIncomingCall({
    required int callId,
    required int chatHeadId,
    required int callerId,
    required String callerName,
    required String callType,
    String? avatar,
  }) async {
    final callUuid = formatCallUuid(callId);
    if (_processedCallIds.contains(callUuid)) {
      debugPrint('[CallKit] Skipping duplicate incoming call show for callUuid: $callUuid');
      return;
    }

    try {
      final activeCalls = await FlutterCallkitIncoming.activeCalls();
      if (activeCalls is List) {
        final alreadyActive = activeCalls.any((c) {
          if (c is Map) {
            final idStr = c['id']?.toString().toLowerCase();
            return idStr == callUuid.toLowerCase();
          }
          return false;
        });
        if (alreadyActive) {
          debugPrint('[CallKit] Incoming call already active for callUuid=$callUuid; skipping duplicate show');
          _processedCallIds.add(callUuid);
          return;
        }
      }
    } catch (_) {}

    _processedCallIds.add(callUuid);

    // Keep cache reasonable size
    if (_processedCallIds.length > 50) {
      _processedCallIds.remove(_processedCallIds.first);
    }

    final isVideo = callType.toLowerCase() == 'video';

    final params = CallKitParams(
      id: callUuid,
      nameCaller: callerName.isNotEmpty ? callerName : 'Incoming Call',
      appName: 'Calculator',
      avatar: avatar ?? '',
      handle: isVideo ? 'Incoming Video Call' : 'Incoming Voice Call',
      type: isVideo ? 1 : 0,
      duration: 45000,
      textAccept: 'Accept',
      textDecline: 'Decline',
      extra: <String, dynamic>{
        'call_id': callId,
        'chat_head_id': chatHeadId,
        'caller_id': callerId,
        'caller_name': callerName,
        'call_type': callType,
        'avatar': avatar ?? '',
      },
      android: const AndroidParams(
        isCustomNotification: false,
        isShowLogo: false,
        ringtonePath: 'system_ringtone_default',
        backgroundColor: '#095544',
        actionColor: '#4CAF50',
        textColor: '#FFFFFF',
        isShowCallID: false,
        isShowFullLockedScreen: true,
      ),
      ios: IOSParams(
        iconName: 'AppIcon',
        handleType: 'generic',
        supportsVideo: isVideo,
        maximumCallGroups: 1,
        maximumCallsPerCallGroup: 1,
        configureAudioSession: false,   // NEW: AudioRouteManager owns the session
        supportsDTMF: true,
        supportsHolding: true,
        supportsGrouping: true,
        supportsUngrouping: true,
        ringtonePath: 'sound_1.wav',
      ),
    );

    try {
      final paramsMap = params.toJson();
      paramsMap['includesCallsInRecents'] = false;
      if (paramsMap['ios'] is Map) {
        (paramsMap['ios'] as Map<String, dynamic>)['includesCallsInRecents'] = false;
      } else {
        paramsMap['ios'] = <String, dynamic>{'includesCallsInRecents': false};
      }
      await const MethodChannel('flutter_callkit_incoming')
          .invokeMethod('showCallkitIncoming', paramsMap);
      debugPrint('[CallKit] Incoming call presented via CallKit (recents disabled) for callUuid: $callUuid');
    } catch (e) {
      debugPrint('[CallKit ERROR] Failed to show CallKit UI: $e');
    }
  }

  Future<void> startOutgoingCall({
    required int callId,
    required int chatHeadId,
    required int callerId,
    required String callerName,
    required String callType,
    String? avatar,
  }) async {
    final callUuid = formatCallUuid(callId);
    if (_processedCallIds.contains(callUuid)) {
      debugPrint('[CallKit] Skipping duplicate outgoing call start for callUuid: $callUuid');
      return;
    }
    _processedCallIds.add(callUuid);

    final isVideo = callType.toLowerCase() == 'video';

    final params = CallKitParams(
      id: callUuid,
      nameCaller: callerName.isNotEmpty ? callerName : 'Contact',
      appName: 'Calculator',
      avatar: avatar ?? '',
      handle: isVideo ? 'Outgoing Video Call' : 'Outgoing Voice Call',
      type: isVideo ? 1 : 0,
      duration: 45000,
      extra: <String, dynamic>{
        'call_id': callId,
        'chat_head_id': chatHeadId,
        'caller_id': callerId,
        'caller_name': callerName,
        'call_type': callType,
      },
      android: const AndroidParams(
        isCustomNotification: false,
        isShowLogo: false,
        ringtonePath: 'system_ringtone_default',
        backgroundColor: '#095544',
        actionColor: '#4CAF50',
        textColor: '#FFFFFF',
        isShowCallID: false,
        isShowFullLockedScreen: true,
      ),
      ios: IOSParams(
        iconName: 'AppIcon',
        handleType: 'generic',
        supportsVideo: isVideo,
        maximumCallGroups: 1,
        maximumCallsPerCallGroup: 1,
        configureAudioSession: false,
        supportsDTMF: true,
        supportsHolding: true,
        supportsGrouping: true,
        supportsUngrouping: true,
        ringtonePath: 'sound_1.wav',
      ),
    );

    try {
      final paramsMap = params.toJson();
      paramsMap['includesCallsInRecents'] = false;
      if (paramsMap['ios'] is Map) {
        (paramsMap['ios'] as Map<String, dynamic>)['includesCallsInRecents'] = false;
      } else {
        paramsMap['ios'] = <String, dynamic>{'includesCallsInRecents': false};
      }
      await const MethodChannel('flutter_callkit_incoming')
          .invokeMethod('startCall', paramsMap);
      debugPrint('[CallKit] Outgoing call presented via CallKit (recents disabled) for callUuid: $callUuid');
    } catch (e) {
      debugPrint('[CallKit ERROR] Failed to start CallKit outgoing call: $e');
    }
  }

  Future<void> setCallConnected(dynamic callId) async {
    try {
      final callUuid = formatCallUuid(callId);
      if (callUuid.isNotEmpty) {
        await FlutterCallkitIncoming.setCallConnected(callUuid);
        debugPrint('[CallKit] Set call connected for callUuid: $callUuid');
      }
      if (Platform.isIOS) {
        try {
          await _securityChannel.invokeMethod('setFallbackCallConnected', {
            'callId': int.tryParse(callId?.toString() ?? ''),
          });
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[CallKit ERROR] Failed to set CallKit call connected: $e');
    }
  }

  Future<void> setCallOnHold(dynamic callId, bool isOnHold) async {
    try {
      final callUuid = formatCallUuid(callId);
      if (Platform.isIOS && callUuid.isNotEmpty) {
        await FlutterCallkitIncoming.holdCall(callUuid, isOnHold: isOnHold);
        try {
          await _securityChannel.invokeMethod('setFallbackCallHold', {
            'callId': int.tryParse(callId?.toString() ?? ''),
            'isOnHold': isOnHold,
          });
        } catch (_) {}
        debugPrint('[CallKit] Set CallKit hold=$isOnHold for callUuid: $callUuid');
      }
    } catch (e) {
      debugPrint('[CallKit ERROR] Failed to set CallKit hold: $e');
    }
  }

  Future<void> endCall(dynamic callId) async {
    try {
      final callUuid = formatCallUuid(callId);
      if (callUuid.isNotEmpty) {
        await FlutterCallkitIncoming.endCall(callUuid);
      }
      await FlutterCallkitIncoming.endAllCalls();
      if (Platform.isIOS) {
        try {
          await _securityChannel.invokeMethod('endFallbackCall', {
            'callId': int.tryParse(callId?.toString() ?? ''),
          });
        } catch (_) {}
      } else if (Platform.isAndroid) {
        try {
          await _securityChannel.invokeMethod('dismissNativeIncomingCall', {
            'callId': int.tryParse(callId?.toString() ?? ''),
          });
        } catch (_) {}
      }
      debugPrint('[CallKit] Ended CallKit for callUuid: $callUuid');
    } catch (e) {
      debugPrint('[CallKit ERROR] Failed to end CallKit call: $e');
    }
  }

  Future<void> clearAll() async {
    try {
      await FlutterCallkitIncoming.endAllCalls();
      if (Platform.isIOS) {
        try {
          await _securityChannel.invokeMethod('endFallbackCall', {'callId': null});
        } catch (_) {}
      } else if (Platform.isAndroid) {
        try {
          await _securityChannel.invokeMethod('dismissNativeIncomingCall', {'callId': null});
        } catch (_) {}
      }
      _processedCallIds.clear();
    } catch (_) {}
  }
}
