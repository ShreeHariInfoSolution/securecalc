import 'dart:math' as math;
import 'package:flutter/widgets.dart';

/// Shared geometry and spacing constants for chat bubbles.
abstract final class BubbleMetrics {
  static const double radius = 18.0;
  static const double smallRadius = 5.0;
  static const double tailGutter = 6.0;
  static const double tailTipHeight = 12.0;
  static const double tailBaseWidth = 14.0;

  static const double mediaInset = 3.0;
  static const double docInset = 4.0;
  static const double mediaInnerRadius = radius - mediaInset; // 15.0
  static const double mediaCaptionBottomRadius = 4.0;
  static const double docInnerRadius = radius - docInset; // 14.0

  static const double maxMediaWidth = 290.0;
  static const double maxMediaHeight = 340.0;
  static const double minMediaWidth = 150.0;
  static const double minMediaHeight = 120.0;

  static double maxBubbleWidth(BuildContext context) =>
      MediaQuery.sizeOf(context).width * 0.74;

  static double maxMediaWidthOf(BuildContext context) =>
      math.min(MediaQuery.sizeOf(context).width * 0.72, maxMediaWidth);

  static double docCardWidthOf(BuildContext context) =>
      maxBubbleWidth(context) - docInset * 2 - tailGutter;
}
