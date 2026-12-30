import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A partial response retains field presence so an explicit null can reset a value.
class SharedChatTheme {
  const SharedChatTheme._(this.fields);
  static const empty = SharedChatTheme._({});
  final Map<String, dynamic> fields;
  String? get backgroundUrl => fields['background_url'] as String?;
  String? get bubbleColor => fields['bubble_color'] as String?;
  int? get version => fields['theme_version'] as int?;
  int? get updatedBy => fields['theme_updated_by'] as int?;
  String? get updatedAt => fields['theme_updated_at'] as String?;
  Color? get color => bubbleColor == null
      ? null
      : Color(0xff000000 | int.parse(bubbleColor!.substring(1), radix: 16));

  static final _hex = RegExp(r'^#[0-9a-fA-F]{6}$');

  factory SharedChatTheme.fromJson(Map<String, dynamic> json) {
    final fields = <String, dynamic>{};
    final rawVersion = json['theme_version'] ?? json['themeVersion'] ?? json['version'];
    final version = rawVersion != null ? int.tryParse('$rawVersion') : null;
    if (version != null && version >= 0) fields['theme_version'] = version;

    final bgVal = json['background_url'] ?? json['background_image'] ?? json['backgroundImage'] ?? json['backgroundUrl'];
    if (bgVal == null && (json.containsKey('background_url') || json.containsKey('background_image') || json.containsKey('backgroundImage') || json.containsKey('backgroundUrl'))) {
      fields['background_url'] = null;
    } else if (bgVal is String && bgVal.trim().isNotEmpty && bgVal.trim() != 'null') {
      fields['background_url'] = bgVal.trim();
    }

    final colorVal = json['bubble_color'] ?? json['bubbleColor'] ?? json['color'];
    if (colorVal == null && (json.containsKey('bubble_color') || json.containsKey('bubbleColor') || json.containsKey('color'))) {
      fields['bubble_color'] = null;
    } else if (colorVal is String && colorVal.trim().isNotEmpty && colorVal.trim() != 'null') {
      var colorStr = colorVal.trim();
      if (!colorStr.startsWith('#')) colorStr = '#$colorStr';
      if (_hex.hasMatch(colorStr)) fields['bubble_color'] = colorStr.toUpperCase();
    }

    final updatedAt = json['theme_updated_at'] ?? json['themeUpdatedAt'] ?? json['updatedAt'];
    if (updatedAt != null) {
      fields['theme_updated_at'] = updatedAt is String ? updatedAt.trim() : '$updatedAt';
    } else if (json.containsKey('theme_updated_at') || json.containsKey('themeUpdatedAt') || json.containsKey('updatedAt')) {
      fields['theme_updated_at'] = null;
    }

    final updatedBy = json['theme_updated_by'] ?? json['themeUpdatedBy'] ?? json['updatedBy'];
    if (updatedBy != null) {
      final user = int.tryParse('$updatedBy');
      if (user != null) fields['theme_updated_by'] = user;
    } else if (json.containsKey('theme_updated_by') || json.containsKey('themeUpdatedBy') || json.containsKey('updatedBy')) {
      fields['theme_updated_by'] = null;
    }

    return SharedChatTheme._(Map.unmodifiable(fields));
  }

  SharedChatTheme merge(SharedChatTheme patch, {bool event = false}) {
    final next = patch.version;
    if (event && next != null && version != null && next <= version!) return this;
    if (version != null && next != null && next < version!) return this;
    if (patch.fields.isEmpty) return this;
    final merged = {...fields, ...patch.fields};
    return mapEquals(fields, merged)
        ? this
        : SharedChatTheme._(Map.unmodifiable(merged));
  }
}

/// Separate from conversation snapshots so chat_created and message writes
/// cannot replace newer theme revisions or discard themes outside page one.
class SharedChatThemes {
  SharedChatThemes(this.accountId, this._prefs);
  final int? accountId;
  final SharedPreferences? _prefs;
  static SharedChatThemes active = SharedChatThemes(null, null);
  final _entries = <String, ValueNotifier<SharedChatTheme>>{};

  static void bind(int? user, SharedPreferences? prefs) {
    if (active.accountId != user || active._prefs != prefs) {
      active = SharedChatThemes(user, prefs);
    }
  }

  String _key(String id) => 'PREF_CHAT_ACCOUNT_${accountId}_THEME_$id';

  ValueNotifier<SharedChatTheme> listen(String id) =>
      _entries.putIfAbsent(id, () {
        final raw = _prefs?.getString(_key(id));
        if (raw != null) {
          try {
            final json = jsonDecode(raw);
            if (json is Map<String, dynamic>) {
              return ValueNotifier(SharedChatTheme.fromJson(json));
            }
          } on FormatException {
            // The next chat list response repairs malformed cache data.
          }
        }
        return ValueNotifier(SharedChatTheme.empty);
      });

  SharedChatTheme read(String? id) => id == null || accountId == null
      ? SharedChatTheme.empty
      : listen(id).value;

  void apply(int id, SharedChatTheme patch, {bool event = false}) {
    if (accountId == null || id <= 0 || patch.fields.isEmpty || this != active) {
      return;
    }
    final entry = listen('$id');
    final next = entry.value.merge(patch, event: event);
    if (identical(next, entry.value)) return;
    entry.value = next;
    unawaited(_prefs?.setString(_key('$id'), jsonEncode(next.fields)));
  }

  void applyEvent(Map<String, dynamic> json) {
    final changeType = json['change_type'] ?? json['changeType'] ?? json['type'];
    if (changeType != null && changeType != 'theme' && !json.containsKey('bubble_color') && !json.containsKey('bubbleColor')) return;
    final rawId = json['chat_head_id'] ?? json['chat_id'] ?? json['chatId'] ?? json['id'];
    final id = rawId != null ? int.tryParse('$rawId') : null;
    if (id != null) apply(id, SharedChatTheme.fromJson(json), event: true);
  }
}
