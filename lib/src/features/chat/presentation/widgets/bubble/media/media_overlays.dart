import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../../../core/theme/app_theme.dart';
import '../../../../domain/entities/chat_message.dart';
import '../../../../domain/services/attachment_upload_service.dart';
import '../time_header.dart';

String formatBubbleBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const suffixes = ['B', 'KB', 'MB', 'GB'];
  final i = (math.log(bytes) / math.log(1024))
      .floor()
      .clamp(0, suffixes.length - 1);
  return '${(bytes / math.pow(1024, i)).toStringAsFixed(1)} ${suffixes[i]}';
}

String formatMediaDuration(Duration duration) {
  if (duration.inHours > 0) {
    final h = duration.inHours;
    final m = (duration.inMinutes % 60).toString().padLeft(2, '0');
    final s = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }
  final m = duration.inMinutes;
  final s = (duration.inSeconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// Single shared delivery/read tick indicator across text, media, album,
/// audio, call, and document bubbles.
class BubbleStatusTick extends StatelessWidget {
  final bool isMe;
  final bool isRead;
  final bool isDelivered;
  final String? status;
  final String? id;
  final bool isDark;
  final Color? overrideColor;
  final double size;
  final List<ChatMessage>? groupMessages;

  const BubbleStatusTick({
    super.key,
    required this.isMe,
    this.isRead = false,
    this.isDelivered = false,
    this.status,
    this.id,
    this.isDark = false,
    this.overrideColor,
    this.size = 14,
    this.groupMessages,
  });

  @override
  Widget build(BuildContext context) {
    final s = (status ?? '').toLowerCase().trim();
    final group = groupMessages;

    final failed = s == 'failed' ||
        (group != null &&
            group.any((m) => m.status.toLowerCase().trim() == 'failed'));
    if (failed) {
      return Icon(
        Icons.error_outline_rounded,
        size: size,
        color: const Color(0xFFFF453A),
      );
    }

    final sending = s == 'sending' ||
        s == 'queued' ||
        (id != null && id!.startsWith('local_')) ||
        (group != null &&
            group.any((m) {
              final ms = m.status.toLowerCase().trim();
              return ms == 'sending' ||
                  ms == 'queued' ||
                  m.id.startsWith('local_');
            }));

    if (sending) {
      return Icon(
        Icons.access_time_rounded,
        size: math.max(11, size - 2),
        color: overrideColor ??
            (isMe
                ? Colors.white.withValues(alpha: 0.7)
                : (isDark ? Colors.white54 : AppTheme.subtitleGrey)),
      );
    }

    final read = s == 'read' ||
        s == 'seen' ||
        (group == null
            ? isRead
            : (isRead &&
                group.every((m) {
                  final ms = m.status.toLowerCase().trim();
                  return m.isRead || ms == 'read' || ms == 'seen';
                })));

    if (read) {
      return Icon(
        Icons.done_all_rounded,
        size: size,
        color: const Color(0xFF53BDEB),
      );
    }

    final delivered = s == 'delivered' ||
        (group == null
            ? isDelivered
            : (isDelivered ||
                group.every((m) {
                  final ms = m.status.toLowerCase().trim();
                  return m.isDelivered || m.isRead || ms == 'delivered';
                })));

    final fallbackColor = overrideColor ??
        (isMe
            ? Colors.white.withValues(alpha: 0.8)
            : (isDark ? Colors.white60 : AppTheme.subtitleGrey));

    return Icon(
      delivered ? Icons.done_all_rounded : Icons.done_rounded,
      size: size,
      color: fallbackColor,
    );
  }
}

/// Shared timestamp + Saved + edited + HD badge + delivery tick row.
class BubbleTimestampRow extends StatelessWidget {
  final DateTime timestamp;
  final bool isMe;
  final bool isRead;
  final bool isDelivered;
  final String? status;
  final String? id;
  final bool isEdited;
  final bool isSaved;
  final bool isHd;
  final bool isDark;
  final Color? overrideTextColor;
  final bool pill;
  final bool compact;
  final List<ChatMessage>? groupMessages;

  const BubbleTimestampRow({
    super.key,
    required this.timestamp,
    required this.isMe,
    this.isRead = false,
    this.isDelivered = false,
    this.status,
    this.id,
    this.isEdited = false,
    this.isSaved = false,
    this.isHd = false,
    this.isDark = false,
    this.overrideTextColor,
    this.pill = false,
    this.compact = false,
    this.groupMessages,
  });

  static final Map<int, double> _widthCache = <int, double>{};

  static double measureWidth({
    required DateTime timestamp,
    required bool isEdited,
    required bool isSaved,
    required bool isMe,
    required bool isHd,
  }) {
    final formatted = TimeHeader.formatTime(timestamp);
    final key = Object.hash(formatted, isEdited, isSaved, isMe, isHd);
    final cached = _widthCache[key];
    if (cached != null) return cached;

    double measure(String s, double size, {bool italic = false}) {
      final tp = TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
            fontSize: size,
            fontStyle: italic ? FontStyle.italic : FontStyle.normal,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return tp.width;
    }

    var w = measure(formatted, 11);
    if (isEdited) w += measure('edited ', 10, italic: true);
    if (isSaved) w += 54;
    if (isHd) w += 22;
    if (isMe) w += 17;
    final result = w + 8;
    if (_widthCache.length > 256) {
      _widthCache.remove(_widthCache.keys.first);
    }
    _widthCache[key] = result;
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final formattedTime = TimeHeader.formatTime(timestamp);
    final effectiveColor = pill
        ? Colors.white
        : (overrideTextColor ??
            (isMe
                ? Colors.white.withValues(alpha: 0.75)
                : (isDark ? Colors.white60 : AppTheme.subtitleGrey)));

    final row = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (isSaved)
          pill
              ? const Padding(
                  padding: EdgeInsets.only(right: 3),
                  child: Icon(
                    Icons.bookmark_rounded,
                    size: 10,
                    color: Colors.white,
                  ),
                )
              : Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                  margin: const EdgeInsets.only(right: 4),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.15)
                        : (isMe
                            ? Colors.white.withValues(alpha: 0.25)
                            : Colors.grey.withValues(alpha: 0.18)),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.bookmark_rounded,
                        size: 9,
                        color: isMe
                            ? Colors.white.withValues(alpha: 0.9)
                            : (isDark
                                ? Colors.white70
                                : Colors.grey.shade700),
                      ),
                      const SizedBox(width: 2),
                      Text(
                        'Saved',
                        style: TextStyle(
                          color: isMe
                              ? Colors.white.withValues(alpha: 0.9)
                              : (isDark
                                  ? Colors.white70
                                  : Colors.grey.shade700),
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
        if (isEdited)
          Text(
            'edited ',
            style: TextStyle(
              color: pill ? Colors.white70 : effectiveColor,
              fontSize: compact ? 9 : 10,
              fontStyle: FontStyle.italic,
            ),
          ),
        if (isHd)
          Container(
            margin: const EdgeInsets.only(right: 4),
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 3 : 3.5,
              vertical: 0.5,
            ),
            decoration: BoxDecoration(
              border: Border.all(color: effectiveColor, width: 0.9),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Text(
              'HD',
              style: TextStyle(
                color: effectiveColor,
                fontSize: compact ? 8 : 8.5,
                fontWeight: FontWeight.w800,
                height: 1.2,
              ),
            ),
          ),
        Text(
          formattedTime,
          style: TextStyle(
            color: effectiveColor,
            fontSize: compact ? 10 : 11,
            fontWeight: pill ? FontWeight.w500 : FontWeight.normal,
          ),
        ),
        if (isMe) ...[
          const SizedBox(width: 3),
          BubbleStatusTick(
            isMe: isMe,
            isRead: isRead,
            isDelivered: isDelivered,
            status: status,
            id: id,
            isDark: isDark,
            overrideColor: pill ? Colors.white70 : overrideTextColor,
            size: compact ? 12 : 14,
            groupMessages: groupMessages,
          ),
        ],
      ],
    );

    if (!pill) return row;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      child: row,
    );
  }
}

class MediaMetaPill extends StatelessWidget {
  final DateTime timestamp;
  final bool isMe;
  final bool isRead;
  final bool isDelivered;
  final String? status;
  final String? id;
  final bool isEdited;
  final bool isSaved;
  final bool isHd;
  final List<ChatMessage>? groupMessages;

  const MediaMetaPill({
    super.key,
    required this.timestamp,
    required this.isMe,
    this.isRead = false,
    this.isDelivered = false,
    this.status,
    this.id,
    this.isEdited = false,
    this.isSaved = false,
    this.isHd = false,
    this.groupMessages,
  });

  @override
  Widget build(BuildContext context) {
    return BubbleTimestampRow(
      timestamp: timestamp,
      isMe: isMe,
      isRead: isRead,
      isDelivered: isDelivered,
      status: status,
      id: id,
      isEdited: isEdited,
      isSaved: isSaved,
      isHd: isHd,
      pill: true,
      compact: true,
      groupMessages: groupMessages,
    );
  }
}

class DownloadChip extends StatelessWidget {
  final bool failed;
  final bool decryptFailed;
  final bool compact;
  final VoidCallback? onTap;

  const DownloadChip({
    super.key,
    this.failed = false,
    this.decryptFailed = false,
    this.compact = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final label = decryptFailed
        ? 'Unavailable'
        : (failed ? (compact ? 'Retry' : 'Download again') : 'Download');

    final chip = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 14,
        vertical: compact ? 6 : 8,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: compact ? 0.7 : 0.65),
        borderRadius: BorderRadius.circular(compact ? 16 : 20),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            decryptFailed
                ? Icons.lock_outline_rounded
                : Icons.download_rounded,
            color: Colors.white,
            size: compact ? 14 : 18,
          ),
          SizedBox(width: compact ? 4 : 6),
          Text(
            label,
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 11 : 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return chip;
    return GestureDetector(onTap: onTap, child: chip);
  }
}

class ProgressRing extends StatelessWidget {
  final double progress;
  final int gotBytes;
  final int totalBytes;
  final bool compact;

  const ProgressRing({
    super.key,
    required this.progress,
    this.gotBytes = 0,
    this.totalBytes = 0,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(
          value: progress > 0 ? progress : null,
          strokeWidth: 2,
          color: Colors.white,
          backgroundColor: Colors.white24,
        ),
      );
    }

    final percent = (progress * 100).round();
    final sizeText = totalBytes > 0
        ? '${formatBubbleBytes(gotBytes)} / ${formatBubbleBytes(totalBytes)}'
        : formatBubbleBytes(gotBytes);

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 44,
          height: 44,
          child: CircularProgressIndicator(
            value: progress > 0 ? progress : null,
            strokeWidth: 3.5,
            color: Colors.white,
            backgroundColor: Colors.white24,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.black87,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            '$percent% • $sizeText',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class UploadRing extends StatelessWidget {
  final String messageId;
  final String? messageStatus;
  final bool compact;

  const UploadRing({
    super.key,
    required this.messageId,
    this.messageStatus,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UploadProgress>(
      valueListenable:
          AttachmentUploadService.instance.getProgressNotifier(messageId),
      builder: (context, progress, _) {
        if (progress.isCompleted) return const SizedBox.shrink();

        final svc = AttachmentUploadService.instance;
        final isFailed = progress.isFailed ||
            (messageStatus ?? '').toLowerCase().trim() == 'failed';

        if (isFailed) {
          if (compact) {
            return Container(
              color: Colors.black54,
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Retry',
                    icon: const Icon(
                      Icons.refresh_rounded,
                      color: Colors.white,
                      size: 26,
                    ),
                    onPressed: () => svc.retryAction(messageId)?.call(),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Delete',
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: Color(0xFFFF453A),
                      size: 24,
                    ),
                    onPressed: () => svc.discardAction(messageId)?.call(),
                  ),
                ],
              ),
            );
          }

          return Container(
            color: Colors.black.withValues(alpha: 0.68),
            padding: const EdgeInsets.all(8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: Color(0xFFFF453A),
                  size: 28,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Not sent',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _FailedButton(
                      icon: Icons.refresh_rounded,
                      label: 'Retry',
                      onTap: () {
                        HapticFeedback.lightImpact();
                        svc.retryAction(messageId)?.call();
                      },
                    ),
                    _FailedButton(
                      icon: Icons.delete_outline_rounded,
                      label: 'Delete',
                      destructive: true,
                      onTap: () {
                        HapticFeedback.lightImpact();
                        svc.discardAction(messageId)?.call();
                      },
                    ),
                  ],
                ),
              ],
            ),
          );
        }

        final p = progress.progress;
        if (compact) {
          return Container(
            color: Colors.black45,
            alignment: Alignment.center,
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                value: p > 0 ? p : null,
                strokeWidth: 2.5,
                color: Colors.white,
              ),
            ),
          );
        }

        final percentText = '${(p * 100).toInt()}%';
        final sizeText = progress.totalBytes > 0
            ? '${formatBubbleBytes(progress.bytesSent)} / ${formatBubbleBytes(progress.totalBytes)}'
            : formatBubbleBytes(progress.bytesSent);

        return Container(
          color: Colors.black.withValues(alpha: 0.65),
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: CircularProgressIndicator(
                      value: p > 0 ? p : null,
                      strokeWidth: 3.5,
                      color: Colors.white,
                      backgroundColor: Colors.white24,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                    onPressed: () => svc.cancelUpload(messageId),
                    tooltip: 'Cancel Upload',
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '$percentText • $sizeText',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _FailedButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;

  const _FailedButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = destructive ? const Color(0xFFFF453A) : Colors.white;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: destructive
              ? const Color(0x33FF453A)
              : Colors.white.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: fg),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DurationChip extends StatelessWidget {
  final Duration? duration;

  const DurationChip({super.key, this.duration});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(
          CupertinoIcons.videocam_fill,
          color: Colors.white,
          size: 13,
        ),
        if (duration != null && duration! > Duration.zero) ...[
          const SizedBox(width: 4),
          Text(
            formatMediaDuration(duration!),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    );
  }
}

class MediaPlaceholder extends StatelessWidget {
  final bool isDark;
  final bool isVideo;
  final bool compact;

  const MediaPlaceholder({
    super.key,
    required this.isDark,
    this.isVideo = false,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isVideo
              ? const [Color(0xFF1C1C1E), Color(0xFF2C2C2E)]
              : (isDark
                  ? const [Color(0xFF1F2A30), Color(0xFF2C3840)]
                  : const [Color(0xFFCFD8DC), Color(0xFFB0BEC5)]),
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Icon(
          isVideo ? CupertinoIcons.videocam_fill : Icons.photo_outlined,
          size: compact ? 34 : 44,
          color: Colors.white54,
        ),
      ),
    );
  }
}

class MediaBrokenPlaceholder extends StatelessWidget {
  final bool isDark;
  final double size;

  const MediaBrokenPlaceholder({
    super.key,
    required this.isDark,
    this.size = 40,
  });

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: isDark ? const Color(0xFF1F2A30) : const Color(0xFFCFD8DC),
      child: Center(
        child: Icon(
          Icons.broken_image_rounded,
          size: size,
          color: Colors.white70,
        ),
      ),
    );
  }
}
