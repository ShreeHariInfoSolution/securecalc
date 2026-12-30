import 'dart:io';

import 'package:flutter/material.dart';

import '../bubble_metrics.dart';
import '../media/media_controller.dart';
import 'file_type_visuals.dart';

class DocumentCard extends StatefulWidget {
  final String fileName;
  final double width;
  final bool isMe;
  final bool isDark;
  final String? sizeText;
  final String? thumbPath;
  final int? pages;
  final MediaController? controller;
  final bool transferring;
  final bool needsDownload;
  final double? progress;
  final VoidCallback? onTap;
  final VoidCallback? onCancel;
  final Widget? timestampWidget;

  const DocumentCard({
    super.key,
    required this.fileName,
    required this.width,
    required this.isMe,
    required this.isDark,
    this.sizeText,
    this.thumbPath,
    this.pages,
    this.controller,
    this.transferring = false,
    this.needsDownload = false,
    this.progress,
    this.onTap,
    this.onCancel,
    this.timestampWidget,
  });

  @override
  State<DocumentCard> createState() => _DocumentCardState();
}

class _DocumentCardState extends State<DocumentCard> {
  bool _hasThumb = false;

  @override
  void initState() {
    super.initState();
    _checkThumb();
  }

  @override
  void didUpdateWidget(covariant DocumentCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.thumbPath != widget.thumbPath ||
        oldWidget.fileName != widget.fileName) {
      _checkThumb();
    }
  }

  void _checkThumb() {
    final ext = fileExtension(widget.fileName);
    final p = widget.thumbPath;
    _hasThumb = ext == 'pdf' &&
        p != null &&
        p.isNotEmpty &&
        File(p).existsSync();
  }

  @override
  Widget build(BuildContext context) {
    final ctl = widget.controller;
    if (ctl == null) {
      return _buildCard(
        context,
        transferring: widget.transferring,
        needsDownload: widget.needsDownload,
        progress: widget.progress,
      );
    }

    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final downloading = ctl.phase == MediaPhase.downloading;
        final needsDl = !ctl.isReady && !downloading && !widget.transferring;
        return _buildCard(
          context,
          transferring: widget.transferring || downloading,
          needsDownload: widget.transferring ? false : needsDl,
          progress: widget.transferring ? widget.progress : ctl.progress,
        );
      },
    );
  }

  Widget _buildCard(
    BuildContext context, {
    required bool transferring,
    required bool needsDownload,
    required double? progress,
  }) {
    final ext = fileExtension(widget.fileName);
    final isPdf = ext == 'pdf';
    final fg = (widget.isMe || widget.isDark)
        ? Colors.white
        : const Color(0xFF111B21);
    final bg = widget.isMe
        ? Colors.black.withValues(alpha: .22)
        : (widget.isDark
            ? Colors.white.withValues(alpha: .09)
            : Colors.black.withValues(alpha: .06));

    final pageStr = widget.pages != null && widget.pages! > 0
        ? (widget.pages == 1 ? '1 page' : '${widget.pages} pages')
        : null;

    final metaParts = <String>[
      ?pageStr,
      if (widget.sizeText != null && widget.sizeText!.isNotEmpty)
        widget.sizeText!,
      if (ext.isNotEmpty) ext.toUpperCase(),
    ];
    final meta = metaParts.join(' • ');

    final Widget leading = transferring
        ? SizedBox(
            width: 42,
            height: 42,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: (progress ?? 0) > 0 ? progress : null,
                  strokeWidth: 2.5,
                  color: fg,
                ),
                if (widget.onCancel != null)
                  GestureDetector(
                    onTap: widget.onCancel,
                    child: Icon(Icons.close_rounded, size: 18, color: fg),
                  ),
              ],
            ),
          )
        : needsDownload
            ? Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: fg.withValues(alpha: .16),
                ),
                child: Icon(Icons.arrow_downward_rounded, size: 22, color: fg),
              )
            : FileTypeBadge(ext: ext, size: 44);

    return GestureDetector(
      onTap: transferring ? null : widget.onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(BubbleMetrics.docInnerRadius),
        child: Container(
          width: widget.width,
          color: bg,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isPdf)
                Container(
                  height: 200,
                  width: double.infinity,
                  color: widget.isDark
                      ? const Color(0xFF1A262C)
                      : const Color(0xFFECEFF1),
                  child: _hasThumb
                      ? Image.file(
                          File(widget.thumbPath!),
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                          cacheWidth: 800,
                          errorBuilder: (_, _, _) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted && _hasThumb) {
                                setState(() => _hasThumb = false);
                              }
                            });
                            return _buildPdfPlaceholder(fg);
                          },
                        )
                      : _buildPdfPlaceholder(fg),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        leading,
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.fileName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: fg,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  height: 1.25,
                                ),
                              ),
                              if (meta.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    meta,
                                    style: TextStyle(
                                      color: fg.withValues(alpha: .65),
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (widget.timestampWidget != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: widget.timestampWidget!,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPdfPlaceholder(Color fg) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.picture_as_pdf_rounded,
            size: 44,
            color: const Color(0xFFD7263D).withValues(alpha: 0.8),
          ),
          const SizedBox(height: 6),
          Text(
            'PDF Document',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: fg.withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}
