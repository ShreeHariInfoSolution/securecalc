import 'package:flutter/widgets.dart';

import 'bubble_shape.dart';

/// Paints a [BubbleShape] with [color].
class BubblePainter extends CustomPainter {
  final Color color;
  final BubbleShape shape;

  static final Paint _paint = Paint()
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;

  const BubblePainter({
    required this.color,
    required this.shape,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (color.a == 0 || size.width <= 0 || size.height <= 0) return;
    _paint.color = color;
    if (shape.tail <= 0.0001) {
      final maxR = (size.height / 2).clamp(0.0, shape.radius);
      final bodyLeft = shape.isOutgoing ? 0.0 : shape.tailGutter;
      final bodyRight =
          shape.isOutgoing ? BubbleShape.mathMax(0.0, size.width - shape.tailGutter) : size.width;
      if (bodyRight <= bodyLeft) return;
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTRB(bodyLeft, 0, bodyRight, size.height),
          topLeft: Radius.circular(shape.topLeftRadius.clamp(0.0, maxR)),
          topRight: Radius.circular(shape.topRightRadius.clamp(0.0, maxR)),
          bottomLeft: Radius.circular(shape.bottomLeftRadius.clamp(0.0, maxR)),
          bottomRight: Radius.circular(shape.bottomRightRadius.clamp(0.0, maxR)),
        ),
        _paint,
      );
      return;
    }
    canvas.drawPath(shape.buildPath(size), _paint);
  }

  @override
  bool shouldRepaint(covariant BubblePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.shape != shape;
}

/// Legacy painter kept for backwards compatibility with existing callers
/// such as `MessageInfoPage` and `ChatPeekPreviewDialog`.
class IMessageBubblePainter extends CustomPainter {
  const IMessageBubblePainter({
    required this.color,
    required this.isOutgoing,
    this.showTail = true,
  });

  final Color color;
  final bool isOutgoing;
  final bool showTail;

  @override
  void paint(Canvas canvas, Size size) {
    if (color.a == 0) return;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    if (!showTail) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 0, size.width, size.height),
          const Radius.circular(16.0),
        ),
        paint,
      );
      return;
    }

    final shape = BubbleShape(
      isOutgoing: isOutgoing,
      tail: 1.0,
      radius: 16.0,
    );
    canvas.drawPath(shape.buildPath(size), paint);
  }

  @override
  bool shouldRepaint(covariant IMessageBubblePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.isOutgoing != isOutgoing ||
      oldDelegate.showTail != showTail;
}

class IMessageBottomCaptionPainter extends CustomPainter {
  const IMessageBottomCaptionPainter({
    required this.color,
    required this.isOutgoing,
    this.showTail = true,
  });

  final Color color;
  final bool isOutgoing;
  final bool showTail;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final w = size.width;
    final h = size.height;
    const r = 16.0;

    if (!showTail) {
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(0, 0, w, h),
          bottomLeft: const Radius.circular(r),
          bottomRight: const Radius.circular(r),
        ),
        paint,
      );
      return;
    }

    final path = Path();
    if (isOutgoing) {
      final mainW = w - 6.0;
      path.moveTo(0, 0);
      path.lineTo(mainW, 0);
      path.lineTo(mainW, h - 12);
      path.quadraticBezierTo(mainW, h - 2, w, h);
      path.quadraticBezierTo(mainW - 2, h, mainW - 14, h);
      path.lineTo(r, h);
      path.quadraticBezierTo(0, h, 0, h - r);
      path.lineTo(0, 0);
    } else {
      const startX = 6.0;
      path.moveTo(startX, 0);
      path.lineTo(w, 0);
      path.lineTo(w, h - r);
      path.quadraticBezierTo(w, h, w - r, h);
      path.lineTo(startX + 14, h);
      path.quadraticBezierTo(startX - 2, h, 0, h);
      path.quadraticBezierTo(startX, h - 2, startX, h - 12);
      path.lineTo(startX, 0);
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant IMessageBottomCaptionPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.isOutgoing != isOutgoing ||
      oldDelegate.showTail != showTail;
}

class IMessageBubbleClipper extends CustomClipper<Path> {
  final bool isOutgoing;
  final double radius;
  final bool showTail;

  const IMessageBubbleClipper({
    required this.isOutgoing,
    this.radius = 16.0,
    this.showTail = true,
  });

  @override
  Path getClip(Size size) {
    if (!showTail) {
      return Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(0, 0, size.width, size.height),
            Radius.circular(radius),
          ),
        );
    }
    return BubbleShape(
      isOutgoing: isOutgoing,
      tail: 1.0,
      radius: radius,
    ).buildPath(size);
  }

  @override
  bool shouldReclip(covariant IMessageBubbleClipper oldClipper) =>
      oldClipper.isOutgoing != isOutgoing ||
      oldClipper.radius != radius ||
      oldClipper.showTail != showTail;
}
