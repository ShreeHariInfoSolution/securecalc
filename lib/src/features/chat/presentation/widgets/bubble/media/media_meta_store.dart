import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MediaMetaEntry {
  final double? aspectRatio;
  final int? durationMs;

  const MediaMetaEntry({
    this.aspectRatio,
    this.durationMs,
  });

  Duration? get duration =>
      durationMs != null && durationMs! > 0 ? Duration(milliseconds: durationMs!) : null;

  MediaMetaEntry copyWith({
    double? aspectRatio,
    int? durationMs,
  }) =>
      MediaMetaEntry(
        aspectRatio: aspectRatio ?? this.aspectRatio,
        durationMs: durationMs ?? this.durationMs,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (aspectRatio != null) 'a': double.parse(aspectRatio!.toStringAsFixed(4)),
        if (durationMs != null) 'd': durationMs,
      };

  static MediaMetaEntry? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final a = (raw['a'] as num?)?.toDouble();
    final d = (raw['d'] as num?)?.toInt();
    if (a == null && d == null) return null;
    return MediaMetaEntry(aspectRatio: a, durationMs: d);
  }
}

/// Persisted aspect-ratio and duration store keyed by message ID (and optionally
/// fallback file path) so media bubbles don't jump in height across restarts.
class MediaMetaStore {
  MediaMetaStore._();
  static final MediaMetaStore instance = MediaMetaStore._();

  static const String _prefsKey = 'chat_media_meta_v1';
  static const int _maxEntries = 600;

  final Map<String, MediaMetaEntry> _entries = <String, MediaMetaEntry>{};
  final Map<String, Future<double?>> _inFlightAspect = <String, Future<double?>>{};
  SharedPreferences? _prefs;
  bool _hydrated = false;
  Timer? _saveTimer;

  Future<void> warmUp() async {
    if (_hydrated) return;
    _hydrated = true;
    try {
      _prefs ??= await SharedPreferences.getInstance();
      final raw = _prefs?.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final parsed = MediaMetaEntry.fromJson(entry.value);
          if (parsed != null) {
            _entries.putIfAbsent(entry.key.toString(), () => parsed);
          }
        }
      }
    } catch (_) {}
  }

  double? aspectOf(String? key) {
    if (key == null || key.isEmpty) return null;
    return _entries[key]?.aspectRatio;
  }

  Duration? durationOf(String? key) {
    if (key == null || key.isEmpty) return null;
    return _entries[key]?.duration;
  }

  void putAspect(String? key, double aspect) {
    if (key == null || key.isEmpty || !aspect.isFinite || aspect <= 0) return;
    final existing = _entries[key];
    if (existing?.aspectRatio != null &&
        (existing!.aspectRatio! - aspect).abs() < 0.002) {
      return;
    }
    _entries.remove(key); // refresh LRU position
    _entries[key] = (existing ?? const MediaMetaEntry()).copyWith(aspectRatio: aspect);
    _trimIfNeeded();
    _scheduleSave();
  }

  void putDimensions(String? key, int width, int height) {
    if (width <= 0 || height <= 0) return;
    putAspect(key, width / height);
  }

  void putVideoInfo(String? key, double aspect, Duration duration) {
    if (key == null || key.isEmpty) return;
    final durMs = duration > Duration.zero ? duration.inMilliseconds : null;
    final existing = _entries[key];
    final validAspect = (aspect.isFinite && aspect > 0) ? aspect : existing?.aspectRatio;
    if (validAspect == existing?.aspectRatio && durMs == existing?.durationMs) {
      return;
    }
    _entries.remove(key);
    _entries[key] = MediaMetaEntry(
      aspectRatio: validAspect,
      durationMs: durMs ?? existing?.durationMs,
    );
    _trimIfNeeded();
    _scheduleSave();
  }

  /// Reads encoded image dimensions off-thread via [ui.ImmutableBuffer].
  Future<double?> resolveImageAspect(String? key, String filePath) {
    final existing = aspectOf(key) ?? aspectOf(filePath);
    if (existing != null) return Future.value(existing);
    final inflightKey = '${key ?? ''}|$filePath';
    return _inFlightAspect.putIfAbsent(inflightKey, () async {
      try {
        if (!File(filePath).existsSync()) return null;
        final buf = await ui.ImmutableBuffer.fromFilePath(filePath);
        final desc = await ui.ImageDescriptor.encoded(buf);
        final ar = desc.width > 0 && desc.height > 0 ? desc.width / desc.height : null;
        desc.dispose();
        buf.dispose();
        if (ar != null && ar.isFinite && ar > 0) {
          if (key != null && key.isNotEmpty) putAspect(key, ar);
          putAspect(filePath, ar);
        }
        return ar;
      } catch (_) {
        return null;
      } finally {
        _inFlightAspect.remove(inflightKey);
      }
    });
  }

  void _trimIfNeeded() {
    while (_entries.length > _maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 800), _flush);
  }

  Future<void> _flush() async {
    try {
      _prefs ??= await SharedPreferences.getInstance();
      final payload = <String, dynamic>{
        for (final e in _entries.entries) e.key: e.value.toJson(),
      };
      await _prefs?.setString(_prefsKey, jsonEncode(payload));
    } catch (_) {}
  }

  @visibleForTesting
  void clearForTesting() {
    _saveTimer?.cancel();
    _entries.clear();
    _inFlightAspect.clear();
    _hydrated = false;
  }
}
