import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

class BouncyMessageEntryAnimation extends StatefulWidget {
  final bool isMe;
  final bool animate;
  final Widget child;

  const BouncyMessageEntryAnimation({
    super.key,
    required this.isMe,
    required this.child,
    this.animate = true,
  });

  @override
  State<BouncyMessageEntryAnimation> createState() => _BouncyEntryState();
}

class _BouncyEntryState extends State<BouncyMessageEntryAnimation>
    with SingleTickerProviderStateMixin {
  late final bool _animate = widget.animate;
  AnimationController? _c;

  static const _sentSpring = SpringDescription(
    mass: 1,
    stiffness: 380,
    damping: 22,
  );

  // Softer damping for received messages so incoming bursts settle calmly.
  static const _receivedSpring = SpringDescription(
    mass: 1,
    stiffness: 320,
    damping: 26,
  );

  @override
  void initState() {
    super.initState();
    if (_animate) {
      final c = AnimationController.unbounded(vsync: this, value: 0.0);
      _c = c;
      c.animateWith(
        SpringSimulation(
          widget.isMe ? _sentSpring : _receivedSpring,
          0,
          1,
          0,
        ),
      );
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (!_animate || c == null) return widget.child;
    final me = widget.isMe;

    return AnimatedBuilder(
      animation: c,
      child: widget.child,
      builder: (context, child) {
        final t = c.value;
        final p = t.clamp(0.0, 1.0);
        return Align(
          alignment: Alignment.bottomCenter,
          heightFactor: p,
          child: Opacity(
            opacity: Curves.easeOut.transform(p),
            child: Transform.translate(
              offset: Offset((1 - t) * (me ? 36 : -28), (1 - t) * 16),
              child: Transform.scale(
                scale: (me ? 0.55 + 0.45 * t : 0.72 + 0.28 * t),
                alignment: me ? Alignment.bottomRight : Alignment.bottomLeft,
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}
