import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/ios_camera_preview.dart';

void main() {
  testWidgets(
    'Full fills the display behind controls and fixed frames preserve their ratio',
    (tester) async {
      const screen = Size(440, 956);
      await tester.binding.setSurfaceSize(screen);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final mode in PhotoFrame.values) {
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: screen,
              padding: EdgeInsets.only(top: 62, bottom: 34),
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: CameraViewfinder(
                fullScreen: mode == PhotoFrame.full,
                photoLayout: mode != PhotoFrame.wide,
                aspectRatio: mode.ratio(screen),
                child: const SizedBox.expand(key: ValueKey('area')),
              ),
            ),
          ),
        );
        final size = tester.getSize(find.byKey(const ValueKey('area')));
        expect(size.aspectRatio, closeTo(mode.ratio(screen), .00001));
        if (mode == PhotoFrame.full) expect(size, screen);
      }
    },
  );

  for (final screen in const [
    Size(440, 956),
    Size(393, 852),
    Size(375, 667),
    Size(820, 1180),
  ]) {
    testWidgets('photo frame fits controls on $screen', (tester) async {
      await tester.binding.setSurfaceSize(screen);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final insets = screen.height > 700
          ? const EdgeInsets.only(top: 62, bottom: 34)
          : const EdgeInsets.only(top: 20);
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: screen, padding: insets),
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: CameraViewfinder(
              photoLayout: true,
              aspectRatio: IosCameraPreview.photoAspect,
              child: SizedBox.expand(key: ValueKey('frame')),
            ),
          ),
        ),
      );
      final frame = tester.getRect(find.byKey(const ValueKey('frame')));
      expect(frame.size.aspectRatio, closeTo(.75, .00001));
      expect(frame.top, greaterThanOrEqualTo(insets.top + 62));
      expect(
        frame.bottom,
        lessThanOrEqualTo(screen.height - insets.bottom - 156),
      );
      if (screen.width <= 440 && screen.height > 700) {
        expect(frame.width, screen.width);
      }
    });
  }

  const viewport = Size(300, 400);
  for (final size in const [
    Size(1920, 1080),
    Size(1080, 1920),
    Size(1200, 1200),
    Size(1600, 1200),
  ]) {
    testWidgets('portrait selfie keeps $size centered at a uniform scale', (
      tester,
    ) async {
      const key = ValueKey('texture');
      await tester.pumpWidget(
        Center(
          child: SizedBox.fromSize(
            size: viewport,
            child: IosCameraPreview(
              previewSize: size,
              child: const SizedBox.expand(key: key),
            ),
          ),
        ),
      );
      final frame = tester.getRect(find.byType(IosCameraPreview));
      final texture = tester.getRect(find.byKey(key));
      expect(frame.size.aspectRatio, IosCameraPreview.photoAspect);
      expect(texture.center, frame.center);
      expect(
        texture.width / texture.height,
        closeTo(size.shortestSide / size.longestSide, 1e-6),
      );
      expect(texture.width, greaterThanOrEqualTo(frame.width));
      expect(texture.height, greaterThanOrEqualTo(frame.height));
    });
  }

  test('tap maps back through the crop and front mirror', () {
    Offset map(Size size, [Size? textureSize]) => IosCameraPreview.focusPoint(
      previewSize: size,
      textureSize: textureSize,
      viewport: viewport,
      point: const Offset(0, 0),
      mirrored: true,
    );
    expect(map(const Size(1200, 1200)), const Offset(.875, 0));
    expect(map(const Size(1920, 1080)), const Offset(1, .125));
    // Square actual buffer from a 1920x1080 active format maps through 1:1 crop.
    expect(
      map(const Size(1920, 1080), const Size(1200, 1200)),
      const Offset(.875, 0),
    );
  });

  for (final textureSize in const [
    Size(1080, 1920),
    Size(1440, 1440),
    Size(1920, 1080),
  ]) {
    testWidgets(
      'actual textureSize $textureSize preserves buffer aspect ratio without stretching',
      (tester) async {
        const key = ValueKey('actual_texture');
        await tester.pumpWidget(
          Center(
            child: SizedBox.fromSize(
              size: viewport,
              child: IosCameraPreview(
                previewSize: const Size(1920, 1080),
                textureSize: textureSize,
                child: const SizedBox.expand(key: key),
              ),
            ),
          ),
        );
        final frame = tester.getRect(find.byType(IosCameraPreview));
        final texture = tester.getRect(find.byKey(key));
        expect(texture.center, frame.center);
        expect(
          texture.width / texture.height,
          closeTo(textureSize.width / textureSize.height, 1e-6),
        );
        expect(texture.width, greaterThanOrEqualTo(frame.width));
        expect(texture.height, greaterThanOrEqualTo(frame.height));
      },
    );
  }
}
