import 'dart:async';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter/foundation.dart';

import '../../../../../../core/config/app_preferences.dart';
import '../../../../domain/entities/chat_message.dart';
import '../../../../domain/services/attachment_cache_service.dart';
import '../../../../domain/services/chat_media_downloader.dart';

enum MediaPhase {
  checking,
  remote,
  downloading,
  ready,
  failed,
  decryptFailed,
}

typedef AutoDownloadCheck = Future<bool> Function({required String mediaType});
typedef MediaFetchFn = Future<String> Function({
  required String mediaUrl,
  required String chatId,
  required String fileName,
  required MediaKind kind,
  void Function(int got, int total)? onProgress,
});

/// Single media resolution & download controller shared by media bubbles,
/// album tiles, and document cards.
class MediaController extends ChangeNotifier {
  MediaController(
    this.message,
    this.chatId, {
    AttachmentCacheService? cacheService,
    MediaFetchFn? fetchFn,
    AutoDownloadCheck? shouldAutoDownload,
    bool Function(String path)? fileExistsSync,
  })  : _cache = cacheService ?? AttachmentCacheService.instance,
        _fetch = fetchFn ?? ChatMediaDownloader.instance.fetch,
        _shouldAutoDownload =
            shouldAutoDownload ?? AppPreferences.shouldAutoDownload,
        _fileExistsSync = fileExistsSync ?? _defaultFileExistsSync {
    _cacheSub = _cache.updates.listen(_onCacheUpdated);
  }

  final ChatMessage message;
  final String? chatId;
  final AttachmentCacheService _cache;
  final MediaFetchFn _fetch;
  final AutoDownloadCheck _shouldAutoDownload;
  final bool Function(String path) _fileExistsSync;

  MediaPhase phase = MediaPhase.checking;
  String? path;
  double progress = 0;
  int got = 0;
  int total = 0;
  String? errorMessage;

  /// Incremented whenever the backing local file changes or is invalidated so
  /// Image/Video widgets re-key and bypass stale decoded caches.
  int fileVersion = 0;

  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;
  int _generation = 0;
  Future<String?>? _activeDownload;
  StreamSubscription<String>? _cacheSub;

  static bool _defaultFileExistsSync(String p) => File(p).existsSync();

  void _onCacheUpdated(String updatedUrl) {
    if (_disposed || isReady) return;
    final myUrl = message.mediaUrl?.trim() ?? '';
    if (myUrl.isEmpty || !AttachmentCacheService.matchesUrl(updatedUrl, myUrl)) {
      return;
    }
    final resolved = _cache.resolveLocalPathSync(myUrl);
    if (resolved != null && _fileExistsSync(resolved)) {
      _generation++;
      _ready(resolved);
    }
  }

  MediaKind get kind => ChatMediaDownloader.kindOf(
        type: message.type,
        name: message.fileName,
        url: message.mediaUrl,
      );

  bool get isReady => phase == MediaPhase.ready && path != null;

  bool get isDownloading => phase == MediaPhase.downloading;

  bool get isRemoteOrFailed =>
      phase == MediaPhase.remote ||
      phase == MediaPhase.failed ||
      phase == MediaPhase.decryptFailed;

  String get displayFileName {
    final supplied = message.fileName?.trim();
    if (supplied != null && supplied.isNotEmpty) return supplied;
    final raw = message.mediaUrl ?? '';
    final segs = Uri.tryParse(raw)?.pathSegments ?? const <String>[];
    if (segs.isNotEmpty && segs.last.isNotEmpty) return segs.last;
    final tail = raw.split(RegExp(r'[/\\]')).last;
    return tail.isNotEmpty ? tail : 'Attachment';
  }

  /// Resolves a local file synchronously if already known, otherwise checks
  /// async cache and triggers auto-download when allowed by user settings.
  Future<void> resolve({bool allowAutoDownload = true}) async {
    if (_activeDownload != null || isDownloading) return;
    final gen = ++_generation;
    final url = message.mediaUrl?.trim() ?? '';
    if (url.isEmpty) {
      _set(MediaPhase.failed);
      return;
    }

    final syncHit = _cache.resolveLocalPathSync(url);
    final local = (syncHit != null && _fileExistsSync(syncHit))
        ? syncHit
        : (!url.startsWith('http://') &&
                !url.startsWith('https://') &&
                _fileExistsSync(url)
            ? url
            : null);

    if (local != null) {
      _ready(local);
      return;
    }

    final cached = await _cache.resolveLocalPath(url);
    if (_disposed || gen != _generation || _activeDownload != null || isReady) {
      return;
    }
    if (cached != null && _fileExistsSync(cached)) {
      _ready(cached);
      return;
    }

    if (!allowAutoDownload) {
      if (!isReady && !isDownloading) _set(MediaPhase.remote);
      return;
    }

    final mediaType = kind == MediaKind.other ? 'doc' : kind.name;
    bool auto = false;
    try {
      auto = await _shouldAutoDownload(mediaType: mediaType);
    } catch (_) {
      auto = false;
    }
    if (_disposed || gen != _generation || _activeDownload != null || isReady) {
      return;
    }

    if (auto) {
      await download();
    } else {
      if (!isReady && !isDownloading) _set(MediaPhase.remote);
    }
  }

  /// Downloads and decrypts the attachment. Deduplicates concurrent calls.
  Future<String?> download() {
    if (phase == MediaPhase.ready && path != null && _fileExistsSync(path!)) {
      return Future.value(path);
    }
    if (_activeDownload != null) return _activeDownload!;

    final url = message.mediaUrl?.trim() ?? '';
    if (url.isEmpty) {
      errorMessage = 'This attachment has no download URL.';
      _set(MediaPhase.failed);
      return Future.value(null);
    }

    // Cancel any in-flight resolve() so it cannot overwrite downloading/ready
    // back to MediaPhase.remote after this download completes.
    final gen = ++_generation;
    progress = 0;
    got = 0;
    total = 0;
    errorMessage = null;
    _set(MediaPhase.downloading);

    final fut = _runDownload(url, gen).whenComplete(() {
      _activeDownload = null;
    });
    _activeDownload = fut;
    return fut;
  }

  Future<String?> _runDownload(String url, int gen) async {
    try {
      final fetchedPath = await _fetch(
        mediaUrl: url,
        chatId: chatId ?? '',
        fileName: displayFileName,
        kind: kind,
        onProgress: (received, expected) {
          if (_disposed || gen != _generation) return;
          got = received;
          total = expected;
          progress = expected > 0 ? (received / expected).clamp(0.0, 1.0) : 0.0;
          final now = DateTime.now();
          if (now.difference(_lastNotify).inMilliseconds > 100) {
            _lastNotify = now;
            _safeNotify();
          }
        },
      );
      if (_disposed || gen != _generation) return null;
      _ready(fetchedPath, bumpVersion: true);
      return fetchedPath;
    } on MediaDecryptException catch (e) {
      if (_disposed || gen != _generation) return null;
      errorMessage = e.message;
      _set(MediaPhase.decryptFailed);
      return null;
    } catch (e) {
      if (_disposed || gen != _generation) return null;
      errorMessage = e.toString();
      _set(MediaPhase.failed);
      return null;
    }
  }

  /// Marks a locally cached file as unreadable/corrupted so the user can retry.
  void invalidateLocalFile({
    String? expectedPath,
    bool deleteFromDisk = true,
  }) {
    final p = path;
    if (p == null || (expectedPath != null && expectedPath != p)) return;
    _cache.invalidatePath(p);
    try {
      PaintingBinding.instance.imageCache.evict(FileImage(File(p)));
    } catch (_) {}
    if (deleteFromDisk && p.isNotEmpty) {
      try {
        final f = File(p);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    fileVersion++;
    path = null;
    progress = 0;
    _set(MediaPhase.failed);
  }

  void _ready(String resolvedPath, {bool bumpVersion = false}) {
    if (bumpVersion || path != resolvedPath || phase != MediaPhase.ready) {
      fileVersion++;
    }
    path = resolvedPath;
    progress = 1.0;
    errorMessage = null;
    _set(MediaPhase.ready);
  }

  void _set(MediaPhase next) {
    phase = next;
    _safeNotify();
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cacheSub?.cancel();
    _cacheSub = null;
    super.dispose();
  }
}
