import 'dart:async';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../chat/domain/services/call_service.dart';
import '../../domain/models/subscription_plan.dart';

/// Displays `"MM:SS left"` when `CallService.callRemainingSecondsNotifier`
/// has a non-null server quota limit for the current call.
/// Automatically disappears if `is_pro` flips true mid-call.
class CallQuotaCountdownPill extends StatelessWidget {
  final CallService callService;
  final bool compact;

  const CallQuotaCountdownPill({
    super.key,
    required this.callService,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int?>(
      valueListenable: callService.callRemainingSecondsNotifier,
      builder: (context, remaining, _) {
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeIn,
          child: remaining == null
              ? const SizedBox.shrink(key: ValueKey('no_quota'))
              : _buildPill(remaining),
        );
      },
    );
  }

  Widget _buildPill(int remaining) {
    final isUrgent = remaining <= 30;
    final isWarning = remaining <= 60;

    final accent = isUrgent
        ? const Color(0xFFFF5A52)
        : (isWarning ? const Color(0xFFFF9F0A) : const Color(0xFF64D2FF));

    final bgColor = isUrgent
        ? const Color(0x803B1416)
        : (isWarning ? const Color(0x80382810) : const Color(0x60404040));

    final label = '${CallQuota.formatDurationClock(remaining)} left';

    return ClipRRect(
      key: ValueKey('quota_pill_${isUrgent ? "u" : (isWarning ? "w" : "n")}'),
      borderRadius: BorderRadius.circular(99),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 12,
            vertical: compact ? 5 : 6,
          ),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: accent.withValues(alpha: isWarning ? 0.72 : 0.36),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.timer,
                size: compact ? 13 : 14,
                color: accent,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 12 : 12.5,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Slide-in transient warning toast shown on the call screen when remaining
/// quota crosses 60s and 30s.
class CallQuotaWarningBanner extends StatefulWidget {
  final CallService callService;

  const CallQuotaWarningBanner({super.key, required this.callService});

  @override
  State<CallQuotaWarningBanner> createState() => _CallQuotaWarningBannerState();
}

class _CallQuotaWarningBannerState extends State<CallQuotaWarningBanner> {
  String? _activeMessage;
  bool _isUrgent = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    widget.callService.callQuotaWarningNotifier.addListener(_onWarningChanged);
    widget.callService.callRemainingSecondsNotifier.addListener(
      _onRemainingChanged,
    );
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    widget.callService.callQuotaWarningNotifier.removeListener(
      _onWarningChanged,
    );
    widget.callService.callRemainingSecondsNotifier.removeListener(
      _onRemainingChanged,
    );
    super.dispose();
  }

  void _onRemainingChanged() {
    if (widget.callService.callRemainingSecondsNotifier.value == null &&
        _activeMessage != null &&
        mounted) {
      _hideTimer?.cancel();
      setState(() => _activeMessage = null);
    }
  }

  void _onWarningChanged() {
    final threshold = widget.callService.callQuotaWarningNotifier.value;
    if (threshold == null || !mounted) return;
    _hideTimer?.cancel();
    setState(() {
      _isUrgent = threshold <= 30;
      _activeMessage = threshold <= 30
          ? '30 seconds of free call time left'
          : '1 minute of free call time remaining';
    });
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() => _activeMessage = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, -0.35),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
      child: _activeMessage == null
          ? const SizedBox.shrink()
          : ClipRRect(
              key: ValueKey(_activeMessage),
              borderRadius: BorderRadius.circular(22),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: _isUrgent
                        ? const Color(0xDC3C1518)
                        : const Color(0xDC2C2210),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: (_isUrgent
                              ? const Color(0xFFFF5A52)
                              : const Color(0xFFFF9F0A))
                          .withValues(alpha: 0.65),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.exclamationmark_triangle_fill,
                        size: 15,
                        color: _isUrgent
                            ? const Color(0xFFFF5A52)
                            : const Color(0xFFFF9F0A),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          _activeMessage!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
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
}
