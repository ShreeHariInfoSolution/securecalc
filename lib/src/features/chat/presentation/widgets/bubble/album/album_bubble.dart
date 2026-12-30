import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../../../core/config/app_preferences.dart';
import '../../../../../../core/theme/app_theme.dart';
import '../../../../../../core/utils/app_toast.dart';
import '../../../../domain/entities/chat_message.dart';
import '../../../../domain/services/attachment_cache_service.dart';
import '../../../../domain/services/chat_media_downloader.dart';
import '../../app_video_player.dart';
import '../../chat_media_viewer.dart';
import '../../forwarded_tag.dart';
import '../../photo_gallery_viewer.dart';
import '../bubble_grouping.dart';
import '../bubble_metrics.dart';
import '../bubble_surface.dart';
import '../media/media_controller.dart';
import '../media/media_frame.dart';
import '../media/media_overlays.dart';
import 'album_layout.dart';

String _viewerDate(DateTime t) {
  final l = t.toLocal();
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '${l.day.toString().padLeft(2, '0')}/${l.month.toString().padLeft(2, '0')}/${(l.year % 100).toString().padLeft(2, '0')}, '
      '$h:${l.minute.toString().padLeft(2, '0')} ${l.hour >= 12 ? 'PM' : 'AM'}';
}

class AlbumBubble extends StatefulWidget {
  final List<ChatMessage> groupedImages;
  final String? chatId;
  final bool isMe;
  final DateTime timestamp;
  final bool isRead;
  final bool isDelivered;
  final String? status;
  final bool isEdited;
  final bool isSaved;
  final bool isForwarded;
  final bool isSelectionMode;
  final bool isSelected;
  final VoidCallback? onToggleSelect;
  final Function(
    ChatMessage message,
    Offset pos,
    Size size, {
    bool reactionsOnly,
  })? onShowMessageActions;
  final bool showTail;
  final BubbleGroupPosition position;
  final ValueChanged<ChatMessage>? onReplyToMessage;
  final ValueChanged<ChatMessage>? onForwardMessage;
  final void Function(ChatMessage, String emoji)? onReactMessage;
  final Future<bool> Function(ChatMessage)? onToggleStarMessage;
  final ValueChanged<ChatMessage>? onDeleteMessage;
  final Widget? replyPreview;
  final Widget? caption;
  final bool enableHero;

  const AlbumBubble({
    super.key,
    required this.groupedImages,
    this.chatId,
    required this.isMe,
    required this.timestamp,
    required this.isRead,
    this.isDelivered = false,
    this.status,
    required this.isEdited,
    this.isSaved = false,
    this.isForwarded = false,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.onToggleSelect,
    this.onShowMessageActions,
    this.showTail = true,
    this.position = BubbleGroupPosition.single,
    this.onReplyToMessage,
    this.onForwardMessage,
    this.onReactMessage,
    this.onToggleStarMessage,
    this.onDeleteMessage,
    this.replyPreview,
    this.caption,
    this.enableHero = true,
  });

  @override
  State<AlbumBubble> createState() => _AlbumBubbleState();
}

class _AlbumBubbleState extends State<AlbumBubble> {
  final List<MediaController> _controllers = <MediaController>[];

  int get _visibleCount => widget.groupedImages.length.clamp(0, 4);

  @override
  void initState() {
    super.initState();
    _syncControllers();
  }

  @override
  void didUpdateWidget(covariant AlbumBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_signature(oldWidget.groupedImages) !=
            _signature(widget.groupedImages) ||
        oldWidget.chatId != widget.chatId) {
      _disposeControllers();
      _syncControllers();
    }
  }

  String _signature(List<ChatMessage> list) {
    final limit = list.length.clamp(0, 4);
    final buf = StringBuffer();
    for (var i = 0; i < limit; i++) {
      buf
        ..write(list[i].id)
        ..write('|')
        ..write(list[i].mediaUrl)
        ..write(';');
    }
    return buf.toString();
  }

  void _syncControllers() {
    for (var i = 0; i < _visibleCount; i++) {
      final msg = widget.groupedImages[i];
      final ctl = MediaController(msg, widget.chatId);
      ctl.resolve();
      _controllers.add(ctl);
    }
  }

  void _disposeControllers() {
    for (final c in _controllers) {
      c.dispose();
    }
    _controllers.clear();
  }

  @override
  void dispose() {
    _disposeControllers();
    super.dispose();
  }

  bool _isVideoMsg(ChatMessage m) =>
      ChatMediaDownloader.kindOf(
        type: m.type,
        name: m.fileName,
        url: m.mediaUrl,
      ) ==
      MediaKind.video ||
      m.previewText.contains('Video');

  void _openTileMedia(int index) {
    if (widget.isSelectionMode) {
      widget.onToggleSelect?.call();
      return;
    }
    final photos = widget.groupedImages;
    final ctl = ChatMediaScope.maybeOf(context);
    if (ctl != null) {
      if (index == 3 && photos.length > 4) {
        ChatMediaViewer.openAlbum(context, ctl, photos);
      } else {
        ChatMediaViewer.openPager(context, ctl, photos[index]);
      }
      return;
    }
    final m = photos[index];
    if (_isVideoMsg(m)) {
      AppVideoPlayerModal.open(
        context,
        mediaUrl: m.mediaUrl ?? '',
        title: m.senderId == 'user' ? 'You' : 'Contact',
        subtitle: _viewerDate(m.timestamp),
        actions: VideoViewerActions(
          isStarred: m.isSaved,
          onReply: widget.onReplyToMessage == null
              ? null
              : () => widget.onReplyToMessage!(m),
          onForward: widget.onForwardMessage == null
              ? null
              : () => widget.onForwardMessage!(m),
          onReact: widget.onReactMessage == null
              ? null
              : (e) => widget.onReactMessage!(m, e),
          onDelete: widget.onDeleteMessage == null
              ? null
              : () => widget.onDeleteMessage!(m),
        ),
      );
    } else {
      PhotoGalleryViewer.open(
        context,
        photos: photos,
        initialIndex: index,
        onReply: widget.onReplyToMessage,
      );
    }
  }

  Future<void> _shareTile(int index) async {
    HapticFeedback.mediumImpact();
    final m = widget.groupedImages[index];
    final ctl = _controllers[index];
    var localPath = ctl.path;
    if (localPath == null || !File(localPath).existsSync()) {
      localPath =
          await AttachmentCacheService.instance.resolveLocalPath(m.mediaUrl);
    }
    if (localPath == null || !File(localPath).existsSync()) {
      AppToast.show('Downloading photo to share...');
      localPath = await ctl.download();
    }
    if (localPath != null && File(localPath).existsSync()) {
      await SharePlus.instance.share(ShareParams(files: [XFile(localPath)]));
    }
  }

  Widget _buildGrid(double gridWidth) {
    final n = _visibleCount;
    final layout = AlbumLayout.compute(n, gridWidth);
    final extra = widget.groupedImages.length - 4;

    return SizedBox.fromSize(
      size: layout.size,
      child: Stack(
        children: [
          for (var i = 0; i < n; i++)
            Positioned.fromRect(
              rect: layout.cells[i],
              child: Builder(
                builder: (tileCtx) {
                  final msg = widget.groupedImages[i];
                  final isUploading = msg.id.startsWith('local_') ||
                      msg.status.toLowerCase() == 'sending';
                  final isVid = _isVideoMsg(msg);
                  final frame = MediaFrame(
                    controller: _controllers[i],
                    size: layout.cells[i].size,
                    isVideo: isVid,
                    isMe: widget.isMe,
                    compact: true,
                    isUploading: isUploading,
                    heroTag: (widget.enableHero && !isVid && msg.id.isNotEmpty)
                        ? 'media_${msg.id}'
                        : null,
                    onTap: () => _openTileMedia(i),
                    onDoubleTap: () {
                      if (widget.onShowMessageActions != null) {
                        HapticFeedback.lightImpact();
                        final box = tileCtx.findRenderObject() as RenderBox?;
                        final globalPos =
                            box?.localToGlobal(Offset.zero) ?? Offset.zero;
                        final size = box?.size ?? const Size(200, 200);
                        widget.onShowMessageActions!(
                          msg,
                          globalPos,
                          size,
                          reactionsOnly: true,
                        );
                      }
                    },
                    onLongPress: () {
                      if (widget.isSelectionMode) {
                        widget.onToggleSelect?.call();
                      } else if (widget.onShowMessageActions != null) {
                        final box = tileCtx.findRenderObject() as RenderBox?;
                        final globalPos =
                            box?.localToGlobal(Offset.zero) ?? Offset.zero;
                        final size = box?.size ?? const Size(200, 200);
                        widget.onShowMessageActions!(
                          msg,
                          globalPos,
                          size,
                          reactionsOnly: false,
                        );
                      } else {
                        _shareTile(i);
                      }
                    },
                  );

                  if (i == 3 && extra > 0) {
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        frame,
                        Positioned.fill(
                          child: GestureDetector(
                            onTap: () => _openTileMedia(3),
                            child: Container(
                              color: Colors.black.withValues(alpha: 0.58),
                              alignment: Alignment.center,
                              child: Text(
                                '+$extra',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 26,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  }
                  return frame;
                },
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final w = BubbleMetrics.maxMediaWidthOf(context);
    final hasInnerText =
        widget.caption != null || widget.replyPreview != null;
    final isHd = widget.groupedImages
        .any((m) => (m.fileName ?? '').startsWith('hd_'));

    Widget gridWithPill(double gw) => Stack(
          children: [
            _buildGrid(gw),
            if (widget.isForwarded)
              Positioned(
                top: 8,
                left: (!widget.isMe && widget.showTail && !hasInnerText)
                    ? 10 + BubbleMetrics.tailGutter
                    : 10,
                child: const ForwardedTag(color: Colors.white, pill: true),
              ),
            if (widget.caption == null)
              Positioned(
                right: (widget.isMe && widget.showTail && !hasInnerText)
                    ? 8 + BubbleMetrics.tailGutter
                    : 8,
                bottom: 6,
                child: MediaMetaPill(
                  timestamp: widget.timestamp,
                  isMe: widget.isMe,
                  isRead: widget.isRead,
                  isDelivered: widget.isDelivered,
                  status: widget.status,
                  isEdited: widget.isEdited,
                  isSaved: widget.isSaved,
                  isHd: isHd,
                  groupMessages: widget.groupedImages,
                ),
              ),
          ],
        );

    if (!hasInnerText) {
      return SizedBox(
        width: w,
        child: BubbleMediaClipSurface(
          isOutgoing: widget.isMe,
          showTail: widget.showTail,
          position: widget.position,
          child: gridWithPill(w),
        ),
      );
    }

    final iw = w - BubbleMetrics.mediaInset * 2;
    final bubbleColor = widget.isMe
        ? AppPreferences.getChatBubbleColor(chatId: widget.chatId)
        : AppTheme.receivedBubble(isDark);

    return BubbleSurface(
      isOutgoing: widget.isMe,
      showTail: widget.showTail,
      position: widget.position,
      color: bubbleColor,
      padding: const EdgeInsets.all(BubbleMetrics.mediaInset),
      child: SizedBox(
        width: iw,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.replyPreview != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: widget.replyPreview,
              ),
            ClipRRect(
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(
                  widget.replyPreview != null
                      ? 8
                      : BubbleMetrics.mediaInnerRadius,
                ),
                topRight: Radius.circular(
                  widget.replyPreview != null
                      ? 8
                      : BubbleMetrics.mediaInnerRadius,
                ),
                bottomLeft: const Radius.circular(
                  BubbleMetrics.mediaCaptionBottomRadius,
                ),
                bottomRight: const Radius.circular(
                  BubbleMetrics.mediaCaptionBottomRadius,
                ),
              ),
              child: gridWithPill(iw),
            ),
            widget.caption ?? const SizedBox(height: 3),
          ],
        ),
      ),
    );
  }
}

/// Backwards-compatible alias for [AlbumBubble].
typedef GroupedPhotoGrid = AlbumBubble;
