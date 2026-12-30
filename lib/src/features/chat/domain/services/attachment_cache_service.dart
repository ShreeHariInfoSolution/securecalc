import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AttachmentCacheService {
  static final AttachmentCacheService instance = AttachmentCacheService._();

  AttachmentCacheService._();

  static const _cacheIndexKey = 'chat_attachment_cache_index_v1';
  final Map<String, String> _urlToPathCache = {};
  Map<String, String>? _dirIndex; // fileName -> full path
  final StreamController<String> _updatesController =
      StreamController<String>.broadcast();
  bool _initialized = false;
  late Directory _attachmentDirectory;
  SharedPreferences? _prefs;

  Timer? _persistTimer;
  bool _persisting = false;

  /// Broadcasts the `mediaUrl` whenever a local file finishes caching so
  /// already-mounted bubbles, thumbnails, GIFs, and viewers update immediately.
  Stream<String> get updates => _updatesController.stream;

  static String _stripQuery(String raw) {
    return raw.split('?').first.split('#').first.trim();
  }

  static String _fileNameOf(String raw) {
    final clean = _stripQuery(raw);
    return clean.split('/').last.split('\\').last;
  }

  /// Returns true if two URLs/paths refer to the same cached media asset.
  static bool matchesUrl(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    if (a == b) return true;
    final ca = _stripQuery(a);
    final cb = _stripQuery(b);
    if (ca == cb) return true;
    final na = ca.startsWith('/') ? ca.substring(1) : ca;
    final nb = cb.startsWith('/') ? cb.substring(1) : cb;
    if (na == nb) return true;
    final fa = _fileNameOf(ca);
    final fb = _fileNameOf(cb);
    return fa.isNotEmpty && fa == fb;
  }

  Future<void> _initIfNeeded() async {
    if (_initialized) return;
    final documents = await getApplicationDocumentsDirectory();
    _attachmentDirectory = Directory(
      '${documents.path}${Platform.pathSeparator}chat_attachments',
    );
    if (!await _attachmentDirectory.exists()) {
      await _attachmentDirectory.create(recursive: true);
    }

    _prefs = await SharedPreferences.getInstance();
    final encodedIndex = _prefs!.getString(_cacheIndexKey);
    if (encodedIndex != null) {
      try {
        final index = Map<String, dynamic>.from(
          jsonDecode(encodedIndex) as Map,
        );
        for (final entry in index.entries) {
          final path = entry.value as String?;
          if (path != null && await File(path).exists()) {
            _urlToPathCache[entry.key] = path;
          }
        }
      } catch (_) {
        // A damaged cache index is safe to ignore; files remain on disk.
      }
    }
    _initialized = true;
  }

  /// Restores the saved attachment index before a chat is displayed.
  Future<void> warmUp() => _initIfNeeded();

  Future<void> _ensureDirIndex() async {
    if (_dirIndex != null) return;
    final idx = <String, String>{};
    try {
      await for (final f in _attachmentDirectory.list()) {
        if (f is File) idx[f.path.split(Platform.pathSeparator).last] = f.path;
      }
    } catch (_) {}
    _dirIndex = idx;
  }

  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(seconds: 2), _flush);
  }

  Future<void> _flush() async {
    if (_persisting) {
      _schedulePersist();
      return;
    }
    _persisting = true;
    try {
      await _initIfNeeded();
      final snapshot = Map<String, String>.from(_urlToPathCache); // copy => no concurrent modification
      await _prefs?.setString(_cacheIndexKey, jsonEncode(snapshot));
    } catch (_) {
    } finally {
      _persisting = false;
    }
  }

  Future<String?> resolveLocalPath(String? mediaUrl) async {
    if (mediaUrl == null || mediaUrl.isEmpty) return null;

    final syncHit = resolveLocalPathSync(mediaUrl);
    if (syncHit != null) return syncHit;

    if (!mediaUrl.startsWith('http://') && !mediaUrl.startsWith('https://')) {
      if (await File(mediaUrl).exists()) {
        _urlToPathCache[mediaUrl] = mediaUrl;
        return mediaUrl;
      }
    }

    await _initIfNeeded();
    final hydrated = resolveLocalPathSync(mediaUrl);
    if (hydrated != null) return hydrated;

    final mediaKey = _fileNameOf(mediaUrl)
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

    await _ensureDirIndex(); // one directory scan, ever
    for (final e in _dirIndex!.entries) { // in-memory only
      if (e.key == mediaKey || e.key.startsWith('${mediaKey}_')) {
        if (await File(e.value).exists()) {
          updateCache(mediaUrl, e.value);
          return e.value;
        }
      }
    }
    return null;
  }

  String? resolveLocalPathSync(String? mediaUrl) {
    if (mediaUrl == null || mediaUrl.isEmpty) return null;

    final candidates = <String>[
      mediaUrl,
      _stripQuery(mediaUrl),
      mediaUrl.startsWith('/') ? mediaUrl.substring(1) : '/$mediaUrl',
      _fileNameOf(mediaUrl),
    ];

    for (final key in candidates) {
      if (key.isEmpty) continue;
      final p = _urlToPathCache[key];
      if (p != null && File(p).existsSync()) return p;
    }

    if (!mediaUrl.startsWith('http://') && !mediaUrl.startsWith('https://')) {
      if (File(mediaUrl).existsSync()) return mediaUrl;
    }
    return null;
  }

  bool isCachedInMemory(String? mediaUrl) {
    if (mediaUrl == null || mediaUrl.isEmpty) return false;
    return resolveLocalPathSync(mediaUrl) != null;
  }

  void updateCache(String mediaUrl, String localPath) {
    if (mediaUrl.isEmpty || localPath.isEmpty) return;
    final cleanUrl = _stripQuery(mediaUrl);
    _urlToPathCache[mediaUrl] = localPath;
    if (cleanUrl.isNotEmpty) {
      _urlToPathCache[cleanUrl] = localPath;
      if (cleanUrl.startsWith('/')) {
        _urlToPathCache[cleanUrl.substring(1)] = localPath;
      } else {
        _urlToPathCache['/$cleanUrl'] = localPath;
      }
    }
    _dirIndex?[localPath.split(Platform.pathSeparator).last] = localPath;
    if (mediaUrl.startsWith('/')) {
      _urlToPathCache[mediaUrl.substring(1)] = localPath;
    } else {
      _urlToPathCache['/$mediaUrl'] = localPath;
    }
    final filename = _fileNameOf(mediaUrl);
    if (filename.isNotEmpty) _urlToPathCache[filename] = localPath;
    _schedulePersist(); // debounced, never parallel
    if (!_updatesController.isClosed) {
      _updatesController.add(mediaUrl);
    }
  }

  /// Removes all cached index entries pointing to [localPath] so the next
  /// resolve re-downloads instead of returning a corrupt/deleted file.
  void invalidatePath(String localPath) {
    if (localPath.isEmpty) return;
    final removedKeys = _urlToPathCache.entries
        .where((e) => e.value == localPath)
        .map((e) => e.key)
        .toList();
    for (final k in removedKeys) {
      _urlToPathCache.remove(k);
    }
    _dirIndex?.remove(localPath.split(Platform.pathSeparator).last);
    if (removedKeys.isNotEmpty) {
      _schedulePersist();
    }
  }
}
