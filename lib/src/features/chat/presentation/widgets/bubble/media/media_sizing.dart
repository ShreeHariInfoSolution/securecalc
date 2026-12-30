import 'dart:math' as math;
import 'package:flutter/widgets.dart';

import '../bubble_metrics.dart';

/// Computes aspect-aware media bubble dimensions, clamping extreme panoramas /
/// tall screenshots and narrowing portrait photos instead of clipping to [maxW].
abstract final class MediaSizing {
  static Size of(double? aspect, double maxW) {
    final safeMaxW = maxW > 0 ? maxW : BubbleMetrics.maxMediaWidth;
    final a = (aspect != null && aspect.isFinite && aspect > 0 ? aspect : 4 / 3)
        .clamp(0.55, 1.8)
        .toDouble();
    var w = safeMaxW;
    var h = w / a;
    if (h > BubbleMetrics.maxMediaHeight) {
      h = BubbleMetrics.maxMediaHeight;
      w = h * a;
    }
    return Size(
      math.max(w, BubbleMetrics.minMediaWidth),
      math.max(h, BubbleMetrics.minMediaHeight),
    );
  }
}
