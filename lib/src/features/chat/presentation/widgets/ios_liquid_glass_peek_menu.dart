import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

class IosLiquidGlassPeekMenuItem {
  final String id;
  final String title;
  final String sfSymbol;
  final bool isDestructive;
  final Color? iconColor;
  final bool dividerBefore;

  const IosLiquidGlassPeekMenuItem({
    required this.id,
    required this.title,
    required this.sfSymbol,
    this.isDestructive = false,
    this.iconColor,
    this.dividerBefore = false,
  });

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'title': title,
      'sfSymbol': sfSymbol,
      'isDestructive': isDestructive,
      if (iconColor != null) 'iconColor': iconColor!.toARGB32(),
      if (dividerBefore) 'dividerBefore': true,
    };
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is IosLiquidGlassPeekMenuItem &&
            other.id == id &&
            other.title == title &&
            other.sfSymbol == sfSymbol &&
            other.isDestructive == isDestructive &&
            other.iconColor == iconColor &&
            other.dividerBefore == dividerBefore);
  }

  @override
  int get hashCode =>
      Object.hash(id, title, sfSymbol, isDestructive, iconColor, dividerBefore);
}

/// Native iOS Liquid Glass peek context menu backed by `UIGlassEffect` (iOS 26+)
/// and `UIBlurEffect` fallback on older iOS versions, with native finger-slide
/// hover selection and haptic feedback.
class IosLiquidGlassPeekMenu extends StatefulWidget {
  final List<IosLiquidGlassPeekMenuItem> items;
  final double width;
  final double height;
  final double rowHeight;
  final double verticalPad;
  final double anchorX;
  final double cornerRadius;
  final bool isDark;
  final bool needsScroll;
  final double dragFade;
  final bool isClosing;
  final ValueChanged<String> onItemSelected;

  const IosLiquidGlassPeekMenu({
    super.key,
    required this.items,
    required this.width,
    required this.height,
    this.rowHeight = 42.0,
    this.verticalPad = 6.0,
    this.anchorX = 0.25,
    this.cornerRadius = 26.0,
    required this.isDark,
    this.needsScroll = false,
    this.dragFade = 1.0,
    this.isClosing = false,
    required this.onItemSelected,
  });

  @override
  State<IosLiquidGlassPeekMenu> createState() => _IosLiquidGlassPeekMenuState();
}

class _IosLiquidGlassPeekMenuState extends State<IosLiquidGlassPeekMenu> {
  static const String viewType = 'com.shis.securecalc/liquid_glass_peek_menu';

  MethodChannel? _channel;
  double _lastSentFade = 1.0;
  bool _sentClose = false;

  Map<String, dynamic> _buildStateParams() {
    return <String, dynamic>{
      'isDark': widget.isDark,
      'needsScroll': widget.needsScroll,
      'rowHeight': widget.rowHeight,
      'verticalPad': widget.verticalPad,
      'anchorX': widget.anchorX,
      'cornerRadius': widget.cornerRadius,
      'items': widget.items.map((e) => e.toMap()).toList(),
    };
  }

  void _onPlatformViewCreated(int viewId) {
    final channel = MethodChannel('${viewType}_$viewId');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      if (call.method == 'onItemSelected') {
        final args = call.arguments;
        if (args is Map && args['id'] is String) {
          widget.onItemSelected(args['id'] as String);
        }
      }
    });
    if ((widget.dragFade - 1.0).abs() > 0.01) {
      _lastSentFade = widget.dragFade;
      unawaited(
        channel.invokeMethod('setDragFade', {'fade': widget.dragFade}),
      );
    }
    if (widget.isClosing && !_sentClose) {
      _sentClose = true;
      unawaited(channel.invokeMethod('animateClose'));
    }
  }

  @override
  void didUpdateWidget(covariant IosLiquidGlassPeekMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isDark != widget.isDark ||
        oldWidget.needsScroll != widget.needsScroll ||
        oldWidget.rowHeight != widget.rowHeight ||
        oldWidget.verticalPad != widget.verticalPad ||
        oldWidget.anchorX != widget.anchorX ||
        oldWidget.cornerRadius != widget.cornerRadius ||
        !listEquals(oldWidget.items, widget.items)) {
      unawaited(_channel?.invokeMethod('updateState', _buildStateParams()));
    }
    if ((widget.dragFade - _lastSentFade).abs() > 0.01 ||
        (widget.dragFade == 1.0 && _lastSentFade != 1.0) ||
        (widget.dragFade == 0.0 && _lastSentFade != 0.0)) {
      _lastSentFade = widget.dragFade;
      unawaited(
        channel?.invokeMethod('setDragFade', {'fade': widget.dragFade}),
      );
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

  MethodChannel? get channel => _channel;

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
