import 'package:flutter/material.dart';

import '../../../../../../core/theme/app_theme.dart';
import '../../../../../../core/theme/font_size_controller.dart';
import '../../../../domain/utils/chat_link_parser.dart';
import '../../rich_link_preview_card.dart';
import '../../sticker_picker_panel.dart';
import '../bubble_metrics.dart';

final RegExp bubbleLinkRegex = RegExp(
  r'(https?://[^\s]+|www\.[^\s]+)',
  caseSensitive: false,
);

List<InlineSpan> buildBubbleSpansWithSearch(
  String plainText,
  TextStyle baseStyle,
  bool isDark, {
  String? searchQuery,
  bool isHighlighted = false,
}) {
  final query = searchQuery?.trim();
  if (query == null || query.isEmpty) {
    return buildEmojiSpans(plainText, textStyle: baseStyle);
  }

  final spans = <InlineSpan>[];
  final qLower = query.toLowerCase();
  final textLower = plainText.toLowerCase();

  final highlightStyle = baseStyle.copyWith(
    backgroundColor: isHighlighted
        ? const Color(0xFFFF9500)
        : (isDark ? const Color(0xCCFFD60A) : const Color(0xFFFFD60A)),
    color: Colors.black,
    fontWeight: FontWeight.w700,
  );

  var lastIndex = 0;
  while (true) {
    final matchIndex = textLower.indexOf(qLower, lastIndex);
    if (matchIndex == -1) break;

    if (matchIndex > lastIndex) {
      spans.addAll(
        buildEmojiSpans(
          plainText.substring(lastIndex, matchIndex),
          textStyle: baseStyle,
        ),
      );
    }

    spans.add(
      TextSpan(
        text: plainText.substring(matchIndex, matchIndex + qLower.length),
        style: highlightStyle,
      ),
    );
    lastIndex = matchIndex + qLower.length;
  }

  if (lastIndex < plainText.length) {
    spans.addAll(
      buildEmojiSpans(plainText.substring(lastIndex), textStyle: baseStyle),
    );
  }

  return spans;
}

List<InlineSpan> buildHighlightedBubbleTextSpans(
  String text,
  Color textColor,
  bool isDark, {
  required bool isMe,
  String? searchQuery,
  bool isHighlighted = false,
}) {
  final linkColor = isMe
      ? Colors.white
      : (isDark ? const Color(0xFF64B5F6) : const Color(0xFF0066CC));
  final matches = bubbleLinkRegex.allMatches(text);
  final baseStyle = TextStyle(color: textColor);

  if (matches.isEmpty) {
    return buildBubbleSpansWithSearch(
      text,
      baseStyle,
      isDark,
      searchQuery: searchQuery,
      isHighlighted: isHighlighted,
    );
  }

  final spans = <InlineSpan>[];
  var lastIndex = 0;
  for (final match in matches) {
    if (match.start > lastIndex) {
      spans.addAll(
        buildBubbleSpansWithSearch(
          text.substring(lastIndex, match.start),
          baseStyle,
          isDark,
          searchQuery: searchQuery,
          isHighlighted: isHighlighted,
        ),
      );
    }

    spans.add(
      TextSpan(
        text: text.substring(match.start, match.end),
        style: TextStyle(
          color: linkColor,
          fontWeight: FontWeight.w600,
          decoration: TextDecoration.underline,
          decorationColor: linkColor,
          decorationThickness: 1.2,
        ),
      ),
    );
    lastIndex = match.end;
  }

  if (lastIndex < text.length) {
    spans.addAll(
      buildBubbleSpansWithSearch(
        text.substring(lastIndex),
        baseStyle,
        isDark,
        searchQuery: searchQuery,
        isHighlighted: isHighlighted,
      ),
    );
  }
  return spans;
}

class ExpandableBubbleText extends StatelessWidget {
  final String message;
  final bool isMe;
  final bool isDark;
  final Color textColor;
  final Widget timestamp;
  final double timestampWidth;
  final String? searchQuery;
  final bool isHighlighted;
  final bool fill;

  const ExpandableBubbleText({
    super.key,
    required this.message,
    required this.isMe,
    required this.isDark,
    required this.textColor,
    required this.timestamp,
    required this.timestampWidth,
    this.searchQuery,
    this.isHighlighted = false,
    this.fill = false,
  });

  @override
  Widget build(BuildContext context) {
    final text = normalizeChatMessageText(message);
    final parsed = ChatLinkParser.parse(text);

    return ValueListenableBuilder<double>(
      valueListenable: FontSizeController.instance,
      builder: (context, fontScale, _) {
        final moreColor = isMe
            ? Colors.white.withValues(alpha: 0.95)
            : AppTheme.primaryColor;

        Widget body(String t, double size, {bool fillWidth = false}) =>
            BubbleTextBody(
              spans: buildHighlightedBubbleTextSpans(
                t,
                textColor,
                isDark,
                isMe: isMe,
                searchQuery: searchQuery,
                isHighlighted: isHighlighted,
              ),
              style: TextStyle(
                color: textColor,
                fontSize: size,
                height: 1.22,
                fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
              ),
              timestamp: timestamp,
              timestampWidth: timestampWidth,
              moreColor: moreColor,
              fontScale: fontScale,
              fillWidth: fillWidth,
            );

        if (!parsed.hasLinks) {
          return body(text, 17.0 * fontScale, fillWidth: fill);
        }

        final cardWidth = BubbleMetrics.docCardWidthOf(context);
        final previewCards = parsed.normalizedUrls.take(2).map((url) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: RichLinkPreviewCard(
              url: url,
              isMe: isMe,
              isDark: isDark,
              width: cardWidth,
            ),
          );
        }).toList();

        if (parsed.isOnlyLinks) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ...previewCards,
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(top: 2, right: 2),
                  child: timestamp,
                ),
              ),
            ],
          );
        }

        return SizedBox(
          width: cardWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ...previewCards,
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 2),
                child: body(
                  parsed.remainingText,
                  16.0 * fontScale,
                  fillWidth: true,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class MediaCaptionText extends StatelessWidget {
  final String message;
  final bool isMe;
  final bool isDark;
  final Color textColor;
  final Widget timestamp;
  final double timestampWidth;
  final String? searchQuery;
  final bool isHighlighted;

  const MediaCaptionText({
    super.key,
    required this.message,
    required this.isMe,
    required this.isDark,
    required this.textColor,
    required this.timestamp,
    required this.timestampWidth,
    this.searchQuery,
    this.isHighlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    final text = normalizeChatMessageText(message);
    return ValueListenableBuilder<double>(
      valueListenable: FontSizeController.instance,
      builder: (context, fontScale, _) => Padding(
        padding: const EdgeInsets.fromLTRB(7, 6, 7, 3),
        child: BubbleTextBody(
          spans: buildHighlightedBubbleTextSpans(
            text,
            textColor,
            isDark,
            isMe: isMe,
            searchQuery: searchQuery,
            isHighlighted: isHighlighted,
          ),
          style: TextStyle(
            color: textColor,
            fontSize: 16.0 * fontScale,
            height: 1.25,
          ),
          timestamp: timestamp,
          timestampWidth: timestampWidth,
          moreColor: isMe
              ? Colors.white.withValues(alpha: 0.95)
              : AppTheme.primaryColor,
          fontScale: fontScale,
          fillWidth: true,
        ),
      ),
    );
  }
}

class BubbleTextBody extends StatefulWidget {
  final List<InlineSpan> spans;
  final TextStyle style;
  final Widget timestamp;
  final double timestampWidth;
  final Color moreColor;
  final double fontScale;
  final int collapsedLines;
  final bool fillWidth;

  const BubbleTextBody({
    super.key,
    required this.spans,
    required this.style,
    required this.timestamp,
    required this.timestampWidth,
    required this.moreColor,
    this.fontScale = 1.0,
    this.collapsedLines = 6,
    this.fillWidth = false,
  });

  @override
  State<BubbleTextBody> createState() => _BubbleTextBodyState();
}

class _BubbleTextBodyState extends State<BubbleTextBody> {
  bool _expanded = false;

  bool _couldExceedCollapsedLines() {
    if (widget.fontScale > 1.25) return true;
    var chars = 0;
    var newlines = 0;
    for (final s in widget.spans) {
      if (s is TextSpan && s.text != null) {
        final t = s.text!;
        chars += t.length;
        for (var i = 0; i < t.length; i++) {
          if (t.codeUnitAt(i) == 0x0A) newlines++;
        }
        if (chars > 120 || newlines >= widget.collapsedLines - 1) return true;
      } else {
        return true;
      }
    }
    return false;
  }

  Widget _buildPlainStack() {
    final withGap = TextSpan(
      style: widget.style,
      children: [
        ...widget.spans,
        WidgetSpan(
          alignment: PlaceholderAlignment.bottom,
          child: SizedBox(width: widget.timestampWidth, height: 1),
        ),
      ],
    );

    return Stack(
      children: [
        RichText(
          text: withGap,
          textWidthBasis: TextWidthBasis.longestLine,
        ),
        Positioned(right: 0, bottom: 0, child: widget.timestamp),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_couldExceedCollapsedLines()) {
      final stack = _buildPlainStack();
      return widget.fillWidth
          ? SizedBox(width: double.infinity, child: stack)
          : stack;
    }

    return LayoutBuilder(
      builder: (context, c) {
        final maxW = c.maxWidth.isFinite
            ? c.maxWidth
            : MediaQuery.sizeOf(context).width * 0.7;
        final span = TextSpan(style: widget.style, children: widget.spans);

        final probe = TextPainter(
          text: span,
          textDirection: TextDirection.ltr,
          maxLines: widget.collapsedLines,
        )..layout(maxWidth: maxW);

        if (probe.didExceedMaxLines) {
          final linkStyle = TextStyle(
            color: widget.moreColor,
            fontSize: 14.0 * widget.fontScale,
            fontWeight: FontWeight.bold,
          );
          return SizedBox(
            width: maxW,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                RichText(
                  text: span,
                  maxLines: _expanded ? null : widget.collapsedLines,
                  overflow:
                      _expanded ? TextOverflow.clip : TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _expanded = !_expanded),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_expanded ? 'Less' : 'More', style: linkStyle),
                          Icon(
                            _expanded
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            size: 16,
                            color: widget.moreColor,
                          ),
                        ],
                      ),
                    ),
                    widget.timestamp,
                  ],
                ),
              ],
            ),
          );
        }

        final withGap = TextSpan(
          style: widget.style,
          children: [
            ...widget.spans,
            WidgetSpan(
              alignment: PlaceholderAlignment.bottom,
              child: SizedBox(width: widget.timestampWidth, height: 1),
            ),
          ],
        );

        final stack = Stack(
          children: [
            RichText(
              text: withGap,
              textWidthBasis: TextWidthBasis.longestLine,
            ),
            Positioned(right: 0, bottom: 0, child: widget.timestamp),
          ],
        );

        return widget.fillWidth ? SizedBox(width: maxW, child: stack) : stack;
      },
    );
  }
}

class DecryptionShimmer extends StatefulWidget {
  const DecryptionShimmer({super.key});

  @override
  State<DecryptionShimmer> createState() => _DecryptionShimmerState();
}

class _DecryptionShimmerState extends State<DecryptionShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseColor = Theme.of(context).brightness == Brightness.dark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.black.withValues(alpha: 0.11);
    return SizedBox(
      width: 132,
      height: 18,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment(-1.8 + (_controller.value * 3.6), 0),
                end: Alignment(-0.8 + (_controller.value * 3.6), 0),
                colors: [
                  baseColor,
                  baseColor.withValues(alpha: 0.42),
                  baseColor,
                ],
                stops: const [0.18, 0.5, 0.82],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
