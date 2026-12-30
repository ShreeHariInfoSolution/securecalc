import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

/// Native iOS Liquid Glass reaction capsule pill backed by `UIGlassEffect`
/// (iOS 26+) and `UIBlurEffect` material fallback on older iOS versions.
class IosLiquidGlassReactionBar extends StatefulWidget {
  final List<String> emojis;
  final String? currentReaction;
  final bool isDark;
  final double width;
  final double height;
  final double anchorX;
  final bool isClosing;
  final ValueChanged<String> onEmojiSelected;
  final VoidCallback onMoreTap;

  const IosLiquidGlassReactionBar({
    super.key,
    required this.emojis,
    this.currentReaction,
    required this.isDark,
    required this.width,
    required this.height,
    this.anchorX = 0.85,
    this.isClosing = false,
    required this.onEmojiSelected,
    required this.onMoreTap,
  });

  @override
  State<IosLiquidGlassReactionBar> createState() =>
      _IosLiquidGlassReactionBarState();
}

class _IosLiquidGlassReactionBarState extends State<IosLiquidGlassReactionBar> {
  static const String viewType =
      'com.shis.securecalc/liquid_glass_reaction_bar';

  MethodChannel? _channel;
  bool _sentClose = false;

  Map<String, dynamic> _buildStateParams() {
    return <String, dynamic>{
      'isDark': widget.isDark,
      'emojis': widget.emojis,
      'currentReaction': widget.currentReaction,
      'anchorX': widget.anchorX,
    };
  }

  void _onPlatformViewCreated(int viewId) {
    final channel = MethodChannel('${viewType}_$viewId');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      switch (call.method) {
        case 'onEmojiSelected':
          final args = call.arguments;
          if (args is Map && args['emoji'] is String) {
            widget.onEmojiSelected(args['emoji'] as String);
          }
          break;
        case 'onMoreTap':
          widget.onMoreTap();
          break;
      }
    });
    if (widget.isClosing && !_sentClose) {
      _sentClose = true;
      unawaited(channel.invokeMethod('animateClose'));
    }
  }

  @override
  void didUpdateWidget(covariant IosLiquidGlassReactionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isDark != widget.isDark ||
        oldWidget.currentReaction != widget.currentReaction ||
        oldWidget.anchorX != widget.anchorX ||
        !listEquals(oldWidget.emojis, widget.emojis)) {
      unawaited(_channel?.invokeMethod('updateState', _buildStateParams()));
    }
    if (widget.isClosing && !_sentClose) {
      _sentClose = true;
      unawaited(_channel?.invokeMethod('animateClose'));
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
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: UiKitView(
        viewType: viewType,
        layoutDirection: TextDirection.ltr,
        creationParams: _buildStateParams(),
        creationParamsCodec: const StandardMessageCodec(),
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
        gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
          Factory<EagerGestureRecognizer>(() => EagerGestureRecognizer()),
        },
        onPlatformViewCreated: _onPlatformViewCreated,
      ),
    );
  }
}
