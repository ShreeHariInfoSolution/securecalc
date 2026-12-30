import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../time_header.dart';

class CallBubbleContent extends StatelessWidget {
  final String message;
  final bool isMe;
  final bool isDark;
  final Color textColor;
  final DateTime timestamp;
  final String? callType;
  final String? callStatus;
  final int? callDuration;
  final VoidCallback? onVoiceCallTap;
  final VoidCallback? onVideoCallTap;
  final Widget statusTick;

  const CallBubbleContent({
    super.key,
    required this.message,
    required this.isMe,
    required this.isDark,
    required this.textColor,
    required this.timestamp,
    this.callType,
    this.callStatus,
    this.callDuration,
    this.onVoiceCallTap,
    this.onVideoCallTap,
    required this.statusTick,
  });

  @override
  Widget build(BuildContext context) {
    final isVideo = (callType ?? '').toLowerCase() == 'video' ||
        message.toLowerCase().contains('video');

    final status = (callStatus ?? '').toLowerCase().trim();
    final msgLower = message.toLowerCase().trim();

    final isMissed = status == 'missed' ||
        status == 'rejected' ||
        status == 'declined' ||
        status == 'no answer' ||
        status == 'cancelled' ||
        msgLower.contains('missed') ||
        msgLower.contains('declined') ||
        msgLower.contains('no answer') ||
        msgLower.contains('rejected');

    final isOutgoing =
        isMe || msgLower.startsWith('outgoing') || status == 'outgoing';

    final Color iconBgColor;
    final Color iconColor;
    final IconData callIcon;

    if (isMissed) {
      iconBgColor = const Color(0x26FF3B30);
      iconColor = const Color(0xFFFF3B30);
      callIcon =
          isVideo ? Icons.videocam_off_rounded : Icons.phone_missed_rounded;
    } else if (isOutgoing) {
      iconBgColor = isMe
          ? Colors.white.withValues(alpha: 0.22)
          : (isDark ? const Color(0x2634C759) : const Color(0x1A34C759));
      iconColor = isMe ? Colors.white : const Color(0xFF34C759);
      callIcon = isVideo ? Icons.videocam_rounded : Icons.call_made_rounded;
    } else {
      iconBgColor = isMe
          ? Colors.white.withValues(alpha: 0.22)
          : (isDark ? const Color(0x2634C759) : const Color(0x1A34C759));
      iconColor = isMe ? Colors.white : const Color(0xFF34C759);
      callIcon =
          isVideo ? Icons.videocam_rounded : Icons.call_received_rounded;
    }

    final rawTitle = message.isNotEmpty
        ? message
        : (isMissed
            ? (isVideo ? 'Missed video call' : 'Missed voice call')
            : (isOutgoing
                ? (isVideo ? 'Outgoing video call' : 'Outgoing voice call')
                : (isVideo ? 'Incoming video call' : 'Incoming voice call')));

    var displayTitle = rawTitle;
    String? durationStr;

    if (rawTitle.contains('(') && rawTitle.endsWith(')')) {
      final startIndex = rawTitle.lastIndexOf('(');
      displayTitle = rawTitle.substring(0, startIndex).trim();
      durationStr =
          rawTitle.substring(startIndex + 1, rawTitle.length - 1).trim();
    } else if (callDuration != null && callDuration! > 0) {
      final dur = callDuration!;
      final m = dur ~/ 60;
      final s = dur % 60;
      durationStr = '$m:${s.toString().padLeft(2, '0')}';
    }

    final timeStr = TimeHeader.formatTime(timestamp);
    final subInfo = (durationStr != null && durationStr.isNotEmpty)
        ? '$durationStr • $timeStr'
        : timeStr;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: iconBgColor,
              shape: BoxShape.circle,
            ),
            child: Icon(callIcon, color: iconColor, size: 18),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  displayTitle,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: isMissed
                        ? (isMe ? Colors.white : const Color(0xFFFF3B30))
                        : textColor,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        subInfo,
                        style: TextStyle(
                          fontSize: 11,
                          color: isMe
                              ? Colors.white.withValues(alpha: 0.75)
                              : (isDark ? Colors.white60 : Colors.black45),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isMe) ...[
                      const SizedBox(width: 3),
                      statusTick,
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () {
              HapticFeedback.lightImpact();
              if (isVideo) {
                onVideoCallTap?.call();
              } else {
                onVoiceCallTap?.call();
              }
            },
            child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: isMe
                    ? Colors.white.withValues(alpha: 0.2)
                    : (isDark
                        ? Colors.white10
                        : Colors.black.withValues(alpha: 0.05)),
                shape: BoxShape.circle,
              ),
              child: Icon(
                isVideo ? Icons.videocam_rounded : Icons.phone_rounded,
                size: 17,
                color: isMe
                    ? Colors.white
                    : (isDark ? Colors.white70 : Colors.black87),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
