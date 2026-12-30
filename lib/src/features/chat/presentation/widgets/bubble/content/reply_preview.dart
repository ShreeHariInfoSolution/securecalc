import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../../../core/theme/app_theme.dart';
import '../../../../domain/entities/chat_message.dart';
import '../../../../domain/services/attachment_cache_service.dart';
import '../../../../domain/services/server_api_service.dart';
import '../../sticker_picker_panel.dart';

double measureReplyBubbleWidth({
  required double maxW,
  required double fontScale,
  required String message,
  required double timestampWidth,
  String? replySender,
  String? replyText,
  ChatMessage? repliedMessage,
}) {
  double measure(
    String s,
    TextStyle st, {
    int lines = 1,
    required double w,
  }) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: st),
      textDirection: TextDirection.ltr,
      maxLines: lines,
      textWidthBasis: TextWidthBasis.longestLine,
    )..layout(maxWidth: w);
    return tp.width;
  }

  final hasThumb = repliedMessage?.hasMedia == true;
  final chrome = 9.0 * 2 + 3 + (hasThumb ? 38 : 0);
  final inner = (maxW - chrome).clamp(40.0, maxW);
  final senderW = measure(
    (replySender != null && replySender.isNotEmpty)
        ? replySender
        : 'Replied message',
    const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
    w: inner,
  );
  final quoteW = measure(
    (replyText != null && replyText.isNotEmpty)
        ? replyText
        : 'Tap to view original message',
    const TextStyle(fontSize: 12),
    lines: 2,
    w: inner,
  );
  final replyW = math.max(senderW, quoteW) + chrome;

  final tp = TextPainter(
    text: TextSpan(
      text: normalizeChatMessageText(message),
      style: TextStyle(fontSize: 17.0 * fontScale, height: 1.22),
    ),
    textDirection: TextDirection.ltr,
    textWidthBasis: TextWidthBasis.longestLine,
  )..layout(maxWidth: maxW);
  final lines = tp.computeLineMetrics();
  final lastW = lines.isEmpty ? 0.0 : lines.last.width;
  final textW = math.max(tp.width, lastW + timestampWidth);

  return math.max(replyW, textW).clamp(110.0, maxW).toDouble();
}

class BubbleReplyPreview extends StatelessWidget {
  final bool isMe;
  final bool isDark;
  final Color textColor;
  final int? replyToId;
  final String? replySender;
  final String? replyText;
  final ChatMessage? repliedMessage;
  final ValueChanged<int>? onTapReply;
  final Future<ChatMessage?> Function(int replyToId)? onResolveReplyTarget;

  const BubbleReplyPreview({
    super.key,
    required this.isMe,
    required this.isDark,
    required this.textColor,
    this.replyToId,
    this.replySender,
    this.replyText,
    this.repliedMessage,
    this.onTapReply,
    this.onResolveReplyTarget,
  });

  @override
  Widget build(BuildContext context) {
    final hasThumb = repliedMessage?.hasMedia == true;
    // A reply may quote a message outside the loaded window; resolve it lazily
    // and show a subtle placeholder (never the stale "not available") while
    // its thumbnail is being fetched.
    final canResolveThumb = !hasThumb &&
        replyToId != null &&
        onResolveReplyTarget != null;
    final rawSender = replySender?.trim();
    final resolvedSender =
        (rawSender != null && rawSender.isNotEmpty) ? rawSender : 'Replied message';
    final rawText = replyText?.trim();
    final hasKnownText = rawText != null && rawText.isNotEmpty;
    final resolvedText =
        hasKnownText ? rawText : 'Tap to view original message';

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (onTapReply != null && replyToId != null) {
          onTapReply!(replyToId!);
        }
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(9, 6, 9, 6),
        decoration: BoxDecoration(
          color: isMe
              ? Colors.black.withValues(alpha: 0.14)
              : (isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.05)),
          borderRadius: BorderRadius.circular(9),
          border: Border(
            left: BorderSide(
              color: isMe
                  ? Colors.white.withValues(alpha: 0.88)
                  : AppTheme.primaryColor,
              width: 3,
            ),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    resolvedSender,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isMe ? Colors.white : AppTheme.primaryColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    resolvedText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textColor.withValues(alpha: hasKnownText ? 0.82 : 0.65),
                      fontSize: 12,
                      fontStyle: hasKnownText ? FontStyle.normal : FontStyle.italic,
                    ),
                  ),
                ],
              ),
            ),
            if (hasThumb) ...[
              const SizedBox(width: 6),
              _ReplyMediaThumbnail(
                message: repliedMessage!,
                isMe: isMe,
              ),
            ] else if (canResolveThumb) ...[
              const SizedBox(width: 6),
              _ReplyResolvingThumb(
                replyToId: replyToId!,
                resolve: onResolveReplyTarget!,
                isMe: isMe,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReplyMediaThumbnail extends StatelessWidget {
  final ChatMessage message;
  final bool isMe;

  const _ReplyMediaThumbnail({
    required this.message,
    required this.isMe,
  });

  String _resolveRemoteMediaUrl(String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    final cleanPath = path.contains('uploads/')
        ? 'uploads/${path.split('uploads/').last}'
        : (path.contains('files/')
            ? 'files/${path.split('files/').last}'
            : path);
    final normalized = cleanPath.replaceFirst(RegExp(r'^/+'), '');
    final apiBase = ServerApiService.baseUrl.replaceFirst(RegExp(r'/+$'), '');
    final filePath = normalized.startsWith('api/files/')
        ? normalized.substring('api/files/'.length)
        : normalized.startsWith('files/')
            ? normalized.substring('files/'.length)
            : normalized.startsWith('calculatorchat/')
                ? normalized.substring('calculatorchat/'.length)
                : normalized;
    final encodedPath = filePath.split('/').map(Uri.encodeComponent).join('/');
    return '$apiBase/files/$encodedPath';
  }

  @override
  Widget build(BuildContext context) {
    if (!message.hasMedia) return const SizedBox.shrink();

    final url = message.mediaUrl;
    final type = message.type.toLowerCase();

    final isImage = type.contains('image') ||
        type == 'photo' ||
        (url != null &&
            ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic'].any(
              (ext) => url.toLowerCase().split('?').first.endsWith('.$ext'),
            ));

    final isVideo = type.contains('video') ||
        (url != null &&
            ['mp4', 'mov', 'avi', 'mkv'].any(
              (ext) => url.toLowerCase().split('?').first.endsWith('.$ext'),
            ));

    final isAudio = type.contains('audio') ||
        type.contains('voice') ||
        (url != null &&
            ['m4a', 'mp3', 'wav', 'aac'].any(
              (ext) => url.toLowerCase().split('?').first.endsWith('.$ext'),
            ));

    if (isImage && url != null && url.isNotEmpty) {
      final cachedSync =
          AttachmentCacheService.instance.resolveLocalPathSync(url);
      if (cachedSync != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Image.file(
            File(cachedSync),
            width: 32,
            height: 32,
            cacheWidth: 96,
            cacheHeight: 96,
            fit: BoxFit.cover,
          ),
        );
      }

      return FutureBuilder<String?>(
        future: AttachmentCacheService.instance.resolveLocalPath(url),
        builder: (context, snapshot) {
          final localPath = snapshot.data;
          if (localPath != null && localPath.isNotEmpty) {
            return ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.file(
                File(localPath),
                width: 32,
                height: 32,
                cacheWidth: 96,
                cacheHeight: 96,
                fit: BoxFit.cover,
              ),
            );
          }
          final resolved = _resolveRemoteMediaUrl(url);
          return ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.network(
              resolved,
              width: 32,
              height: 32,
              cacheWidth: 96,
              cacheHeight: 96,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.low,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: AppTheme.primaryColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(
                  Icons.photo_rounded,
                  size: 16,
                  color: AppTheme.primaryColor,
                ),
              ),
            ),
          );
        },
      );
    }

    if (isVideo) return _badge(Icons.play_circle_fill_rounded);
    if (isAudio) return _badge(Icons.mic_rounded);
    return _badge(Icons.insert_drive_file_rounded);
  }

  Widget _badge(IconData icon) => Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Icon(
          icon,
          size: 18,
          color: isMe ? Colors.white : AppTheme.primaryColor,
        ),
      );
}

/// Resolves a quoted (replied-to) message that wasn't in the loaded chat window
/// so reply thumbnails for old images render their preview instead of a stale
/// "not available". Shows a subtle placeholder while the fetch is in flight.
class _ReplyResolvingThumb extends StatefulWidget {
  final int replyToId;
  final Future<ChatMessage?> Function(int replyToId) resolve;
  final bool isMe;

  const _ReplyResolvingThumb({
    required this.replyToId,
    required this.resolve,
    required this.isMe,
  });

  @override
  State<_ReplyResolvingThumb> createState() => _ReplyResolvingThumbState();
}

class _ReplyResolvingThumbState extends State<_ReplyResolvingThumb> {
  ChatMessage? _resolved;
  bool _done = false;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant _ReplyResolvingThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.replyToId != widget.replyToId) {
      _resolved = null;
      _done = false;
      _resolve();
    }
  }

  Future<void> _resolve() async {
    final gen = ++_gen;
    final target = await widget.resolve(widget.replyToId);
    if (!mounted || gen != _gen) return;
    setState(() {
      _resolved = target;
      _done = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final target = _resolved;
    if (target != null) {
      return _ReplyMediaThumbnail(message: target, isMe: widget.isMe);
    }
    if (_done) {
      return const SizedBox.shrink();
    }
    // Soft placeholder while the quoted message is being fetched.
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: widget.isMe
            ? Colors.white.withValues(alpha: 0.22)
            : AppTheme.primaryColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: const Center(
        child: SizedBox(
          width: 12,
          height: 12,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(
              AppTheme.primaryColor,
            ),
          ),
        ),
      ),
    );
  }
}
