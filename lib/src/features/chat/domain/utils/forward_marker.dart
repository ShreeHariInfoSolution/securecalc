/// Invisible prefixes stored INSIDE the encrypted message text.
/// The server never sees them, so no backend change is needed.
const String kFwdMarker = '\u2063\u2064\u2063';
const String kBundleStart = '\u2063\u2062\u2063';
const String kBundleEnd = '\u2062\u2063\u2062';
const String kDimStart = '\u2063\u2061\u2063';
const String kDimEnd = '\u2061\u2063\u2061';
const String _kZero = '\u200C';
const String _kOne = '\u200D';

String _encodeBinaryTag(String start, String end, String value) {
  final bytes = value.codeUnits;
  final buf = StringBuffer(start);
  for (final code in bytes) {
    final byte = code & 0xFF;
    for (int bit = 7; bit >= 0; bit--) {
      buf.write(((byte >> bit) & 1) == 1 ? _kOne : _kZero);
    }
  }
  buf.write(end);
  return buf.toString();
}

String? _decodeBinaryTagPayload(String payload) {
  if (payload.isEmpty || payload.length % 8 != 0) return null;
  final units = <int>[];
  for (int i = 0; i < payload.length; i += 8) {
    int byte = 0;
    for (int b = 0; b < 8; b++) {
      final ch = payload[i + b];
      if (ch == _kOne) {
        byte = (byte << 1) | 1;
      } else if (ch == _kZero) {
        byte = byte << 1;
      } else {
        return null;
      }
    }
    units.add(byte);
  }
  return String.fromCharCodes(units);
}

String encodeMessageMarkers(
  String text, {
  bool forwarded = false,
  String? bundleId,
  int? mediaWidth,
  int? mediaHeight,
}) {
  final clean = stripMessageMarkers(text);
  final buf = StringBuffer();
  if (forwarded) buf.write(kFwdMarker);
  final trimmedBundle = bundleId?.trim() ?? '';
  if (trimmedBundle.isNotEmpty) {
    buf.write(_encodeBinaryTag(kBundleStart, kBundleEnd, trimmedBundle));
  }
  if (mediaWidth != null &&
      mediaHeight != null &&
      mediaWidth > 0 &&
      mediaHeight > 0) {
    buf.write(_encodeBinaryTag(kDimStart, kDimEnd, '${mediaWidth}x$mediaHeight'));
  }
  buf.write(clean);
  return buf.toString();
}

String addFwdMarker(String t) => hasFwdMarker(t) ? t : '$kFwdMarker$t';

bool hasFwdMarker(String t) {
  var s = t;
  while (true) {
    if (s.startsWith(kFwdMarker)) return true;
    if (s.startsWith(kBundleStart)) {
      final end = s.indexOf(kBundleEnd, kBundleStart.length);
      if (end > kBundleStart.length) {
        s = s.substring(end + kBundleEnd.length);
        continue;
      }
    }
    if (s.startsWith(kDimStart)) {
      final end = s.indexOf(kDimEnd, kDimStart.length);
      if (end > kDimStart.length) {
        s = s.substring(end + kDimEnd.length);
        continue;
      }
    }
    return false;
  }
}

String? extractBundleMarker(String t) {
  var s = t;
  while (true) {
    if (s.startsWith(kFwdMarker)) {
      s = s.substring(kFwdMarker.length);
      continue;
    }
    if (s.startsWith(kDimStart)) {
      final end = s.indexOf(kDimEnd, kDimStart.length);
      if (end > kDimStart.length) {
        s = s.substring(end + kDimEnd.length);
        continue;
      }
    }
    if (s.startsWith(kBundleStart)) {
      final end = s.indexOf(kBundleEnd, kBundleStart.length);
      if (end > kBundleStart.length) {
        return _decodeBinaryTagPayload(
          s.substring(kBundleStart.length, end),
        );
      }
    }
    return null;
  }
}

({int width, int height})? extractMediaDimensions(String t) {
  var s = t;
  while (true) {
    if (s.startsWith(kFwdMarker)) {
      s = s.substring(kFwdMarker.length);
      continue;
    }
    if (s.startsWith(kBundleStart)) {
      final end = s.indexOf(kBundleEnd, kBundleStart.length);
      if (end > kBundleStart.length) {
        s = s.substring(end + kBundleEnd.length);
        continue;
      }
    }
    if (s.startsWith(kDimStart)) {
      final end = s.indexOf(kDimEnd, kDimStart.length);
      if (end > kDimStart.length) {
        final raw = _decodeBinaryTagPayload(s.substring(kDimStart.length, end));
        if (raw == null) return null;
        final parts = raw.split('x');
        if (parts.length != 2) return null;
        final w = int.tryParse(parts[0]);
        final h = int.tryParse(parts[1]);
        if (w != null && h != null && w > 0 && h > 0) {
          return (width: w, height: h);
        }
        return null;
      }
    }
    return null;
  }
}

double? extractMediaAspect(String t) {
  final dims = extractMediaDimensions(t);
  if (dims == null) return null;
  return dims.width / dims.height;
}

String stripMessageMarkers(String t) {
  var s = t;
  while (true) {
    if (s.startsWith(kFwdMarker)) {
      s = s.substring(kFwdMarker.length);
      continue;
    }
    if (s.startsWith(kBundleStart)) {
      final end = s.indexOf(kBundleEnd, kBundleStart.length);
      if (end >= kBundleStart.length) {
        s = s.substring(end + kBundleEnd.length);
        continue;
      }
    }
    if (s.startsWith(kDimStart)) {
      final end = s.indexOf(kDimEnd, kDimStart.length);
      if (end >= kDimStart.length) {
        s = s.substring(end + kDimEnd.length);
        continue;
      }
    }
    return s;
  }
}

String stripFwdMarker(String t) => stripMessageMarkers(t);
