import 'dart:ui' show lerpDouble;
import 'package:flutter/widgets.dart';

import 'bubble_grouping.dart';
import 'bubble_metrics.dart';

/// Describes the outline of an iMessage-style chat bubble with an
/// interpolatable tail ([tail] in `0.0..1.0`) and group-aware corner radii.
///
/// The [BubbleMetrics.tailGutter] (`6px`) is always reserved on the tail side
/// (`right` for outgoing, `left` for incoming) so content never shifts
/// horizontally when the tail animates in or out.
class BubbleShape {
  final bool isOutgoing;
  final double tail;
  final BubbleGroupPosition position;
  final double radius;
  final double smallRadius;
  final double tailGutter;

  const BubbleShape({
    required this.isOutgoing,
    this.tail = 1.0,
    this.position = BubbleGroupPosition.single,
    this.radius = BubbleMetrics.radius,
    this.smallRadius = BubbleMetrics.smallRadius,
    this.tailGutter = BubbleMetrics.tailGutter,
  });

  double get _t => tail.clamp(0.0, 1.0);

  double get topLeftRadius =>
      (!isOutgoing && !position.isFirst) ? smallRadius : radius;

  double get topRightRadius =>
      (isOutgoing && !position.isFirst) ? smallRadius : radius;

  double get bottomLeftRadius {
    if (!isOutgoing && !position.isLast) {
      return lerpDouble(smallRadius, radius, _t)!;
    }
    return radius;
  }

  double get bottomRightRadius {
    if (isOutgoing && !position.isLast) {
      return lerpDouble(smallRadius, radius, _t)!;
    }
    return radius;
  }

  Path buildPath(Size size) {
    final w = size.width;
    final h = size.height;
    final t = _t;

    if (w <= 0 || h <= 0) return Path();

    final maxR = (h / 2).clamp(0.0, radius);
    final tl = topLeftRadius.clamp(0.0, maxR);
    final tr = topRightRadius.clamp(0.0, maxR);
    final bl = bottomLeftRadius.clamp(0.0, maxR);
    final br = bottomRightRadius.clamp(0.0, maxR);

    final double bodyLeft = isOutgoing ? 0.0 : tailGutter;
    final double bodyRight = isOutgoing ? mathMax(0.0, w - tailGutter) : w;
    final double bodyW = mathMax(0.0, bodyRight - bodyLeft);

    if (t <= 0.0001 || bodyW <= 0) {
      return Path()
        ..addRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTRB(bodyLeft, 0, bodyRight, h),
            topLeft: Radius.circular(tl),
            topRight: Radius.circular(tr),
            bottomLeft: Radius.circular(bl),
            bottomRight: Radius.circular(br),
          ),
        );
    }

    final path = Path();
    if (isOutgoing) {
      final mainW = bodyRight;
      final tipX = w;
      final tailH = BubbleMetrics.tailTipHeight.clamp(0.0, h - tr);
      final tailBase = BubbleMetrics.tailBaseWidth.clamp(0.0, bodyW - bl);

      // De Casteljau split of rounded bottom-right corner at t=0 -> tail at t=1
      final p0x = mainW;
      final p0y = lerpDouble(h - br, h - tailH, t)!;
      final q0x = mainW;
      final q0y = lerpDouble(h - 0.5 * br, h - 2.0, t)!;
      final mx = lerpDouble(mainW - 0.25 * br, tipX, t)!;
      final my = lerpDouble(h - 0.25 * br, h, t)!;
      final q1x = lerpDouble(mainW - 0.5 * br, mainW - 2.0, t)!;
      final q1y = h;
      final p2x = lerpDouble(mainW - br, mainW - tailBase, t)!;
      final p2y = h;

      path.moveTo(tl, 0);
      path.lineTo(mainW - tr, 0);
      path.quadraticBezierTo(mainW, 0, mainW, tr);
      path.lineTo(p0x, p0y);
      path.quadraticBezierTo(q0x, q0y, mx, my);
      path.quadraticBezierTo(q1x, q1y, p2x, p2y);
      path.lineTo(bl, h);
      path.quadraticBezierTo(0, h, 0, h - bl);
      path.lineTo(0, tl);
      path.quadraticBezierTo(0, 0, tl, 0);
    } else {
      final startX = bodyLeft;
      final tailH = BubbleMetrics.tailTipHeight.clamp(0.0, h - tl);
      final tailBase = BubbleMetrics.tailBaseWidth.clamp(0.0, bodyW - br);

      final p0x = startX;
      final p0y = lerpDouble(h - bl, h - tailH, t)!;
      final q0x = startX;
      final q0y = lerpDouble(h - 0.5 * bl, h - 2.0, t)!;
      final mx = lerpDouble(startX + 0.25 * bl, 0.0, t)!;
      final my = lerpDouble(h - 0.25 * bl, h, t)!;
      final q1x = lerpDouble(startX + 0.5 * bl, startX + 2.0, t)!;
      final q1y = h;
      final p2x = lerpDouble(startX + bl, startX + tailBase, t)!;
      final p2y = h;

      path.moveTo(startX + tl, 0);
      path.lineTo(w - tr, 0);
      path.quadraticBezierTo(w, 0, w, tr);
      path.lineTo(w, h - br);
      path.quadraticBezierTo(w, h, w - br, h);
      path.lineTo(p2x, p2y);
      path.quadraticBezierTo(q1x, q1y, mx, my);
      path.quadraticBezierTo(q0x, q0y, p0x, p0y);
      path.lineTo(startX, tl);
      path.quadraticBezierTo(startX, 0, startX + tl, 0);
    }
    path.close();
    return path;
  }

  static double mathMax(double a, double b) => a > b ? a : b;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BubbleShape &&
          other.isOutgoing == isOutgoing &&
          other.tail == tail &&
          other.position == position &&
          other.radius == radius &&
          other.smallRadius == smallRadius &&
          other.tailGutter == tailGutter;

  @override
  int get hashCode =>
      Object.hash(isOutgoing, tail, position, radius, smallRadius, tailGutter);
}

/// Clips a child widget (such as borderless media or album grids) to [shape].
class BubbleShapeClipper extends CustomClipper<Path> {
  final BubbleShape shape;

  const BubbleShapeClipper(this.shape);

  @override
  Path getClip(Size size) => shape.buildPath(size);

  @override
  bool shouldReclip(covariant BubbleShapeClipper oldClipper) =>
      oldClipper.shape != shape;
}
