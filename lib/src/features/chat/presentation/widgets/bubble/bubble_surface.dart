import 'package:flutter/material.dart';

import 'bubble_grouping.dart';
import 'bubble_metrics.dart';
import 'bubble_painter.dart';
import 'bubble_shape.dart';

/// Renders an iMessage-style bubble container with smoothly animated tail and
/// consistent [BubbleMetrics.tailGutter] spacing on the tail edge.
class BubbleSurface extends StatefulWidget {
  final bool isOutgoing;
  final bool showTail;
  final BubbleGroupPosition position;
  final Color color;
  final EdgeInsets padding;
  final BoxConstraints? constraints;
  final Duration duration;
  final Widget child;

  const BubbleSurface({
    super.key,
    required this.isOutgoing,
    required this.color,
    required this.child,
    this.showTail = true,
    this.position = BubbleGroupPosition.single,
    this.padding = EdgeInsets.zero,
    this.constraints,
    this.duration = const Duration(milliseconds: 180),
  });

  @override
  State<BubbleSurface> createState() => _BubbleSurfaceState();
}

class _BubbleSurfaceState extends State<BubbleSurface>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  late double _tailValue = widget.showTail ? 1.0 : 0.0;
  double _beginTail = 0.0;
  double _endTail = 0.0;

  @override
  void didUpdateWidget(covariant BubbleSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showTail != widget.showTail) {
      _beginTail = _tailValue;
      _endTail = widget.showTail ? 1.0 : 0.0;
      final c = _controller ??= AnimationController(
        vsync: this,
        duration: widget.duration,
      )..addListener(_onTick);
      c.duration = widget.duration;
      c.forward(from: 0.0);
    }
  }

  void _onTick() {
    final c = _controller;
    if (c == null) return;
    final t = Curves.easeOutCubic.transform(c.value);
    final next = _beginTail + (_endTail - _beginTail) * t;
    if (next != _tailValue) {
      setState(() => _tailValue = next);
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gutterLeft = widget.isOutgoing ? 0.0 : BubbleMetrics.tailGutter;
    final gutterRight = widget.isOutgoing ? BubbleMetrics.tailGutter : 0.0;
    final shape = BubbleShape(
      isOutgoing: widget.isOutgoing,
      tail: _tailValue,
      position: widget.position,
    );

    return CustomPaint(
      painter: BubblePainter(
        color: widget.color,
        shape: shape,
      ),
      child: Container(
        constraints: widget.constraints,
        padding: EdgeInsets.fromLTRB(
          widget.padding.left + gutterLeft,
          widget.padding.top,
          widget.padding.right + gutterRight,
          widget.padding.bottom,
        ),
        child: widget.child,
      ),
    );
  }
}

/// Clips a borderless media/album child directly into [BubbleShape] with an
/// animated tail, keeping the [BubbleMetrics.tailGutter] aligned.
class BubbleMediaClipSurface extends StatefulWidget {
  final bool isOutgoing;
  final bool showTail;
  final BubbleGroupPosition position;
  final Duration duration;
  final Widget child;

  const BubbleMediaClipSurface({
    super.key,
    required this.isOutgoing,
    required this.child,
    this.showTail = true,
    this.position = BubbleGroupPosition.single,
    this.duration = const Duration(milliseconds: 180),
  });

  @override
  State<BubbleMediaClipSurface> createState() => _BubbleMediaClipSurfaceState();
}

class _BubbleMediaClipSurfaceState extends State<BubbleMediaClipSurface>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  late double _tailValue = widget.showTail ? 1.0 : 0.0;
  double _beginTail = 0.0;
  double _endTail = 0.0;

  @override
  void didUpdateWidget(covariant BubbleMediaClipSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showTail != widget.showTail) {
      _beginTail = _tailValue;
      _endTail = widget.showTail ? 1.0 : 0.0;
      final c = _controller ??= AnimationController(
        vsync: this,
        duration: widget.duration,
      )..addListener(_onTick);
      c.duration = widget.duration;
      c.forward(from: 0.0);
    }
  }

  void _onTick() {
    final c = _controller;
    if (c == null) return;
    final t = Curves.easeOutCubic.transform(c.value);
    final next = _beginTail + (_endTail - _beginTail) * t;
    if (next != _tailValue) {
      setState(() => _tailValue = next);
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shape = BubbleShape(
      isOutgoing: widget.isOutgoing,
      tail: _tailValue,
      position: widget.position,
    );
    if (_tailValue <= 0.0001) {
      return ClipRRect(
        clipper: _BubbleRRectClipper(shape),
        child: widget.child,
      );
    }
    return ClipPath(
      clipper: BubbleShapeClipper(shape),
      child: widget.child,
    );
  }
}

class _BubbleRRectClipper extends CustomClipper<RRect> {
  final BubbleShape shape;

  const _BubbleRRectClipper(this.shape);

  @override
  RRect getClip(Size size) {
    final maxR = (size.height / 2).clamp(0.0, shape.radius);
    final bodyLeft = shape.isOutgoing ? 0.0 : shape.tailGutter;
    final bodyRight = shape.isOutgoing
        ? BubbleShape.mathMax(0.0, size.width - shape.tailGutter)
        : size.width;
    return RRect.fromRectAndCorners(
      Rect.fromLTRB(bodyLeft, 0, bodyRight, size.height),
      topLeft: Radius.circular(shape.topLeftRadius.clamp(0.0, maxR)),
      topRight: Radius.circular(shape.topRightRadius.clamp(0.0, maxR)),
      bottomLeft: Radius.circular(shape.bottomLeftRadius.clamp(0.0, maxR)),
      bottomRight: Radius.circular(shape.bottomRightRadius.clamp(0.0, maxR)),
    );
  }

  @override
  bool shouldReclip(covariant _BubbleRRectClipper oldClipper) =>
      oldClipper.shape != shape;
}
