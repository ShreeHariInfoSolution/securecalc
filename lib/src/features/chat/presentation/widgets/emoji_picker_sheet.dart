import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/utils/emoji_normalizer.dart';

class _EmojiEntry {
  final String emoji;
  final String keywords;
  const _EmojiEntry(this.emoji, this.keywords);
}

class _EmojiCategory {
  final String id;
  final String title;
  final IconData icon;
  final List<_EmojiEntry> entries;
  const _EmojiCategory({
    required this.id,
    required this.title,
    required this.icon,
    required this.entries,
  });
}

/// Full categorized, searchable emoji picker bottom sheet for message reactions.
class EmojiPickerSheet extends StatefulWidget {
  final String? currentReaction;
  final ValueChanged<String> onSelected;
  final bool autoFocusSearch;
  final bool recordUsage;

  const EmojiPickerSheet({
    super.key,
    this.currentReaction,
    required this.onSelected,
    this.autoFocusSearch = false,
    this.recordUsage = true,
  });

  static const String _recentPrefKey = 'recent_reaction_emojis';
  static const String _usageCountsPrefKey = 'reaction_emoji_usage_counts';
  static const List<String> defaultQuickReactions = [
    '👍',
    '❤️',
    '😂',
    '😮',
    '😢',
    '🙏',
    '👻',
  ];
  static const List<String> _defaultRecents = [
    '👍',
    '❤️',
    '😂',
    '😮',
    '😢',
    '🙏',
    '🔥',
    '🎉',
    '💯',
    '👏',
    '🥰',
    '🤯',
    '👻',
    '🤝',
    '💪',
    '✨',
  ];

  static final Map<String, int> _cachedCounts = <String, int>{};
  static final List<String> _cachedRecents = <String>[];
  static bool _loaded = false;
  static Future<void>? _loadFuture;

  static bool get isLoaded => _loaded;

  @visibleForTesting
  static void resetCacheForTest() {
    _cachedCounts.clear();
    _cachedRecents.clear();
    _loaded = false;
    _loadFuture = null;
  }

  static Future<void> ensureLoaded({bool force = false}) {
    if (_loaded && !force) return Future.value();
    if (!force && _loadFuture != null) return _loadFuture!;
    final future = _loadFromDisk().whenComplete(() {
      _loadFuture = null;
    });
    _loadFuture = future;
    return future;
  }

  static Future<void> _loadFromDisk() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final diskCounts = _decodeCounts(prefs.getString(_usageCountsPrefKey));
      final diskRecents = _decodeRecents(prefs.getStringList(_recentPrefKey));

      // Merge any in-memory increments recorded before disk load finished.
      if (!_loaded) {
        for (final entry in diskCounts.entries) {
          _cachedCounts[entry.key] =
              (_cachedCounts[entry.key] ?? 0) + entry.value;
        }
        final seen = <String>{..._cachedRecents};
        for (final emoji in diskRecents) {
          if (seen.add(emoji)) {
            _cachedRecents.add(emoji);
          }
        }
        if (_cachedRecents.length > 40) {
          _cachedRecents.removeRange(40, _cachedRecents.length);
        }
      }
      _loaded = true;
    } catch (_) {
      _loaded = true;
    }
  }

  static Map<String, int> _decodeCounts(String? raw) {
    if (raw == null || raw.trim().isEmpty) return <String, int>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, int>{};
      final out = <String, int>{};
      decoded.forEach((key, value) {
        final norm = normalizeEmojiText(key.toString().trim());
        final count = value is int ? value : int.tryParse(value.toString()) ?? 0;
        if (norm.isNotEmpty && norm != 'star' && count > 0) {
          out[norm] = (out[norm] ?? 0) + count;
        }
      });
      return out;
    } catch (_) {
      return <String, int>{};
    }
  }

  static List<String> _decodeRecents(List<String>? raw) {
    if (raw == null || raw.isEmpty) return const <String>[];
    final seen = <String>{};
    final out = <String>[];
    for (final item in raw) {
      final norm = normalizeEmojiText(item.trim());
      if (norm.isNotEmpty && norm != 'star' && seen.add(norm)) {
        out.add(norm);
      }
    }
    return out;
  }

  static List<String> _rankEmojis({
    required List<String> fallback,
    required int maxCount,
  }) {
    final recentIndex = <String, int>{
      for (int i = 0; i < _cachedRecents.length; i++) _cachedRecents[i]: i,
    };

    final usedEntries = _cachedCounts.entries
        .where((e) => e.value > 0 && e.key.isNotEmpty && e.key != 'star')
        .toList()
      ..sort((a, b) {
        final countCmp = b.value.compareTo(a.value);
        if (countCmp != 0) return countCmp;
        final aIdx = recentIndex[a.key] ?? 1 << 30;
        final bIdx = recentIndex[b.key] ?? 1 << 30;
        return aIdx.compareTo(bIdx);
      });

    final result = <String>[];
    final seen = <String>{};

    for (final entry in usedEntries) {
      if (result.length >= maxCount) break;
      final norm = normalizeEmojiText(entry.key);
      if (seen.add(norm)) {
        result.add(norm);
      }
    }

    for (final item in fallback) {
      if (result.length >= maxCount) break;
      final norm = normalizeEmojiText(item);
      if (norm.isNotEmpty && norm != 'star' && seen.add(norm)) {
        result.add(norm);
      }
    }

    return result;
  }

  /// Top quick-reaction emojis ordered by usage frequency (most-used first),
  /// with recency tie-breaker and default reactions filling remaining slots.
  static List<String> getQuickReactions({int count = 7}) {
    return _rankEmojis(
      fallback: defaultQuickReactions,
      maxCount: count,
    );
  }

  /// Frequently-used emojis for the top section of [EmojiPickerSheet].
  static List<String> getFrequentlyUsedEmojis({int maxCount = 24}) {
    return _rankEmojis(
      fallback: <String>[..._cachedRecents, ..._defaultRecents],
      maxCount: maxCount,
    );
  }

  static Future<void> recordRecent(String emoji) async {
    final norm = normalizeEmojiText(emoji.trim());
    if (norm.isEmpty || norm == 'star') return;

    // Update in-memory cache immediately so subsequent reaction overlays
    // reflect the latest usage counts without waiting on disk I/O.
    _cachedCounts[norm] = (_cachedCounts[norm] ?? 0) + 1;
    _cachedRecents.removeWhere((e) => normalizeEmojiText(e) == norm);
    _cachedRecents.insert(0, norm);
    if (_cachedRecents.length > 40) {
      _cachedRecents.removeRange(40, _cachedRecents.length);
    }

    try {
      if (!_loaded) {
        await ensureLoaded();
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_usageCountsPrefKey, jsonEncode(_cachedCounts));
      await prefs.setStringList(_recentPrefKey, _cachedRecents);
    } catch (_) {}
  }

  static Future<String?> show(
    BuildContext context, {
    String? currentReaction,
    bool autoFocusSearch = false,
    bool recordUsage = true,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => EmojiPickerSheet(
        currentReaction: currentReaction,
        autoFocusSearch: autoFocusSearch,
        recordUsage: recordUsage,
        onSelected: (emoji) {
          Navigator.of(sheetCtx).pop(emoji);
        },
      ),
    );
  }

  @override
  State<EmojiPickerSheet> createState() => _EmojiPickerSheetState();
}

class _EmojiPickerSheetState extends State<EmojiPickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  late final Map<String, GlobalKey> _sectionKeys = {
    'recent': GlobalKey(),
    for (final cat in _categories) cat.id: GlobalKey(),
  };

  late final Map<String, GlobalKey> _tabKeys = {
    'recent': GlobalKey(),
    for (final cat in _categories) cat.id: GlobalKey(),
  };

  final Map<String, double> _cachedHeaderHeights = {};
  double _cachedHeaderHeight = 32.0;
  double? _viewportWidth;
  bool _isProgrammaticScroll = false;
  int _programmaticScrollToken = 0;

  List<String> _recentEmojis = EmojiPickerSheet.getFrequentlyUsedEmojis();
  String _query = '';
  String _selectedCategoryId = 'recent';

  @override
  void initState() {
    super.initState();
    _loadRecents();
    _scrollController.addListener(_onScroll);
    _searchController.addListener(() {
      final next = _searchController.text.trim();
      if (next != _query) {
        setState(() {
          _query = next;
          if (next.isEmpty) {
            _selectedCategoryId = 'recent';
          }
        });
      }
    });
  }

  Future<void> _loadRecents() async {
    try {
      await EmojiPickerSheet.ensureLoaded();
      if (mounted) {
        setState(() {
          _recentEmojis = EmojiPickerSheet.getFrequentlyUsedEmojis();
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  double _resolveHeaderHeight() {
    for (final entry in _sectionKeys.entries) {
      final ro = entry.value.currentContext?.findRenderObject();
      if (ro is RenderBox && ro.hasSize) {
        _cachedHeaderHeights[entry.key] = ro.size.height;
        _cachedHeaderHeight = ro.size.height;
        return ro.size.height;
      }
    }
    return _cachedHeaderHeight;
  }

  Map<String, double> _computeSectionOffsets(double viewportWidth) {
    final offsets = <String, double>{};
    final defaultHeaderHeight = _resolveHeaderHeight();
    const horizontalPadding = 28.0; // SliverPadding horizontal: 14 * 2
    const crossAxisCount = 7;
    const spacing = 6.0;
    final usableWidth =
        (viewportWidth - horizontalPadding - spacing * (crossAxisCount - 1))
            .clamp(0.0, double.infinity);
    final tileExtent = usableWidth / crossAxisCount;

    double headerHeightFor(String id) {
      final ro = _sectionKeys[id]?.currentContext?.findRenderObject();
      if (ro is RenderBox && ro.hasSize) {
        _cachedHeaderHeights[id] = ro.size.height;
        return ro.size.height;
      }
      return _cachedHeaderHeights[id] ?? defaultHeaderHeight;
    }

    double gridHeightFor(int count) {
      if (count <= 0) return 0.0;
      final rows = (count / crossAxisCount).ceil();
      return rows * tileExtent + (rows - 1) * spacing;
    }

    var cursor = 0.0;
    offsets['recent'] = cursor;
    cursor += headerHeightFor('recent') + gridHeightFor(_recentEmojis.length);

    for (final cat in _categories) {
      offsets[cat.id] = cursor;
      cursor += headerHeightFor(cat.id) + gridHeightFor(cat.entries.length);
    }
    return offsets;
  }

  String _categoryAtOffset(
    double offset,
    Map<String, double> offsets,
    List<String> orderedIds,
  ) {
    const activationLead = 24.0;
    var active = orderedIds.first;
    for (final id in orderedIds) {
      final start = offsets[id];
      if (start == null) continue;
      if (offset + activationLead >= start) {
        active = id;
      } else {
        break;
      }
    }
    return active;
  }

  void _ensureCategoryChipVisible(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _tabKeys[id]?.currentContext;
      if (ctx == null) return;
      unawaited(
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: 0.5,
        ),
      );
    });
  }

  void _onScroll() {
    if (_isProgrammaticScroll || !_scrollController.hasClients) return;
    final viewportWidth = _viewportWidth;
    if (viewportWidth == null || viewportWidth <= 0) return;

    final position = _scrollController.position;
    final offset = position.pixels;
    final offsets = _computeSectionOffsets(viewportWidth);
    final orderedIds = <String>['recent', for (final cat in _categories) cat.id];

    String nextId;
    if (position.maxScrollExtent > 0 &&
        offset >= position.maxScrollExtent - 2.0) {
      final lastId = orderedIds.last;
      final lastStart = offsets[lastId] ?? 0.0;
      if (offset + position.viewportDimension >= lastStart + 32.0) {
        nextId = lastId;
      } else {
        nextId = _categoryAtOffset(offset, offsets, orderedIds);
      }
    } else {
      nextId = _categoryAtOffset(offset, offsets, orderedIds);
    }

    if (nextId != _selectedCategoryId) {
      setState(() => _selectedCategoryId = nextId);
      _ensureCategoryChipVisible(nextId);
    }
  }

  Future<void> _scrollToCategory(String id) async {
    setState(() => _selectedCategoryId = id);
    _ensureCategoryChipVisible(id);

    if (_scrollController.hasClients) {
      final viewportWidth = _viewportWidth;
      final targetOffset = (viewportWidth != null && viewportWidth > 0)
          ? _computeSectionOffsets(viewportWidth)[id]
          : null;
      if (targetOffset != null) {
        final clamped = targetOffset.clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        );
        final token = ++_programmaticScrollToken;
        _isProgrammaticScroll = true;
        try {
          await _scrollController.animateTo(
            clamped,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          );
        } finally {
          if (mounted && token == _programmaticScrollToken) {
            _isProgrammaticScroll = false;
          }
        }
        return;
      }
    }

    final key = _sectionKeys[id];
    final ctx = key?.currentContext;
    if (ctx != null) {
      await Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: 0.0,
      );
    }
  }

  void _pickEmoji(String rawEmoji) {
    HapticFeedback.selectionClick();
    final norm = normalizeEmojiText(rawEmoji);
    final currentNorm = widget.currentReaction == null
        ? null
        : normalizeEmojiText(widget.currentReaction!);
    final result = norm == currentNorm ? '' : norm;
    if (result.isNotEmpty && widget.recordUsage) {
      unawaited(EmojiPickerSheet.recordRecent(result));
    }
    widget.onSelected(result);
  }

  List<_EmojiEntry> get _searchResults {
    final q = _query.toLowerCase();
    if (q.isEmpty) return const [];
    final seen = <String>{};
    final out = <_EmojiEntry>[];
    for (final cat in _categories) {
      for (final entry in cat.entries) {
        final norm = normalizeEmojiText(entry.emoji);
        if (norm.contains(_query) ||
            entry.keywords.toLowerCase().contains(q) ||
            cat.title.toLowerCase().contains(q)) {
          if (seen.add(norm)) {
            out.add(_EmojiEntry(norm, entry.keywords));
          }
        }
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mq = MediaQuery.of(context);
    final viewInsetsBottom = mq.viewInsets.bottom;
    final sheetHeight = (mq.size.height * 0.72).clamp(360.0, 620.0);
    final currentNorm = widget.currentReaction == null ||
            widget.currentReaction!.trim().isEmpty ||
            widget.currentReaction == 'star'
        ? null
        : normalizeEmojiText(widget.currentReaction!);
    final isIos = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

    final bgColor = isDark
        ? const Color(0xFF1C1C1E)
        : (isIos ? const Color(0xFFF2F2F7) : Colors.white);
    final fieldBg = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.06);
    final textColor = isDark ? Colors.white : Colors.black87;
    final mutedColor = isDark ? Colors.white60 : Colors.black54;

    final searching = _query.isNotEmpty;
    final results = searching ? _searchResults : const <_EmojiEntry>[];

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsetsBottom),
      child: Container(
        height: sheetHeight,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          border: Border(
            top: BorderSide(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.12)
                  : Colors.black.withValues(alpha: 0.08),
              width: 0.6,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4.5,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black26,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    Text(
                      'Reactions',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: textColor,
                      ),
                    ),
                    const Spacer(),
                    if (currentNorm != null)
                      TextButton.icon(
                        onPressed: () => _pickEmoji(currentNorm),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: Colors.redAccent,
                        ),
                        icon: Text(
                          currentNorm,
                          style: const TextStyle(fontSize: 16),
                        ),
                        label: const Text(
                          'Remove',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        CupertinoIcons.xmark_circle_fill,
                        color: mutedColor,
                        size: 22,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Container(
                  height: 42,
                  decoration: BoxDecoration(
                    color: fieldBg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: TextField(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    autofocus: widget.autoFocusSearch,
                    style: TextStyle(color: textColor, fontSize: 15),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Search emoji (e.g. heart, laugh, fire, ok)...',
                      hintStyle: TextStyle(color: mutedColor, fontSize: 14.5),
                      prefixIcon: Icon(
                        CupertinoIcons.search,
                        size: 18,
                        color: mutedColor,
                      ),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              icon: Icon(
                                CupertinoIcons.clear_circled_solid,
                                size: 18,
                                color: mutedColor,
                              ),
                              onPressed: () {
                                _searchController.clear();
                              },
                            )
                          : null,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                  ),
                ),
              ),
              if (!searching)
                SizedBox(
                  height: 40,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        _CategoryChip(
                          key: _tabKeys['recent'],
                          icon: CupertinoIcons.clock_fill,
                          label: 'Recent',
                          selected: _selectedCategoryId == 'recent',
                          isDark: isDark,
                          onTap: () => unawaited(_scrollToCategory('recent')),
                        ),
                        for (final cat in _categories)
                          _CategoryChip(
                            key: _tabKeys[cat.id],
                            icon: cat.icon,
                            label: cat.title,
                            selected: _selectedCategoryId == cat.id,
                            isDark: isDark,
                            onTap: () => unawaited(_scrollToCategory(cat.id)),
                          ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 6),
              Expanded(
                child: searching
                    ? (results.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  CupertinoIcons.smiley,
                                  size: 40,
                                  color: mutedColor,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'No emoji matching "$_query"',
                                  style: TextStyle(
                                    color: mutedColor,
                                    fontSize: 14.5,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : GridView.builder(
                            padding: const EdgeInsets.fromLTRB(14, 4, 14, 18),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 7,
                              mainAxisSpacing: 6,
                              crossAxisSpacing: 6,
                            ),
                            itemCount: results.length,
                            itemBuilder: (_, idx) => _EmojiTile(
                              emoji: results[idx].emoji,
                              selected: results[idx].emoji == currentNorm,
                              isDark: isDark,
                              onTap: () => _pickEmoji(results[idx].emoji),
                            ),
                          ))
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          _viewportWidth = constraints.maxWidth;
                          return CustomScrollView(
                            controller: _scrollController,
                            slivers: [
                              _buildSectionHeader(
                                key: _sectionKeys['recent'],
                                title: 'FREQUENTLY USED',
                                mutedColor: mutedColor,
                              ),
                              _buildEmojiGridSliver(
                                _recentEmojis,
                                currentNorm: currentNorm,
                                isDark: isDark,
                              ),
                              for (final cat in _categories) ...[
                                _buildSectionHeader(
                                  key: _sectionKeys[cat.id],
                                  title: cat.title.toUpperCase(),
                                  mutedColor: mutedColor,
                                ),
                                _buildEmojiGridSliver(
                                  cat.entries.map((e) => e.emoji).toList(),
                                  currentNorm: currentNorm,
                                  isDark: isDark,
                                ),
                              ],
                              const SliverToBoxAdapter(
                                child: SizedBox(height: 20),
                              ),
                            ],
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader({
    Key? key,
    required String title,
    required Color mutedColor,
  }) {
    return SliverToBoxAdapter(
      child: Padding(
        key: key,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: mutedColor,
          ),
        ),
      ),
    );
  }

  Widget _buildEmojiGridSliver(
    List<String> emojis, {
    required String? currentNorm,
    required bool isDark,
  }) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 7,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final e = normalizeEmojiText(emojis[index]);
            return _EmojiTile(
              emoji: e,
              selected: e == currentNorm,
              isDark: isDark,
              onTap: () => _pickEmoji(e),
            );
          },
          childCount: emojis.length,
        ),
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  const _CategoryChip({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? (isDark
            ? Colors.white.withValues(alpha: 0.16)
            : Colors.black.withValues(alpha: 0.10))
        : Colors.transparent;
    final fg = selected
        ? (isDark ? Colors.white : Colors.black)
        : (isDark ? Colors.white60 : Colors.black54);

    return Tooltip(
      message: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(icon, size: 19, color: fg),
        ),
      ),
    );
  }
}

class _EmojiTile extends StatelessWidget {
  final String emoji;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  const _EmojiTile({
    required this.emoji,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? (isDark
              ? Colors.white.withValues(alpha: 0.20)
              : Colors.black.withValues(alpha: 0.10))
          : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Center(
          child: Text(
            emoji,
            style: const TextStyle(
              fontSize: 28,
              height: 1.15,
              fontFamilyFallback: [
                'Apple Color Emoji',
                'Noto Color Emoji',
                'Segoe UI Emoji',
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const List<_EmojiCategory> _categories = [
  _EmojiCategory(
    id: 'smileys',
    title: 'Smileys & Emotion',
    icon: CupertinoIcons.smiley_fill,
    entries: [
      _EmojiEntry('😀', 'grinning happy smile face'),
      _EmojiEntry('😃', 'smiley happy big grin'),
      _EmojiEntry('😄', 'smile happy eyes laugh'),
      _EmojiEntry('😁', 'beaming grin teeth happy'),
      _EmojiEntry('😆', 'laughing haha xd squint'),
      _EmojiEntry('😅', 'sweat smile relief nervous'),
      _EmojiEntry('🤣', 'rofl rolling laugh funny lol'),
      _EmojiEntry('😂', 'joy tears laugh crying lol funny'),
      _EmojiEntry('🙂', 'slightly smiling happy ok'),
      _EmojiEntry('🙃', 'upside down silly sarcasm'),
      _EmojiEntry('🫠', 'melting face hot awkward'),
      _EmojiEntry('😉', 'wink flirt joke'),
      _EmojiEntry('😊', 'blush happy warm smile'),
      _EmojiEntry('😇', 'angel halo innocent good'),
      _EmojiEntry('🥰', 'love hearts smiling adore'),
      _EmojiEntry('😍', 'heart eyes love crush adore'),
      _EmojiEntry('🤩', 'star struck excited amazed wow'),
      _EmojiEntry('😘', 'kiss blow love heart'),
      _EmojiEntry('😗', 'kissing whistle'),
      _EmojiEntry('☺️', 'relaxed blush cute smile'),
      _EmojiEntry('😚', 'kissing closed eyes'),
      _EmojiEntry('😙', 'kissing smiling eyes'),
      _EmojiEntry('🥲', 'smiling tear proud emotional'),
      _EmojiEntry('😋', 'yum delicious tongue tasty'),
      _EmojiEntry('😛', 'tongue silly playful'),
      _EmojiEntry('😜', 'wink tongue crazy playful'),
      _EmojiEntry('🤪', 'zany crazy goofy silly'),
      _EmojiEntry('😝', 'squint tongue playful'),
      _EmojiEntry('🤑', 'money rich cash dollar'),
      _EmojiEntry('🤗', 'hug warm embrace'),
      _EmojiEntry('🤭', 'hand over mouth giggle oops'),
      _EmojiEntry('🫢', 'open eyes hand mouth gasp shock'),
      _EmojiEntry('🫣', 'peeking eye shy scared'),
      _EmojiEntry('🤫', 'shh quiet secret silence'),
      _EmojiEntry('🤔', 'thinking hmm ponder idea'),
      _EmojiEntry('🫡', 'salute respect yes sir'),
      _EmojiEntry('🤐', 'zipper mouth secret quiet'),
      _EmojiEntry('🤨', 'raised eyebrow skeptic doubt'),
      _EmojiEntry('😐', 'neutral blank meh'),
      _EmojiEntry('😑', 'expressionless blank annoyed'),
      _EmojiEntry('😶', 'no mouth silent speechless'),
      _EmojiEntry('🫥', 'dotted line invisible disappear'),
      _EmojiEntry('😏', 'smirk sly cool'),
      _EmojiEntry('😒', 'unamused annoyed meh'),
      _EmojiEntry('🙄', 'eye roll whatever annoyed'),
      _EmojiEntry('😬', 'grimace awkward cringe yikes'),
      _EmojiEntry('😮‍💨', 'exhale sigh relief tired'),
      _EmojiEntry('🤥', 'lying pinocchio nose'),
      _EmojiEntry('😌', 'relieved calm peaceful'),
      _EmojiEntry('😔', 'pensive sad down'),
      _EmojiEntry('😪', 'sleepy tired tear'),
      _EmojiEntry('🤤', 'drool hungry yum'),
      _EmojiEntry('😴', 'sleeping zzz tired'),
      _EmojiEntry('😷', 'mask sick medical'),
      _EmojiEntry('🤒', 'thermometer sick fever'),
      _EmojiEntry('🤕', 'bandage hurt injured'),
      _EmojiEntry('🤢', 'nauseated sick gross'),
      _EmojiEntry('🤮', 'vomiting sick gross'),
      _EmojiEntry('🤧', 'sneeze tissue sick cold'),
      _EmojiEntry('🥵', 'hot sweating heat'),
      _EmojiEntry('🥶', 'cold freezing ice'),
      _EmojiEntry('🥴', 'woozy dizzy drunk'),
      _EmojiEntry('😵', 'dizzy knocked out'),
      _EmojiEntry('😵‍💫', 'spiral eyes dizzy confused'),
      _EmojiEntry('🤯', 'mind blown shocked amazed boom'),
      _EmojiEntry('🤠', 'cowboy hat yeehaw'),
      _EmojiEntry('🥳', 'party celebrate birthday hooray'),
      _EmojiEntry('🥸', 'disguise glasses mustache'),
      _EmojiEntry('😎', 'cool sunglasses chill boss'),
      _EmojiEntry('🤓', 'nerd glasses smart geek'),
      _EmojiEntry('🧐', 'monocle inspect classy'),
      _EmojiEntry('😕', 'confused unsure'),
      _EmojiEntry('🫤', 'diagonal mouth unsure meh'),
      _EmojiEntry('😟', 'worried anxious concerned'),
      _EmojiEntry('🙁', 'frowning sad'),
      _EmojiEntry('☹️', 'frown sad'),
      _EmojiEntry('😮', 'open mouth wow surprised'),
      _EmojiEntry('😯', 'hushed surprised quiet'),
      _EmojiEntry('😲', 'astonished shocked omg'),
      _EmojiEntry('😳', 'flushed embarrassed blush'),
      _EmojiEntry('🥺', 'pleading puppy eyes please cute'),
      _EmojiEntry('🥹', 'holding back tears touched proud'),
      _EmojiEntry('😦', 'frowning open mouth shock'),
      _EmojiEntry('😧', 'anguished worried'),
      _EmojiEntry('😨', 'fearful scared'),
      _EmojiEntry('😰', 'anxious sweat nervous'),
      _EmojiEntry('😥', 'sad relieved sweat'),
      _EmojiEntry('😢', 'cry sad tear'),
      _EmojiEntry('😭', 'loudly crying sob sad tears'),
      _EmojiEntry('😱', 'scream fear omg shocked'),
      _EmojiEntry('😖', 'confounded frustrated'),
      _EmojiEntry('😣', 'persevere struggle'),
      _EmojiEntry('😞', 'disappointed sad'),
      _EmojiEntry('😓', 'downcast sweat stress'),
      _EmojiEntry('😩', 'weary tired whine'),
      _EmojiEntry('😫', 'tired exhausted'),
      _EmojiEntry('🥱', 'yawn sleepy bored'),
      _EmojiEntry('😤', 'triumph steam angry hmph'),
      _EmojiEntry('😡', 'pouting angry mad rage red'),
      _EmojiEntry('😠', 'angry mad annoyed'),
      _EmojiEntry('🤬', 'cursing swearing rage mad'),
      _EmojiEntry('😈', 'devil horns smiling mischievous'),
      _EmojiEntry('👿', 'angry devil imp'),
      _EmojiEntry('💀', 'skull dead lol rip'),
      _EmojiEntry('☠️', 'skull crossbones pirate danger'),
      _EmojiEntry('💩', 'poop funny'),
      _EmojiEntry('🤡', 'clown circus funny'),
      _EmojiEntry('👹', 'ogre monster mask'),
      _EmojiEntry('👺', 'goblin mask'),
      _EmojiEntry('👻', 'ghost boo halloween'),
      _EmojiEntry('👽', 'alien ufo space'),
      _EmojiEntry('👾', 'alien monster game'),
      _EmojiEntry('🤖', 'robot bot tech'),
      _EmojiEntry('😺', 'cat grin happy'),
      _EmojiEntry('😸', 'cat smile'),
      _EmojiEntry('😹', 'cat joy tears laugh'),
      _EmojiEntry('😻', 'cat heart eyes love'),
      _EmojiEntry('😼', 'cat smirk'),
      _EmojiEntry('😽', 'cat kiss'),
      _EmojiEntry('🙀', 'cat weary shock'),
      _EmojiEntry('😿', 'cat cry sad'),
      _EmojiEntry('😾', 'cat angry'),
    ],
  ),
  _EmojiCategory(
    id: 'gestures',
    title: 'Gestures & People',
    icon: CupertinoIcons.hand_thumbsup_fill,
    entries: [
      _EmojiEntry('👋', 'wave hello hi bye'),
      _EmojiEntry('🤚', 'raised back hand stop'),
      _EmojiEntry('🖐️', 'hand five fingers'),
      _EmojiEntry('✋', 'raised hand stop high five'),
      _EmojiEntry('🖖', 'vulcan salute spock'),
      _EmojiEntry('👌', 'ok perfect nice'),
      _EmojiEntry('🤌', 'pinched fingers chef kiss italian'),
      _EmojiEntry('🤏', 'pinch tiny small little'),
      _EmojiEntry('✌️', 'peace victory two'),
      _EmojiEntry('🤞', 'crossed fingers luck hope'),
      _EmojiEntry('🫰', 'finger heart snap money love'),
      _EmojiEntry('🤟', 'love you hand sign'),
      _EmojiEntry('🤘', 'rock on metal horns'),
      _EmojiEntry('🤙', 'call me shaka hang loose'),
      _EmojiEntry('👈', 'point left'),
      _EmojiEntry('👉', 'point right'),
      _EmojiEntry('👆', 'point up'),
      _EmojiEntry('👇', 'point down'),
      _EmojiEntry('☝️', 'index up one'),
      _EmojiEntry('🫵', 'point at you'),
      _EmojiEntry('👍', 'thumbs up like yes good ok approve'),
      _EmojiEntry('👎', 'thumbs down dislike no bad'),
      _EmojiEntry('✊', 'fist power solidarity'),
      _EmojiEntry('👊', 'fist bump punch bro'),
      _EmojiEntry('🤛', 'left fist bump'),
      _EmojiEntry('🤜', 'right fist bump'),
      _EmojiEntry('👏', 'clap applause bravo congrats'),
      _EmojiEntry('🙌', 'raised hands celebrate praise yay'),
      _EmojiEntry('🫶', 'heart hands love'),
      _EmojiEntry('👐', 'open hands hug'),
      _EmojiEntry('🤲', 'palms up prayer'),
      _EmojiEntry('🤝', 'handshake deal agree'),
      _EmojiEntry('🙏', 'pray please thank you thanks namaste'),
      _EmojiEntry('✍️', 'writing write note'),
      _EmojiEntry('💅', 'nail polish sass'),
      _EmojiEntry('🤳', 'selfie phone'),
      _EmojiEntry('💪', 'muscle strong flex gym power'),
      _EmojiEntry('👀', 'eyes look watch see'),
      _EmojiEntry('👁️', 'eye see watch'),
      _EmojiEntry('🧠', 'brain smart mind think'),
      _EmojiEntry('🫂', 'hugging people hug comfort'),
      _EmojiEntry('💃', 'woman dancing party'),
      _EmojiEntry('🕺', 'man dancing party'),
      _EmojiEntry('🙇', 'bowing sorry respect'),
      _EmojiEntry('🤦', 'facepalm smh'),
      _EmojiEntry('🤷', 'shrug dunno idk'),
      _EmojiEntry('🙋', 'raising hand question'),
      _EmojiEntry('🙆', 'ok gesture'),
      _EmojiEntry('🙅', 'no gesture stop'),
    ],
  ),
  _EmojiCategory(
    id: 'hearts',
    title: 'Hearts & Love',
    icon: CupertinoIcons.heart_fill,
    entries: [
      _EmojiEntry('❤️', 'red heart love like'),
      _EmojiEntry('🩷', 'pink heart love cute'),
      _EmojiEntry('🧡', 'orange heart'),
      _EmojiEntry('💛', 'yellow heart friendship'),
      _EmojiEntry('💚', 'green heart'),
      _EmojiEntry('💙', 'blue heart trust'),
      _EmojiEntry('🩵', 'light blue heart'),
      _EmojiEntry('💜', 'purple heart'),
      _EmojiEntry('🤎', 'brown heart'),
      _EmojiEntry('🖤', 'black heart dark'),
      _EmojiEntry('🩶', 'grey heart'),
      _EmojiEntry('🤍', 'white heart pure'),
      _EmojiEntry('💔', 'broken heart sad'),
      _EmojiEntry('❤️‍🔥', 'heart on fire passion love'),
      _EmojiEntry('❤️‍🩹', 'mending heart heal'),
      _EmojiEntry('❣️', 'heart exclamation'),
      _EmojiEntry('💕', 'two hearts love'),
      _EmojiEntry('💞', 'revolving hearts'),
      _EmojiEntry('💓', 'beating heart'),
      _EmojiEntry('💗', 'growing heart'),
      _EmojiEntry('💖', 'sparkling heart love'),
      _EmojiEntry('💘', 'cupid arrow heart'),
      _EmojiEntry('💝', 'ribbon gift heart'),
      _EmojiEntry('💟', 'heart decoration'),
      _EmojiEntry('♥️', 'heart suit'),
      _EmojiEntry('💋', 'kiss lips'),
      _EmojiEntry('💌', 'love letter'),
      _EmojiEntry('💐', 'bouquet flowers'),
      _EmojiEntry('🌹', 'rose flower love'),
      _EmojiEntry('🥀', 'wilted flower sad'),
      _EmojiEntry('🌷', 'tulip flower'),
      _EmojiEntry('🌸', 'cherry blossom flower'),
      _EmojiEntry('🌺', 'hibiscus flower'),
      _EmojiEntry('🌻', 'sunflower'),
      _EmojiEntry('💍', 'ring wedding engaged'),
      _EmojiEntry('💎', 'diamond gem jewel'),
    ],
  ),
  _EmojiCategory(
    id: 'nature',
    title: 'Animals & Nature',
    icon: CupertinoIcons.paw,
    entries: [
      _EmojiEntry('🐶', 'dog puppy pet'),
      _EmojiEntry('🐱', 'cat kitty pet'),
      _EmojiEntry('🐭', 'mouse'),
      _EmojiEntry('🐹', 'hamster'),
      _EmojiEntry('🐰', 'rabbit bunny'),
      _EmojiEntry('🦊', 'fox'),
      _EmojiEntry('🐻', 'bear'),
      _EmojiEntry('🐼', 'panda'),
      _EmojiEntry('🐻‍❄️', 'polar bear'),
      _EmojiEntry('🐨', 'koala'),
      _EmojiEntry('🐯', 'tiger'),
      _EmojiEntry('🦁', 'lion king'),
      _EmojiEntry('🐮', 'cow'),
      _EmojiEntry('🐷', 'pig'),
      _EmojiEntry('🐸', 'frog'),
      _EmojiEntry('🐵', 'monkey'),
      _EmojiEntry('🙈', 'see no evil monkey shy'),
      _EmojiEntry('🙉', 'hear no evil monkey'),
      _EmojiEntry('🙊', 'speak no evil monkey oops'),
      _EmojiEntry('🐔', 'chicken'),
      _EmojiEntry('🐧', 'penguin'),
      _EmojiEntry('🐦', 'bird'),
      _EmojiEntry('🦆', 'duck'),
      _EmojiEntry('🦅', 'eagle'),
      _EmojiEntry('🦉', 'owl wise'),
      _EmojiEntry('🦇', 'bat'),
      _EmojiEntry('🐺', 'wolf'),
      _EmojiEntry('🐴', 'horse'),
      _EmojiEntry('🦄', 'unicorn magic'),
      _EmojiEntry('🐝', 'bee honey'),
      _EmojiEntry('🦋', 'butterfly'),
      _EmojiEntry('🐞', 'ladybug'),
      _EmojiEntry('🐢', 'turtle slow'),
      _EmojiEntry('🐍', 'snake'),
      _EmojiEntry('🦖', 'dinosaur trex'),
      _EmojiEntry('🐙', 'octopus'),
      _EmojiEntry('🐬', 'dolphin'),
      _EmojiEntry('🐳', 'whale'),
      _EmojiEntry('🦈', 'shark'),
      _EmojiEntry('🐊', 'crocodile alligator'),
      _EmojiEntry('🐘', 'elephant'),
      _EmojiEntry('🦒', 'giraffe'),
      _EmojiEntry('🐾', 'paw prints'),
      _EmojiEntry('🌿', 'leaf herb plant'),
      _EmojiEntry('🍀', 'four leaf clover luck'),
      _EmojiEntry('🌱', 'seedling plant grow'),
      _EmojiEntry('🌲', 'evergreen tree'),
      _EmojiEntry('🌴', 'palm tree beach'),
      _EmojiEntry('🌵', 'cactus'),
      _EmojiEntry('🍁', 'maple leaf autumn'),
      _EmojiEntry('🍄', 'mushroom'),
      _EmojiEntry('🌍', 'earth world globe'),
      _EmojiEntry('🌙', 'moon night'),
      _EmojiEntry('⭐', 'star favorite'),
      _EmojiEntry('🌟', 'glowing star shine'),
      _EmojiEntry('✨', 'sparkles magic shine clean'),
      _EmojiEntry('⚡', 'lightning bolt electric fast'),
      _EmojiEntry('🔥', 'fire lit hot flame'),
      _EmojiEntry('💥', 'boom collision explosion'),
      _EmojiEntry('❄️', 'snowflake cold winter'),
      _EmojiEntry('🌈', 'rainbow'),
      _EmojiEntry('☀️', 'sun sunny bright'),
      _EmojiEntry('☁️', 'cloud'),
      _EmojiEntry('🌧️', 'rain'),
      _EmojiEntry('🌊', 'wave ocean water'),
      _EmojiEntry('💧', 'drop water sweat'),
    ],
  ),
  _EmojiCategory(
    id: 'food',
    title: 'Food & Drink',
    icon: Icons.fastfood_rounded,
    entries: [
      _EmojiEntry('🍎', 'red apple fruit'),
      _EmojiEntry('🍊', 'orange tangerine'),
      _EmojiEntry('🍋', 'lemon'),
      _EmojiEntry('🍌', 'banana'),
      _EmojiEntry('🍉', 'watermelon'),
      _EmojiEntry('🍇', 'grapes'),
      _EmojiEntry('🍓', 'strawberry'),
      _EmojiEntry('🫐', 'blueberries'),
      _EmojiEntry('🍒', 'cherries'),
      _EmojiEntry('🍑', 'peach'),
      _EmojiEntry('🥭', 'mango'),
      _EmojiEntry('🍍', 'pineapple'),
      _EmojiEntry('🥥', 'coconut'),
      _EmojiEntry('🥑', 'avocado'),
      _EmojiEntry('🌶️', 'hot pepper spicy'),
      _EmojiEntry('🥐', 'croissant'),
      _EmojiEntry('🍞', 'bread'),
      _EmojiEntry('🧀', 'cheese'),
      _EmojiEntry('🍔', 'burger hamburger food'),
      _EmojiEntry('🍟', 'fries'),
      _EmojiEntry('🍕', 'pizza'),
      _EmojiEntry('🌭', 'hotdog'),
      _EmojiEntry('🌮', 'taco'),
      _EmojiEntry('🌯', 'burrito'),
      _EmojiEntry('🍳', 'egg cooking'),
      _EmojiEntry('🥗', 'salad'),
      _EmojiEntry('🍿', 'popcorn movie'),
      _EmojiEntry('🍜', 'ramen noodles'),
      _EmojiEntry('🍝', 'spaghetti pasta'),
      _EmojiEntry('🍣', 'sushi'),
      _EmojiEntry('🥟', 'dumpling'),
      _EmojiEntry('🍦', 'ice cream'),
      _EmojiEntry('🍩', 'donut'),
      _EmojiEntry('🍪', 'cookie'),
      _EmojiEntry('🎂', 'birthday cake celebrate'),
      _EmojiEntry('🍰', 'cake dessert'),
      _EmojiEntry('🧁', 'cupcake'),
      _EmojiEntry('🍫', 'chocolate'),
      _EmojiEntry('🍬', 'candy'),
      _EmojiEntry('🍯', 'honey'),
      _EmojiEntry('☕', 'coffee tea cafe hot'),
      _EmojiEntry('🍵', 'tea matcha'),
      _EmojiEntry('🧋', 'bubble tea boba'),
      _EmojiEntry('🥤', 'soda drink cup'),
      _EmojiEntry('🍺', 'beer'),
      _EmojiEntry('🍻', 'beers cheers'),
      _EmojiEntry('🥂', 'champagne cheers toast celebrate'),
      _EmojiEntry('🍷', 'wine'),
      _EmojiEntry('🍸', 'cocktail'),
      _EmojiEntry('🍾', 'bottle champagne pop'),
    ],
  ),
  _EmojiCategory(
    id: 'activities',
    title: 'Activities',
    icon: CupertinoIcons.sportscourt_fill,
    entries: [
      _EmojiEntry('⚽', 'soccer football'),
      _EmojiEntry('🏀', 'basketball'),
      _EmojiEntry('🏈', 'football'),
      _EmojiEntry('⚾', 'baseball'),
      _EmojiEntry('🎾', 'tennis'),
      _EmojiEntry('🏐', 'volleyball'),
      _EmojiEntry('🎱', '8 ball pool'),
      _EmojiEntry('🏓', 'ping pong'),
      _EmojiEntry('🏸', 'badminton'),
      _EmojiEntry('🏏', 'cricket'),
      _EmojiEntry('🥊', 'boxing'),
      _EmojiEntry('🎯', 'target bullseye goal'),
      _EmojiEntry('🎮', 'video game controller'),
      _EmojiEntry('🎲', 'dice game'),
      _EmojiEntry('♟️', 'chess'),
      _EmojiEntry('🧩', 'puzzle piece'),
      _EmojiEntry('🎨', 'art paint palette'),
      _EmojiEntry('🎭', 'theater drama masks'),
      _EmojiEntry('🎤', 'microphone sing karaoke'),
      _EmojiEntry('🎧', 'headphones music listen'),
      _EmojiEntry('🎸', 'guitar music'),
      _EmojiEntry('🎹', 'piano music'),
      _EmojiEntry('🎬', 'movie clapper film'),
      _EmojiEntry('🏆', 'trophy win champion'),
      _EmojiEntry('🥇', 'first place gold medal win'),
      _EmojiEntry('🥈', 'silver medal'),
      _EmojiEntry('🥉', 'bronze medal'),
      _EmojiEntry('🏅', 'medal'),
      _EmojiEntry('🎉', 'party popper congrats celebrate'),
      _EmojiEntry('🎊', 'confetti ball celebrate'),
      _EmojiEntry('🎈', 'balloon party'),
      _EmojiEntry('🎁', 'gift present box'),
      _EmojiEntry('🪩', 'disco ball party'),
      _EmojiEntry('🎆', 'fireworks'),
      _EmojiEntry('🎇', 'sparkler'),
    ],
  ),
  _EmojiCategory(
    id: 'travel',
    title: 'Travel & Places',
    icon: CupertinoIcons.airplane,
    entries: [
      _EmojiEntry('🚗', 'car drive'),
      _EmojiEntry('🚕', 'taxi cab'),
      _EmojiEntry('🏎️', 'race car fast'),
      _EmojiEntry('🚓', 'police car'),
      _EmojiEntry('🚑', 'ambulance'),
      _EmojiEntry('🚒', 'fire truck'),
      _EmojiEntry('🚲', 'bicycle bike'),
      _EmojiEntry('🛵', 'scooter'),
      _EmojiEntry('✈️', 'airplane flight travel'),
      _EmojiEntry('🚀', 'rocket launch space moon'),
      _EmojiEntry('🛸', 'ufo'),
      _EmojiEntry('🚁', 'helicopter'),
      _EmojiEntry('⛵', 'sailboat'),
      _EmojiEntry('🚢', 'ship cruise'),
      _EmojiEntry('🚆', 'train'),
      _EmojiEntry('🏠', 'house home'),
      _EmojiEntry('🏢', 'office building'),
      _EmojiEntry('🏰', 'castle'),
      _EmojiEntry('🗼', 'tower'),
      _EmojiEntry('🗽', 'statue liberty'),
      _EmojiEntry('⛺', 'tent camping'),
      _EmojiEntry('🏖️', 'beach umbrella vacation'),
      _EmojiEntry('🏝️', 'island'),
      _EmojiEntry('🏔️', 'mountain'),
      _EmojiEntry('🌋', 'volcano'),
      _EmojiEntry('🌅', 'sunrise'),
      _EmojiEntry('🌃', 'night city'),
    ],
  ),
  _EmojiCategory(
    id: 'objects',
    title: 'Objects & Symbols',
    icon: CupertinoIcons.lightbulb_fill,
    entries: [
      _EmojiEntry('⌚', 'watch time'),
      _EmojiEntry('📱', 'phone mobile iphone'),
      _EmojiEntry('💻', 'laptop computer macbook'),
      _EmojiEntry('📷', 'camera photo'),
      _EmojiEntry('📸', 'camera flash photo'),
      _EmojiEntry('🎥', 'movie camera video'),
      _EmojiEntry('📞', 'phone call'),
      _EmojiEntry('📺', 'tv screen'),
      _EmojiEntry('🎙️', 'studio mic podcast'),
      _EmojiEntry('⏰', 'alarm clock time'),
      _EmojiEntry('⏳', 'hourglass time wait'),
      _EmojiEntry('💡', 'lightbulb idea bright'),
      _EmojiEntry('🔋', 'battery power'),
      _EmojiEntry('💰', 'money bag rich'),
      _EmojiEntry('💵', 'dollar cash money'),
      _EmojiEntry('💳', 'credit card pay'),
      _EmojiEntry('🔧', 'wrench tool fix'),
      _EmojiEntry('🔨', 'hammer tool'),
      _EmojiEntry('⚙️', 'gear settings'),
      _EmojiEntry('🔒', 'lock private secure'),
      _EmojiEntry('🔓', 'unlock open'),
      _EmojiEntry('🔑', 'key password'),
      _EmojiEntry('🛡️', 'shield protect security'),
      _EmojiEntry('💊', 'pill medicine'),
      _EmojiEntry('📚', 'books study read'),
      _EmojiEntry('📝', 'memo note write'),
      _EmojiEntry('✏️', 'pencil edit'),
      _EmojiEntry('📌', 'pushpin pin'),
      _EmojiEntry('📍', 'pin location map'),
      _EmojiEntry('📎', 'paperclip attach'),
      _EmojiEntry('🗑️', 'trash delete bin'),
      _EmojiEntry('📦', 'package box'),
      _EmojiEntry('📅', 'calendar date'),
      _EmojiEntry('📈', 'chart up stonks'),
      _EmojiEntry('✅', 'check mark yes done ok'),
      _EmojiEntry('✔️', 'check done'),
      _EmojiEntry('❌', 'cross mark no wrong cancel'),
      _EmojiEntry('❓', 'question mark what'),
      _EmojiEntry('❗', 'exclamation mark alert'),
      _EmojiEntry('‼️', 'double exclamation'),
      _EmojiEntry('⁉️', 'exclamation question'),
      _EmojiEntry('💯', '100 hundred perfect score'),
      _EmojiEntry('🚫', 'prohibited no ban'),
      _EmojiEntry('⚠️', 'warning alert caution'),
      _EmojiEntry('♻️', 'recycle'),
      _EmojiEntry('🔔', 'bell notification alert'),
      _EmojiEntry('🔕', 'bell mute silent'),
      _EmojiEntry('🔊', 'speaker loud sound'),
      _EmojiEntry('🎵', 'music note'),
      _EmojiEntry('🎶', 'music notes'),
      _EmojiEntry('🔴', 'red circle'),
      _EmojiEntry('🟠', 'orange circle'),
      _EmojiEntry('🟡', 'yellow circle'),
      _EmojiEntry('🟢', 'green circle'),
      _EmojiEntry('🔵', 'blue circle'),
      _EmojiEntry('🟣', 'purple circle'),
      _EmojiEntry('🏁', 'checkered flag finish'),
      _EmojiEntry('🚩', 'red flag'),
      _EmojiEntry('🏳️‍🌈', 'rainbow pride flag'),
    ],
  ),
];
