import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_message.dart';
import 'package:securecalc/src/features/chat/domain/services/attachment_cache_service.dart';
import 'package:securecalc/src/features/chat/domain/services/chat_media_downloader.dart';
import 'package:securecalc/src/features/chat/domain/services/local_chat_storage.dart';
import 'package:securecalc/src/features/chat/domain/utils/forward_marker.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_bubble.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_media_viewer.dart';

class _FakeCacheService implements AttachmentCacheService {
  final Map<String, String> syncMap;
  final Map<String, String> asyncMap;
  final StreamController<String> _updates = StreamController<String>.broadcast();
  final List<String> invalidatedPaths = <String>[];

  _FakeCacheService({
    Map<String, String>? syncMap,
    Map<String, String>? asyncMap,
  })  : syncMap = Map<String, String>.from(syncMap ?? const <String, String>{}),
        asyncMap = Map<String, String>.from(asyncMap ?? const <String, String>{});

  @override
  Stream<String> get updates => _updates.stream;

  @override
  bool isCachedInMemory(String? mediaUrl) =>
      mediaUrl != null && syncMap.containsKey(mediaUrl);

  @override
  Future<String?> resolveLocalPath(String? mediaUrl) async =>
      mediaUrl == null ? null : asyncMap[mediaUrl];

  @override
  String? resolveLocalPathSync(String? mediaUrl) {
    if (mediaUrl == null) return null;
    if (syncMap.containsKey(mediaUrl)) return syncMap[mediaUrl];
    for (final e in syncMap.entries) {
      if (AttachmentCacheService.matchesUrl(e.key, mediaUrl)) return e.value;
    }
    return null;
  }

  @override
  void updateCache(String mediaUrl, String localPath) {
    syncMap[mediaUrl] = localPath;
    asyncMap[mediaUrl] = localPath;
    _updates.add(mediaUrl);
  }

  @override
  void invalidatePath(String localPath) {
    invalidatedPaths.add(localPath);
    syncMap.removeWhere((_, v) => v == localPath);
    asyncMap.removeWhere((_, v) => v == localPath);
  }

  @override
  Future<void> warmUp() async {}
}

ChatMessage _msg({
  required String id,
  String senderId = 'user',
  DateTime? timestamp,
  String type = 'text',
  String? mediaUrl,
  bool isSystemMessage = false,
  bool isDeleted = false,
  String content = 'hello',
}) {
  return ChatMessage(
    id: id,
    senderId: senderId,
    content: content,
    timestamp: timestamp ?? DateTime(2026, 6, 15, 12, 0),
    type: type,
    mediaUrl: mediaUrl,
    msgType: isSystemMessage ? 'system' : null,
    isDeleted: isDeleted,
  );
}

void main() {
  group('BubbleGrouping', () {
    test('positionOf computes single, first, middle, and last in same burst', () {
      final t0 = DateTime(2026, 6, 15, 10, 0);
      final msgs = [
        _msg(id: '1', senderId: 'user', timestamp: t0),
        _msg(id: '2', senderId: 'user', timestamp: t0.add(const Duration(minutes: 1))),
        _msg(id: '3', senderId: 'user', timestamp: t0.add(const Duration(minutes: 2))),
        _msg(id: '4', senderId: 'peer', timestamp: t0.add(const Duration(minutes: 3))),
      ];

      expect(BubbleGrouping.positionOf(msgs, 0), BubbleGroupPosition.first);
      expect(BubbleGrouping.positionOf(msgs, 1), BubbleGroupPosition.middle);
      expect(BubbleGrouping.positionOf(msgs, 2), BubbleGroupPosition.last);
      expect(BubbleGrouping.positionOf(msgs, 3), BubbleGroupPosition.single);

      expect(BubbleGrouping.positionOf(msgs, 0).showTail, isFalse);
      expect(BubbleGrouping.positionOf(msgs, 1).showTail, isFalse);
      expect(BubbleGrouping.positionOf(msgs, 2).showTail, isTrue);
      expect(BubbleGrouping.positionOf(msgs, 3).showTail, isTrue);
    });

    test('splits on >5m gap, day boundary, hasMedia, and system messages', () {
      final t0 = DateTime(2026, 6, 15, 23, 58);
      final msgs = [
        _msg(id: '1', senderId: 'user', timestamp: t0),
        // Same day? Wait: t0+1m is 23:59 (same day, within 5m) -> grouped
        _msg(id: '2', senderId: 'user', timestamp: t0.add(const Duration(minutes: 1))),
        // Next day (00:01) -> day boundary split even though delta is 2m
        _msg(id: '3', senderId: 'user', timestamp: t0.add(const Duration(minutes: 3))),
        // >5m gap -> split
        _msg(id: '4', senderId: 'user', timestamp: t0.add(const Duration(minutes: 10))),
        // Media message -> split before and after
        _msg(
          id: '5',
          senderId: 'user',
          timestamp: t0.add(const Duration(minutes: 11)),
          type: 'image/jpeg',
          mediaUrl: '/tmp/a.jpg',
        ),
        _msg(id: '6', senderId: 'user', timestamp: t0.add(const Duration(minutes: 12))),
        // System message -> split
        _msg(
          id: '7',
          senderId: 'user',
          timestamp: t0.add(const Duration(minutes: 13)),
          isSystemMessage: true,
        ),
        _msg(id: '8', senderId: 'user', timestamp: t0.add(const Duration(minutes: 14))),
      ];

      expect(BubbleGrouping.positionOf(msgs, 0), BubbleGroupPosition.first);
      expect(BubbleGrouping.positionOf(msgs, 1), BubbleGroupPosition.last);
      expect(BubbleGrouping.positionOf(msgs, 2), BubbleGroupPosition.single);
      expect(BubbleGrouping.positionOf(msgs, 3), BubbleGroupPosition.single);
      expect(BubbleGrouping.positionOf(msgs, 4), BubbleGroupPosition.single);
      expect(BubbleGrouping.positionOf(msgs, 5), BubbleGroupPosition.single);
      expect(BubbleGrouping.positionOf(msgs, 6), BubbleGroupPosition.single);
      expect(BubbleGrouping.positionOf(msgs, 7), BubbleGroupPosition.single);
    });

    test('positionForRange handles contiguous slice cleanly', () {
      final t0 = DateTime(2026, 6, 15, 14, 0);
      final msgs = [
        _msg(id: '1', senderId: 'user', timestamp: t0),
        _msg(
          id: '2',
          senderId: 'user',
          timestamp: t0.add(const Duration(seconds: 5)),
          type: 'image/jpeg',
          mediaUrl: '/tmp/a.jpg',
        ),
        _msg(
          id: '3',
          senderId: 'user',
          timestamp: t0.add(const Duration(seconds: 6)),
          type: 'image/jpeg',
          mediaUrl: '/tmp/b.jpg',
        ),
      ];
      expect(BubbleGrouping.positionForRange(msgs, 1, 2), BubbleGroupPosition.single);
      expect(BubbleGrouping.positionForRange(msgs, 0, 0), BubbleGroupPosition.single);
    });
  });

  group('TimeHeader', () {
    test('formats Today, Yesterday, and older dates without intl', () {
      final now = DateTime(2026, 6, 15, 18, 30);
      expect(
        TimeHeader.formatHeader(DateTime(2026, 6, 15, 9, 5), now: now),
        'Today at 9:05 AM',
      );
      expect(
        TimeHeader.formatHeader(DateTime(2026, 6, 14, 0, 0), now: now),
        'Yesterday at 12:00 AM',
      );
      expect(
        TimeHeader.formatHeader(DateTime(2026, 6, 10, 15, 42), now: now),
        '10 Jun 2026 at 3:42 PM',
      );
      expect(TimeHeader.shouldShow(null, now), isTrue);
      expect(
        TimeHeader.shouldShow(DateTime(2026, 6, 15, 8, 0), now),
        isFalse,
      );
      expect(
        TimeHeader.shouldShow(DateTime(2026, 6, 14, 23, 59), now),
        isTrue,
      );
    });
  });

  group('AlbumLayout.compute', () {
    test('computes valid cell rects for 0, 1, 2, 3, 4, and 6 items', () {
      const width = 270.0;

      final zero = AlbumLayout.compute(0, width);
      expect(zero.cells, isEmpty);
      expect(zero.size, Size.zero);

      for (final count in [1, 2, 3, 4, 6]) {
        final layout = AlbumLayout.compute(count, width);
        expect(layout.cells.length, count.clamp(0, 4));
        expect(layout.size.width, closeTo(width, 0.001));
        expect(layout.size.height, greaterThan(0));
        for (final r in layout.cells) {
          expect(r.width, greaterThan(0));
          expect(r.height, greaterThan(0));
          expect(r.left, greaterThanOrEqualTo(0));
          expect(r.top, greaterThanOrEqualTo(0));
          expect(r.right, lessThanOrEqualTo(layout.size.width + 0.01));
          expect(r.bottom, lessThanOrEqualTo(layout.size.height + 0.01));
        }
      }

      final two = AlbumLayout.compute(2, width);
      expect(two.cells[1].left - two.cells[0].right, closeTo(AlbumLayout.gap, 0.001));

      final four = AlbumLayout.compute(4, width);
      expect(four.cells[1].left - four.cells[0].right, closeTo(AlbumLayout.gap, 0.001));
      expect(four.cells[2].top - four.cells[0].bottom, closeTo(AlbumLayout.gap, 0.001));
    });
  });

  group('MediaSizing.of', () {
    test('falls back to 4/3 when aspect is null and clamps extremes', () {
      final fallback = MediaSizing.of(null, 280);
      expect(fallback.width, closeTo(280, 0.01));
      expect(fallback.height, closeTo(210, 0.01));

      // Ultra-wide panorama clamped to 1.8
      final pano = MediaSizing.of(5.0, 270);
      expect(pano.width, closeTo(270, 0.01));
      expect(pano.height, closeTo(150, 0.01));

      // Tall portrait narrows below maxW when height hits 340
      final portrait = MediaSizing.of(0.55, 290);
      expect(portrait.height, closeTo(340, 0.01));
      expect(portrait.width, closeTo(340 * 0.55, 0.01));

      // Extremely small maxW respects 150x120 minimum floor
      final tiny = MediaSizing.of(1.0, 80);
      expect(tiny.width, 150);
      expect(tiny.height, 120);
    });
  });

  group('MediaController', () {
    test('sync cache hit resolves immediately to ready', () async {
      final ctl = MediaController(
        _msg(
          id: 'm1',
          type: 'image/jpeg',
          mediaUrl: 'https://example.com/pic.jpg',
        ),
        'chat1',
        cacheService: _FakeCacheService(
          syncMap: {'https://example.com/pic.jpg': '/cached/pic.jpg'},
        ),
        fileExistsSync: (p) => p == '/cached/pic.jpg',
      );

      await ctl.resolve();
      expect(ctl.phase, MediaPhase.ready);
      expect(ctl.path, '/cached/pic.jpg');
      ctl.dispose();
    });

    test('async cache hit resolves to ready without downloading', () async {
      var fetched = false;
      final ctl = MediaController(
        _msg(
          id: 'm2',
          type: 'image/jpeg',
          mediaUrl: 'https://example.com/async.jpg',
        ),
        'chat1',
        cacheService: _FakeCacheService(
          asyncMap: {'https://example.com/async.jpg': '/cached/async.jpg'},
        ),
        fileExistsSync: (p) => p == '/cached/async.jpg',
        fetchFn: ({
          required String mediaUrl,
          required String chatId,
          required String fileName,
          required MediaKind kind,
          void Function(int got, int total)? onProgress,
        }) async {
          fetched = true;
          return '/should/not/run.jpg';
        },
      );

      await ctl.resolve();
      expect(ctl.phase, MediaPhase.ready);
      expect(ctl.path, '/cached/async.jpg');
      expect(fetched, isFalse);
      ctl.dispose();
    });

    test('autoDownload=true transitions downloading -> ready with progress', () async {
      final phases = <MediaPhase>[];
      final completer = Completer<String>();
      final ctl = MediaController(
        _msg(
          id: 'm3',
          type: 'image/jpeg',
          mediaUrl: 'https://example.com/dl.jpg',
        ),
        'chat1',
        cacheService: _FakeCacheService(),
        shouldAutoDownload: ({required String mediaType}) async => true,
        fileExistsSync: (_) => false,
        fetchFn: ({
          required String mediaUrl,
          required String chatId,
          required String fileName,
          required MediaKind kind,
          void Function(int got, int total)? onProgress,
        }) async {
          onProgress?.call(50, 100);
          return completer.future;
        },
      );
      ctl.addListener(() => phases.add(ctl.phase));

      final fut = ctl.resolve();
      await Future<void>.delayed(Duration.zero);
      expect(ctl.phase, MediaPhase.downloading);
      expect(ctl.progress, closeTo(0.5, 0.001));

      completer.complete('/downloaded/dl.jpg');
      await fut;
      expect(ctl.phase, MediaPhase.ready);
      expect(ctl.path, '/downloaded/dl.jpg');
      expect(phases, containsAllInOrder([MediaPhase.downloading, MediaPhase.ready]));
      ctl.dispose();
    });

    test('autoDownload=false transitions to remote', () async {
      final ctl = MediaController(
        _msg(
          id: 'm4',
          type: 'application/pdf',
          mediaUrl: 'https://example.com/file.pdf',
        ),
        'chat1',
        cacheService: _FakeCacheService(),
        shouldAutoDownload: ({required String mediaType}) async => false,
        fileExistsSync: (_) => false,
      );

      await ctl.resolve();
      expect(ctl.phase, MediaPhase.remote);
      ctl.dispose();
    });

    test('MediaDecryptException -> decryptFailed and generic error -> failed', () async {
      final decryptCtl = MediaController(
        _msg(
          id: 'm5',
          type: 'image/jpeg',
          mediaUrl: 'https://example.com/enc.jpg',
        ),
        'chat1',
        cacheService: _FakeCacheService(),
        shouldAutoDownload: ({required String mediaType}) async => true,
        fileExistsSync: (_) => false,
        fetchFn: ({
          required String mediaUrl,
          required String chatId,
          required String fileName,
          required MediaKind kind,
          void Function(int got, int total)? onProgress,
        }) async {
          throw MediaDecryptException('bad key');
        },
      );

      await decryptCtl.resolve();
      expect(decryptCtl.phase, MediaPhase.decryptFailed);
      decryptCtl.dispose();

      final netCtl = MediaController(
        _msg(
          id: 'm6',
          type: 'image/jpeg',
          mediaUrl: 'https://example.com/err.jpg',
        ),
        'chat1',
        cacheService: _FakeCacheService(),
        shouldAutoDownload: ({required String mediaType}) async => true,
        fileExistsSync: (_) => false,
        fetchFn: ({
          required String mediaUrl,
          required String chatId,
          required String fileName,
          required MediaKind kind,
          void Function(int got, int total)? onProgress,
        }) async {
          throw Exception('network timeout');
        },
      );

      await netCtl.resolve();
      expect(netCtl.phase, MediaPhase.failed);
      netCtl.dispose();
    });
  });

  group('forward_marker dimension tags', () {
    test('round-trips forwarded, bundleId, and image dimensions cleanly', () {
      final encoded = encodeMessageMarkers(
        'Sunset caption',
        forwarded: true,
        bundleId: 'b_99',
        mediaWidth: 1080,
        mediaHeight: 1920,
      );

      expect(hasFwdMarker(encoded), isTrue);
      expect(extractBundleMarker(encoded), 'b_99');
      final dims = extractMediaDimensions(encoded);
      expect(dims, isNotNull);
      expect(dims!.width, 1080);
      expect(dims.height, 1920);
      expect(extractMediaAspect(encoded), closeTo(1080 / 1920, 0.0001));
      expect(stripMessageMarkers(encoded), 'Sunset caption');
    });
  });

  group('BubbleShape golden tests', () {
    Widget buildTailSample({required bool isOutgoing, required double tail}) {
      return RepaintBoundary(
        key: const ValueKey('bubble_golden'),
        child: Container(
          width: 220,
          height: 84,
          color: Colors.white,
          padding: const EdgeInsets.all(10),
          child: CustomPaint(
            painter: BubblePainter(
              color: isOutgoing
                  ? const Color(0xFF007AFF)
                  : const Color(0xFFE5E5EA),
              shape: BubbleShape(
                isOutgoing: isOutgoing,
                tail: tail,
                position: tail == 0.0
                    ? BubbleGroupPosition.first
                    : BubbleGroupPosition.single,
              ),
            ),
          ),
        ),
      );
    }

    for (final isOutgoing in [true, false]) {
      for (final tail in [0.0, 0.5, 1.0]) {
        final dirLabel = isOutgoing ? 'outgoing' : 'incoming';
        final tailLabel = tail.toStringAsFixed(1).replaceAll('.', '_');
        testWidgets(
          'renders $dirLabel bubble tail=$tail',
          (tester) async {
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: Center(
                    child: buildTailSample(isOutgoing: isOutgoing, tail: tail),
                  ),
                ),
              ),
            );
            await expectLater(
              find.byKey(const ValueKey('bubble_golden')),
              matchesGoldenFile(
                'goldens/bubble_tail_${dirLabel}_$tailLabel.png',
              ),
            );
          },
        );
      }
    }
  });

  group('.txt (text/plain) document bubble', () {
    test('ChatMessage.hasMedia is true only when text/plain carries mediaUrl', () {
      final plainText = _msg(id: 't1', type: 'text/plain', mediaUrl: null);
      final txtFile = _msg(
        id: 't2',
        type: 'text/plain',
        mediaUrl: '/uploads/notes.txt',
      );
      expect(plainText.hasMedia, isFalse);
      expect(txtFile.hasMedia, isTrue);
    });

    testWidgets('ChatBubble renders DocumentCard and FileTypeBadge for .txt', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final tmpDir = Directory.systemTemp.createTempSync('txt_bubble_test_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final txtFile = File('${tmpDir.path}/notes.txt')
        ..writeAsStringSync('hello world');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatBubble(
              id: 'txt_1',
              message: 'notes.txt',
              isMe: true,
              timestamp: DateTime(2026, 6, 15, 12, 0),
              type: 'text/plain',
              mediaUrl: txtFile.path,
              fileName: 'notes.txt',
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(DocumentCard), findsOneWidget);
      expect(find.byType(FileTypeBadge), findsOneWidget);
      expect(find.text('notes.txt'), findsOneWidget);
    });

    test('LocalChatStorage.saveMessage preserves mediaUrl for text/plain attachments', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      LocalChatStorage.instance.setAccountId(9099);
      await LocalChatStorage.instance.init();
      await LocalChatStorage.instance.clearChats();

      final t0 = DateTime.utc(2026, 6, 15, 12, 0);
      final pending = ChatMessage(
        id: 'local_upload_txt_1',
        senderId: 'user',
        content: 'notes.txt',
        timestamp: t0,
        type: 'text/plain',
        mediaUrl: '/tmp/notes.txt',
        fileName: 'notes.txt',
        status: 'sending',
        clientId: 'local_upload_txt_1',
      );
      await LocalChatStorage.instance.saveMessage(
        deviceId: '55',
        peerName: 'Peer',
        message: pending,
      );

      final confirmed = ChatMessage(
        id: '9001',
        senderId: 'user',
        content: 'notes.txt',
        timestamp: t0.add(const Duration(seconds: 1)),
        type: 'text/plain',
        mediaUrl: '/uploads/notes.txt',
        fileName: 'notes.txt',
        status: 'sent',
        clientId: 'local_upload_txt_1',
      );
      await LocalChatStorage.instance.saveMessage(
        deviceId: '55',
        peerName: 'Peer',
        message: confirmed,
      );

      final stored = await LocalChatStorage.instance.loadMessages('55');
      expect(stored.length, 1);
      expect(stored.first.id, '9001');
      expect(stored.first.mediaUrl, '/uploads/notes.txt');
      expect(stored.first.hasMedia, isTrue);
    });
  });

  group('Media preview GIF filtering', () {
    test('ChatMediaDownloader.isGif detects GIF mime types, extensions, and URLs', () {
      expect(ChatMediaDownloader.isGif(type: 'image/gif', url: '/files/abc'), isTrue);
      expect(ChatMediaDownloader.isGif(type: 'gif', url: '/files/abc'), isTrue);
      expect(ChatMediaDownloader.isGif(type: 'animation', url: '/files/abc'), isTrue);
      expect(ChatMediaDownloader.isGif(type: 'image/jpeg', name: 'funny.gif', url: '/files/abc'), isTrue);
      expect(ChatMediaDownloader.isGif(type: 'image', url: 'https://media.giphy.com/media/xyz/giphy.gif'), isTrue);
      expect(ChatMediaDownloader.isGif(type: 'image', url: 'https://media.tenor.com/abc/tenor.gif?c=1'), isTrue);

      expect(ChatMediaDownloader.isGif(type: 'image/jpeg', name: 'photo.jpg', url: '/files/photo.jpg'), isFalse);
      expect(ChatMediaDownloader.isGif(type: 'image/png', name: 'pic.png', url: '/files/pic.png'), isFalse);
      expect(ChatMediaDownloader.isGif(type: 'video/mp4', name: 'clip.mp4', url: '/files/clip.mp4'), isFalse);
    });

    test('ChatMediaController.isMedia excludes GIFs and keeps photos and videos', () {
      expect(
        ChatMediaController.isMedia(
          _msg(id: '1', type: 'image/gif', mediaUrl: '/tmp/a.gif'),
        ),
        isFalse,
      );
      expect(
        ChatMediaController.isMedia(
          _msg(id: '2', type: 'image/jpeg', mediaUrl: 'https://media.giphy.com/media/1/giphy.gif'),
        ),
        isFalse,
      );
      expect(
        ChatMediaController.isMedia(
          _msg(id: '3', type: 'image/jpeg', mediaUrl: 'https://media.tenor.com/abc/item'),
        ),
        isFalse,
      );
      expect(
        ChatMediaController.isMedia(
          _msg(id: '4', type: 'image/jpeg', mediaUrl: '/tmp/photo.jpg'),
        ),
        isTrue,
      );
      expect(
        ChatMediaController.isMedia(
          _msg(id: '5', type: 'video/mp4', mediaUrl: '/tmp/video.mp4'),
        ),
        isTrue,
      );
    });
  });

  group('MediaController post-download sync', () {
    test('resolve() cannot overwrite an active or finished download back to remote', () async {
      final cache = _FakeCacheService();
      final autoCheckCompleter = Completer<bool>();
      final downloadCompleter = Completer<String>();
      final ctl = MediaController(
        _msg(id: 'm1', type: 'image/jpeg', mediaUrl: '/uploads/photo_1.jpg'),
        '42',
        cacheService: cache,
        shouldAutoDownload: ({required String mediaType}) => autoCheckCompleter.future,
        fetchFn: ({
          required String mediaUrl,
          required String chatId,
          required String fileName,
          required MediaKind kind,
          void Function(int got, int total)? onProgress,
        }) =>
            downloadCompleter.future,
        fileExistsSync: (p) => p.startsWith('/tmp/'),
      );

      final resolveFut = ctl.resolve();
      await Future<void>.delayed(Duration.zero);

      final dlFut = ctl.download();
      expect(ctl.phase, MediaPhase.downloading);

      downloadCompleter.complete('/tmp/photo_1.jpg');
      await dlFut;
      expect(ctl.phase, MediaPhase.ready);
      expect(ctl.path, '/tmp/photo_1.jpg');

      // Late auto-download check returning false must NOT revert ready -> remote.
      autoCheckCompleter.complete(false);
      await resolveFut;
      expect(ctl.phase, MediaPhase.ready);
      expect(ctl.path, '/tmp/photo_1.jpg');
      ctl.dispose();
    });

    test('reacts immediately when another widget caches the same media URL', () async {
      final cache = _FakeCacheService();
      final ctl = MediaController(
        _msg(id: 'm2', type: 'image/gif', mediaUrl: '/uploads/funny.gif'),
        '42',
        cacheService: cache,
        shouldAutoDownload: ({required String mediaType}) async => false,
        fileExistsSync: (p) => p.startsWith('/tmp/'),
      );

      await ctl.resolve(allowAutoDownload: false);
      expect(ctl.phase, MediaPhase.remote);

      cache.updateCache('https://example.com/files/uploads/funny.gif', '/tmp/funny.gif');
      await Future<void>.delayed(Duration.zero);
      expect(ctl.phase, MediaPhase.ready);
      expect(ctl.path, '/tmp/funny.gif');
      ctl.dispose();
    });

    test('invalidateLocalFile clears cache entry and ignores stale expectedPath', () async {
      final cache = _FakeCacheService(syncMap: {'/uploads/a.jpg': '/tmp/a.jpg'});
      final ctl = MediaController(
        _msg(id: 'm3', type: 'image/jpeg', mediaUrl: '/uploads/a.jpg'),
        '42',
        cacheService: cache,
        shouldAutoDownload: ({required String mediaType}) async => false,
        fileExistsSync: (_) => true,
      );

      await ctl.resolve(allowAutoDownload: false);
      expect(ctl.phase, MediaPhase.ready);
      final initialVersion = ctl.fileVersion;

      ctl.invalidateLocalFile(expectedPath: '/tmp/other.jpg', deleteFromDisk: false);
      expect(ctl.phase, MediaPhase.ready);
      expect(cache.invalidatedPaths, isEmpty);

      ctl.invalidateLocalFile(expectedPath: '/tmp/a.jpg', deleteFromDisk: false);
      expect(ctl.phase, MediaPhase.failed);
      expect(ctl.path, isNull);
      expect(ctl.fileVersion, greaterThan(initialVersion));
      expect(cache.invalidatedPaths, ['/tmp/a.jpg']);
      ctl.dispose();
    });
  });
}
