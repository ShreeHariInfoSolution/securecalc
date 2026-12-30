import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../../domain/entities/chat_message.dart';
import '../../../../domain/services/attachment_upload_service.dart';
import '../media/media_controller.dart';

class StandaloneGifWidget extends StatefulWidget {
  final String? mediaUrl;
  final String message;
  final String secretKey;
  final bool isDark;
  final String? chatId;
  final String? messageId;

  const StandaloneGifWidget({
    super.key,
    required this.mediaUrl,
    required this.message,
    required this.secretKey,
    required this.isDark,
    this.chatId,
    this.messageId,
  });

  @override
  State<StandaloneGifWidget> createState() => _StandaloneGifWidgetState();
}

class _StandaloneGifWidgetState extends State<StandaloneGifWidget>
    with AutomaticKeepAliveClientMixin<StandaloneGifWidget> {
  MediaController? _controller;

  @override
  bool get wantKeepAlive => false;

  String get _targetUrl =>
      (widget.mediaUrl != null && widget.mediaUrl!.trim().isNotEmpty)
          ? widget.mediaUrl!.trim()
          : widget.message.trim();

  String get _resolvedChatId {
    if (widget.chatId != null && widget.chatId!.isNotEmpty) {
      return widget.chatId!;
    }
    const prefix = 'chat_key_';
    return widget.secretKey.startsWith(prefix)
        ? widget.secretKey.substring(prefix.length)
        : '';
  }

  bool get _isDirectHttp =>
      _targetUrl.startsWith('http://') || _targetUrl.startsWith('https://');

  @override
  void initState() {
    super.initState();
    _initController();
  }

  @override
  void didUpdateWidget(covariant StandaloneGifWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaUrl != widget.mediaUrl ||
        oldWidget.message != widget.message ||
        oldWidget.secretKey != widget.secretKey ||
        oldWidget.messageId != widget.messageId) {
      _controller?.dispose();
      _controller = null;
      _initController();
    }
  }

  void _initController() {
    final target = _targetUrl;
    if (target.isEmpty) return;
    final msg = ChatMessage(
      id: widget.messageId ?? 'gif_${target.hashCode}',
      senderId: 'user',
      content: widget.message,
      timestamp: DateTime.now(),
      type: 'image/gif',
      mediaUrl: target,
    );
    final ctl = MediaController(msg, _resolvedChatId);
    _controller = ctl;
    ctl.resolve(allowAutoDownload: !_isDirectHttp);
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final screenSize = MediaQuery.sizeOf(context);
    final targetUrl = _targetUrl;
    final ctl = _controller;

    if (ctl == null) return _buildErrorCard();

    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        if (ctl.isReady && ctl.path != null) {
          return Container(
            constraints: BoxConstraints(
              maxWidth: screenSize.width * 0.70,
              maxHeight: 280,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              color: widget.isDark
                  ? const Color(0xFF1C1C1E)
                  : const Color(0xFFE5E5EA),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: widget.isDark ? 0.35 : 0.12,
                  ),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Builder(
              builder: (_) {
                final gifPath = ctl.path!;
                return Image.file(
                  File(gifPath),
                  key: ValueKey('gif_$gifPath#${ctl.fileVersion}'),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      ctl.invalidateLocalFile(
                        expectedPath: gifPath,
                        deleteFromDisk: true,
                      );
                    });
                    return _buildErrorCard();
                  },
                );
              },
            ),
          );
        }

        if (ctl.isDownloading) {
          return Container(
            width: 220,
            height: 160,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              color: widget.isDark
                  ? const Color(0xFF2C2C2E)
                  : const Color(0xFFE5E5EA),
            ),
            child: const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Color(0xFF007AFF),
                    ),
                  ),
                  SizedBox(height: 10),
                  Text(
                    'Downloading GIF…',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.white70,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        if (_isDirectHttp) {
          return Container(
            constraints: BoxConstraints(
              maxWidth: screenSize.width * 0.70,
              maxHeight: 280,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              color: widget.isDark
                  ? const Color(0xFF1C1C1E)
                  : const Color(0xFFE5E5EA),
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.network(
              targetUrl,
              fit: BoxFit.cover,
              loadingBuilder: (context, child, progress) {
                if (progress == null) return child;
                return SizedBox(
                  width: 220,
                  height: 160,
                  child: Center(
                    child: CircularProgressIndicator(
                      value: progress.expectedTotalBytes != null
                          ? progress.cumulativeBytesLoaded /
                              progress.expectedTotalBytes!
                          : null,
                      strokeWidth: 2.5,
                      color: const Color(0xFF007AFF),
                    ),
                  ),
                );
              },
              errorBuilder: (_, _, _) => _buildDownloadCard(ctl),
            ),
          );
        }

        return _buildDownloadCard(ctl);
      },
    );
  }

  Widget _buildDownloadCard(MediaController ctl) {
    return GestureDetector(
      onTap: () => ctl.download(),
      child: Container(
        width: 220,
        height: 160,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: widget.isDark
              ? const Color(0xFF2C2C2E)
              : const Color(0xFFE5E5EA),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: const BoxDecoration(
                color: Color(0xFF007AFF),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                CupertinoIcons.arrow_down,
                color: Colors.white,
                size: 22,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              ctl.phase == MediaPhase.failed ||
                      ctl.phase == MediaPhase.decryptFailed
                  ? 'Tap to Retry GIF'
                  : 'Tap to Download GIF',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorCard() {
    return Container(
      width: 220,
      height: 160,
      color: widget.isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA),
      child: const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.gif_rounded, size: 42, color: Colors.white54),
            SizedBox(height: 4),
            Text(
              'GIF unavailable',
              style: TextStyle(color: Colors.white54, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class GifUploadOverlay extends StatelessWidget {
  final String messageId;
  final Widget child;

  const GifUploadOverlay({
    super.key,
    required this.messageId,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        child,
        Positioned.fill(
          child: ValueListenableBuilder<UploadProgress>(
            valueListenable:
                AttachmentUploadService.instance.getProgressNotifier(messageId),
            builder: (_, p, _) {
              if (p.isCompleted || p.isFailed) {
                return const SizedBox.shrink();
              }
              return Container(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(18),
                ),
                alignment: Alignment.center,
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    value: p.progress > 0 ? p.progress : null,
                    strokeWidth: 2.5,
                    color: Colors.white,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
