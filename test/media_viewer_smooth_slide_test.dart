import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_message.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_media_viewer.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/photo_gallery_viewer.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/smooth_viewer_image.dart';

/// Creates a valid RGBA PNG file on disk with deterministic pixel color and size.
File _writeSolidPng(
  Directory dir,
  String name, {
  int width = 32,
  int height = 24,
  int r = 200,
  int g = 60,
  int b = 40,
}) {
  final rawRows = BytesBuilder(copy: false);
  for (var y = 0; y < height; y++) {
    rawRows.addByte(0); // filter type 0 (None)
    for (var x = 0; x < width; x++) {
      rawRows.addByte(r);
      rawRows.addByte(g);
      rawRows.addByte(b);
      rawRows.addByte(255);
    }
  }
  final idatData = zlib.encode(rawRows.takeBytes());

  Uint8List chunk(String type, List<int> data) {
    final typeBytes = type.codeUnits;
    final body = BytesBuilder(copy: false)
      ..add(typeBytes)
      ..add(data);
    final payload = body.toBytes();
    final crc = _crc32(payload);
    final out = BytesBuilder(copy: false)
      ..add(_u32(data.length))
      ..add(payload)
      ..add(_u32(crc));
    return out.toBytes();
  }

  final ihdr = BytesBuilder(copy: false)
    ..add(_u32(width))
    ..add(_u32(height))
    ..add([8, 6, 0, 0, 0]); // 8-bit RGBA

  final png = BytesBuilder(copy: false)
    ..add([137, 80, 78, 71, 13, 10, 26, 10])
    ..add(chunk('IHDR', ihdr.toBytes()))
    ..add(chunk('IDAT', idatData))
    ..add(chunk('IEND', const []));

  final file = File('${dir.path}${Platform.pathSeparator}$name');
  file.writeAsBytesSync(png.toBytes(), flush: true);
  return file;
}

List<int> _u32(int v) => [
      (v >> 24) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 8) & 0xFF,
      v & 0xFF,
    ];

int _crc32(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final byte in bytes) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
    }
  }
  return crc ^ 0xFFFFFFFF;
}

ChatMessage _imgMsg(String id, String path, {int minutesOffset = 0}) => ChatMessage(
      id: id,
      senderId: 'peer',
      content: 'photo',
      timestamp: DateTime(2026, 1, 1, 12, 0).add(Duration(minutes: minutesOffset)),
      type: 'image/png',
      mediaUrl: path,
      fileName: path.split(Platform.pathSeparator).last,
    );

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('media_viewer_test_');
  });

  tearDown(() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('buildViewerImageProvider preserves aspect ratio via ResizeImagePolicy.fit', () {
    final file = _writeSolidPng(tempDir, 'wide.png', width: 40, height: 20);
    final provider = buildViewerImageProvider(file.path);
    expect(provider, isA<ResizeImage>());
    final resized = provider as ResizeImage;
    expect(resized.policy, ResizeImagePolicy.fit);
    expect(resized.width, kViewerDecodeMaxDim);
    expect(resized.height, kViewerDecodeMaxDim);

    final gifFile = _writeSolidPng(tempDir, 'anim.gif', width: 10, height: 10);
    expect(buildViewerImageProvider(gifFile.path), isA<FileImage>());
  });

  testWidgets(
    'MediaPagerViewer preloads neighbors and slides next/prev without spinner or blink',
    (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final files = <File>[];
      await tester.runAsync(() async {
        for (var i = 0; i < 6; i++) {
          files.add(
            _writeSolidPng(
              tempDir,
              'img_$i.png',
              width: 120 + i * 10,
              height: 90,
              r: 30 * (i + 1),
              g: 100,
              b: 200 - 20 * i,
            ),
          );
        }
      });

      final msgs = [
        for (var i = 0; i < files.length; i++)
          _imgMsg('${100 + i}', files[i].path, minutesOffset: i),
      ];
      final ctl = ChatMediaController()
        ..chatId = 'chat_1'
        ..chatName = 'Alice';
      addTearDown(ctl.dispose);
      ctl.attach(msgs);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaPagerViewer(ctl: ctl, initialId: '102'),
        ),
      );
      for (var k = 0; k < 6; k++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }

      // Verify initial item (102, width=140) renders directly via RawImage with no spinner.
      expect(find.byType(CupertinoActivityIndicator), findsNothing);
      final initialImages =
          tester.widgetList<RawImage>(find.byType(RawImage)).toList();
      expect(initialImages, isNotEmpty);
      expect(initialImages.any((r) => r.image?.width == 140), isTrue);

      // Slide forward -> 103 -> 104
      await tester.fling(find.byType(PageView), const Offset(-350, 0), 1200);
      await tester.pump();
      expect(find.byType(CupertinoActivityIndicator), findsNothing);
      await tester.pumpAndSettle();
      final pv1 = tester.widget<PageView>(find.byType(PageView));
      final widths1 = tester.widgetList<RawImage>(find.byType(RawImage)).map((r) => r.image?.width).toList();
      expect(
        widths1.contains(150),
        isTrue,
        reason: 'Expected page 3 (width 150), got page=${pv1.controller?.page}, widths=$widths1',
      );

      await tester.fling(find.byType(PageView), const Offset(-350, 0), 1200);
      await tester.pump();
      expect(find.byType(CupertinoActivityIndicator), findsNothing);
      await tester.pumpAndSettle();
      expect(
        tester.widgetList<RawImage>(find.byType(RawImage)).any((r) => r.image?.width == 160),
        isTrue,
      );

      // Slide backward -> 103 -> 102 -> 101
      for (final expectedW in [150, 140, 130]) {
        await tester.fling(find.byType(PageView), const Offset(350, 0), 1200);
        await tester.pump();
        expect(find.byType(CupertinoActivityIndicator), findsNothing);
        await tester.pumpAndSettle();
        expect(
          tester
              .widgetList<RawImage>(find.byType(RawImage))
              .any((r) => r.image?.width == expectedW),
          isTrue,
        );
      }

      // Simulate loadOlder prepending 3 older photos while viewing 101 (index 1 -> index 4).
      final older = <ChatMessage>[];
      await tester.runAsync(() async {
        for (var i = 0; i < 3; i++) {
          final f = _writeSolidPng(
            tempDir,
            'older_$i.png',
            width: 80 + i * 5,
            height: 60,
          );
          older.add(_imgMsg('${50 + i}', f.path, minutesOffset: -10 + i));
        }
      });
      var notified = 0;
      ctl.addListener(() => notified++);
      ctl.attach([...older, ...msgs]);
      await tester.pump();
      await tester.pump();
      await tester.pump();

      // Current page must stay locked on 101 (width=130), not jump to another photo.
      expect(notified, 1);
      final pageView = tester.widget<PageView>(find.byType(PageView));
      expect(pageView.controller?.page?.round(), 4);
      expect(
        tester.widgetList<RawImage>(find.byType(RawImage)).any((r) => r.image?.width == 130),
        isTrue,
      );

      // Slide back after prepend (even if target index matches pre-prepend PageView._lastReportedPage).
      await tester.fling(find.byType(PageView), const Offset(350, 0), 1200);
      await tester.pump();
      expect(find.byType(CupertinoActivityIndicator), findsNothing);
      await tester.pumpAndSettle();
      expect(pageView.controller?.page?.round(), 3);
      expect(
        tester.widgetList<RawImage>(find.byType(RawImage)).any((r) => r.image?.width == 120),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PhotoGalleryViewer opens and slides next/prev cleanly without setState-in-build or blink',
    (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final files = <File>[];
      await tester.runAsync(() async {
        for (var i = 0; i < 4; i++) {
          files.add(
            _writeSolidPng(
              tempDir,
              'gal_$i.png',
              width: 100 + i * 20,
              height: 80,
            ),
          );
        }
      });

      final photos = [
        _imgMsg('dup', files[0].path, minutesOffset: 0),
        _imgMsg('dup', files[1].path, minutesOffset: 1), // duplicate id guard
        _imgMsg('u2', files[2].path, minutesOffset: 2),
        _imgMsg('u3', files[3].path, minutesOffset: 3),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: PhotoGalleryViewer(photos: photos, initialIndex: 1),
        ),
      );
      for (var k = 0; k < 6; k++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }

      expect(tester.takeException(), isNull);
      expect(find.text('2 of 4'), findsOneWidget);
      expect(find.byType(CupertinoActivityIndicator), findsNothing);
      final galWidths = tester
          .widgetList<RawImage>(find.byType(RawImage))
          .map((r) => '${r.image?.width}x${r.image?.height}')
          .toList();
      expect(
        galWidths.contains('120x80'),
        isTrue,
        reason: 'RawImage sizes=$galWidths',
      );

      // Slide to next (3 of 4, width=140)
      await tester.fling(find.byType(PageView), const Offset(-350, 0), 1200);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('3 of 4'), findsOneWidget);
      expect(
        tester.widgetList<RawImage>(find.byType(RawImage)).any((r) => r.image?.width == 140),
        isTrue,
      );

      // Slide back to previous (2 of 4 -> 1 of 4)
      await tester.fling(find.byType(PageView), const Offset(350, 0), 1200);
      await tester.pumpAndSettle();
      expect(find.text('2 of 4'), findsOneWidget);

      await tester.fling(find.byType(PageView), const Offset(350, 0), 1200);
      await tester.pumpAndSettle();
      expect(find.text('1 of 4'), findsOneWidget);
      expect(
        tester.widgetList<RawImage>(find.byType(RawImage)).any((r) => r.image?.width == 100),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
