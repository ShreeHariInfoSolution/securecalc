import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

/// iOS WhatsApp–style swipe-left action tile for archiving / unarchiving chats.
///
/// - Short swipe left snaps open to reveal the trailing action button (`84px`).
/// - Deep swipe past ~52% of width (or a fast left flick) commits immediately,
///   sliding the row out and smoothly collapsing its height before calling [onAction].
/// - Only one row stays open at a time when coordinated via [activeSwipedId].
class SwipeToArchiveTile extends StatefulWidget {
  final String id;
  final String? activeSwipedId;
  final VoidCallback onSwipeStarted;
  final VoidCallback onAction;
  final VoidCallback? onClose;
  final String label;
  final IconData icon;
  final Color backgroundColor;
  final Color rowBackgroundColor;
  final bool enabled;
  final Widget child;

  const SwipeToArchiveTile({
    super.key,
    required this.id,
    required this.activeSwipedId,
    required this.onSwipeStarted,
    required this.onAction,
    this.onClose,
    required this.label,
    required this.icon,
    required this.backgroundColor,
    required this.rowBackgroundColor,
    this.enabled = true,
    required this.child,
  });

  factory SwipeToArchiveTile.archive({
    Key? key,
    required String id,
    required String? activeSwipedId,
    required VoidCallback onSwipeStarted,
    required VoidCallback onArchive,
    VoidCallback? onClose,
    required Color rowBackgroundColor,
    bool enabled = true,
    required Widget child,
  }) {
    return SwipeToArchiveTile(
      key: key,
      id: id,
      activeSwipedId: activeSwipedId,
      onSwipeStarted: onSwipeStarted,
      onAction: onArchive,
      onClose: onClose,
      label: 'Archive',
      icon: CupertinoIcons.archivebox_fill,
      backgroundColor: const Color(0xFF007AFF),
      rowBackgroundColor: rowBackgroundColor,
      enabled: enabled,
      child: child,
    );
  }

  factory SwipeToArchiveTile.unarchive({
    Key? key,
    required String id,
    required String? activeSwipedId,
    required VoidCallback onSwipeStarted,
    required VoidCallback onUnarchive,
    VoidCallback? onClose,
    required Color rowBackgroundColor,
    bool enabled = true,
    required Widget child,
  }) {
    return SwipeToArchiveTile(
      key: key,
      id: id,
      activeSwipedId: activeSwipedId,
      onSwipeStarted: onSwipeStarted,
      onAction: onUnarchive,
      onClose: onClose,
      label: 'Unarchive',
      icon: CupertinoIcons.archivebox_fill,
      backgroundColor: const Color(0xFF34C759),
      rowBackgroundColor: rowBackgroundColor,
      enabled: enabled,
      child: child,
    );
  }

  @override
  State<SwipeToArchiveTile> createState() => _SwipeToArchiveTileState();
}

class _SwipeToArchiveTileState extends State<SwipeToArchiveTile>
    with TickerProviderStateMixin {
  static const double _actionExtent = 84.0;
  static const double _fullCommitFraction = 0.52;
  static const double _snapOpenVelocity = 280.0;
  static const double _fullCommitVelocity = 1150.0;

  late final AnimationController _dragController;
  late final AnimationController _collapseController;
  late final Animation<double> _collapseAnimation;

  bool _isCommitting = false;
  bool _pastCommitThreshold = false;
  double _rowWidth = 390.0;

  @override
  void initState() {
    super.initState();
    _dragController = AnimationController.unbounded(vsync: this, value: 0.0);
    _collapseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 190),
      value: 1.0,
    );
    _collapseAnimation = CurvedAnimation(
      parent: _collapseController,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void didUpdateWidget(covariant SwipeToArchiveTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activeSwipedId != widget.id &&
        oldWidget.activeSwipedId == widget.id &&
        _dragController.value > 0 &&
        !_isCommitting) {
      _springTo(0.0);
    }
  }

  @override
  void dispose() {
    _dragController.dispose();
    _collapseController.dispose();
    super.dispose();
  }

  TickerFuture _springTo(double target, {double velocity = 0.0}) {
    return _dragController.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1.0, stiffness: 420.0, damping: 34.0),
        _dragController.value,
        target,
        velocity,
      ),
    );
  }

  void _close() {
    if (_isCommitting) return;
    _pastCommitThreshold = false;
    _springTo(0.0);
    widget.onClose?.call();
  }

  Future<void> _commit({double velocity = 0.0}) async {
    if (_isCommitting) return;
    _isCommitting = true;
    HapticFeedback.lightImpact();

    await _dragController.animateTo(
      _rowWidth,
      duration: Duration(
        milliseconds: velocity > _fullCommitVelocity ? 150 : 180,
      ),
      curve: Curves.easeOutCubic,
    );
    if (!mounted) return;

    await _collapseController.reverse();
    if (!mounted) return;

    widget.onClose?.call();
    widget.onAction();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    return SizeTransition(
      sizeFactor: _collapseAnimation,
      alignment: Alignment.topCenter,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.hasBoundedWidth && constraints.maxWidth > 0
              ? constraints.maxWidth
              : MediaQuery.sizeOf(context).width;
          _rowWidth = width;
          final fullThreshold = width * _fullCommitFraction;

          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: (_) {
              if (_isCommitting) return;
              _dragController.stop();
            },
            onHorizontalDragUpdate: (details) {
              if (_isCommitting) return;
              final next =
                  (_dragController.value - details.delta.dx).clamp(0.0, width);
              if (_dragController.value <= 0.5 && next > 0.5) {
                widget.onSwipeStarted();
              }
              _dragController.value = next;

              final crossed = next >= fullThreshold;
              if (crossed != _pastCommitThreshold) {
                _pastCommitThreshold = crossed;
                HapticFeedback.mediumImpact();
              }
            },
            onHorizontalDragEnd: (details) {
              if (_isCommitting) return;
              final vel = -(details.primaryVelocity ?? 0.0);
              final offset = _dragController.value;

              if (offset >= fullThreshold ||
                  (vel > _fullCommitVelocity && offset > 24.0)) {
                _pastCommitThreshold = false;
                _commit(velocity: vel);
              } else if (offset >= _actionExtent * 0.48 ||
                  (vel > _snapOpenVelocity && offset > 16.0)) {
                _pastCommitThreshold = false;
                _springTo(_actionExtent, velocity: vel);
              } else {
                _close();
              }
            },
            onHorizontalDragCancel: () {
              if (_isCommitting) return;
              if (_dragController.value >= _actionExtent * 0.5) {
                _springTo(_actionExtent);
              } else {
                _close();
              }
            },
            child: ClipRect(
              child: AnimatedBuilder(
                animation: _dragController,
                child: ColoredBox(
                  color: widget.rowBackgroundColor,
                  child: widget.child,
                ),
                builder: (context, child) {
                  final offset = math.max(0.0, _dragController.value);
                  final isOpen = offset > 1.0;
                  final revealProgress =
                      (offset / _actionExtent).clamp(0.0, 1.0);
                  final pastFull = offset >= fullThreshold;

                  return Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      if (offset > 0.5)
                        Positioned.fill(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: _commit,
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 110),
                                width: math.max(_actionExtent, offset),
                                height: double.infinity,
                                color: pastFull
                                    ? Color.lerp(
                                        widget.backgroundColor,
                                        Colors.black,
                                        0.08,
                                      )
                                    : widget.backgroundColor,
                                alignment: Alignment.centerRight,
                                child: SizedBox(
                                  width: _actionExtent,
                                  child: Opacity(
                                    opacity: revealProgress,
                                    child: AnimatedScale(
                                      scale: pastFull
                                          ? 1.12
                                          : (0.8 + 0.2 * revealProgress),
                                      duration:
                                          const Duration(milliseconds: 110),
                                      curve: Curves.easeOutBack,
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            widget.icon,
                                            color: Colors.white,
                                            size: 22,
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            widget.label,
                                            maxLines: 1,
                                            overflow: TextOverflow.fade,
                                            softWrap: false,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              letterSpacing: -0.1,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      Transform.translate(
                        offset: Offset(-offset, 0.0),
                        child: isOpen
                            ? GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _close,
                                child: AbsorbPointer(child: child),
                              )
                            : child,
                      ),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}
