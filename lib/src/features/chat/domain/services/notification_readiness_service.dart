import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class NotificationReadinessStatus {
  final bool notificationsEnabled;
  final bool callChannelEnabled;
  final bool canUseFullScreenIntent;
  final bool canDrawOverlays;
  final String authorizationStatus;
  final int sdkInt;

  const NotificationReadinessStatus({
    this.notificationsEnabled = true,
    this.callChannelEnabled = true,
    this.canUseFullScreenIntent = true,
    this.canDrawOverlays = false,
    this.authorizationStatus = 'authorized',
    this.sdkInt = 0,
  });

  factory NotificationReadinessStatus.fromMap(Map<dynamic, dynamic> map) {
    return NotificationReadinessStatus(
      notificationsEnabled: map['notificationsEnabled'] != false,
      callChannelEnabled: map['callChannelEnabled'] != false,
      canUseFullScreenIntent: map['canUseFullScreenIntent'] != false,
      canDrawOverlays: map['canDrawOverlays'] == true,
      authorizationStatus:
          map['authorizationStatus']?.toString() ??
          (map['notificationsEnabled'] == false ? 'denied' : 'authorized'),
      sdkInt: int.tryParse(map['sdkInt']?.toString() ?? '0') ?? 0,
    );
  }

  bool get isAndroidCallBlocked => !notificationsEnabled || !callChannelEnabled;

  bool get isAndroidFullScreenBlocked => !canUseFullScreenIntent;

  bool get needsAttention =>
      !notificationsEnabled || !callChannelEnabled || !canUseFullScreenIntent;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is NotificationReadinessStatus &&
        other.notificationsEnabled == notificationsEnabled &&
        other.callChannelEnabled == callChannelEnabled &&
        other.canUseFullScreenIntent == canUseFullScreenIntent &&
        other.canDrawOverlays == canDrawOverlays &&
        other.authorizationStatus == authorizationStatus &&
        other.sdkInt == sdkInt;
  }

  @override
  int get hashCode => Object.hash(
        notificationsEnabled,
        callChannelEnabled,
        canUseFullScreenIntent,
        canDrawOverlays,
        authorizationStatus,
        sdkInt,
      );
}

class NotificationReadinessService {
  NotificationReadinessService._();
  static final NotificationReadinessService instance =
      NotificationReadinessService._();

  static const MethodChannel _securityChannel =
      MethodChannel('com.shis.securecalc/security');

  final ValueNotifier<NotificationReadinessStatus> statusNotifier =
      ValueNotifier<NotificationReadinessStatus>(
    const NotificationReadinessStatus(),
  );

  final ValueNotifier<bool> bannerDismissedNotifier = ValueNotifier<bool>(false);

  @visibleForTesting
  Future<Map<dynamic, dynamic>?> Function()? statusFetcherOverride;

  NotificationReadinessStatus get current => statusNotifier.value;

  Future<NotificationReadinessStatus> refresh({bool force = false}) async {
    try {
      Map<dynamic, dynamic>? raw;
      if (statusFetcherOverride != null) {
        raw = await statusFetcherOverride!.call();
      } else if (Platform.isAndroid || Platform.isIOS) {
        raw = await _securityChannel
            .invokeMapMethod<dynamic, dynamic>('getNotificationStatus');
      }
      if (raw != null) {
        final next = NotificationReadinessStatus.fromMap(raw);
        if (next != statusNotifier.value) {
          if (next.needsAttention &&
              (statusNotifier.value.notificationsEnabled != next.notificationsEnabled ||
                  statusNotifier.value.callChannelEnabled != next.callChannelEnabled)) {
            bannerDismissedNotifier.value = false;
          }
          statusNotifier.value = next;
        }
      }
    } catch (e) {
      debugPrint('[NotificationReadiness] refresh failed: $e');
    }
    return statusNotifier.value;
  }

  void dismissBanner() {
    bannerDismissedNotifier.value = true;
  }

  Future<void> openNotificationSettings({String? channelId}) async {
    try {
      await _securityChannel.invokeMethod('openNotificationSettings', {
        if (channelId != null && channelId.isNotEmpty) 'channelId': channelId,
      });
    } catch (e) {
      debugPrint('[NotificationReadiness] openNotificationSettings error: $e');
    }
  }

  Future<void> openFullScreenIntentSettings() async {
    try {
      await _securityChannel.invokeMethod('openFullScreenIntentSettings');
    } catch (e) {
      debugPrint('[NotificationReadiness] openFullScreenIntentSettings error: $e');
    }
  }

  Future<void> openOverlaySettings() async {
    try {
      await _securityChannel.invokeMethod('openOverlaySettings');
    } catch (e) {
      debugPrint('[NotificationReadiness] openOverlaySettings error: $e');
    }
  }

  @visibleForTesting
  void resetForTesting() {
    statusFetcherOverride = null;
    statusNotifier.value = const NotificationReadinessStatus();
    bannerDismissedNotifier.value = false;
  }
}
