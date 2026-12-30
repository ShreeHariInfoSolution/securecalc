import 'package:flutter/widgets.dart';

/// AVFoundation rotates the texture to portrait and mirrors the front feed.
class IosCameraPreview extends StatelessWidget {
  const IosCameraPreview({
    super.key,
    required this.previewSize,
    this.textureSize,
    required this.child,
  });

  static const photoAspect = 3 / 4;
  final Size previewSize;
  final Size? textureSize;
  final Widget child;

  static Size effectiveSourceSize(Size previewSize, [Size? textureSize]) {
    if (textureSize != null &&
        textureSize.width > 0 &&
        textureSize.height > 0) {
      return textureSize;
    }
    return Size(previewSize.shortestSide, previewSize.longestSide);
  }

  @override
  Widget build(BuildContext context) {
    final source = effectiveSourceSize(previewSize, textureSize);
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: source.width,
        height: source.height,
        child: child,
      ),
    );
  }

  /// Undo the centered crop and preview mirror for normalized camera coordinates.
  static Offset focusPoint({
    required Size previewSize,
    Size? textureSize,
    required Size viewport,
    required Offset point,
    required bool mirrored,
  }) {
    final source = effectiveSourceSize(previewSize, textureSize);
    final visible = applyBoxFit(BoxFit.cover, source, viewport).source;
    final crop = Alignment.center.inscribe(visible, Offset.zero & source);
    final x = (crop.left + point.dx * crop.width) / source.width;
    final y = (crop.top + point.dy * crop.height) / source.height;
    return Offset(mirrored ? 1 - x : x, y);
  }
}

enum PhotoFrame {
  full('Full'),
  wide('9:16'),
  standard('3:4'),
  square('1:1');

  const PhotoFrame(this.label);
  final String label;

  double ratio(Size screen) => switch (this) {
    full => screen.aspectRatio,
    wide => 9 / 16,
    standard => IosCameraPreview.photoAspect,
    square => 1,
  };
}

/// Keep the photo full width on phones. The zoom dial can overlay the lower
/// edge on short screens, but the shutter and mode row stay below the image.
class CameraViewfinder extends StatelessWidget {
  const CameraViewfinder({
    super.key,
    this.fullScreen = false,
    required this.photoLayout,
    required this.aspectRatio,
    required this.child,
  });

  final bool fullScreen;
  final bool photoLayout;
  final double aspectRatio;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (fullScreen) return SizedBox.expand(child: child);
    final frame = AspectRatio(
      aspectRatio: aspectRatio,
      child: ClipRRect(borderRadius: BorderRadius.circular(18), child: child),
    );
    if (!photoLayout) return Center(child: frame);

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final spare =
              constraints.maxHeight - constraints.maxWidth / aspectRatio;
          // Reserve the full control deck when possible. On wider devices
          // constrain the frame by height instead of stretching its contents.
          final bottom = (spare - 62).clamp(156.0, 206.0);
          return Padding(
            padding: EdgeInsets.only(top: 62, bottom: bottom),
            child: Center(child: frame),
          );
        },
      ),
    );
  }
}