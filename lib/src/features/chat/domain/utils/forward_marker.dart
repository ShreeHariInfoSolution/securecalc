/// Invisible prefixes stored INSIDE the encrypted message text.
/// The server never sees them, so no backend change is needed.
const String kFwdMarker = '\u2063\u2064\u2063';
const String kBundleStart = '\u2063\u2062\u2063';
const String kBundleEnd = '\u2062\u2063\u2062';
const String _kZero = '\u200C';
const String _kOne = '\u200D';

String _encodeBundleTag(String bundleId) {
  final bytes = bundleId.codeUnits;
  final buf = StringBuffer(kBundleStart);
  for (final code in bytes) {
    final byte = code & 0xFF;
    for (int bit = 7; bit >= 0; bit--) {
      buf.write(((byte >> bit) & 1) == 1 ? _kOne : _kZero);
    }
  }
  buf.write(kBundleEnd);
  return buf.toString();
}

String? _decodeBundleTagPayload(String payload) {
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
}) {
  final clean = stripMessageMarkers(text);
  final buf = StringBuffer();
  if (forwarded) buf.write(kFwdMarker);
  final trimmedBundle = bundleId?.trim() ?? '';
  if (trimmedBundle.isNotEmpty) {
    buf.write(_encodeBundleTag(trimmedBundle));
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
    if (s.startsWith(kBundleStart)) {
      final end = s.indexOf(kBundleEnd, kBundleStart.length);
      if (end > kBundleStart.length) {
        return _decodeBundleTagPayload(
          s.substring(kBundleStart.length, end),
        );
      }
    }
    return null;
  }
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
    return s;
  }
}

String stripFwdMarker(String t) => stripMessageMarkers(t);
