import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';

import '../../domain/entities/chat_message.dart';
import '../../domain/services/attachment_cache_service.dart';
import '../../domain/services/e2e_crypto_service.dart';
import '../../domain/services/server_api_service.dart';
import '../../domain/services/server_chat_manager.dart';
import 'app_video_player.dart';
import 'smooth_viewer_image.dart';

bool _isGalleryVideo(ChatMessage m) {
  return m.type.toLowerCase().contains('video') ||
      ['mp4', 'mov', 'avi', 'mkv', 'webm', 'm4v'].any(
        (ext) =>
            (m.mediaUrl ?? '').toLowerCase().contains('.$ext') ||
            (m.fileName ?? '').toLowerCase().endsWith('.$ext'),
      ) ||
      m.previewText.contains('Video');
}

class _GalleryMediaCache {
  static final Map<String, Future<String?>> _inFlight = {};

  static String? localSync(ChatMessage msg) {
    final rawUrl = msg.mediaUrl;
    if (rawUrl == null || rawUrl.isEmpty) return null;
    final cachedSync =
        AttachmentCacheService.instance.resolveLocalPathSync(rawUrl);
    if (cachedSync != null && File(cachedSync).existsSync()) {
      return cachedSync;
    }
    if (!rawUrl.startsWith('http://') && !rawUrl.startsWith('https://')) {
      if (File(rawUrl).existsSync()) return rawUrl;
    }
    return null;
  }

  static Future<String?> resolve(ChatMessage msg) {
    final syncPath = localSync(msg);
    if (syncPath != null) return Future.value(syncPath);
    final rawUrl = msg.mediaUrl;
    if (rawUrl == null || rawUrl.isEmpty) return Future.value(null);
    final key = '${msg.id}|$rawUrl';
    return _inFlight[key] ??= _fetch(msg).whenComplete(() => _inFlight.remove(key));
  }

  static void invalidate(ChatMessage msg, {String? deleteCachedPath}) {
    final rawUrl = msg.mediaUrl ?? '';
    _inFlight.remove('${msg.id}|$rawUrl');
    if (deleteCachedPath != null && deleteCachedPath != rawUrl) {
      try {
        final f = File(deleteCachedPath);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  static Future<String?> _fetch(ChatMessage msg) async {
    final rawUrl = msg.mediaUrl;
    if (rawUrl == null || rawUrl.isEmpty) return null;

    final cached = await AttachmentCacheService.instance.resolveLocalPath(rawUrl);
    if (cached != null && File(cached).existsSync()) return cached;

    try {
      final networkUrl = resolveAvatarUrl(rawUrl);
      if (networkUrl == null) return null;
      final headers = ServerApiService.instance.authToken != null
          ? {'Authorization': 'Bearer ${ServerApiService.instance.authToken}'}
          : <String, String>{};
      final response = await http
          .get(Uri.parse(networkUrl), headers: headers)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final rawBytes = response.bodyBytes;
        var fileBytes = rawBytes;
        try {
          final activeChatId = ServerChatManager.instance.activeChatId;
          if (activeChatId != null && activeChatId.isNotEmpty) {
            fileBytes = E2eCryptoService.instance.decryptFileBytes(
              rawBytes,
              'chat_key_$activeChatId',
            );
          }
        } catch (_) {
          fileBytes = rawBytes;
        }

        final dir = await getApplicationDocumentsDirectory();
        final attDir = Directory(
          '${dir.path}${Platform.pathSeparator}chat_attachments',
        );
        if (!attDir.existsSync()) {
          await attDir.create(recursive: true);
        }
        final mediaKey = rawUrl
            .split('/')
            .last
            .split('\\')
            .last
            .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        final safeName = msg.fileName?.isNotEmpty == true
            ? msg.fileName!.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
            : 'img_${msg.id}_${DateTime.now().millisecondsSinceEpoch}.jpg';
        final file = File(
          '${attDir.path}${Platform.pathSeparator}${mediaKey}_$safeName',
        );
        await file.writeAsBytes(fileBytes, flush: true);

        AttachmentCacheService.instance.updateCache(rawUrl, file.path);
        return file.path;
      }
    } catch (e) {
      debugPrint('[FULLSCREEN GALLERY DOWNLOAD ERROR] $e');
    }
    return null;
  }
}

class PhotoGalleryViewer extends StatefulWidget {
  final List<ChatMessage> photos;
  final int initialIndex;
  final ValueChanged<ChatMessage>? onReply;

  const PhotoGalleryViewer({
    super.key,
    required this.photos,
    this.initialIndex = 0,
    this.onReply,
  });

  static void open(
    BuildContext context, {
    required List<ChatMessage> photos,
    int initialIndex = 0,
    ValueChanged<ChatMessage>? onReply,
  }) {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black.withValues(alpha: 0.94),
        pageBuilder: (context, animation, secondaryAnimation) =>
            PhotoGalleryViewer(
          photos: photos,
          initialIndex: initialIndex,
          onReply: onReply,
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  @override
  State<PhotoGalleryViewer> createState() => _PhotoGalleryViewerState();
}

class _PhotoGalleryViewerState extends State<PhotoGalleryViewer>
    with SingleTickerProviderStateMixin {
  static const int _keepRadius = 3;
  static const int _prefetchRadius = 2;

  late PageController _pageController;
  late int _currentIndex;
  late Set<String> _uniqueHeroIds;
  bool _showControls = true;
  bool _isSharing = false;
  bool _isZoomed = false;
  bool _depsReady = false;
  double _dragOffset = 0.0;
  double _snapFrom = 0.0;

  final ViewerImagePinPool _pinPool = ViewerImagePinPool();

  late final AnimationController _snapController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..addListener(() {
      setState(() {
        _dragOffset = _snapFrom *
            (1.0 - Curves.easeOutCubic.transform(_snapController.value));
      });
    });

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    _snapController.stop();
    setState(() {
      _dragOffset += details.delta.dy;
    });
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_dragOffset.abs() > 90 ||
        (details.primaryVelocity != null &&
            details.primaryVelocity!.abs() > 300)) {
      HapticFeedback.lightImpact();
      Navigator.of(context).pop();
    } else {
      _snapFrom = _dragOffset;
      _snapController.forward(from: 0);
    }
  }

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.photos.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.photos.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
    _rebuildUniqueHeroIds();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_depsReady && widget.photos.isNotEmpty) {
      _depsReady = true;
      _warmWindow(_currentIndex);
    }
  }

  @override
  void didUpdateWidget(covariant PhotoGalleryViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photos != widget.photos) {
      _rebuildUniqueHeroIds();
      if (widget.photos.isNotEmpty) {
        _currentIndex = _currentIndex.clamp(0, widget.photos.length - 1);
        _warmWindow(_currentIndex);
      }
    }
  }

  void _rebuildUniqueHeroIds() {
    final counts = <String, int>{};
    for (final p in widget.photos) {
      if (p.id.isNotEmpty) {
        counts[p.id] = (counts[p.id] ?? 0) + 1;
      }
    }
    _uniqueHeroIds = {
      for (final e in counts.entries)
        if (e.value == 1) e.key,
    };
  }

  @override
  void dispose() {
    _snapController.dispose();
    _pageController.dispose();
    _pinPool.dispose();
    super.dispose();
  }

  void _warmWindow(int center) {
    if (!mounted || widget.photos.isEmpty) return;
    final config = createLocalImageConfiguration(context);
    final wantedPaths = <String>{};

    const offsets = [0, 1, -1, 2, -2, 3, -3];
    for (final off in offsets) {
      final idx = center + off;
      if (idx < 0 || idx >= widget.photos.length) continue;
      final item = widget.photos[idx];
      if (_isGalleryVideo(item)) continue;

      final syncPath = _GalleryMediaCache.localSync(item);
      if (syncPath != null) {
        wantedPaths.add(syncPath);
        _pinPool.pinPath(syncPath, config, isMounted: () => mounted);
      } else if (off.abs() <= _prefetchRadius) {
        _GalleryMediaCache.resolve(item).then((resolved) {
          if (!mounted || resolved == null) return;
          if ((idx - _currentIndex).abs() > _keepRadius) return;
          _pinPool.pinPath(
            resolved,
            createLocalImageConfiguration(context),
            isMounted: () => mounted,
          );
        });
      }
    }

    _pinPool.pruneExcept(wantedPaths);
  }

  Future<void> _shareCurrentPhoto() async {
    if (_isSharing || widget.photos.isEmpty) return;
    setState(() => _isSharing = true);
    HapticFeedback.mediumImpact();

    try {
      final currentMsg = widget.photos[_currentIndex];
      final filePath = await _GalleryMediaCache.resolve(currentMsg);

      if (filePath != null && File(filePath).existsSync()) {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(filePath)],
            text: currentMsg.content.isNotEmpty ? currentMsg.content : null,
          ),
        );
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not prepare photo for sharing.'),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('[SHARE ERROR] $e');
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  String _formatTimestamp(DateTime time) {
    final hour24 = time.hour;
    final hour = hour24 > 12 ? hour24 - 12 : (hour24 == 0 ? 12 : hour24);
    final min = time.minute.toString().padLeft(2, '0');
    final period = hour24 >= 12 ? 'PM' : 'AM';
    return '${time.day}/${time.month}/${time.year} $hour:$min $period';
  }

  bool _canReply(ChatMessage m) =>
      widget.onReply != null && int.tryParse(m.id) != null;

  String? _captionOf(ChatMessage m) {
    final c = m.content.trim();
    const generic = {
      'photo',
      'video',
      'sent a photo',
      'sent a video',
      '[attachment]',
      'gif',
    };
    if (c.isEmpty || generic.contains(c.toLowerCase())) return null;
    if (c.toLowerCase() == (m.fileName ?? '').toLowerCase()) return null;
    return c;
  }

  void _replyToCurrent() {
    final msg = widget.photos[_currentIndex];
    HapticFeedback.selectionClick();
    final cb = widget.onReply;
    Navigator.of(context).pop();
    WidgetsBinding.instance.addPostFrameCallback((_) => cb?.call(msg));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.photos.isEmpty) return const SizedBox();

    final double bgOpacity = (1.0 - (_dragOffset.abs() / 350.0)).clamp(
      0.2,
      1.0,
    );

    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: bgOpacity),
      body: SafeArea(
        child: GestureDetector(
          onTap: () => setState(() => _showControls = !_showControls),
          onVerticalDragUpdate: _isZoomed ? null : _onVerticalDragUpdate,
          onVerticalDragEnd: _isZoomed ? null : _onVerticalDragEnd,
          child: Transform.translate(
            offset: Offset(0, _dragOffset),
            child: Stack(
              children: [
                // PageView Gallery
                PageView.builder(
                  controller: _pageController,
                  physics: _isZoomed
                      ? const NeverScrollableScrollPhysics()
                      : const BouncingScrollPhysics(),
                  allowImplicitScrolling: true,
                  scrollCacheExtent: const ScrollCacheExtent.viewport(2.0),
                  itemCount: widget.photos.length,
                  onPageChanged: (index) {
                    if (index == _currentIndex) return;
                    setState(() {
                      _currentIndex = index;
                      _isZoomed = false;
                    });
                    _warmWindow(index);
                  },
                  itemBuilder: (context, index) {
                    final photo = widget.photos[index];
                    return _GalleryPhotoItem(
                      key: ValueKey('gallery_${photo.id}_${photo.mediaUrl}_$index'),
                      photoMessage: photo,
                      allowHero:
                          photo.id.isNotEmpty && _uniqueHeroIds.contains(photo.id),
                      pinPool: _pinPool,
                      onLongPress: _shareCurrentPhoto,
                      onZoomChanged: (zoomed) {
                        if (zoomed != _isZoomed) {
                          setState(() => _isZoomed = zoomed);
                        }
                      },
                    );
                  },
                ),

                // Top Header Bar
                if (_showControls)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.black87, Colors.transparent],
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          // Close button
                          GestureDetector(
                            onTap: () => Navigator.of(context).pop(),
                            child: Container(
                              width: 38,
                              height: 38,
                              decoration: const BoxDecoration(
                                color: Colors.white24,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.close_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                            ),
                          ),

                          // Counter index
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '${_currentIndex + 1} of ${widget.photos.length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                _formatTimestamp(
                                  widget.photos[_currentIndex].timestamp,
                                ),
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),

                          // Share button
                          GestureDetector(
                            onTap: _shareCurrentPhoto,
                            child: Container(
                              width: 38,
                              height: 38,
                              decoration: const BoxDecoration(
                                color: Colors.white24,
                                shape: BoxShape.circle,
                              ),
                              child: _isSharing
                                  ? const Padding(
                                      padding: EdgeInsets.all(9.0),
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        valueColor: AlwaysStoppedAnimation(
                                          Colors.white,
                                        ),
                                      ),
                                    )
                                  : const Icon(
                                      CupertinoIcons.share,
                                      color: Colors.white,
                                      size: 18,
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                if (_showControls)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(16, 28, 16, 14),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Colors.black87, Colors.transparent],
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_captionOf(widget.photos[_currentIndex]) != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Text(
                                _captionOf(widget.photos[_currentIndex])!,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                          if (_canReply(widget.photos[_currentIndex]))
                            GestureDetector(
                              onTap: _replyToCurrent,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white24,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      CupertinoIcons.reply,
                                      color: Colors.white,
                                      size: 18,
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'Reply',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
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

class _GalleryPhotoItem extends StatefulWidget {
  final ChatMessage photoMessage;
  final bool allowHero;
  final ViewerImagePinPool pinPool;
  final VoidCallback onLongPress;
  final ValueChanged<bool> onZoomChanged;

  const _GalleryPhotoItem({
    super.key,
    required this.photoMessage,
    required this.allowHero,
    required this.pinPool,
    required this.onLongPress,
    required this.onZoomChanged,
  });

  @override
  State<_GalleryPhotoItem> createState() => _GalleryPhotoItemState();
}

class _GalleryPhotoItemState extends State<_GalleryPhotoItem> {
  String? _resolvedPath;
  bool _isLoading = false;
  bool _downloadFailed = false;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    final rawUrl = widget.photoMessage.mediaUrl;
    if (rawUrl == null || rawUrl.isEmpty) {
      _downloadFailed = true;
      return;
    }

    final syncPath = _GalleryMediaCache.localSync(widget.photoMessage);
    if (syncPath != null) {
      _resolvedPath = syncPath;
    } else {
      _isLoading = true;
      _resolveRemotePhoto();
    }
  }

  @override
  void didUpdateWidget(covariant _GalleryPhotoItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photoMessage.id != widget.photoMessage.id ||
        oldWidget.photoMessage.mediaUrl != widget.photoMessage.mediaUrl) {
      final syncPath = _GalleryMediaCache.localSync(widget.photoMessage);
      if (syncPath != null) {
        setState(() {
          _resolvedPath = syncPath;
          _isLoading = false;
          _downloadFailed = false;
        });
      } else {
        _resolveRemotePhoto(
          keepExistingPath:
              oldWidget.photoMessage.id == widget.photoMessage.id &&
                  _resolvedPath != null,
        );
      }
    }
  }

  Future<void> _resolveRemotePhoto({
    bool force = false,
    bool keepExistingPath = false,
  }) async {
    final gen = ++_loadGen;
    if (force) {
      final oldPath = _resolvedPath;
      if (oldPath != null) {
        widget.pinPool.evictPath(oldPath);
      }
      _GalleryMediaCache.invalidate(
        widget.photoMessage,
        deleteCachedPath: oldPath,
      );
      if (mounted) {
        setState(() {
          _resolvedPath = null;
          _isLoading = true;
          _downloadFailed = false;
        });
      }
    } else if (!keepExistingPath && !_isLoading) {
      setState(() => _isLoading = true);
    }

    final resolved = await _GalleryMediaCache.resolve(widget.photoMessage);
    if (!mounted || gen != _loadGen) return;

    setState(() {
      _resolvedPath = resolved;
      _isLoading = false;
      _downloadFailed = resolved == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final path = _resolvedPath;
    if (path != null && _isGalleryVideo(widget.photoMessage)) {
      return GestureDetector(
        onTap: () {
          AppVideoPlayerModal.open(
            context,
            mediaUrl: path,
            title: widget.photoMessage.fileName ?? 'Video',
          );
        },
        onLongPress: widget.onLongPress,
        child: Center(
          child: VideoThumbnailCard(
            mediaUrl: path,
            width: double.infinity,
            height: 320,
            showDefaultOverlay: true,
          ),
        ),
      );
    }

    return SmoothZoomImage(
      itemId: widget.photoMessage.id,
      localPath: path,
      isResolvingPath: _isLoading,
      pathFailed: _downloadFailed,
      maxScale: 4.0,
      heroTag: widget.allowHero ? 'media_${widget.photoMessage.id}' : null,
      onZoomChanged: widget.onZoomChanged,
      onLongPress: widget.onLongPress,
      onRetry: () => _resolveRemotePhoto(force: true),
      errorMessage: 'Failed to load photo',
      retryLabel: 'Retry Download',
    );
  }
}
