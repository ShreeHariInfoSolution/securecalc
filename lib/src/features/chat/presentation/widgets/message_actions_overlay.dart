import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../domain/utils/emoji_normalizer.dart';
import 'ios_liquid_glass_peek_menu.dart';
import 'ios_liquid_glass_reaction_bar.dart';

class MessageMenuItem {
  final String? id;
  final IconData icon;
  final String? sfSymbol;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  final bool dividerBefore;

  const MessageMenuItem({
    this.id,
    required this.icon,
    this.sfSymbol,
    required this.label,
    required this.onTap,
    this.color,
    this.dividerBefore = false,
  });
}

class MessageActionsOverlay {
  MessageActionsOverlay._();

  /// [items] empty  => reactions only (double tap)
  /// [items] filled => reactions + bubble + menu (long press)
  static Future<void> show(
    BuildContext context, {
    required Rect bubbleRect,
    required Widget bubble,
    required bool isMine,
    required bool canReact,
    required List<String> emojis,
    required List<MessageMenuItem> items,
    required ValueChanged<String> onReact,
    required VoidCallback onMoreReactions,
    String? currentReaction,
  }) {
    HapticFeedback.mediumImpact();
    return Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 420),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (ctx, anim, _) => _OverlayBody(
          anim: anim,
          bubbleRect: bubbleRect,
          bubble: bubble,
          isMine: isMine,
          canReact: canReact,
          emojis: emojis,
          items: items,
          onReact: onReact,
          onMore: onMoreReactions,
          currentReaction: currentReaction,
        ),
        // the body animates itself, so nothing (e.g. the blur) gets scaled
        transitionsBuilder: (_, _, _, child) => child,
      ),
    );
  }
}

class _OverlayBody extends StatefulWidget {
  final Animation<double> anim;
  final Rect bubbleRect;
  final Widget bubble;
  final bool isMine, canReact;
  final List<String> emojis;
  final List<MessageMenuItem> items;
  final ValueChanged<String> onReact;
  final VoidCallback onMore;
  final String? currentReaction;

  const _OverlayBody({
    required this.anim,
    required this.bubbleRect,
    required this.bubble,
    required this.isMine,
    required this.canReact,
    required this.emojis,
    required this.items,
    required this.onReact,
    required this.onMore,
    required this.currentReaction,
  });

  @override
  State<_OverlayBody> createState() => _OverlayBodyState();
}

class _OverlayBodyState extends State<_OverlayBody> {
  static const _barH = 52.0;
  static const _gap = 8.0;
  static const _rowH = 48.0;
  static const _iosRowH = 44.0;
  static const _iosVPad = 6.0;
  static const _dividerExtraH = 9.0;
  static const _menuW = 232.0;
  static const _iosMenuW = 238.0;
  static const _edge = 12.0;

  bool _closing = false;

  Animation<double> _curve(double a, double b, Curve c) =>
      widget.anim.drive(CurveTween(curve: Interval(a, b, curve: c)));

  void _close(BuildContext c, [VoidCallback? after]) {
    if (_closing) return;
    setState(() => _closing = true);
    Navigator.of(c).pop();
    if (after != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => after());
    }
  }

  Future<void> _pick(
    BuildContext c,
    String emoji,
    String? normCurrent,
  ) async {
    HapticFeedback.selectionClick();
    await Future<void>.delayed(
      const Duration(milliseconds: 110),
    ); // let the emoji pop
    if (c.mounted) {
      _close(c, () => widget.onReact(emoji == normCurrent ? '' : emoji));
    }
  }

  static String _defaultSfSymbolFor(String label) {
    switch (label) {
      case 'Call Back':
        return 'phone';
      case 'Video Call Back':
        return 'video';
      case 'Reply':
        return 'arrowshape.turn.up.left';
      case 'Forward':
        return 'arrowshape.turn.up.right';
      case 'Copy':
        return 'doc.on.doc';
      case 'Share':
        return 'square.and.arrow.up';
      case 'Info':
        return 'info.circle';
      case 'Star':
        return 'star';
      case 'Unstar':
        return 'star.slash';
      case 'Save Message':
        return 'bookmark';
      case 'Unsave Message':
        return 'bookmark.slash';
      case 'Edit':
        return 'pencil';
      case 'Delete':
        return 'trash';
      default:
        return 'circle';
    }
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final useIosLiquidGlass =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final hasMenu = widget.items.isNotEmpty;

    final normEmojis =
        widget.emojis.map(normalizeEmojiText).toList(growable: false);
    final normCurrent =
        widget.currentReaction == null || widget.currentReaction!.trim().isEmpty
            ? null
            : normalizeEmojiText(widget.currentReaction!.trim());

    int dividerCount = 0;
    for (int i = 1; i < widget.items.length; i++) {
      if (widget.items[i].dividerBefore) {
        dividerCount++;
      }
    }

    // ── layout maths ──
    final top = mq.padding.top + _edge;
    final bottom = mq.size.height - mq.padding.bottom - _edge;
    final availableH = math.max(120.0, bottom - top);
    final above = widget.canReact ? _barH + _gap : 0.0;

    final double contentMenuH = !hasMenu
        ? 0.0
        : useIosLiquidGlass
            ? (_iosVPad * 2 +
                widget.items.length * _iosRowH +
                dividerCount * _dividerExtraH)
            : (widget.items.length * _rowH + dividerCount * _dividerExtraH);

    final double minMenuReservation =
        hasMenu ? math.min(contentMenuH, availableH * 0.48) + _gap : 0.0;
    final double maxBubbleH =
        math.max(60.0, availableH - above - minMenuReservation);
    final double bubbleH = math.min(widget.bubbleRect.height, maxBubbleH);

    final double maxMenuH = hasMenu
        ? math.max(120.0, availableH - above - bubbleH - _gap)
        : 0.0;
    final double menuH = hasMenu ? math.min(contentMenuH, maxMenuH) : 0.0;
    final bool needsScroll = hasMenu && contentMenuH > menuH + 0.5;
    final double below = hasMenu ? menuH + _gap : 0.0;

    final totalH = above + bubbleH + below;
    final desiredTop = widget.bubbleRect.top - above;
    final finalTop =
        desiredTop.clamp(top, math.max(top, bottom - totalH)).toDouble();
    final dy = finalTop - desiredTop; // how far the whole stack must move

    // ── animations ──
    final move = widget.anim.drive(CurveTween(curve: Curves.easeOutCubic));
    final backdrop = _curve(0, .5, Curves.easeOut);
    final barScale = _curve(.05, .6, Curves.easeOutBack);
    final barFade = _curve(.05, .3, Curves.easeOut);
    final menuScale = _curve(.15, .75, Curves.easeOutBack);
    final menuFade = _curve(.15, .45, Curves.easeOut);
    final lift = widget.anim.drive(
      TweenSequence<double>([
        TweenSequenceItem(
          tween: Tween(begin: 1.0, end: 1.035)
              .chain(CurveTween(curve: Curves.easeOut)),
          weight: 35,
        ),
        TweenSequenceItem(
          tween: Tween(begin: 1.035, end: 1.0)
              .chain(CurveTween(curve: Curves.easeOutBack)),
          weight: 65,
        ),
      ]),
    );

    final side = widget.isMine ? Alignment.centerRight : Alignment.centerLeft;
    final barOrigin = widget.isMine ? Alignment.bottomRight : Alignment.bottomLeft;
    final menuOrigin = widget.isMine ? Alignment.topRight : Alignment.topLeft;

    final iosBarWidth = ((normEmojis.length + 1) * 42.0 + 18.0)
        .clamp(180.0, math.max(180.0, mq.size.width - _edge * 2))
        .toDouble();
    final iosAnchorX = widget.isMine ? 0.85 : 0.15;

    final iosMenuItems = useIosLiquidGlass && hasMenu
        ? [
            for (int i = 0; i < widget.items.length; i++)
              IosLiquidGlassPeekMenuItem(
                id: widget.items[i].id ?? 'item_$i',
                title: widget.items[i].label,
                sfSymbol: widget.items[i].sfSymbol ??
                    _defaultSfSymbolFor(widget.items[i].label),
                isDestructive: widget.items[i].color == Colors.redAccent ||
                    widget.items[i].label == 'Delete',
                iconColor: (widget.items[i].color != null &&
                        widget.items[i].color != Colors.redAccent)
                    ? widget.items[i].color
                    : null,
                dividerBefore: widget.items[i].dividerBefore,
              ),
          ]
        : const <IosLiquidGlassPeekMenuItem>[];

    return Material(
      type: MaterialType.transparency,
      child: AnimatedBuilder(
        animation: widget.anim,
        builder: (context, _) {
          final shift = dy * move.value;
          return Stack(
            children: [
              // 1. blur + dim (fades in, never scaled)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _close(context),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: 14 * backdrop.value + 0.01,
                      sigmaY: 14 * backdrop.value + 0.01,
                    ),
                    child: ColoredBox(
                      color: Colors.black.withValues(
                        alpha: (isDark ? 0.45 : 0.25) * backdrop.value,
                      ),
                    ),
                  ),
                ),
              ),

              // 2. the bubble, exactly where it was, lifting a little
              Positioned(
                left: widget.bubbleRect.left,
                top: widget.bubbleRect.top + shift,
                width: widget.bubbleRect.width,
                height: bubbleH,
                child: IgnorePointer(
                  child: Transform.scale(
                    scale: lift.value,
                    alignment: side,
                    child: ClipRect(
                      child: OverflowBox(
                        minHeight: 0,
                        maxHeight: double.infinity,
                        alignment: Alignment.topCenter,
                        child: widget.bubble,
                      ),
                    ),
                  ),
                ),
              ),

              // 3. reaction bar (native iOS Liquid Glass or Flutter glass fallback)
              if (widget.canReact)
                Positioned(
                  top: widget.bubbleRect.top - _barH - _gap + shift,
                  left: widget.isMine ? null : _edge,
                  right: widget.isMine ? _edge : null,
                  child: useIosLiquidGlass
                      ? IosLiquidGlassReactionBar(
                          emojis: normEmojis,
                          currentReaction: normCurrent,
                          isDark: isDark,
                          width: iosBarWidth,
                          height: _barH,
                          anchorX: iosAnchorX,
                          isClosing: _closing,
                          onEmojiSelected: (e) {
                            final normalized = normalizeEmojiText(e);
                            _close(
                              context,
                              () => widget.onReact(
                                normalized == normCurrent ? '' : normalized,
                              ),
                            );
                          },
                          onMoreTap: () => _close(context, widget.onMore),
                        )
                      : FadeTransition(
                          opacity: barFade,
                          child: ScaleTransition(
                            alignment: barOrigin,
                            scale: barScale.drive(Tween(begin: 0.3, end: 1.0)),
                            child: _bar(context, isDark, normEmojis, normCurrent),
                          ),
                        ),
                ),

              // 4. action menu (native iOS Liquid Glass or Flutter glass fallback)
              if (hasMenu)
                Positioned(
                  top: widget.bubbleRect.top + bubbleH + _gap + shift,
                  left: widget.isMine ? null : 16,
                  right: widget.isMine ? 16 : null,
                  width: useIosLiquidGlass ? _iosMenuW : _menuW,
                  height: useIosLiquidGlass
                      ? menuH
                      : (needsScroll ? menuH : null),
                  child: useIosLiquidGlass
                      ? IosLiquidGlassPeekMenu(
                          items: iosMenuItems,
                          width: _iosMenuW,
                          height: menuH,
                          rowHeight: _iosRowH,
                          verticalPad: _iosVPad,
                          anchorX: iosAnchorX,
                          cornerRadius: 22.0,
                          isDark: isDark,
                          needsScroll: needsScroll,
                          isClosing: _closing,
                          onItemSelected: (selectedId) {
                            final idx = iosMenuItems.indexWhere(
                              (e) => e.id == selectedId,
                            );
                            if (idx >= 0 && idx < widget.items.length) {
                              _close(context, widget.items[idx].onTap);
                            }
                          },
                        )
                      : FadeTransition(
                          opacity: menuFade,
                          child: ScaleTransition(
                            alignment: menuOrigin,
                            scale: menuScale.drive(Tween(begin: 0.5, end: 1.0)),
                            child: _menu(context, isDark, needsScroll),
                          ),
                        ),
                ),
            ],
          );
        },
      ),
    );
  }

  // ───────────── reaction bar (fallback) ─────────────
  Widget _pop(int i, Widget child) {
    final s = .12 + i * .045;
    return ScaleTransition(
      scale: _curve(s, s + .4, Curves.easeOutBack),
      child: child,
    );
  }

  Widget _bar(
    BuildContext context,
    bool isDark,
    List<String> normEmojis,
    String? normCurrent,
  ) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.18),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(30),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            height: _barH,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xE62C2C2E)
                  : Colors.white.withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(
                color: isDark ? Colors.white12 : Colors.black12,
                width: 0.6,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int i = 0; i < normEmojis.length; i++)
                  _pop(
                    i,
                    _EmojiButton(
                      emoji: normEmojis[i],
                      selected: normEmojis[i] == normCurrent,
                      isDark: isDark,
                      onTap: () => _pick(context, normEmojis[i], normCurrent),
                    ),
                  ),
                _pop(
                  normEmojis.length,
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _close(context, widget.onMore);
                    },
                    child: SizedBox(
                      width: 38,
                      height: 38,
                      child: Icon(
                        Icons.add_rounded,
                        size: 26,
                        color: isDark ? Colors.white60 : Colors.black45,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ───────────── menu (fallback) ─────────────
  Widget _menu(BuildContext context, bool isDark, bool needsScroll) {
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < widget.items.length; i++)
          _row(
            context,
            widget.items[i],
            i == 0,
            i == widget.items.length - 1,
            isDark,
          ),
      ],
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xE62C2C2E)
                  : Colors.white.withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isDark ? Colors.white12 : Colors.black12,
                width: 0.6,
              ),
            ),
            child: needsScroll
                ? SingleChildScrollView(child: column)
                : column,
          ),
        ),
      ),
    );
  }

  Widget _row(
    BuildContext c,
    MessageMenuItem it,
    bool first,
    bool last,
    bool isDark,
  ) {
    final col = it.color ?? (isDark ? Colors.white : Colors.black87);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!first && it.dividerBefore)
          Container(
            height: _dividerExtraH,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Divider(
              height: 0.5,
              thickness: 0.5,
              color: isDark ? Colors.white24 : Colors.black12,
            ),
          ),
        InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            _close(c, it.onTap);
          },
          child: SizedBox(
            height: _rowH,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      it.label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: col,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Icon(it.icon, size: 20, color: col),
                ],
              ),
            ),
          ),
        ),
        if (!last)
          Divider(
            height: 0.5,
            thickness: 0.5,
            color: isDark ? Colors.white12 : Colors.black12,
          ),
      ],
    );
  }
}

class _EmojiButton extends StatefulWidget {
  final String emoji;
  final bool selected, isDark;
  final VoidCallback onTap;
  const _EmojiButton({
    required this.emoji,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  State<_EmojiButton> createState() => _EmojiButtonState();
}

class _EmojiButtonState extends State<_EmojiButton> {
  bool _down = false;
  bool _picked = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTap: () {
        setState(() => _picked = true);
        widget.onTap();
      },
      child: AnimatedScale(
        scale: _picked ? 1.55 : (_down ? 1.3 : 1.0),
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutBack,
        child: Container(
          width: 38,
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: widget.selected
                ? (widget.isDark ? Colors.white24 : Colors.black12)
                : Colors.transparent,
          ),
          child: Text(
            widget.emoji,
            style: const TextStyle(
              fontSize: 26,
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
