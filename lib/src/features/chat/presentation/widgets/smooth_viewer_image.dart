import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const int kViewerDecodeMaxDim = 2048;

/// Builds a deterministic [ImageProvider] bounded to [kViewerDecodeMaxDim]
/// using [ResizeImagePolicy.fit] so non-square photos keep their exact aspect
/// ratio and animated GIFs keep all frames intact.
ImageProvider<Object> buildViewerImageProvider(String path) {
  final base = FileImage(File(path));
  if (path.toLowerCase().endsWith('.gif')) {
    return base;
  }
  return ResizeImage(
    base,
    width: kViewerDecodeMaxDim,
    height: kViewerDecodeMaxDim,
    policy: ResizeImagePolicy.fit,
  );
}

/// Pins decoded [ImageStreamCompleterHandle]s for a sliding window of pages so
/// sliding to next or previous images stays synchronous with zero re-decode.
class ViewerImagePinPool {
  final Map<String, ImageStreamCompleterHandle> _handles = {};
  final Set<String> _warming = {};

  void pinPath(
    String path,
    ImageConfiguration config, {
    required bool Function() isMounted,
  }) {
    if (!isMounted() ||
        _handles.containsKey(path) ||
        _warming.contains(path)) {
      return;
    }
    _warming.add(path);
    final stream = buildViewerImageProvider(path).resolve(config);

    ImageStreamListener? listener;
    var finished = false;
    listener = ImageStreamListener(
      (ImageInfo info, bool syncCall) {
        finished = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => info.dispose());
        _warming.remove(path);
        if (isMounted()) {
          final completer = stream.completer;
          if (completer != null && !_handles.containsKey(path)) {
            _handles[path] = completer.keepAlive();
          }
        }
        if (!syncCall && listener != null) {
          stream.removeListener(listener);
        }
      },
      onError: (_, _) {
        finished = true;
        _warming.remove(path);
        _handles.remove(path)?.dispose();
        if (listener != null) {
          stream.removeListener(listener);
        }
      },
    );
    stream.addListener(listener);
    if (finished) {
      stream.removeListener(listener);
    }
  }

  void pruneExcept(Set<String> keepPaths) {
    final stale = _handles.keys.where((k) => !keepPaths.contains(k)).toList();
    for (final k in stale) {
      _handles.remove(k)?.dispose();
    }
  }

  void evictPath(String path) {
    _warming.remove(path);
    _handles.remove(path)?.dispose();
    PaintingBinding.instance.imageCache.evict(buildViewerImageProvider(path));
  }

  void dispose() {
    for (final handle in _handles.values) {
      handle.dispose();
    }
    _handles.clear();
    _warming.clear();
  }
}

/// Renders a local image file directly via [ImageStream] + [RawImage] so
/// [ScrollAwareImageProvider] never defers decoding during swipes and
/// already-warmed images appear synchronously on the first frame.
class SmoothZoomImage extends StatefulWidget {
  final String itemId;
  final String? localPath;
  final bool isResolvingPath;
  final bool pathFailed;
  final double maxScale;
  final String? heroTag;
  final ValueChanged<bool> onZoomChanged;
  final VoidCallback? onLongPress;
  final VoidCallback onRetry;
  final String errorMessage;
  final String retryLabel;

  const SmoothZoomImage({
    super.key,
    required this.itemId,
    required this.localPath,
    required this.isResolvingPath,
    this.pathFailed = false,
    this.maxScale = 5.0,
    this.heroTag,
    required this.onZoomChanged,
    this.onLongPress,
    required this.onRetry,
    this.errorMessage = 'Could not load photo',
    this.retryLabel = 'Retry',
  });

  @override
  State<SmoothZoomImage> createState() => _SmoothZoomImageState();
}

class _SmoothZoomImageState extends State<SmoothZoomImage>
    with TickerProviderStateMixin {
  final TransformationController _tc = TransformationController();
  late final AnimationController _zoomAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  late final AnimationController _fadeAnim = AnimationController(
    vsync: this,
    value: 1.0,
    duration: const Duration(milliseconds: 120),
  );
  Animation<Matrix4>? _mat;
  Offset _tapAt = Offset.zero;
  bool _zoom = false;

  ImageStream? _stream;
  ImageStreamListener? _streamListener;
  ImageProvider<Object>? _activeProvider;
  ImageInfo? _imageInfo;
  bool _decodeFailed = false;
  bool _showSpinner = false;
  bool _hadEmptyFrame = false;
  bool _inBuildLifecycle = false;
  Timer? _spinnerTimer;

  @override
  void initState() {
    super.initState();
    _zoomAnim.addListener(() {
      if (_mat != null) {
        _tc.value = _mat!.value;
        _checkZoom();
      }
    });
    if (widget.localPath == null && widget.isResolvingPath) {
      _scheduleSpinner();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inBuildLifecycle = true;
    final p = widget.localPath;
    if (p != null) {
      _subscribeToPath(p);
    }
    _inBuildLifecycle = false;
  }

  @override
  void didUpdateWidget(covariant SmoothZoomImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final idChanged = oldWidget.itemId != widget.itemId;
    final pathChanged = oldWidget.localPath != widget.localPath;

    if (idChanged) {
      _tc.value = Matrix4.identity();
      _zoom = false;
      _unsubscribe();
      _replaceImage(null);
      _decodeFailed = false;
      _hadEmptyFrame = false;
      _fadeAnim.value = 1.0;
    }

    final p = widget.localPath;
    if (p != null && (idChanged || pathChanged)) {
      _decodeFailed = false;
      _spinnerTimer?.cancel();
      _showSpinner = false;
      _inBuildLifecycle = true;
      _subscribeToPath(p);
      _inBuildLifecycle = false;
    } else if (p == null && widget.isResolvingPath && _imageInfo == null) {
      if (idChanged || !oldWidget.isResolvingPath) {
        _scheduleSpinner();
      }
    } else if (widget.pathFailed) {
      _spinnerTimer?.cancel();
      _showSpinner = false;
    }
  }

  void _scheduleSpinner() {
    _spinnerTimer?.cancel();
    _showSpinner = false;
    _spinnerTimer = Timer(const Duration(milliseconds: 140), () {
      if (mounted &&
          _imageInfo == null &&
          !widget.pathFailed &&
          !_decodeFailed &&
          (widget.isResolvingPath || widget.localPath != null)) {
        setState(() => _showSpinner = true);
      }
    });
  }

  void _subscribeToPath(String path) {
    final provider = buildViewerImageProvider(path);
    if (provider == _activeProvider && _stream != null) return;
    _activeProvider = provider;
    final newStream = provider.resolve(createLocalImageConfiguration(context));
    if (_stream?.key == newStream.key) return;
    _unsubscribe();
    _stream = newStream;
    _streamListener = ImageStreamListener(
      _onImageFrame,
      onError: _onImageError,
    );
    _stream!.addListener(_streamListener!);
  }

  void _onImageFrame(ImageInfo info, bool synchronousCall) {
    final wasEmpty = _imageInfo == null && _hadEmptyFrame;
    _replaceImage(info);
    _decodeFailed = false;
    _spinnerTimer?.cancel();
    _showSpinner = false;
    if (wasEmpty && !synchronousCall) {
      _fadeAnim.forward(from: 0.0);
    } else {
      _fadeAnim.value = 1.0;
    }
    if (!_inBuildLifecycle && mounted) {
      setState(() {});
    }
  }

  void _onImageError(Object error, StackTrace? stack) {
    final p = _activeProvider;
    if (p != null) {
      PaintingBinding.instance.imageCache.evict(p);
    }
    _spinnerTimer?.cancel();
    _showSpinner = false;
    _decodeFailed = true;
    if (!_inBuildLifecycle && mounted) {
      setState(() {});
    }
  }

  void _replaceImage(ImageInfo? next) {
    final old = _imageInfo;
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    _imageInfo = next;
  }

  void _unsubscribe() {
    final s = _stream;
    final l = _streamListener;
    if (s != null && l != null) {
      s.completer?.addEphemeralErrorListener((_, _) {});
      s.removeListener(l);
    }
    _stream = null;
    _streamListener = null;
  }

  @override
  void dispose() {
    _spinnerTimer?.cancel();
    _unsubscribe();
    _replaceImage(null);
    _fadeAnim.dispose();
    _zoomAnim.dispose();
    _tc.dispose();
    super.dispose();
  }

  void _checkZoom() {
    final z = _tc.value.getMaxScaleOnAxis() > 1.03;
    if (z != _zoom) {
      _zoom = z;
      widget.onZoomChanged(z);
    }
  }

  void _doubleTap() {
    HapticFeedback.selectionClick();
    final begin = _tc.value;
    final zoomed = begin.getMaxScaleOnAxis() > 1.03;
    const s = 2.5;
    final end = zoomed
        ? Matrix4.identity()
        : (Matrix4.translationValues(-_tapAt.dx * (s - 1), -_tapAt.dy * (s - 1), 0)
          ..multiply(Matrix4.diagonal3Values(s, s, 1)));
    _mat = Matrix4Tween(begin: begin, end: end)
        .animate(CurvedAnimation(parent: _zoomAnim, curve: Curves.easeOutCubic));
    _zoomAnim.forward(from: 0);
  }

  void _handleRetry() {
    final p = _activeProvider;
    if (p != null) {
      PaintingBinding.instance.imageCache.evict(p);
    }
    _activeProvider = null;
    _unsubscribe();
    _replaceImage(null);
    _decodeFailed = false;
    _hadEmptyFrame = false;
    _fadeAnim.value = 1.0;
    _scheduleSpinner();
    widget.onRetry();
  }

  @override
  Widget build(BuildContext context) {
    final info = _imageInfo;
    if (info != null && !_decodeFailed) {
      Widget visual = FadeTransition(
        opacity: _fadeAnim,
        child: RawImage(
          image: info.image,
          scale: info.scale,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
        ),
      );
      if (widget.heroTag != null && widget.heroTag!.isNotEmpty) {
        visual = Hero(tag: widget.heroTag!, child: visual);
      }

      return GestureDetector(
        onDoubleTapDown: (d) => _tapAt = d.localPosition,
        onDoubleTap: _doubleTap,
        onLongPress: widget.onLongPress,
        child: InteractiveViewer(
          transformationController: _tc,
          panEnabled: _zoom,
          minScale: 1.0,
          maxScale: widget.maxScale,
          onInteractionUpdate: (_) => _checkZoom(),
          onInteractionEnd: (_) => _checkZoom(),
          child: Center(child: visual),
        ),
      );
    }

    if (_decodeFailed || widget.pathFailed || (!widget.isResolvingPath && widget.localPath == null)) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.broken_image_rounded,
              size: 48,
              color: Colors.white38,
            ),
            const SizedBox(height: 10),
            Text(
              widget.errorMessage,
              style: const TextStyle(color: Colors.white70, fontSize: 14),
            ),
            const SizedBox(height: 10),
            CupertinoButton(
              color: Colors.white24,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              borderRadius: BorderRadius.circular(20),
              onPressed: _handleRetry,
              child: Text(
                widget.retryLabel,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    _hadEmptyFrame = true;
    if (_showSpinner) {
      return const Center(
        child: CupertinoActivityIndicator(color: Colors.white, radius: 14),
      );
    }
    return const SizedBox.expand();
  }
}
