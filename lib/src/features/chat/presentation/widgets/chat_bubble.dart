import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'chat_theme/chat_theme_models.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/config/shared_chat_theme.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/theme/font_size_controller.dart';
import 'package:securecalc/src/core/utils/app_toast.dart';

import '../../domain/entities/chat_message.dart';
import '../../domain/models/server_models.dart';
import '../../domain/services/attachment_upload_service.dart';
import '../../domain/services/chat_media_downloader.dart';
import '../../domain/services/doc_preview_service.dart';
import '../../domain/utils/chat_link_parser.dart';
import 'app_video_player.dart';
import 'bubble/album/album_bubble.dart';
import 'bubble/bubble_grouping.dart';
import 'bubble/bubble_metrics.dart';
import 'bubble/bubble_surface.dart';
import 'bubble/content/audio_content.dart';
import 'bubble/content/call_content.dart';
import 'bubble/content/reply_preview.dart';
import 'bubble/content/standalone_content.dart';
import 'bubble/content/text_content.dart';
import 'bubble/document/document_card.dart';
import 'bubble/document/file_type_visuals.dart';
import 'bubble/media/media_controller.dart';
import 'bubble/media/media_frame.dart';
import 'bubble/media/media_meta_store.dart';
import 'bubble/media/media_overlays.dart';
import 'bubble/media/media_sizing.dart';
import 'chat_media_viewer.dart';
import 'forwarded_tag.dart';
import 'location_chat_bubble.dart';
import 'photo_gallery_viewer.dart';
import 'sticker_picker_panel.dart';

export 'bubble/album/album_bubble.dart';
export 'bubble/album/album_layout.dart';
export 'bubble/bubble_grouping.dart';
export 'bubble/bubble_metrics.dart';
export 'bubble/bubble_painter.dart';
export 'bubble/bubble_shape.dart';
export 'bubble/bubble_surface.dart';
export 'bubble/content/audio_content.dart';
export 'bubble/content/call_content.dart';
export 'bubble/content/reply_preview.dart';
export 'bubble/content/standalone_content.dart';
export 'bubble/content/text_content.dart';
export 'bubble/document/document_card.dart';
export 'bubble/document/file_type_visuals.dart';
export 'bubble/media/media_controller.dart';
export 'bubble/media/media_frame.dart';
export 'bubble/media/media_meta_store.dart';
export 'bubble/media/media_overlays.dart';
export 'bubble/media/media_sizing.dart';
export 'bubble/message_entry_animation.dart';
export 'bubble/time_header.dart';

class ChatBubble extends StatefulWidget {
  final String message;
  final bool isMe;
  final DateTime timestamp;
  final bool isRead;
  final bool isDelivered;
  final bool isEdited;
  final bool isDeleted;
  final bool isSaved;
  final bool isDecrypting;
  final bool showDeliveryStatus;
  final String? type;
  final String? mediaUrl;
  final String? fileName;
  final List<String>? reactions;
  final String? senderName;
  final String? replySender;
  final String? replyText;
  final String? chatId;
  final List<ChatMessage>? groupedImages;
  final int? replyToId;
  final ChatMessage? repliedMessage;
  final Function(int)? onTapReply;
  /// Lazily resolves a quoted message that isn't in the loaded window.
  final Future<ChatMessage?> Function(int replyToId)? onResolveReplyTarget;
  final bool isHighlighted;
  final String? searchQuery;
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
  final String? msgType;
  final int? callId;
  final String? callType;
  final String? callStatus;
  final int? callDuration;
  final VoidCallback? onVoiceCallTap;
  final VoidCallback? onVideoCallTap;
  final VoidCallback? onFailedTap;
  final VoidCallback? onResendTap;
  final VoidCallback? onDiscardFailedTap;
  final String? failedErrorText;
  final String? status;
  final String? id;
  final bool showTail;
  final BubbleGroupPosition groupPosition;
  final bool enableHero;
  final bool listenTheme;
  final ChatMessage? sourceMessage;
  final ValueChanged<ChatMessage>? onReplyToMessage;
  final ValueChanged<ChatMessage>? onForwardMessage;
  final void Function(ChatMessage, String emoji)? onReactMessage;
  final Future<bool> Function(ChatMessage)? onToggleStarMessage;
  final ValueChanged<ChatMessage>? onDeleteMessage;

  const ChatBubble({
    super.key,
    this.id,
    this.sourceMessage,
    this.onReplyToMessage,
    this.onForwardMessage,
    this.onReactMessage,
    this.onToggleStarMessage,
    this.onDeleteMessage,
    this.onFailedTap,
    this.onResendTap,
    this.onDiscardFailedTap,
    this.failedErrorText,
    required this.message,
    required this.isMe,
    required this.timestamp,
    this.isRead = false,
    this.isDelivered = false,
    this.isEdited = false,
    this.isDeleted = false,
    this.isSaved = false,
    this.isDecrypting = false,
    this.showDeliveryStatus = false,
    this.type = 'text',
    this.mediaUrl,
    this.fileName,
    this.reactions,
    this.senderName,
    this.replySender,
    this.replyText,
    this.chatId,
    this.groupedImages,
    this.replyToId,
    this.repliedMessage,
    this.onTapReply,
    this.onResolveReplyTarget,
    this.isHighlighted = false,
    this.searchQuery,
    this.isForwarded = false,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.onToggleSelect,
    this.onShowMessageActions,
    this.msgType,
    this.callId,
    this.callType,
    this.callStatus,
    this.callDuration,
    this.onVoiceCallTap,
    this.onVideoCallTap,
    this.status,
    this.showTail = true,
    this.groupPosition = BubbleGroupPosition.single,
    this.enableHero = true,
    this.listenTheme = true,
  });

  @override
  State<ChatBubble> createState() => _ChatBubbleState();
}

class _ChatBubbleState extends State<ChatBubble>
    with AutomaticKeepAliveClientMixin<ChatBubble> {
  static const _genericLabels = {
    '[attachment]',
    'photo',
    'video',
    'voice message',
    'document',
    'gif',
  };

  @override
  bool get wantKeepAlive => false;

  MediaController? _mediaController;
  double? _aspectRatio;
  Duration? _videoDuration;
  int? _fileBytes;
  DocPreview? _docPreview;
  String? _resolvedMetaPath;

  String get _metaKey =>
      widget.id ?? widget.sourceMessage?.id ?? widget.mediaUrl ?? '';

  String get _attachmentName {
    final suppliedName = widget.fileName?.trim();
    if (suppliedName != null && suppliedName.isNotEmpty) return suppliedName;
    final path = widget.mediaUrl ?? '';
    final segments = Uri.tryParse(path)?.pathSegments ?? const <String>[];
    final name = segments.isEmpty ? null : segments.last;
    return name == null || name.isEmpty ? 'Attachment' : name;
  }

  String get _effectiveFileType =>
      inferAttachmentType(
        fileType: widget.type,
        fileName: widget.fileName,
        filePath: widget.mediaUrl,
      ) ??
      widget.type?.toLowerCase() ??
      '';

  bool get _isImage {
    final type = _effectiveFileType;
    if (type.startsWith('image/')) return true;
    final source = widget.fileName?.isNotEmpty == true
        ? widget.fileName!
        : widget.mediaUrl ?? '';
    final ext = fileExtension(source);
    return const [
      'jpg',
      'jpeg',
      'png',
      'gif',
      'webp',
      'heic',
      'heif',
      'bmp',
    ].contains(ext);
  }

  bool get _isVideo {
    final type = _effectiveFileType;
    if (type.startsWith('video/')) return true;
    final source = widget.fileName?.isNotEmpty == true
        ? widget.fileName!
        : widget.mediaUrl ?? '';
    final ext = fileExtension(source);
    return const ['mp4', 'mov', 'webm', 'mkv', 'avi', '3gp', 'm4v']
        .contains(ext);
  }

  bool get _isAudio {
    final type = _effectiveFileType;
    if (type.startsWith('audio/')) return true;
    final source = widget.fileName?.isNotEmpty == true
        ? widget.fileName!
        : widget.mediaUrl ?? '';
    final ext = fileExtension(source);
    return const ['mp3', 'm4a', 'aac', 'wav', 'ogg', 'opus'].contains(ext);
  }

  bool get _hasMediaAttachment {
    final url = widget.mediaUrl?.trim();
    if (url == null || url.isEmpty) return false;
    final cleanType = (widget.type ?? 'text').toLowerCase().trim();
    return cleanType != 'text';
  }

  bool get _hasStandaloneAttachment =>
      (widget.groupedImages == null || widget.groupedImages!.isEmpty) &&
      _hasMediaAttachment;

  bool get _hasReply =>
      widget.replyToId != null ||
      (widget.replyText != null && widget.replyText!.trim().isNotEmpty) ||
      (widget.replySender != null && widget.replySender!.trim().isNotEmpty);

  bool get _isHdMedia =>
      (widget.fileName ?? '').startsWith('hd_') && (_isImage || _isVideo);

  @override
  void initState() {
    super.initState();
    _primeMeta();
    _initMediaController();
  }

  @override
  void didUpdateWidget(ChatBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    final urlChanged = oldWidget.mediaUrl != widget.mediaUrl;
    final idChanged = oldWidget.id != widget.id;
    final typeChanged = oldWidget.type != widget.type;
    final albumChanged =
        (oldWidget.groupedImages?.isNotEmpty ?? false) !=
            (widget.groupedImages?.isNotEmpty ?? false);

    if (urlChanged || idChanged || typeChanged || albumChanged) {
      if (urlChanged) {
        _aspectRatio = null;
        _videoDuration = null;
        _fileBytes = null;
        _docPreview = null;
        _resolvedMetaPath = null;
      }
      _primeMeta();
      _disposeMediaController();
      _initMediaController();
    }
  }

  @override
  void dispose() {
    _disposeMediaController();
    super.dispose();
  }

  void _primeMeta() {
    final store = MediaMetaStore.instance;
    final persistedAspect = store.aspectOf(_metaKey) ??
        store.aspectOf(widget.mediaUrl) ??
        widget.sourceMessage?.mediaAspectRatio;
    if (persistedAspect != null && persistedAspect > 0) {
      _aspectRatio = persistedAspect;
      if (_metaKey.isNotEmpty) {
        store.putAspect(_metaKey, persistedAspect);
      }
    }
    final persistedDur =
        store.durationOf(_metaKey) ?? store.durationOf(widget.mediaUrl);
    if (persistedDur != null) {
      _videoDuration = persistedDur;
    }
  }

  void _initMediaController() {
    if (!_hasStandaloneAttachment) return;
    final cleanType = (widget.type ?? 'text').toLowerCase().trim();
    if (cleanType == 'sticker' ||
        cleanType == 'location' ||
        cleanType == 'live_location' ||
        ChatMediaDownloader.isGif(
          type: widget.type,
          name: widget.fileName,
          url: widget.mediaUrl,
        )) {
      return;
    }

    final msg = widget.sourceMessage ??
        ChatMessage(
          id: widget.id ?? widget.timestamp.millisecondsSinceEpoch.toString(),
          senderId: widget.isMe ? 'user' : 'peer',
          content: widget.message,
          timestamp: widget.timestamp,
          type: widget.type ?? 'text',
          mediaUrl: widget.mediaUrl,
          fileName: widget.fileName,
          status: widget.status ?? 'sent',
          isRead: widget.isRead,
          isDelivered: widget.isDelivered,
        );

    final ctl = MediaController(msg, widget.chatId);
    ctl.addListener(_onMediaStateChanged);
    _mediaController = ctl;
    ctl.resolve();
    _onMediaStateChanged();
  }

  void _disposeMediaController() {
    _mediaController?.removeListener(_onMediaStateChanged);
    _mediaController?.dispose();
    _mediaController = null;
  }

  void _onMediaStateChanged() {
    final ctl = _mediaController;
    if (ctl == null || !ctl.isReady) return;
    final path = ctl.path;
    if (path == null || path.isEmpty) return;

    if (_isImage) {
      if (_aspectRatio != null) return;
      MediaMetaStore.instance.resolveImageAspect(_metaKey, path).then((ar) {
        if (ar != null && mounted && _aspectRatio != ar) {
          setState(() => _aspectRatio = ar);
        }
      });
    } else if (!_isVideo && !_isAudio && _resolvedMetaPath != path) {
      unawaited(_loadDocMeta(path));
    }
  }

  Future<void> _loadDocMeta(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return;
      final bytes = await file.length();
      final preview = fileExtension(_attachmentName) == 'pdf'
          ? await DocPreviewService.instance.get(path)
          : null;
      _resolvedMetaPath = path;
      if (mounted) {
        setState(() {
          _fileBytes = bytes;
          _docPreview = preview;
        });
      }
    } catch (_) {}
  }

  bool _hasCaptionText(String msg) {
    final parsed = ChatLinkParser.parse(msg);
    if (parsed.isOnlyLinks) return false;
    final t = parsed.remainingText.trim().toLowerCase();
    if (t.isEmpty || _genericLabels.contains(t)) return false;

    final fileName = (widget.fileName ?? '').trim().toLowerCase();
    final attName = _attachmentName.trim().toLowerCase();
    if (t == fileName || t == attName) return false;

    final baseFileName = fileName.contains('.')
        ? fileName.substring(0, fileName.lastIndexOf('.')).trim()
        : fileName;
    final baseAttName = attName.contains('.')
        ? attName.substring(0, attName.lastIndexOf('.')).trim()
        : attName;
    return t != baseFileName && t != baseAttName;
  }

  Future<void> _showImageViewer() async {
    final ctl = ChatMediaScope.maybeOf(context);
    final mid = widget.sourceMessage?.id ?? widget.id;
    final live = (ctl != null && mid != null) ? ctl.byId(mid) : null;
    if (ctl != null && live != null) {
      ChatMediaViewer.openPager(context, ctl, live);
      return;
    }

    final src = widget.sourceMessage;
    final localPath = _mediaController?.path ?? widget.mediaUrl;
    final base = src ??
        ChatMessage(
          id: widget.id ?? widget.timestamp.millisecondsSinceEpoch.toString(),
          senderId: widget.isMe ? 'user' : 'peer',
          content: widget.message,
          timestamp: widget.timestamp,
          type: widget.type ?? 'image/jpeg',
          fileName: widget.fileName,
        );
    final viewerMsg = base.copyWith(mediaUrl: localPath);

    PhotoGalleryViewer.open(
      context,
      photos: [viewerMsg],
      onReply: widget.onReplyToMessage == null
          ? null
          : (_) => widget.onReplyToMessage!(base),
    );
  }

  Future<void> _openAttachment() async {
    final ctl = _mediaController;
    if (ctl == null) return;
    try {
      final path = ctl.path ?? await ctl.download();
      if (path == null) {
        throw Exception(ctl.errorMessage ?? 'Could not download attachment.');
      }
      if (_isVideo) {
        if (!mounted) return;
        final scopeCtl = ChatMediaScope.maybeOf(context);
        final mid = widget.sourceMessage?.id ?? widget.id;
        final live = (scopeCtl != null && mid != null) ? scopeCtl.byId(mid) : null;
        if (scopeCtl != null && live != null) {
          ChatMediaViewer.openPager(context, scopeCtl, live);
        } else {
          AppVideoPlayerModal.open(
            context,
            mediaUrl: path,
            title: widget.fileName ?? 'Video',
          );
        }
        return;
      }
      await OpenFilex.open(path);
    } catch (error) {
      AppToast.show(
        AppToast.userFriendlyMessage('Could not open attachment: $error'),
        isError: true,
      );
    }
  }

  Widget _buildTimestampWidget(bool isDark, {Color? overrideTextColor}) {
    return BubbleTimestampRow(
      timestamp: widget.timestamp,
      isMe: widget.isMe,
      isRead: widget.isRead,
      isDelivered: widget.isDelivered,
      status: widget.status,
      id: widget.id,
      isEdited: widget.isEdited,
      isSaved: widget.isSaved,
      isHd: _isHdMedia,
      isDark: isDark,
      overrideTextColor: overrideTextColor,
    );
  }

  Widget _buildStatusTick(bool isDark) => BubbleStatusTick(
        isMe: widget.isMe,
        isRead: widget.isRead,
        isDelivered: widget.isDelivered,
        status: widget.status,
        id: widget.id,
        isDark: isDark,
      );

  double _timestampWidth() => BubbleTimestampRow.measureWidth(
        timestamp: widget.timestamp,
        isEdited: widget.isEdited,
        isSaved: widget.isSaved,
        isMe: widget.isMe,
        isHd: _isHdMedia,
      );

  String _getDeliveryStatusText() {
    final s = (widget.status ?? '').toLowerCase().trim();
    if (s == 'failed') return 'Not sent';
    if (s == 'queued') return 'Waiting for network...';
    if (s == 'sending' ||
        (widget.id != null && widget.id!.startsWith('local_'))) {
      return 'Sending...';
    }
    if (widget.isRead || s == 'read' || s == 'seen') return 'Seen';
    if (widget.isDelivered || s == 'delivered') return 'Delivered';
    return 'Sent';
  }

  Widget _fwdPlain(bool isDark) {
    final color = widget.isMe
        ? Colors.white.withValues(alpha: 0.8)
        : (isDark ? Colors.white60 : Colors.black54);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: ForwardedTag(color: color),
    );
  }

  Widget _buildReplyPreview(bool isDark, Color textColor) {
    return BubbleReplyPreview(
      isMe: widget.isMe,
      isDark: isDark,
      textColor: textColor,
      replyToId: widget.replyToId,
      replySender: widget.replySender,
      replyText: widget.replyText,
      repliedMessage: widget.repliedMessage,
      onTapReply: widget.onTapReply,
      onResolveReplyTarget: widget.onResolveReplyTarget,
    );
  }

  Widget _buildMediaCaption(bool isDark, Color textColor) {
    return MediaCaptionText(
      message: widget.message,
      isMe: widget.isMe,
      isDark: isDark,
      textColor: textColor,
      timestamp: _buildTimestampWidget(isDark),
      timestampWidth: _timestampWidth(),
      searchQuery: widget.searchQuery,
      isHighlighted: widget.isHighlighted,
    );
  }

  Widget _buildFailedStatusBar(BuildContext context, bool isDark) {
    final errorLabel = (widget.failedErrorText != null &&
            widget.failedErrorText!.trim().isNotEmpty)
        ? widget.failedErrorText!.trim()
        : 'Not sent';
    final resendAction = widget.onResendTap ?? widget.onFailedTap;

    return Padding(
      padding: const EdgeInsets.only(top: 5, right: 6),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          GestureDetector(
            onTap: widget.onFailedTap ?? resendAction,
            behavior: HitTestBehavior.opaque,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 14,
                  color: Color(0xFFFF453A),
                ),
                const SizedBox(width: 4),
                Text(
                  errorLabel,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFFF453A),
                  ),
                ),
              ],
            ),
          ),
          if (resendAction != null)
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                resendAction();
              },
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 3.5,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFF453A).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color(0xFFFF453A).withValues(alpha: 0.45),
                    width: 0.8,
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.refresh_rounded,
                      size: 13,
                      color: Color(0xFFFF453A),
                    ),
                    SizedBox(width: 4),
                    Text(
                      'Resend',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFFF453A),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (widget.onDiscardFailedTap != null)
            GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                widget.onDiscardFailedTap!();
              },
              behavior: HitTestBehavior.opaque,
              child: Icon(
                Icons.delete_outline_rounded,
                size: 16,
                color: isDark ? Colors.white54 : Colors.black45,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildQuickForwardButton(bool isDark) {
    if (widget.onShowMessageActions == null) return const SizedBox.shrink();
    return GestureDetector(
      onTap: () {
        final box = context.findRenderObject() as RenderBox?;
        final globalPos = box?.localToGlobal(Offset.zero) ?? Offset.zero;
        final size = box?.size ?? const Size(200, 200);
        final msg = widget.sourceMessage ??
            ChatMessage(
              id: widget.timestamp.millisecondsSinceEpoch.toString(),
              senderId: widget.isMe ? 'user' : 'peer',
              content: widget.message,
              timestamp: widget.timestamp,
              type: widget.type ?? 'text',
              mediaUrl: widget.mediaUrl,
              fileName: widget.fileName,
              isForwarded: widget.isForwarded,
            );
        widget.onShowMessageActions!(
          msg,
          globalPos,
          size,
          reactionsOnly: false,
        );
      },
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 6),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: isDark ? const Color(0x60000000) : const Color(0x35000000),
          shape: BoxShape.circle,
        ),
        child: Transform.scale(
          scaleX: -1,
          child: const Icon(
            CupertinoIcons.reply_thick_solid,
            size: 14,
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  Widget _buildAttachment(bool isDark, String? mediaUrl) {
    if (mediaUrl == null || mediaUrl.isEmpty) return const SizedBox.shrink();
    final ctl = _mediaController;
    if (ctl == null) return const SizedBox.shrink();

    final cleanMsg = widget.message.trim();
    final hasText = _hasCaptionText(cleanMsg);
    final hasReply = _hasReply;
    final isUploading = widget.id != null &&
        ((widget.status ?? '').toLowerCase() == 'sending' ||
            widget.id!.startsWith('local_'));

    if (_isImage || _isVideo) {
      final maxW = BubbleMetrics.maxMediaWidthOf(context);
      final mediaSize = MediaSizing.of(_aspectRatio, maxW);
      final heroId = widget.id ?? widget.sourceMessage?.id;
      final heroTag =
          (widget.enableHero && !_isVideo && heroId != null && heroId.isNotEmpty)
              ? 'media_$heroId'
              : null;

      return MediaFrame(
        controller: ctl,
        size: mediaSize,
        isVideo: _isVideo,
        isMe: widget.isMe,
        showTail: widget.showTail,
        position: widget.groupPosition,
        hasCaption: hasText,
        hasReply: hasReply,
        isForwarded: widget.isForwarded,
        videoDuration: _videoDuration,
        onVideoInfoResolved: (ar, dur) {
          MediaMetaStore.instance.putVideoInfo(_metaKey, ar, dur);
          if ((_aspectRatio != ar || _videoDuration != dur) && mounted) {
            setState(() {
              _aspectRatio = ar;
              _videoDuration = dur;
            });
          }
        },
        metaPill: hasText
            ? null
            : MediaMetaPill(
                timestamp: widget.timestamp,
                isMe: widget.isMe,
                isRead: widget.isRead,
                isDelivered: widget.isDelivered,
                status: widget.status,
                id: widget.id,
                isEdited: widget.isEdited,
                isSaved: widget.isSaved,
                isHd: _isHdMedia,
              ),
        heroTag: heroTag,
        isUploading: isUploading,
        skipVideoInfoResolve: _aspectRatio != null && _videoDuration != null,
        onTap: _isVideo ? _openAttachment : _showImageViewer,
      );
    }

    if (_isAudio) {
      return AudioBubbleContent(
        controller: ctl,
        chatId: widget.chatId,
        senderName: widget.senderName,
        isMe: widget.isMe,
        isDark: isDark,
        timestampWidget: _buildTimestampWidget(isDark),
      );
    }

    final cardWidth = BubbleMetrics.docCardWidthOf(context);

    Widget buildDocCard({double? progress, bool uploading = false}) =>
        DocumentCard(
          fileName: _attachmentName,
          width: cardWidth,
          isMe: widget.isMe,
          isDark: isDark,
          sizeText: _fileBytes == null ? null : formatBubbleBytes(_fileBytes!),
          pages: _docPreview?.pages,
          thumbPath: _docPreview?.thumbPath,
          controller: ctl,
          transferring: uploading,
          progress: progress,
          onCancel: uploading && widget.id != null
              ? () => AttachmentUploadService.instance.cancelUpload(widget.id!)
              : null,
          onTap: uploading ? null : _openAttachment,
          timestampWidget: hasText ? null : _buildTimestampWidget(isDark),
        );

    if (isUploading && widget.id != null) {
      return ValueListenableBuilder<UploadProgress>(
        valueListenable:
            AttachmentUploadService.instance.getProgressNotifier(widget.id!),
        builder: (_, p, _) {
          if (p.isFailed) {
            final svc = AttachmentUploadService.instance;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                buildDocCard(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        size: 16,
                        color: Color(0xFFFF453A),
                      ),
                      const SizedBox(width: 4),
                      const Text(
                        'Not sent',
                        style: TextStyle(
                          color: Color(0xFFFF453A),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () => svc.retryAction(widget.id!)?.call(),
                        child: const Text(
                          'Retry',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      GestureDetector(
                        onTap: () => svc.discardAction(widget.id!)?.call(),
                        child: const Text(
                          'Delete',
                          style: TextStyle(
                            color: Color(0xFFFF453A),
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          }
          return buildDocCard(progress: p.progress, uploading: !p.isCompleted);
        },
      );
    }

    return buildDocCard();
  }

  Widget _buildBubbleContent(
    BuildContext context,
    bool isDark,
    Color textColor,
    String? mediaUrl,
  ) {
    final cleanType = (widget.type ?? 'text').toLowerCase().trim();
    if (cleanType == 'call' ||
        widget.msgType == 'call' ||
        widget.callStatus != null ||
        widget.callId != null) {
      return CallBubbleContent(
        message: widget.message,
        isMe: widget.isMe,
        isDark: isDark,
        textColor: textColor,
        timestamp: widget.timestamp,
        callType: widget.callType,
        callStatus: widget.callStatus,
        callDuration: widget.callDuration,
        onVoiceCallTap: widget.onVoiceCallTap,
        onVideoCallTap: widget.onVideoCallTap,
        statusTick: _buildStatusTick(isDark),
      );
    }

    final cleanMsg = widget.message.trim();

    if (cleanType == 'location' ||
        cleanType == 'live_location' ||
        widget.msgType == 'location' ||
        widget.msgType == 'live_location' ||
        cleanMsg.contains('"latitude":') ||
        cleanMsg.contains('"longitude":')) {
      return LocationMessageBubble(
        rawMessage: cleanMsg,
        messageId: widget.id,
        isMe: widget.isMe,
        isDark: isDark,
        chatHeadId: int.tryParse(widget.chatId ?? '') ?? 0,
        timestamp: _buildTimestampWidget(isDark, overrideTextColor: Colors.white),
      );
    }

    final isSticker = cleanType == 'sticker' ||
        widget.type == 'sticker' ||
        cleanMsg.startsWith('stk_');

    if (isSticker) {
      final stickerCode = (mediaUrl != null && mediaUrl.trim().isNotEmpty)
          ? mediaUrl.trim()
          : cleanMsg;
      return Column(
        crossAxisAlignment:
            widget.isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: StickerDisplayWidget(stickerCode: stickerCode, size: 130),
          ),
          const SizedBox(height: 2),
          _buildTimestampWidget(isDark),
        ],
      );
    }

    final hasMedia = _hasMediaAttachment;
    final hasReply = _hasReply;
    final parsedContent = ChatLinkParser.parse(cleanMsg);
    final hasText = _hasCaptionText(cleanMsg) || parsedContent.hasLinks;

    if ((_isImage || _isVideo) &&
        mediaUrl != null &&
        mediaUrl.trim().isNotEmpty) {
      final maxW = BubbleMetrics.maxMediaWidthOf(context);
      final mediaSize = MediaSizing.of(_aspectRatio, maxW);

      if (!_hasCaptionText(cleanMsg) && !hasReply) {
        return _buildAttachment(isDark, mediaUrl);
      }

      return SizedBox(
        width: mediaSize.width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.isForwarded) _fwdPlain(isDark),
            if (hasReply)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: _buildReplyPreview(isDark, textColor),
              ),
            _buildAttachment(isDark, mediaUrl),
            if (_hasCaptionText(cleanMsg))
              _buildMediaCaption(isDark, textColor)
            else
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(top: 4, right: 4, bottom: 2),
                  child: _buildTimestampWidget(isDark),
                ),
              ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, c) {
        final fontScale = FontSizeController.instance.value;
        final w = hasReply && !hasMedia
            ? measureReplyBubbleWidth(
                maxW: c.maxWidth,
                fontScale: fontScale,
                message: widget.message,
                timestampWidth: _timestampWidth(),
                replySender: widget.replySender,
                replyText: widget.replyText,
                repliedMessage: widget.repliedMessage,
              )
            : null;

        return SizedBox(
          width: w,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.isForwarded) _fwdPlain(isDark),
              if (hasReply)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _buildReplyPreview(isDark, textColor),
                ),
              if (hasMedia) ...[
                _buildAttachment(isDark, mediaUrl),
                if (hasText) const SizedBox(height: 2),
              ],
              if (widget.isDecrypting && !hasMedia)
                const DecryptionShimmer()
              else if (hasText)
                Padding(
                  padding: EdgeInsets.only(
                    left: hasMedia ? 10 : 0,
                    right: hasMedia ? 10 : 0,
                    top: hasMedia ? 4 : 0,
                    bottom: hasMedia ? 6 : 0,
                  ),
                  child: ExpandableBubbleText(
                    message: widget.message,
                    isMe: widget.isMe,
                    isDark: isDark,
                    textColor: textColor,
                    timestamp: _buildTimestampWidget(isDark),
                    timestampWidth: _timestampWidth(),
                    searchQuery: widget.searchQuery,
                    isHighlighted: widget.isHighlighted,
                    fill: hasReply && !hasMedia,
                  ),
                )
              else if (!hasMedia && widget.message.isEmpty)
                _buildTimestampWidget(isDark),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStandaloneContent(
    BuildContext context,
    bool isDark,
    String cleanMsg,
    bool isSticker,
    bool isGif,
    String? mediaUrl,
  ) {
    Widget mainBody;
    if (isSticker) {
      final stickerCode = (mediaUrl != null && mediaUrl.trim().isNotEmpty)
          ? mediaUrl.trim()
          : cleanMsg;
      mainBody = StickerDisplayWidget(stickerCode: stickerCode, size: 130);
    } else if (isGif) {
      final gifWidget = StandaloneGifWidget(
        mediaUrl: mediaUrl,
        message: cleanMsg,
        secretKey: 'chat_key_${widget.chatId}',
        chatId: widget.chatId,
        messageId: widget.id,
        isDark: isDark,
      );
      final statusLower = (widget.status ?? '').toLowerCase().trim();
      final showGifUploadProgress = widget.isMe &&
          widget.id != null &&
          widget.id!.startsWith('local_upload_') &&
          statusLower != 'failed';
      mainBody = showGifUploadProgress
          ? GifUploadOverlay(messageId: widget.id!, child: gifWidget)
          : gifWidget;
    } else {
      mainBody = JumboAnimatedEmoji(emoji: cleanMsg, fontSize: 56.0);
    }

    final sentColor = AppPreferences.getChatBubbleColor(chatId: widget.chatId);
    final textColor =
        widget.isMe ? ChatThemeCatalog.bubbleForegroundColor(sentColor) : (isDark ? Colors.white : Colors.black);

    return _BubbleHighlightContainer(
      highlighted: widget.isHighlighted,
      isDark: isDark,
      padding: const EdgeInsets.symmetric(vertical: 3.0, horizontal: 12.0),
      child: Column(
        crossAxisAlignment:
            widget.isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (widget.senderName != null && widget.senderName!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 3, left: 4, right: 4),
              child: Text(
                widget.senderName!,
                style: const TextStyle(
                  color: AppTheme.primaryColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Align(
            alignment:
                widget.isMe ? Alignment.centerRight : Alignment.centerLeft,
            child: Column(
              crossAxisAlignment: widget.isMe
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.isForwarded) _fwdPlain(isDark),
                if (_hasReply)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: BubbleSurface(
                      color: widget.isMe
                          ? sentColor
                          : AppTheme.receivedBubble(isDark),
                      isOutgoing: widget.isMe,
                      showTail: false,
                      position: BubbleGroupPosition.first,
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * 0.68,
                      ),
                      padding: const EdgeInsets.all(6),
                      child: _buildReplyPreview(isDark, textColor),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: mainBody,
                ),
                const SizedBox(height: 3),
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: _effectiveSingleReactions.isNotEmpty ? 16 : 0,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.black.withValues(alpha: 0.45)
                              : Colors.black.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: _buildTimestampWidget(
                          isDark,
                          overrideTextColor: Colors.white70,
                        ),
                      ),
                    ),
                    if (_effectiveSingleReactions.isNotEmpty)
                      Positioned(
                        bottom: -2,
                        right: widget.isMe ? 4 : null,
                        left: widget.isMe ? null : 4,
                        child: _buildReactionPill(
                          isDark,
                          _effectiveSingleReactions,
                          targetMessage: widget.sourceMessage,
                        ),
                      ),
                  ],
                ),
                if (widget.isMe &&
                    (widget.status ?? '').toLowerCase().trim() == 'failed')
                  _buildFailedStatusBar(context, isDark),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<String> get _effectiveSingleReactions {
    final raw = widget.reactions;
    if (raw == null || raw.isEmpty) return const [];
    return raw
        .map((r) => r.trim())
        .where((r) => r.isNotEmpty)
        .map((r) => r == 'star' ? 'star' : normalizeEmojiText(r))
        .toList();
  }

  List<String> get _effectiveAlbumReactions {
    final out = <String>[];
    void addReaction(String? r) {
      if (r == null) return;
      final clean = r.trim();
      if (clean.isEmpty) return;
      final norm = clean == 'star' ? 'star' : normalizeEmojiText(clean);
      if (!out.contains(norm)) out.add(norm);
    }

    final imgs = widget.groupedImages;
    if (imgs != null) {
      for (final m in imgs) {
        addReaction(m.reaction);
      }
    }
    if (out.isEmpty && widget.reactions != null) {
      for (final r in widget.reactions!) {
        addReaction(r);
      }
    }
    return out;
  }

  Widget _buildReactionPill(
    bool isDark,
    List<String> reactions, {
    ChatMessage? targetMessage,
  }) {
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2C2C2E) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.black.withValues(alpha: 0.08),
          width: 0.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: reactions
            .map(
              (reaction) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: reaction == 'star'
                    ? const Icon(
                        Icons.star_rounded,
                        color: Colors.amber,
                        size: 15,
                      )
                    : Text(
                        reaction == 'star'
                            ? reaction
                            : normalizeEmojiText(reaction),
                        style: const TextStyle(
                          fontSize: 15,
                          height: 1.15,
                          fontFamilyFallback: [
                            'Apple Color Emoji',
                            'Noto Color Emoji',
                            'Segoe UI Emoji',
                          ],
                        ),
                      ),
              ),
            )
            .toList(),
      ),
    );

    if (widget.onShowMessageActions == null ||
        widget.isSelectionMode ||
        targetMessage == null) {
      return pill;
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        final box = context.findRenderObject() as RenderBox?;
        final globalPos = box?.localToGlobal(Offset.zero) ?? Offset.zero;
        final size = box?.size ?? const Size(240, 60);
        widget.onShowMessageActions!(
          targetMessage,
          globalPos,
          size,
          reactionsOnly: true,
        );
      },
      child: pill,
    );
  }

  Widget _wrapSelection(Widget child, bool isDark) {
    if (!widget.isSelectionMode) return child;
    return GestureDetector(
      onTap: widget.onToggleSelect,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2.0, horizontal: 8.0),
        child: Row(
          children: [
            Icon(
              widget.isSelected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: widget.isSelected
                  ? const Color(0xFF007AFF)
                  : (isDark ? Colors.white54 : Colors.black38),
              size: 22,
            ),
            const SizedBox(width: 4),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (!widget.listenTheme) {
      return _buildBubbleBody(context, isDark);
    }
    final chatId = widget.chatId;

    return ListenableBuilder(
      listenable: Listenable.merge([
        AppPreferences.chatBubbleColorNotifier,
        if (chatId != null && chatId.isNotEmpty)
          SharedChatThemes.active.listen(chatId),
      ]),
      builder: (context, _) => _buildBubbleBody(context, isDark),
    );
  }

  Widget _buildBubbleBody(BuildContext context, bool isDark) {
    if (widget.groupedImages != null && widget.groupedImages!.isNotEmpty) {
      final cleanText = widget.message.trim();
      final hasCaption = _hasCaptionText(cleanText);
      final hasReplyQuote = _hasReply;
      final textColor = widget.isMe
          ? Colors.white
          : (isDark ? Colors.white : Colors.black);

      final gridBody = _BubbleHighlightContainer(
        highlighted: widget.isHighlighted,
        isDark: isDark,
        padding: const EdgeInsets.symmetric(vertical: 5.0, horizontal: 12.0),
        child: Column(
          crossAxisAlignment:
              widget.isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (widget.senderName != null && widget.senderName!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 3, left: 4, right: 4),
                child: Text(
                  widget.senderName!,
                  style: const TextStyle(
                    color: AppTheme.primaryColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            Stack(
              clipBehavior: Clip.none,
              children: [
                Padding(
                  padding: EdgeInsets.only(
                    bottom: _effectiveAlbumReactions.isNotEmpty ? 18 : 0,
                  ),
                  child: Align(
                    alignment: widget.isMe
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: AlbumBubble(
                      groupedImages: widget.groupedImages!,
                      chatId: widget.chatId,
                      isMe: widget.isMe,
                      timestamp: widget.timestamp,
                      isRead: widget.isRead,
                      isDelivered: widget.isDelivered,
                      status: widget.status,
                      isEdited: widget.isEdited,
                      isSaved: widget.isSaved,
                      isForwarded: widget.isForwarded,
                      isSelectionMode: widget.isSelectionMode,
                      isSelected: widget.isSelected,
                      onToggleSelect: widget.onToggleSelect,
                      onShowMessageActions: widget.onShowMessageActions,
                      showTail: widget.showTail,
                      position: widget.groupPosition,
                      onReplyToMessage: widget.onReplyToMessage,
                      onForwardMessage: widget.onForwardMessage,
                      onReactMessage: widget.onReactMessage,
                      onToggleStarMessage: widget.onToggleStarMessage,
                      onDeleteMessage: widget.onDeleteMessage,
                      enableHero: widget.enableHero,
                      replyPreview: hasReplyQuote
                          ? _buildReplyPreview(isDark, textColor)
                          : null,
                      caption: hasCaption
                          ? _buildMediaCaption(isDark, textColor)
                          : null,
                    ),
                  ),
                ),
                if (_effectiveAlbumReactions.isNotEmpty)
                  Positioned(
                    bottom: 2,
                    right: widget.isMe ? 9 + BubbleMetrics.tailGutter : null,
                    left: widget.isMe ? null : 9 + BubbleMetrics.tailGutter,
                    child: _buildReactionPill(
                      isDark,
                      _effectiveAlbumReactions,
                      targetMessage: widget.groupedImages!.firstWhere(
                        (m) => m.reaction != null && m.reaction!.isNotEmpty,
                        orElse: () => widget.groupedImages!.first,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      );

      return _wrapSelection(gridBody, isDark);
    }

    if (widget.isDeleted) {
      final sentColor = AppPreferences.getChatBubbleColor(chatId: widget.chatId);
      final bubbleColor = widget.isMe
          ? sentColor.withValues(alpha: 0.8)
          : AppTheme.receivedBubble(isDark);
      final textColor = widget.isMe
          ? ChatThemeCatalog.bubbleForegroundColor(sentColor).withValues(alpha: 0.85)
          : (isDark ? Colors.white70 : Colors.black54);
      const deletedText = 'This message was deleted';

      final deletedBubble = Padding(
        padding: const EdgeInsets.symmetric(vertical: 3.0, horizontal: 12.0),
        child: Align(
          alignment: widget.isMe ? Alignment.centerRight : Alignment.centerLeft,
          child: BubbleSurface(
            color: bubbleColor,
            isOutgoing: widget.isMe,
            showTail: widget.showTail,
            position: widget.groupPosition,
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.76,
            ),
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.block_rounded,
                  size: 16,
                  color: textColor.withValues(alpha: 0.8),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    deletedText,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 15.0,
                      fontStyle: FontStyle.italic,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: _buildTimestampWidget(isDark),
                ),
              ],
            ),
          ),
        ),
      );

      if (widget.isSelectionMode) {
        return _wrapSelection(deletedBubble, isDark);
      }

      return GestureDetector(
        onLongPress: () {
          if (widget.onShowMessageActions != null) {
            final box = context.findRenderObject() as RenderBox?;
            final globalPos = box?.localToGlobal(Offset.zero) ?? Offset.zero;
            final size = box?.size ?? const Size(200, 200);
            final deletedMsg = ChatMessage(
              id: widget.timestamp.millisecondsSinceEpoch.toString(),
              senderId: widget.isMe ? 'user' : 'peer',
              content: deletedText,
              timestamp: widget.timestamp,
              type: 'text',
              isDeleted: true,
            );
            widget.onShowMessageActions!(
              deletedMsg,
              globalPos,
              size,
              reactionsOnly: false,
            );
          }
        },
        child: deletedBubble,
      );
    }

    final cleanType = (widget.type ?? 'text').toLowerCase().trim();
    final cleanMsg = normalizeChatMessageText(widget.message.trim());
    final rawMediaUrl = widget.mediaUrl?.trim();

    final isLocation = cleanType == 'location' ||
        cleanType == 'live_location' ||
        widget.msgType == 'location' ||
        widget.msgType == 'live_location' ||
        cleanMsg.contains('"latitude":') ||
        cleanMsg.contains('"longitude":');

    final isSticker = cleanType == 'sticker' ||
        widget.type == 'sticker' ||
        cleanMsg.startsWith('stk_');

    final isGif = cleanType == 'gif' ||
        cleanType == 'image/gif' ||
        cleanType == 'animation' ||
        (rawMediaUrl != null &&
            (rawMediaUrl.toLowerCase().contains('.gif') ||
                rawMediaUrl.toLowerCase().contains('giphy.com') ||
                rawMediaUrl.toLowerCase().contains('tenor.com')));

    final isTextType = cleanType == 'text' || cleanType == 'text/plain';
    final hasMedia = _hasMediaAttachment;
    final hasReply = _hasReply;

    final singleEmojiCount =
        (isTextType && !hasMedia && !hasReply && !widget.isForwarded)
            ? getEmojiOnlyCount(cleanMsg)
            : 0;
    final isStandaloneSingleEmoji = singleEmojiCount == 1;
    final isStandaloneItem = isSticker || isGif || isStandaloneSingleEmoji;

    if (isStandaloneItem && !widget.isDeleted) {
      final standaloneBody = _buildStandaloneContent(
        context,
        isDark,
        cleanMsg,
        isSticker,
        isGif,
        widget.mediaUrl,
      );
      return _wrapSelection(standaloneBody, isDark);
    }

    final sentColor = AppPreferences.getChatBubbleColor(chatId: widget.chatId);
    final bubbleColor =
        widget.isMe ? sentColor : AppTheme.receivedBubble(isDark);
    final textColor =
        widget.isMe ? ChatThemeCatalog.bubbleForegroundColor(sentColor) : (isDark ? Colors.white : Colors.black);

    final mediaUrl = widget.mediaUrl;
    final parsedContent = ChatLinkParser.parse(cleanMsg);
    final isDocument = hasMedia && !_isImage && !_isVideo && !_isAudio;
    final hasLinkCard = isTextType && !hasMedia && parsedContent.hasLinks;

    final isMediaWithCaption = (_isImage || _isVideo) &&
        mediaUrl != null &&
        mediaUrl.trim().isNotEmpty &&
        (_hasCaptionText(cleanMsg) || hasReply);

    final isBorderlessVisualMedia = (_isImage || _isVideo) &&
        mediaUrl != null &&
        mediaUrl.trim().isNotEmpty &&
        !isMediaWithCaption;

    final screenW = MediaQuery.sizeOf(context).width;
    final maxMediaW = BubbleMetrics.maxMediaWidthOf(context);
    final captionBubbleMaxW = isMediaWithCaption
        ? MediaSizing.of(_aspectRatio, maxMediaW).width +
            BubbleMetrics.mediaInset * 2 +
            BubbleMetrics.tailGutter
        : 0.0;

    final isCall = widget.callStatus != null ||
        widget.callType != null ||
        widget.callId != null ||
        cleanMsg.contains('voice call') ||
        cleanMsg.contains('video call');

    final failedText = widget.isMe &&
        (widget.status ?? '').toLowerCase() == 'failed' &&
        (!hasMedia || _isAudio);

    final EdgeInsets contentPadding = (isLocation || isMediaWithCaption)
        ? const EdgeInsets.all(BubbleMetrics.mediaInset)
        : (isDocument || hasLinkCard)
            ? const EdgeInsets.all(BubbleMetrics.docInset)
            : (_isAudio && hasMedia)
                ? EdgeInsets.zero
                : const EdgeInsets.fromLTRB(14, 9, 14, 9);

    final Widget innerContent = _buildBubbleContent(
      context,
      isDark,
      textColor,
      mediaUrl,
    );

    final Widget bubbleSurfaceOrMedia = isBorderlessVisualMedia
        ? innerContent
        : BubbleSurface(
            color: bubbleColor,
            isOutgoing: widget.isMe,
            showTail: widget.showTail,
            position: widget.groupPosition,
            constraints: BoxConstraints(
              maxWidth: isMediaWithCaption
                  ? captionBubbleMaxW
                  : (isCall
                      ? (screenW * 0.82).clamp(260.0, 320.0)
                      : screenW * 0.74),
            ),
            padding: contentPadding,
            child: innerContent,
          );

    final verticalSpacing = widget.groupPosition.isLast ? 4.0 : 1.5;

    final bubbleBody = _BubbleHighlightContainer(
      highlighted: widget.isHighlighted,
      isDark: isDark,
      padding: EdgeInsets.symmetric(
        vertical: verticalSpacing,
        horizontal: 12.0,
      ),
      child: Column(
        crossAxisAlignment:
            widget.isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (widget.senderName != null && widget.senderName!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 3, left: 4, right: 4),
              child: Text(
                widget.senderName!,
                style: const TextStyle(
                  color: AppTheme.primaryColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Stack(
            clipBehavior: Clip.none,
            children: [
              Padding(
                padding: EdgeInsets.only(
                  bottom: _effectiveSingleReactions.isNotEmpty ? 18 : 0,
                ),
                child: Align(
                  alignment: widget.isMe
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (widget.isMe &&
                          mediaUrl != null &&
                          mediaUrl.trim().isNotEmpty)
                        _buildQuickForwardButton(isDark),
                      Flexible(
                        fit: FlexFit.loose,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: failedText ? widget.onFailedTap : null,
                          child: bubbleSurfaceOrMedia,
                        ),
                      ),
                      if (!widget.isMe &&
                          mediaUrl != null &&
                          mediaUrl.trim().isNotEmpty)
                        _buildQuickForwardButton(isDark),
                    ],
                  ),
                ),
              ),
              if (_effectiveSingleReactions.isNotEmpty)
                Positioned(
                  bottom: 2,
                  right: widget.isMe ? 9 + BubbleMetrics.tailGutter : null,
                  left: widget.isMe ? null : 9 + BubbleMetrics.tailGutter,
                  child: _buildReactionPill(
                    isDark,
                    _effectiveSingleReactions,
                    targetMessage: widget.sourceMessage,
                  ),
                ),
            ],
          ),
          if (failedText)
            _buildFailedStatusBar(context, isDark)
          else if (widget.isMe && widget.showDeliveryStatus)
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 6),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  _getDeliveryStatusText(),
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF8E8E93),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return _wrapSelection(bubbleBody, isDark);
  }
}

/// Highlights a message row on search/reply jumps while allocating ZERO
/// AnimationControllers or Tickers for ordinary non-highlighted rows.
class _BubbleHighlightContainer extends StatefulWidget {
  final bool highlighted;
  final bool isDark;
  final EdgeInsetsGeometry padding;
  final Widget child;

  const _BubbleHighlightContainer({
    required this.highlighted,
    required this.isDark,
    required this.padding,
    required this.child,
  });

  @override
  State<_BubbleHighlightContainer> createState() =>
      _BubbleHighlightContainerState();
}

class _BubbleHighlightContainerState extends State<_BubbleHighlightContainer>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  Color get _highlightColor => widget.isDark
      ? const Color(0xFFFFD60A).withValues(alpha: 0.20)
      : const Color(0xFFFF9500).withValues(alpha: 0.16);

  @override
  void initState() {
    super.initState();
    if (widget.highlighted) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 250),
        value: 1.0,
      );
    }
  }

  @override
  void didUpdateWidget(covariant _BubbleHighlightContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.highlighted != widget.highlighted) {
      final c = _controller ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 250),
        value: oldWidget.highlighted ? 1.0 : 0.0,
      );
      if (widget.highlighted) {
        c.forward();
      } else {
        c.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    if (c == null) {
      return Padding(
        padding: widget.padding,
        child: widget.child,
      );
    }
    return AnimatedBuilder(
      animation: c,
      child: Padding(padding: widget.padding, child: widget.child),
      builder: (context, child) {
        final alpha = c.value;
        if (alpha <= 0.001) return child!;
        return ColoredBox(
          color: _highlightColor.withValues(alpha: _highlightColor.a * alpha),
          child: child,
        );
      },
    );
  }
}
