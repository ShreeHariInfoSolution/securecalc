import 'dart:io';

import 'package:flutter/material.dart';

import '../../app_video_player.dart';
import '../../forwarded_tag.dart';
import '../bubble_grouping.dart';
import '../bubble_metrics.dart';
import '../bubble_surface.dart';
import 'media_controller.dart';
import 'media_overlays.dart';

/// Unified image and video frame used by standalone media bubbles, captioned
/// media bubbles, and album grid tiles.
class MediaFrame extends StatelessWidget {
  final MediaController controller;
  final Size size;
  final bool isVideo;
  final bool isMe;
  final bool showTail;
  final BubbleGroupPosition position;
  final bool hasCaption;
  final bool hasReply;
  final bool isForwarded;
  final Duration? videoDuration;
  final void Function(double aspectRatio, Duration duration)? onVideoInfoResolved;
  final Widget? metaPill;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onLongPress;
  final bool compact;
  final String? heroTag;
  final bool isUploading;
  final bool skipVideoInfoResolve;

  const MediaFrame({
    super.key,
    required this.controller,
    required this.size,
    required this.isVideo,
    required this.isMe,
    this.showTail = true,
    this.position = BubbleGroupPosition.single,
    this.hasCaption = false,
    this.hasReply = false,
    this.isForwarded = false,
    this.videoDuration,
    this.onVideoInfoResolved,
    this.metaPill,
    this.onTap,
    this.onDoubleTap,
    this.onLongPress,
    this.compact = false,
    this.heroTag,
    this.isUploading = false,
    this.skipVideoInfoResolve = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheW = (size.width * dpr).round().clamp(1, 2400);

    final Widget frame = ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final phase = controller.phase;
        final localPath = controller.path;
        final isReady = phase == MediaPhase.ready && localPath != null;

        final Widget visual;
        if (isReady) {
          if (isVideo) {
            visual = VideoThumbnailCard(
              key: ValueKey('vid_$localPath#${controller.fileVersion}'),
              mediaUrl: localPath,
              width: size.width,
              height: size.height,
              showDefaultOverlay: compact,
              skipInfoResolve: skipVideoInfoResolve,
              onInfoResolved: onVideoInfoResolved,
              bottomLeading: compact
                  ? null
                  : DurationChip(duration: videoDuration),
              bottomTrailing: null,
            );
          } else {
            final img = Image.file(
              File(localPath),
              key: ValueKey('img_$localPath#${controller.fileVersion}'),
              fit: BoxFit.cover,
              alignment: Alignment.center,
              width: size.width,
              height: size.height,
              cacheWidth: cacheW,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              frameBuilder: (_, child, frameNum, sync) {
                if (sync) return child;
                return AnimatedOpacity(
                  opacity: frameNum == null ? 0.0 : 1.0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: child,
                );
              },
              errorBuilder: (_, _, _) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  try {
                    PaintingBinding.instance.imageCache.evict(
                      ResizeImage(FileImage(File(localPath)), width: cacheW),
                    );
                  } catch (_) {}
                  controller.invalidateLocalFile(
                    expectedPath: localPath,
                    deleteFromDisk: true,
                  );
                });
                return MediaBrokenPlaceholder(
                  isDark: isDark,
                  size: compact ? 28 : 40,
                );
              },
            );
            visual = heroTag != null
                ? Hero(tag: heroTag!, child: img)
                : img;
          }
        } else {
          visual = MediaPlaceholder(
            isDark: isDark,
            isVideo: isVideo,
            compact: compact,
          );
        }

        final bool showDownloadOverlay = !isReady &&
            (phase == MediaPhase.remote ||
                phase == MediaPhase.downloading ||
                phase == MediaPhase.failed ||
                phase == MediaPhase.decryptFailed ||
                phase == MediaPhase.checking);

        final double tailOffsetL =
            (!isMe && showTail && !hasCaption && !hasReply && !compact)
                ? BubbleMetrics.tailGutter
                : 0.0;
        final double tailOffsetR =
            (isMe && showTail && !hasCaption && !hasReply && !compact)
                ? BubbleMetrics.tailGutter
                : 0.0;

        return SizedBox.fromSize(
          size: size,
          child: ColoredBox(
            color: isDark ? const Color(0xFF1F2A30) : const Color(0xFFCFD8DC),
            child: Stack(
              fit: StackFit.expand,
              children: [
                visual,
                if (isReady && !isVideo && !compact)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 44,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              Colors.black.withValues(alpha: 0.72),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (isForwarded && !compact)
                  Positioned(
                    top: 8,
                    left: 10.0 + tailOffsetL,
                    child: const ForwardedTag(color: Colors.white, pill: true),
                  ),
                if (showDownloadOverlay && !isUploading)
                  Positioned.fill(
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.38),
                      child: Center(
                        child: phase == MediaPhase.downloading ||
                                phase == MediaPhase.checking
                            ? ProgressRing(
                                progress: controller.progress,
                                gotBytes: controller.got,
                                totalBytes: controller.total,
                                compact: compact,
                              )
                            : DownloadChip(
                                failed: phase == MediaPhase.failed,
                                decryptFailed:
                                    phase == MediaPhase.decryptFailed,
                                compact: compact,
                              ),
                      ),
                    ),
                  ),
                if (!hasCaption && metaPill != null)
                  Positioned(
                    bottom: 6,
                    right: 8.0 + tailOffsetR,
                    child: metaPill!,
                  ),
                if (isUploading)
                  Positioned.fill(
                    child: UploadRing(
                      messageId: controller.message.id,
                      messageStatus: controller.message.status,
                      compact: compact,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );

    final Widget clipped;
    if (compact) {
      clipped = frame;
    } else if (!hasCaption && !hasReply) {
      clipped = BubbleMediaClipSurface(
        isOutgoing: isMe,
        showTail: showTail,
        position: position,
        child: frame,
      );
    } else {
      final topR = hasReply ? 8.0 : BubbleMetrics.mediaInnerRadius; // 18 - 3 = 15
      clipped = ClipRRect(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(topR),
          topRight: Radius.circular(topR),
          bottomLeft: const Radius.circular(BubbleMetrics.mediaCaptionBottomRadius),
          bottomRight: const Radius.circular(BubbleMetrics.mediaCaptionBottomRadius),
        ),
        child: frame,
      );
    }

    return GestureDetector(
      onTap: () {
        if (controller.isReady) {
          onTap?.call();
        } else if (!controller.isDownloading && !isUploading) {
          controller.download();
        }
      },
      onDoubleTap: onDoubleTap,
      onLongPress: onLongPress,
      child: clipped,
    );
  }
}
