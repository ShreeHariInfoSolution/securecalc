import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_theme.dart';

/// Wrapper widget that enables smooth horizontal swipe-to-reply (drag right)
/// and swipe-for-info (drag left on sent messages) with tactile haptic feedback.
class SwipeToReply extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;
  final VoidCallback? onInfo;
  final bool isMe;
  final bool enabled;

  const SwipeToReply({
    super.key,
    required this.child,
    required this.onReply,
    this.onInfo,
    this.isMe = false,
    this.enabled = true,
  });

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply>
    with SingleTickerProviderStateMixin {
  AnimationController? _animController;
  Animation<double>? _animOffset;
  double _dragOffset = 0.0;
  bool _hasTriggeredHaptic = false;

  static const double _threshold = 40.0;
  static const double _maxDrag = 75.0;

  AnimationController _ensureController() {
    final existing = _animController;
    if (existing != null) return existing;
    final c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    )..addListener(() {
        final anim = _animOffset;
        if (anim != null) {
          setState(() {
            _dragOffset = anim.value;
          });
        }
      });
    _animController = c;
    return c;
  }

  @override
  void dispose() {
    _animController?.dispose();
    super.dispose();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled) return;
    _animController?.stop();
    final delta = details.delta.dx;
    double newOffset = _dragOffset + delta;

    // Only allow left drag (negative) if message is mine and onInfo is provided
    if (newOffset < 0 && (!widget.isMe || widget.onInfo == null)) {
      newOffset = 0.0;
    }

    if (newOffset.abs() > _maxDrag) {
      newOffset = newOffset.sign * _maxDrag;
    }

    if (newOffset.abs() >= _threshold && !_hasTriggeredHaptic) {
      HapticFeedback.mediumImpact();
      _hasTriggeredHaptic = true;
    } else if (newOffset.abs() < _threshold) {
      _hasTriggeredHaptic = false;
    }

    if (newOffset != _dragOffset) {
      setState(() {
        _dragOffset = newOffset;
      });
    }
  }

  void _onDragEnd(DragEndDetails details) {
    if (!widget.enabled) return;
    if (_dragOffset >= _threshold) {
      HapticFeedback.lightImpact();
      widget.onReply();
    } else if (_dragOffset <= -_threshold && widget.isMe && widget.onInfo != null) {
      HapticFeedback.lightImpact();
      widget.onInfo!();
    }
    _hasTriggeredHaptic = false;

    if (_dragOffset.abs() < 0.01) return;
    final c = _ensureController();
    _animOffset = Tween<double>(begin: _dragOffset, end: 0.0).animate(
      CurvedAnimation(parent: c, curve: Curves.elasticOut),
    );
    c.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final isDragging = _dragOffset.abs() > 0.1;
    final progress = (_dragOffset.abs() / _threshold).clamp(0.0, 1.0);
    final isRightDrag = _dragOffset > 0;

    return GestureDetector(
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (isDragging)
            Positioned(
              left: isRightDrag ? 14 : null,
              right: !isRightDrag ? 14 : null,
              child: Opacity(
                opacity: progress,
                child: Transform.scale(
                  scale: 0.5 + (progress * 0.5),
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryColor.withValues(alpha: 0.22),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isRightDrag ? Icons.reply_rounded : Icons.info_outline_rounded,
                      color: AppTheme.primaryColor,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(_dragOffset, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}
