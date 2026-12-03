import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Native iOS Liquid Glass bottom tab bar backed by UIKit `UIGlassEffect` /
/// `UIGlassContainerEffect` (iOS 26+) with spring lens morphing, interactive
/// touch scrubbing, and SF Symbol transitions.
class IosLiquidGlassTabBar extends StatefulWidget {
  final int selectedIndex;
  final bool isDark;
  final Color primaryColor;
  final int chatsBadge;
  final int callsBadge;
  final String? avatarPath;
  final String? authToken;
  final double bottomInset;
  final ValueChanged<int> onTabSelected;

  const IosLiquidGlassTabBar({
    super.key,
    required this.selectedIndex,
    required this.isDark,
    required this.primaryColor,
    required this.chatsBadge,
    required this.callsBadge,
    this.avatarPath,
    this.authToken,
    this.bottomInset = 0,
    required this.onTabSelected,
  });

  @override
  State<IosLiquidGlassTabBar> createState() => _IosLiquidGlassTabBarState();
}

class _IosLiquidGlassTabBarState extends State<IosLiquidGlassTabBar> {
  static const String viewType = 'com.shis.securecalc/liquid_glass_tab_bar';

  MethodChannel? _channel;

  Map<String, dynamic> _buildStateParams({required bool animated}) {
    return <String, dynamic>{
      'selectedIndex': widget.selectedIndex,
      'isDark': widget.isDark,
      'primaryColor': widget.primaryColor.toARGB32(),
      'chatsBadge': widget.chatsBadge,
      'callsBadge': widget.callsBadge,
      'avatarPath': widget.avatarPath ?? '',
      'authToken': widget.authToken ?? '',
      'bottomInset': widget.bottomInset,
      'animated': animated,
    };
  }

  void _onPlatformViewCreated(int viewId) {
    final channel = MethodChannel('${viewType}_$viewId');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'onTabSelected') {
        final args = call.arguments;
        if (args is Map && args['index'] is int) {
          final index = args['index'] as int;
          if (mounted) {
            widget.onTabSelected(index);
          }
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant IosLiquidGlassTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex ||
        oldWidget.isDark != widget.isDark ||
        oldWidget.primaryColor != widget.primaryColor ||
        oldWidget.chatsBadge != widget.chatsBadge ||
        oldWidget.callsBadge != widget.callsBadge ||
        oldWidget.avatarPath != widget.avatarPath ||
        oldWidget.authToken != widget.authToken ||
        oldWidget.bottomInset != widget.bottomInset) {
      unawaited(
        _channel?.invokeMethod('updateState', _buildStateParams(animated: true)),
      );
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return UiKitView(
      viewType: viewType,
      layoutDirection: TextDirection.ltr,
      creationParams: _buildStateParams(animated: false),
      creationParamsCodec: const StandardMessageCodec(),
      hitTestBehavior: PlatformViewHitTestBehavior.translucent,
      gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
        Factory<EagerGestureRecognizer>(() => EagerGestureRecognizer()),
      },
      onPlatformViewCreated: _onPlatformViewCreated,
    );
  }
}
