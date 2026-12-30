import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/config/app_preferences.dart';
import '../widgets/ios_camera_preview.dart';

class AppCameraPage extends StatefulWidget {
  const AppCameraPage({super.key});

  @override
  State<AppCameraPage> createState() => _AppCameraPageState();
}

enum CameraMode { video, photo }

enum ZoomMode { continuous, lensSwap, none }

class _AppCameraPageState extends State<AppCameraPage>
    with WidgetsBindingObserver {
  static const MethodChannel _cameraInfoChannel =
      MethodChannel('com.shis.securecalc/camera_info');

  static const Color _iosYellow = Color(0xFFFFCC00);
  static const Color _iosRed = Color(0xFFFF3B30);

  CameraDescription? _mainCamera;
  CameraDescription? _ultraWideCamera;
  CameraDescription? _frontCamera;
  CameraDescription? _pausedCameraDescription;

  bool _isUsingFrontCamera = false;
  bool _isUsingUltraWide = false;

  CameraController? _controller;
  int _setupGeneration = 0;
  bool _isInitializing = true;
  bool _isCapturing = false;
  bool _isRecording = false;
  CameraMode _mode = CameraMode.photo;
  FlashMode _flashMode = FlashMode.off;

  PhotoFrame _photoFrame = PhotoFrame.full;
  PhotoFrame _videoFrame = PhotoFrame.full;
  double? _recordingAspectRatio;
  bool _isProcessingVideo = false;
  bool _hasFlash = true;
  List<double> _switchOverZoomFactors = const [];
  Size? _actualTextureSize;
  String? _actualTextureCameraId;
  /// True only for the front TrueDepth/"wide selfie" sensor (e.g. iPhone 17
  /// Pro Max) whose AVCaptureVideoDataOutput buffer arrives in a rotated/
  /// wide orientation. All other sensors (incl. iPhone 11, rear cams) keep the
  /// default upright orientation and are left completely untouched.
  bool _isWideSelfieFront = false;

  // Zoom state
  ZoomMode _zoomMode = ZoomMode.none;
  double _minZoom = 1.0;
  double _maxZoom = 1.0;
  double _mainMinZoom = 1.0;
  double _displayedZoom = 1.0;
  double _baseZoom = 1.0;
  double _latestPinchDisplayZoom = 1.0;
  bool _isPinching = false;

  // Throttling / Single Zoom Entry Point
  bool _zoomInFlight = false;
  double? _pendingZoom;

  // iOS Curved Zoom Wheel
  bool _showZoomSlider = false;
  Timer? _zoomSliderHideTimer;
  double _sliderDragStartZoom = 1.0;
  double _sliderDragStartX = 0.0;
  double _lastHapticStop = 1.0;

  // Focus & Exposure
  Offset? _focusUiPoint; // normalized 0..1 within viewfinder
  bool _showFocusReticle = false;
  Timer? _focusHideTimer;
  double _minExposureOffset = 0.0;
  double _maxExposureOffset = 0.0;
  double _exposureOffset = 0.0;

  // UI feedback animations
  bool _showCaptureFlash = false;
  bool _shutterPressed = false;
  double _flipIconTurns = 0.0;

  Timer? _recordingTimer;
  int _recordingSeconds = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isIOS) {
      _cameraInfoChannel.setMethodCallHandler(_handleCameraInfoCall);
    }
    unawaited(SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]));
    _initCamera();
  }

  Future<dynamic> _handleCameraInfoCall(MethodCall call) async {
    if (call.method != 'onPreviewGeometry') return null;
    final raw = call.arguments;
    if (raw is! Map) return null;
    final uniqueId = raw['uniqueId'] as String?;
    final w = (raw['width'] as num?)?.toDouble() ?? 0.0;
    final h = (raw['height'] as num?)?.toDouble() ?? 0.0;
    if (uniqueId == null || w <= 0 || h <= 0) return null;
    if (_actualTextureCameraId != uniqueId) {
      return null;
    }
    final nextSize = Size(w, h);
    if (!mounted) return null;
    if (_actualTextureSize != nextSize || _actualTextureCameraId != uniqueId) {
      setState(() {
        _actualTextureCameraId = uniqueId;
        _actualTextureSize = nextSize;
      });
    }
    return null;
  }

  Future<void> _initCamera() async {
    try {
      final allCameras = await availableCameras();
      if (allCameras.isEmpty) {
        if (mounted) setState(() => _isInitializing = false);
        return;
      }

      for (final c in allCameras) {
        String typeStr = 'unknown';
        try {
          typeStr = (c as dynamic).lensType?.toString() ?? 'n/a';
        } catch (_) {}
        debugPrint(
          '[CAM DIAGNOSTIC] CAM ${c.name} dir=${c.lensDirection} type=$typeStr',
        );
      }

      _frontCamera = null;
      _mainCamera = null;
      _ultraWideCamera = null;

      final List<CameraDescription> backCameras = [];

      for (final cam in allCameras) {
        if (cam.lensDirection == CameraLensDirection.front) {
          _frontCamera ??= cam;
        } else if (cam.lensDirection == CameraLensDirection.back) {
          backCameras.add(cam);
        }
      }

      for (final cam in backCameras) {
        final nameLower = cam.name.toLowerCase();
        String typeStr = '';
        try {
          typeStr = (cam as dynamic).lensType?.toString().toLowerCase() ?? '';
        } catch (_) {}

        final bool isUltra = typeStr.contains('ultra') ||
            nameLower.contains('ultrawide') ||
            nameLower.contains('ultra wide') ||
            nameLower.contains('ultra_wide');

        if (isUltra && _ultraWideCamera == null) {
          _ultraWideCamera = cam;
        } else {
          _mainCamera ??= cam;
        }
      }

      if (_mainCamera == null && backCameras.isNotEmpty) {
        _mainCamera = backCameras.first;
      }
      if (_mainCamera == _ultraWideCamera) {
        _ultraWideCamera = null;
      }

      _frontCamera ??= allCameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => allCameras.first,
      );

      final initialCam = _isUsingFrontCamera
          ? _frontCamera!
          : (_isUsingUltraWide && _ultraWideCamera != null
              ? _ultraWideCamera!
              : (_mainCamera ?? allCameras.first));

      await _setupController(initialCam);
    } catch (e) {
      debugPrint('[APP CAMERA ERROR] $e');
      if (mounted) setState(() => _isInitializing = false);
    }
  }

  Future<void> _fetchNativeCameraDetails(
    CameraDescription camera,
  ) async {
    bool isWideSelfie = false;
    bool hasSquareFormats = false;
    bool hasFlash = !_isUsingFrontCamera;
    double fov = 0.0;
    List<double> switchOvers = const [];

    if (Platform.isIOS) {
      try {
        final raw = await _cameraInfoChannel.invokeMethod<dynamic>(
          'getCameraDetails',
          <String, dynamic>{'uniqueId': camera.name},
        );
        if (raw is Map) {
          final map = Map<String, dynamic>.from(raw);
          if (map['found'] != true) throw StateError('Unknown camera');
          isWideSelfie = map['isWideSelfieSensor'] == true;
          hasSquareFormats = map['hasSquareSensorFormats'] == true;
          hasFlash = map['hasFlash'] as bool? ?? !_isUsingFrontCamera;
          fov = (map['videoFieldOfView'] as num?)?.toDouble() ?? 0.0;
          final rawFactors = map['switchOverZoomFactors'];
          if (rawFactors is List) {
            switchOvers = rawFactors
                .whereType<num>()
                .map((e) => e.toDouble())
                .toList();
          }
          final bw = (map['bufferWidth'] as num?)?.toDouble() ?? 0.0;
          final bh = (map['bufferHeight'] as num?)?.toDouble() ?? 0.0;
          if (bw > 0 && bh > 0 && mounted) {
            final nextSize = Size(bw, bh);
            if (_actualTextureSize != nextSize ||
                _actualTextureCameraId != camera.name) {
              setState(() {
                _actualTextureCameraId = camera.name;
                _actualTextureSize = nextSize;
              });
            }
          }
          debugPrint(
            '[CAM DETAILS] machine=${map['machine']} pos=${map['position']} '
            'type=${map['deviceType']} active=${map['activeWidth']}x${map['activeHeight']} '
            'buffer=${bw.toInt()}x${bh.toInt()} horizonAngle=${map['horizonRotationAngle']} '
            'appliedAngle=${map['appliedVideoRotationAngle']} '
            'fov=$fov squareFormats=$hasSquareFormats wideSelfie=$isWideSelfie '
            'zoom=[${map['minZoomFactor']}..${map['maxZoomFactor']}] '
            'switchOvers=$switchOvers hasFlash=$hasFlash',
          );
        }
      } catch (e) {
        debugPrint('[CAM DETAILS ERROR] $e');
      }
    }

    _hasFlash = hasFlash;
    _switchOverZoomFactors = switchOvers;
  }

  Future<void> _setupController(CameraDescription camera) async {
    final int gen = ++_setupGeneration;
    if (mounted) {
      setState(() {
        _isInitializing = true;
        _showFocusReticle = false;
        _actualTextureSize = null;
        _actualTextureCameraId = camera.name;
      });
    } else {
      _actualTextureSize = null;
      _actualTextureCameraId = camera.name;
    }

    final old = _controller;
    _controller = null;
    old?.removeListener(_onControllerUpdate);
    await old?.dispose();

    final controller = CameraController(
      camera,
      ResolutionPreset.veryHigh,
      enableAudio: true,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );

    try {
      await controller.initialize();
      if (!mounted || gen != _setupGeneration) {
        await controller.dispose();
        return;
      }

      try {
        await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      } catch (e) {
        debugPrint('[LOCK CAPTURE ORIENTATION ERROR] $e');
      }

      await _fetchNativeCameraDetails(camera);
      if (!mounted || gen != _setupGeneration) {
        await controller.dispose();
        return;
      }

      if (_hasFlash) {
        try {
          await controller.setFlashMode(_flashMode);
        } catch (e) {
          debugPrint('[INITIAL FLASH ERROR] $e');
        }
      } else {
        _flashMode = FlashMode.off;
        try {
          await controller.setFlashMode(FlashMode.off);
        } catch (_) {}
      }

      _minZoom = await controller.getMinZoomLevel();
      _maxZoom = await controller.getMaxZoomLevel();

      try {
        _minExposureOffset = await controller.getMinExposureOffset();
        _maxExposureOffset = await controller.getMaxExposureOffset();
        _exposureOffset = 0.0;
      } catch (_) {
        _minExposureOffset = 0.0;
        _maxExposureOffset = 0.0;
        _exposureOffset = 0.0;
      }

      debugPrint(
        '[ZOOM DIAGNOSTIC] min=$_minZoom max=$_maxZoom camera=${camera.name}',
      );

      if (camera == _mainCamera ||
          (!_isUsingFrontCamera && !_isUsingUltraWide)) {
        _mainMinZoom = _minZoom;
      }

      _detectZoomMode();

      double targetControllerZoom = 1.0;
      if (_zoomMode == ZoomMode.lensSwap && _isUsingUltraWide) {
        targetControllerZoom =
            (_displayedZoom / 0.5).clamp(_minZoom, _maxZoom);
      } else {
        targetControllerZoom = _displayedZoom.clamp(_minZoom, _maxZoom);
      }

      try {
        await controller.setZoomLevel(targetControllerZoom);
        if (_zoomMode != ZoomMode.lensSwap || !_isUsingUltraWide) {
          _displayedZoom = targetControllerZoom;
        }
      } catch (e) {
        debugPrint('[INITIAL ZOOM ERROR] $e');
      }

      if (!mounted || gen != _setupGeneration) {
        await controller.dispose();
        return;
      }

      controller.addListener(_onControllerUpdate);
      _controller = controller;
    } catch (e) {
      debugPrint('[CAMERA SETUP ERROR] $e');
    } finally {
      if (mounted && gen == _setupGeneration) {
        setState(() => _isInitializing = false);
      }
    }
  }

  void _detectZoomMode() {
    if (_isUsingFrontCamera) {
      _zoomMode =
          (_maxZoom > _minZoom + 0.05) ? ZoomMode.continuous : ZoomMode.none;
    } else if (_mainMinZoom < 1.0) {
      _zoomMode = ZoomMode.continuous;
    } else if (_ultraWideCamera != null) {
      _zoomMode = ZoomMode.lensSwap;
    } else {
      _zoomMode =
          (_maxZoom > _minZoom + 0.05) ? ZoomMode.continuous : ZoomMode.none;
    }
    debugPrint(
      '[ZOOM MODE] Mode: $_zoomMode (front=$_isUsingFrontCamera, '
      'mainMinZoom=$_mainMinZoom, ultraWide=${_ultraWideCamera?.name})',
    );
  }

  double get _effectiveMinZoom {
    if (_isUsingFrontCamera) {
      return _minZoom;
    }
    if (_zoomMode == ZoomMode.lensSwap && _ultraWideCamera != null) {
      return 0.5;
    }
    return _minZoom;
  }

  double get _effectiveMaxZoom {
    final minZ = _effectiveMinZoom;
    final rawMax = (_zoomMode == ZoomMode.lensSwap && _isUsingUltraWide)
        ? math.max(_maxZoom, 5.0)
        : _maxZoom;
    return rawMax.clamp(minZ, 12.0);
  }

  Future<void> _requestZoom(double display) async {
    _pendingZoom = display;
    if (_zoomInFlight) return;
    _zoomInFlight = true;
    while (_pendingZoom != null) {
      final d = _pendingZoom!;
      _pendingZoom = null;
      await _applyDisplayedZoom(d);
    }
    _zoomInFlight = false;
  }

  Future<void> _applyDisplayedZoom(double display) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    switch (_zoomMode) {
      case ZoomMode.continuous:
        final targetZoom = display.clamp(_minZoom, _effectiveMaxZoom);
        try {
          await controller.setZoomLevel(targetZoom);
          if (mounted) {
            setState(() {
              _displayedZoom = targetZoom;
            });
          }
        } catch (e) {
          debugPrint('[ZOOM ERROR] $e');
        }
        break;

      case ZoomMode.lensSwap:
        final bool preventSwap = _isRecording || _isPinching;

        if (preventSwap) {
          if (_isUsingUltraWide) {
            final targetZoom = display.clamp(0.5, 1.0);
            final controllerZoom =
                (targetZoom / 0.5).clamp(_minZoom, _maxZoom);
            try {
              await controller.setZoomLevel(controllerZoom);
              if (mounted) {
                setState(() {
                  _displayedZoom = targetZoom;
                });
              }
            } catch (e) {
              debugPrint('[ZOOM ERROR] $e');
            }
          } else {
            final targetZoom = display.clamp(1.0, _effectiveMaxZoom);
            final controllerZoom = targetZoom.clamp(_minZoom, _maxZoom);
            try {
              await controller.setZoomLevel(controllerZoom);
              if (mounted) {
                setState(() {
                  _displayedZoom = targetZoom;
                });
              }
            } catch (e) {
              debugPrint('[ZOOM ERROR] $e');
            }
          }
          return;
        }

        if (!_isUsingUltraWide && display < 0.98 && _ultraWideCamera != null) {
          _isUsingUltraWide = true;
          _displayedZoom = display.clamp(0.5, 1.0);
          await _setupController(_ultraWideCamera!);
        } else if (_isUsingUltraWide && display >= 1.0 && _mainCamera != null) {
          _isUsingUltraWide = false;
          _displayedZoom = display.clamp(1.0, _effectiveMaxZoom);
          await _setupController(_mainCamera!);
        } else {
          if (_isUsingUltraWide) {
            final targetZoom = display.clamp(0.5, 1.0);
            final controllerZoom =
                (targetZoom / 0.5).clamp(_minZoom, _maxZoom);
            try {
              await controller.setZoomLevel(controllerZoom);
              if (mounted) {
                setState(() {
                  _displayedZoom = targetZoom;
                });
              }
            } catch (e) {
              debugPrint('[ZOOM ERROR] $e');
            }
          } else {
            final targetZoom = display.clamp(1.0, _effectiveMaxZoom);
            final controllerZoom = targetZoom.clamp(_minZoom, _maxZoom);
            try {
              await controller.setZoomLevel(controllerZoom);
              if (mounted) {
                setState(() {
                  _displayedZoom = targetZoom;
                });
              }
            } catch (e) {
              debugPrint('[ZOOM ERROR] $e');
            }
          }
        }
        break;

      case ZoomMode.none:
        final targetZoom = display.clamp(_minZoom, _maxZoom);
        try {
          await controller.setZoomLevel(targetZoom);
          if (mounted) {
            setState(() {
              _displayedZoom = targetZoom;
            });
          }
        } catch (e) {
          debugPrint('[ZOOM ERROR] $e');
        }
        break;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (Platform.isAndroid && AppPreferences.isPickerActive) {
        if ((state == AppLifecycleState.paused ||
                state == AppLifecycleState.hidden) &&
            controller != null &&
            controller.value.isInitialized) {
          _pausedCameraDescription ??= controller.description;
          _controller = null;
          controller.removeListener(_onControllerUpdate);
          controller.dispose();
        }
        return;
      }
      AppPreferences.isPickerActive = false;
      if (controller != null && controller.value.isInitialized) {
        _controller = null;
        controller.removeListener(_onControllerUpdate);
        controller.dispose();
      }
      if (mounted) Navigator.of(context).maybePop();
      return;
    }

    if (state == AppLifecycleState.resumed) {
      if (controller == null || !controller.value.isInitialized) {
        if (Platform.isAndroid) {
          final pausedCam = _pausedCameraDescription;
          if (pausedCam != null) {
            _pausedCameraDescription = null;
            _setupController(pausedCam);
          }
        }
        return;
      }
      _pausedCameraDescription = null;
      _setupController(controller.description);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Platform.isIOS) {
      _cameraInfoChannel.setMethodCallHandler(null);
    }
    AppPreferences.isPickerActive = false;
    _recordingTimer?.cancel();
    _zoomSliderHideTimer?.cancel();
    _focusHideTimer?.cancel();
    _controller?.removeListener(_onControllerUpdate);
    _controller?.dispose();
    unawaited(SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]));
    super.dispose();
  }

  Future<void> _toggleCamera() async {
    if (_isInitializing || _isCapturing || _isRecording) return;
    if (_frontCamera == null || _mainCamera == null) return;
    HapticFeedback.lightImpact();

    setState(() {
      _flipIconTurns += 0.5;
      _showZoomSlider = false;
    });

    _isUsingFrontCamera = !_isUsingFrontCamera;
    _isUsingUltraWide = false;
    _displayedZoom = 1.0;

    final nextCam = _isUsingFrontCamera ? _frontCamera! : _mainCamera!;
    await _setupController(nextCam);
  }

  Future<void> _toggleFlash() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || !_hasFlash) {
      return;
    }
    HapticFeedback.selectionClick();
    FlashMode nextMode;
    switch (_flashMode) {
      case FlashMode.off:
        nextMode = FlashMode.auto;
        break;
      case FlashMode.auto:
        nextMode = FlashMode.always;
        break;
      default:
        nextMode = FlashMode.off;
        break;
    }
    try {
      await controller.setFlashMode(nextMode);
      if (mounted) setState(() => _flashMode = nextMode);
    } catch (e) {
      debugPrint('[FLASH MODE ERROR] $e');
    }
  }

  List<double> get _availableZoomPresets {
    final minZ = _effectiveMinZoom;
    final maxZ = _effectiveMaxZoom;

    if (_zoomMode == ZoomMode.none && maxZ <= minZ + 0.05) {
      return [1.0];
    }

    final Set<double> set = {};
    if (minZ < 0.92 && !(_zoomMode == ZoomMode.lensSwap && _isRecording)) {
      set.add(double.parse(minZ.toStringAsFixed(1)));
    }
    set.add(1.0);

    for (final factor in _switchOverZoomFactors) {
      final rounded = double.parse(factor.toStringAsFixed(1));
      if (rounded >= minZ && rounded <= maxZ) {
        set.add(rounded);
      }
    }

    for (final candidate in [2.0, 3.0, 5.0]) {
      if (candidate <= maxZ + 0.01 &&
          (candidate != 5.0 || maxZ >= 6.0 || _switchOverZoomFactors.contains(5.0))) {
        set.add(candidate);
      }
    }

    final sorted = set.toList()..sort();
    // Keep at most 4 presets on compact pill bar like iOS Camera
    if (sorted.length > 4) {
      return sorted.take(4).toList();
    }
    return sorted;
  }

  Future<void> _pickFromGallery() async {
    final trackPicker = Platform.isAndroid;
    if (trackPicker) {
      AppPreferences.isPickerActive = true;
    }
    try {
      final picker = ImagePicker();
      final List<XFile> files =
          await picker.pickMultipleMedia(imageQuality: 90);
      if (files.isNotEmpty && mounted) {
        Navigator.pop(context, File(files.first.path));
      }
    } catch (e) {
      debugPrint('[GALLERY PICK ERROR] $e');
    } finally {
      if (trackPicker) {
        AppPreferences.isPickerActive = false;
      }
    }
  }

  Future<File> _finalizeCapturedPhoto(File imageFile, double aspectRatio) async {
    if (Platform.isIOS) {
      try {
        final raw = await _cameraInfoChannel.invokeMethod<dynamic>(
          'processCapturedPhoto',
          <String, dynamic>{
            'path': imageFile.absolute.path,
            'isFrontCamera': _isUsingFrontCamera,
            'aspectRatio': aspectRatio,
            'maxSide': 2048,
          },
        );
        if (raw is Map && raw['processed'] == true) {
          final outPath = raw['path'] as String?;
          debugPrint(
            '[PHOTO PROCESS] raw=${raw['rawWidth']}x${raw['rawHeight']} '
            'exif=${raw['exifOrientation']} out=${raw['outWidth']}x${raw['outHeight']} '
            'mirrored=${raw['mirrored']}',
          );
          if (outPath != null && outPath.isNotEmpty) {
            return File(outPath);
          }
        }
      } catch (e) {
        debugPrint('[NATIVE PHOTO PROCESS ERROR] $e');
      }
    }

    // Fallback (Android & fallback path)
    try {
      final tempDir = await getTemporaryDirectory();
      final normalizedPath =
          '${tempDir.path}${Platform.pathSeparator}norm_${DateTime.now().microsecondsSinceEpoch}.jpg';
      final compressed = await FlutterImageCompress.compressAndGetFile(
        imageFile.absolute.path,
        normalizedPath,
        quality: 95,
        format: CompressFormat.jpeg,
        keepExif: false,
        autoCorrectionAngle: true,
      );
      final workingFile =
          compressed != null ? File(compressed.path) : imageFile;

      if (!_isUsingFrontCamera) return workingFile;

      final bytes = await workingFile.readAsBytes();
      if (bytes.isEmpty) return workingFile;

      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);

      canvas.translate(image.width.toDouble(), 0);
      canvas.scale(-1, 1);
      canvas.drawImage(image, Offset.zero, Paint());

      final picture = recorder.endRecording();
      final flippedImage = await picture.toImage(image.width, image.height);
      final byteData =
          await flippedImage.toByteData(format: ui.ImageByteFormat.png);

      if (byteData == null) return workingFile;

      final flippedFile = File(
        '${tempDir.path}${Platform.pathSeparator}selfie_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      final outJpg = await FlutterImageCompress.compressWithList(
        byteData.buffer.asUint8List(),
        quality: 95,
        format: CompressFormat.jpeg,
      );
      await flippedFile.writeAsBytes(outJpg, flush: true);
      return flippedFile;
    } catch (e) {
      debugPrint('[FLIP SELFIE ERROR] $e');
      return imageFile;
    }
  }

  Future<void> _takePhoto() async {
    final controller = _controller;
    if (_isCapturing ||
        controller == null ||
        !controller.value.isInitialized ||
        controller.value.isTakingPicture) {
      return;
    }

    _isCapturing = true;
    HapticFeedback.mediumImpact();
    if (mounted) setState(() => _showCaptureFlash = true);
    Future.delayed(const Duration(milliseconds: 110), () {
      if (mounted) setState(() => _showCaptureFlash = false);
    });

    try {
      final aspectRatio = _previewAspectRatio;
      final XFile photo = await controller.takePicture();
      final File rawFile = File(photo.path);
      final File finalFile = await _finalizeCapturedPhoto(rawFile, aspectRatio);
      if (!mounted) return;
      Navigator.pop(context, finalFile);
    } catch (e) {
      debugPrint('[TAKE PHOTO ERROR] $e');
    } finally {
      _isCapturing = false;
    }
  }

  Future<File> _finalizeRecordedVideo(File videoFile, double aspectRatio) async {
    if (Platform.isIOS) {
      try {
        final raw = await _cameraInfoChannel.invokeMethod<dynamic>(
          'processRecordedVideo',
          <String, dynamic>{
            'path': videoFile.absolute.path,
            'aspectRatio': aspectRatio,
          },
        );
        if (raw is Map && raw['processed'] == true) {
          final outPath = raw['path'] as String?;
          debugPrint(
            '[VIDEO PROCESS] out=${raw['outWidth']}x${raw['outHeight']} path=$outPath',
          );
          if (outPath != null && outPath.isNotEmpty) {
            return File(outPath);
          }
        }
      } catch (e) {
        debugPrint('[NATIVE VIDEO PROCESS ERROR] $e');
      }
    }
    return videoFile;
  }

  Future<void> _startRecording() async {
    final controller = _controller;
    if (_isProcessingVideo ||
        controller == null ||
        !controller.value.isInitialized ||
        controller.value.isRecordingVideo) {
      return;
    }

    try {
      HapticFeedback.heavyImpact();
      _recordingAspectRatio = _previewAspectRatio;
      await controller.startVideoRecording();
      if (!mounted) return;
      setState(() {
        _isRecording = true;
        _recordingSeconds = 0;
      });
      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (mounted) {
          setState(() => _recordingSeconds++);
        }
      });
    } catch (e) {
      _recordingAspectRatio = null;
      debugPrint('[START RECORDING ERROR] $e');
    }
  }

  Future<void> _stopRecording() async {
    final controller = _controller;
    if (_isProcessingVideo ||
        controller == null ||
        !controller.value.isInitialized ||
        !controller.value.isRecordingVideo) {
      return;
    }

    try {
      HapticFeedback.mediumImpact();
      _recordingTimer?.cancel();
      final aspectRatio = _recordingAspectRatio ?? _previewAspectRatio;
      final XFile video = await controller.stopVideoRecording();
      if (mounted) {
        setState(() {
          _isRecording = false;
          _isProcessingVideo = true;
        });
      }
      final File finalFile =
          await _finalizeRecordedVideo(File(video.path), aspectRatio);
      _recordingAspectRatio = null;
      if (!mounted) return;
      setState(() => _isProcessingVideo = false);
      Navigator.pop(context, finalFile);
    } catch (e) {
      _recordingAspectRatio = null;
      debugPrint('[STOP RECORDING ERROR] $e');
      if (mounted) {
        setState(() {
          _isRecording = false;
          _isProcessingVideo = false;
        });
      }
    }
  }

  void _onControllerUpdate() {
    if (mounted) setState(() {});
  }

  String _formatRecordingTime(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  bool get _iosPhoto =>
      Platform.isIOS && _mode == CameraMode.photo && !_isRecording;

  bool get _iosVideo => Platform.isIOS && _mode == CameraMode.video;

  PhotoFrame get _activeFrame =>
      _mode == CameraMode.video ? _videoFrame : _photoFrame;

  Size? _activeTextureSize(CameraController? controller) {
    if (controller == null || _actualTextureSize == null) return null;
    if (_actualTextureCameraId != controller.description.name) return null;
    return _actualTextureSize;
  }

  double get _previewAspectRatio {
    if (_iosPhoto) return _photoFrame.ratio(MediaQuery.sizeOf(context));
    if (_iosVideo) {
      if (_isRecording && _recordingAspectRatio != null) {
        return _recordingAspectRatio!;
      }
      return _videoFrame.ratio(MediaQuery.sizeOf(context));
    }
    final actual = _activeTextureSize(_controller);
    if (actual != null && actual.height > 0) {
      return actual.width / actual.height;
    }
    final size = _controller?.value.previewSize;
    if (size == null || size.shortestSide <= 0) return IosCameraPreview.photoAspect;
    return size.shortestSide / size.longestSide;
  }

  Widget _buildPreview(CameraController controller) {
    if (!Platform.isIOS) return CameraPreview(controller);
    return IosCameraPreview(
      previewSize: controller.value.previewSize!,
      textureSize: _activeTextureSize(controller),
      child: controller.buildPreview(),
    );
  }

  // --- Tap to Focus & Exposure ---

  Future<void> _handleTapToFocus(
    TapUpDetails details,
    BoxConstraints constraints,
  ) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    final w = constraints.maxWidth;
    final h = constraints.maxHeight;
    if (w <= 0 || h <= 0) return;

    final nx = (details.localPosition.dx / w).clamp(0.05, 0.95);
    final ny = (details.localPosition.dy / h).clamp(0.05, 0.95);

    HapticFeedback.selectionClick();
    setState(() {
      _focusUiPoint = Offset(nx, ny);
      _showFocusReticle = true;
    });

    _scheduleFocusHide();

    var sensorPoint = Offset(nx, ny);
    if (Platform.isIOS) {
      sensorPoint = IosCameraPreview.focusPoint(
        previewSize: controller.value.previewSize!,
        textureSize: _activeTextureSize(controller),
        viewport: Size(w, h),
        point: sensorPoint,
        mirrored: _isUsingFrontCamera,
      );
    }

    try {
      await controller.setFocusPoint(sensorPoint);
    } catch (_) {}
    try {
      await controller.setExposurePoint(sensorPoint);
    } catch (_) {}
  }

  Future<void> _adjustExposure(double deltaDy) async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        (_maxExposureOffset - _minExposureOffset) <= 0.1) {
      return;
    }
    _scheduleFocusHide();
    final range = _maxExposureOffset - _minExposureOffset;
    final next = (_exposureOffset - (deltaDy / 140.0) * (range * 0.5))
        .clamp(_minExposureOffset, _maxExposureOffset);
    setState(() => _exposureOffset = next);
    try {
      await controller.setExposureOffset(next);
    } catch (_) {}
  }

  void _scheduleFocusHide() {
    _focusHideTimer?.cancel();
    _focusHideTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted) setState(() => _showFocusReticle = false);
    });
  }

  // --- Logarithmic iOS Slide-to-Zoom ---

  static const double _pxPerOctave = 90.0;

  void _onZoomSliderDragStart(DragStartDetails details) {
    if (_effectiveMaxZoom <= _effectiveMinZoom + 0.05) return;
    _zoomSliderHideTimer?.cancel();
    HapticFeedback.selectionClick();
    setState(() {
      _showZoomSlider = true;
      _sliderDragStartX = details.globalPosition.dx;
      _sliderDragStartZoom = _displayedZoom;
      _lastHapticStop = _displayedZoom;
    });
  }

  void _onZoomSliderDragUpdate(DragUpdateDetails details) {
    if (_effectiveMaxZoom <= _effectiveMinZoom + 0.05) return;
    _zoomSliderHideTimer?.cancel();
    final minZ = _effectiveMinZoom;
    final maxZ = _effectiveMaxZoom;

    final deltaX = details.globalPosition.dx - _sliderDragStartX;
    final startOctaves =
        math.log(_sliderDragStartZoom.clamp(minZ, maxZ) / minZ) / math.ln2;
    final maxOctaves = math.log(maxZ / minZ) / math.ln2;
    final newOctaves =
        (startOctaves - (deltaX / _pxPerOctave)).clamp(0.0, maxOctaves);
    final newZoom = (minZ * math.pow(2.0, newOctaves)).clamp(minZ, maxZ);

    // Trigger subtle haptic click when crossing preset stops or whole numbers
    final stops = <double>{..._availableZoomPresets, 1.0, 2.0, 3.0, 4.0, 5.0};
    for (final stop in stops) {
      if (stop < minZ || stop > maxZ) continue;
      final crossedUp = _lastHapticStop < stop && newZoom >= stop;
      final crossedDown = _lastHapticStop > stop && newZoom <= stop;
      if (crossedUp || crossedDown) {
        HapticFeedback.selectionClick();
        break;
      }
    }
    _lastHapticStop = newZoom;

    _requestZoom(newZoom);
  }

  void _onZoomSliderDragEnd([DragEndDetails? _]) {
    _zoomSliderHideTimer?.cancel();
    _zoomSliderHideTimer = Timer(const Duration(milliseconds: 1900), () {
      if (mounted) setState(() => _showZoomSlider = false);
    });
  }

  String _formatZoomLabel(double zoom, {bool includeX = true}) {
    final roundedOne = (zoom * 10).round() / 10.0;
    String numStr;
    if ((roundedOne - roundedOne.roundToDouble()).abs() < 0.05 &&
        roundedOne >= 1.0) {
      numStr = roundedOne.round().toString();
    } else if (roundedOne < 1.0) {
      numStr = roundedOne.toStringAsFixed(1).replaceFirst('0.', '.');
    } else {
      numStr = roundedOne.toStringAsFixed(1);
    }
    return includeX ? '${numStr}x' : numStr;
  }

  Widget _buildZoomControls() {
    final presets = _availableZoomPresets;
    final minZ = _effectiveMinZoom;
    final maxZ = _effectiveMaxZoom;
    final canZoom = maxZ > minZ + 0.05;
    if (presets.isEmpty && !canZoom) return const SizedBox.shrink();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 1. iOS-style Curved Arc Zoom Dial (slides open when dragging or pinching)
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: _showZoomSlider && canZoom
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: GestureDetector(
                    onHorizontalDragStart: _onZoomSliderDragStart,
                    onHorizontalDragUpdate: _onZoomSliderDragUpdate,
                    onHorizontalDragEnd: _onZoomSliderDragEnd,
                    behavior: HitTestBehavior.opaque,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Crisp floating live zoom badge above center needle
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _iosYellow.withValues(alpha: 0.45),
                              width: 0.8,
                            ),
                          ),
                          child: Text(
                            _formatZoomLabel(_displayedZoom),
                            style: const TextStyle(
                              color: _iosYellow,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        SizedBox(
                          width: 310,
                          height: 58,
                          child: CustomPaint(
                            painter: _IosZoomDialPainter(
                              currentZoom: _displayedZoom.clamp(minZ, maxZ),
                              minZoom: minZ,
                              maxZoom: maxZ,
                              presets: presets,
                              pxPerOctave: _pxPerOctave,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),

        // 2. Compact iOS Translucent Zoom Pill Bar (tap preset or slide left/right)
        GestureDetector(
          onHorizontalDragStart: _onZoomSliderDragStart,
          onHorizontalDragUpdate: _onZoomSliderDragUpdate,
          onHorizontalDragEnd: _onZoomSliderDragEnd,
          behavior: HitTestBehavior.opaque,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.48),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.16),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: presets.map((preset) {
                    final bool isClosest = presets.every(
                      (p) =>
                          (_displayedZoom - preset).abs() <=
                          (_displayedZoom - p).abs(),
                    );
                    final bool isExactMatch =
                        (_displayedZoom - preset).abs() < 0.08;

                    final String label = isClosest && !isExactMatch
                        ? _formatZoomLabel(_displayedZoom)
                        : _formatZoomLabel(preset, includeX: isClosest);

                    return GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _requestZoom(preset);
                        if (canZoom) {
                          setState(() {
                            _sliderDragStartZoom = preset;
                          });
                        }
                      },
                      onLongPress: canZoom
                          ? () {
                              HapticFeedback.mediumImpact();
                              setState(() {
                                _showZoomSlider = true;
                                _sliderDragStartZoom = _displayedZoom;
                              });
                              _onZoomSliderDragEnd();
                            }
                          : null,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 170),
                        curve: Curves.easeOutCubic,
                        width: isClosest ? 36 : 30,
                        height: isClosest ? 36 : 30,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: isClosest
                              ? Colors.white.withValues(alpha: 0.18)
                              : Colors.transparent,
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          label,
                          style: TextStyle(
                            color: isClosest ? _iosYellow : Colors.white,
                            fontSize: isClosest ? 12 : 11,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildGlassCircleButton({
    required IconData icon,
    required VoidCallback? onTap,
    Color iconColor = Colors.white,
    double size = 42,
    double iconSize = 20,
    bool active = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: ClipOval(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: active
                  ? _iosYellow.withValues(alpha: 0.22)
                  : Colors.black.withValues(alpha: 0.42),
              shape: BoxShape.circle,
              border: Border.all(
                color: active
                    ? _iosYellow.withValues(alpha: 0.65)
                    : Colors.white.withValues(alpha: 0.16),
                width: 0.8,
              ),
            ),
            child: Icon(
              icon,
              color: onTap == null ? Colors.white30 : iconColor,
              size: iconSize,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFocusReticle(BoxConstraints constraints) {
    if (!_showFocusReticle || _focusUiPoint == null) {
      return const SizedBox.shrink();
    }
    final px = _focusUiPoint!.dx * constraints.maxWidth;
    final py = _focusUiPoint!.dy * constraints.maxHeight;
    const boxSize = 74.0;
    final showExposure = (_maxExposureOffset - _minExposureOffset) > 0.2;
    final exposureNorm = showExposure
        ? ((_exposureOffset - _minExposureOffset) /
                (_maxExposureOffset - _minExposureOffset))
            .clamp(0.0, 1.0)
        : 0.5;

    return Positioned(
      left: (px - boxSize / 2).clamp(8.0, constraints.maxWidth - boxSize - 32),
      top: (py - boxSize / 2).clamp(8.0, constraints.maxHeight - boxSize - 8),
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          key: ValueKey(_focusUiPoint),
          tween: Tween(begin: 1.28, end: 1.0),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          builder: (context, scale, child) {
            return Transform.scale(scale: scale, child: child);
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: boxSize,
                height: boxSize,
                decoration: BoxDecoration(
                  border: Border.all(color: _iosYellow, width: 1.5),
                  borderRadius: BorderRadius.circular(2),
                ),
                child: Stack(
                  children: [
                    Align(
                      alignment: Alignment.topCenter,
                      child: Container(width: 1.4, height: 6, color: _iosYellow),
                    ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Container(width: 1.4, height: 6, color: _iosYellow),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(width: 6, height: 1.4, color: _iosYellow),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Container(width: 6, height: 1.4, color: _iosYellow),
                    ),
                  ],
                ),
              ),
              if (showExposure) ...[
                const SizedBox(width: 10),
                SizedBox(
                  height: boxSize,
                  width: 18,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: 1.4,
                        height: boxSize - 6,
                        color: _iosYellow.withValues(alpha: 0.55),
                      ),
                      Align(
                        alignment: Alignment(0, 1.0 - (exposureNorm * 2.0)),
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: const BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            CupertinoIcons.sun_max_fill,
                            color: _iosYellow,
                            size: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModeSelector() {
    if (_isRecording) return const SizedBox(height: 28);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _buildModePill('VIDEO', CameraMode.video),
        const SizedBox(width: 18),
        _buildModePill('PHOTO', CameraMode.photo),
      ],
    );
  }

  Widget _buildModePill(String title, CameraMode target) {
    final bool selected = _mode == target;
    return GestureDetector(
      onTap: () {
        if (_mode == target) return;
        HapticFeedback.selectionClick();
        setState(() => _mode = target);
      },
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 160),
              style: TextStyle(
                color: selected ? _iosYellow : Colors.white60,
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                letterSpacing: 1.3,
              ),
              child: Text(title),
            ),
            const SizedBox(height: 4),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: selected ? 5 : 0,
              height: selected ? 5 : 0,
              decoration: const BoxDecoration(
                color: _iosYellow,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFrameRatioMenu({
    required String tooltip,
    required PhotoFrame value,
    required bool enabled,
    required ValueChanged<PhotoFrame> onSelected,
  }) {
    return PopupMenuButton<PhotoFrame>(
      tooltip: tooltip,
      enabled: enabled,
      initialValue: value,
      position: PopupMenuPosition.under,
      color: const Color(0xF2202022),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
      ),
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final frame in PhotoFrame.values)
          PopupMenuItem(
            value: frame,
            child: Row(
              children: [
                SizedBox(
                  width: 30,
                  child: frame == value
                      ? const Icon(Icons.check, color: _iosYellow, size: 19)
                      : null,
                ),
                Text(frame.label, style: const TextStyle(color: Colors.white)),
              ],
            ),
          ),
      ],
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.48),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.aspect_ratio, color: _iosYellow, size: 19),
            const SizedBox(width: 7),
            Text(
              value.label,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 5),
            const Icon(Icons.keyboard_arrow_down, color: Colors.white, size: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildShutterButton() {
    final bool isVideoStyle = _mode == CameraMode.video || _isRecording;
    return GestureDetector(
      onTapDown: (_) => setState(() => _shutterPressed = true),
      onTapUp: (_) => setState(() => _shutterPressed = false),
      onTapCancel: () => setState(() => _shutterPressed = false),
      onTap: () {
        if (_isProcessingVideo) return;
        if (_mode == CameraMode.photo) {
          _takePhoto();
        } else {
          if (_isRecording) {
            _stopRecording();
          } else {
            _startRecording();
          }
        }
      },
      onLongPressStart: (_) {
        if (!_isRecording && !_isProcessingVideo) {
          _startRecording();
        }
      },
      onLongPressEnd: (_) {
        if (_isRecording && !_isProcessingVideo) {
          _stopRecording();
        }
      },
      child: AnimatedScale(
        scale: _shutterPressed ? 0.92 : 1.0,
        duration: const Duration(milliseconds: 90),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 78,
          height: 78,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: _isRecording ? _iosRed : Colors.white,
              width: 3.6,
            ),
          ),
          child: Center(
            child: _isProcessingVideo
                ? const CupertinoActivityIndicator(color: Colors.white)
                : AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    width: _isRecording ? 30 : 62,
                    height: _isRecording ? 30 : 62,
                    decoration: BoxDecoration(
                      color: isVideoStyle ? _iosRed : Colors.white,
                      borderRadius: BorderRadius.circular(_isRecording ? 8 : 34),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final isReady = controller != null && controller.value.isInitialized;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // 1. Zero-Stretch Viewfinder with native orientation & tap-to-focus/pinch-to-zoom
          Positioned.fill(
            child: CameraViewfinder(
              fullScreen: (_iosPhoto || _iosVideo) && _activeFrame == PhotoFrame.full,
              photoLayout: (_iosPhoto || _iosVideo) && _activeFrame != PhotoFrame.wide,
              aspectRatio: _previewAspectRatio,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return GestureDetector(
                    onTapUp: (d) => _handleTapToFocus(d, constraints),
                    onDoubleTap: _toggleCamera,
                    onScaleStart: (_) {
                      _baseZoom = _displayedZoom;
                      _latestPinchDisplayZoom = _displayedZoom;
                      _isPinching = true;
                      if (_effectiveMaxZoom > _effectiveMinZoom + 0.05) {
                        _zoomSliderHideTimer?.cancel();
                        setState(() => _showZoomSlider = true);
                      }
                    },
                    onScaleUpdate: (details) {
                      if ((details.scale - 1.0).abs() > 0.02 ||
                          details.pointerCount > 1) {
                        final targetDisplay = _baseZoom * details.scale;
                        _latestPinchDisplayZoom = targetDisplay;
                        _requestZoom(targetDisplay);
                      } else if (_showFocusReticle &&
                          details.focalPointDelta.dy.abs() > 0.5) {
                        _adjustExposure(details.focalPointDelta.dy);
                      }
                    },
                    onScaleEnd: (_) {
                      _isPinching = false;
                      _requestZoom(_latestPinchDisplayZoom);
                      _onZoomSliderDragEnd();
                    },
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedOpacity(
                          duration: const Duration(milliseconds: 160),
                          opacity: _isInitializing ? 0.0 : 1.0,
                          child: isReady
                              ? _buildPreview(controller)
                              : const SizedBox.expand(),
                        ),
                        _buildFocusReticle(constraints),
                        // Subtle shutter flash feedback
                        IgnorePointer(
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 90),
                            opacity: _showCaptureFlash ? 0.55 : 0.0,
                            child: const ColoredBox(color: Colors.black),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),

          if (_isInitializing && !isReady)
            const Center(
              child: CupertinoActivityIndicator(
                color: Colors.white,
                radius: 14,
              ),
            ),

          // 2. Top Vignette Scrim
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 130,
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.65),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),

          // 3. Top Action Bar (Close | Recording Timer / Camera Pill | Flash)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildGlassCircleButton(
                      icon: CupertinoIcons.xmark,
                      onTap: () => Navigator.pop(context),
                      iconSize: 19,
                    ),

                    // Recording Timer or Photo/Video Dynamic Frame Pill
                    if (_mode == CameraMode.video || _isRecording)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: _isRecording
                                  ? _iosRed.withValues(alpha: 0.92)
                                  : Colors.black.withValues(alpha: 0.48),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.16),
                                width: 0.8,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_isRecording) ...[
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: const BoxDecoration(
                                      color: Colors.white,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                Text(
                                  _isRecording
                                      ? _formatRecordingTime(_recordingSeconds)
                                      : '00:00',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.6,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_iosVideo && !_isRecording && !_isProcessingVideo) ...[
                            const SizedBox(width: 8),
                            _buildFrameRatioMenu(
                              tooltip: 'Video aspect ratio',
                              value: _videoFrame,
                              enabled: !_isRecording && !_isProcessingVideo,
                              onSelected: (frame) {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _videoFrame = frame;
                                  _showFocusReticle = false;
                                });
                              },
                            ),
                          ],
                        ],
                      )
                    else if (_iosPhoto)
                      _buildFrameRatioMenu(
                        tooltip: 'Photo aspect ratio',
                        value: _photoFrame,
                        enabled: !_isCapturing,
                        onSelected: (frame) {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _photoFrame = frame;
                            _showFocusReticle = false;
                          });
                        },
                      )
                    else
                      const SizedBox(width: 42),

                    _buildGlassCircleButton(
                      icon: !_hasFlash || _flashMode == FlashMode.off
                          ? CupertinoIcons.bolt_slash_fill
                          : (_flashMode == FlashMode.auto
                              ? CupertinoIcons.bolt_badge_a_fill
                              : CupertinoIcons.bolt_fill),
                      iconColor: (_hasFlash && _flashMode != FlashMode.off)
                          ? _iosYellow
                          : Colors.white,
                      active: _hasFlash && _flashMode != FlashMode.off,
                      onTap: _hasFlash ? _toggleFlash : null,
                      iconSize: 19,
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 4. Bottom Vignette Scrim
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: 240,
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.82),
                      Colors.black.withValues(alpha: 0.38),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),

          // 5. Bottom Controls Deck (Curved Slide-to-Zoom + Shutter Row + Mode Switch)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12, top: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildZoomControls(),

                    const SizedBox(height: 16),

                    // Symmetrical iOS Shutter Deck: Gallery | Shutter | Flip
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          // Left: Rounded-square iOS Gallery Picker
                          GestureDetector(
                            onTap: _isRecording ? null : _pickFromGallery,
                            child: Opacity(
                              opacity: _isRecording ? 0.35 : 1.0,
                              child: Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.28),
                                    width: 1.0,
                                  ),
                                ),
                                child: const Icon(
                                  CupertinoIcons.photo_on_rectangle,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ),
                          ),

                          // Center: Tactile iOS Shutter Button
                          _buildShutterButton(),

                          // Right: Animated Camera Flip Button
                          GestureDetector(
                            onTap: _isRecording ? null : _toggleCamera,
                            child: Opacity(
                              opacity: _isRecording ? 0.35 : 1.0,
                              child: ClipOval(
                                child: BackdropFilter(
                                  filter: ui.ImageFilter.blur(
                                    sigmaX: 12,
                                    sigmaY: 12,
                                  ),
                                  child: Container(
                                    width: 48,
                                    height: 48,
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.white.withValues(alpha: 0.14),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color:
                                            Colors.white.withValues(alpha: 0.2),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: AnimatedRotation(
                                      turns: _flipIconTurns,
                                      duration:
                                          const Duration(milliseconds: 280),
                                      curve: Curves.easeOutCubic,
                                      child: const Icon(
                                        CupertinoIcons.camera_rotate_fill,
                                        color: Colors.white,
                                        size: 23,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Mode Selector: VIDEO | PHOTO (with swipe support)
                    GestureDetector(
                      onHorizontalDragEnd: (details) {
                        if (_isRecording) return;
                        final vx = details.primaryVelocity ?? 0;
                        if (vx > 150 && _mode != CameraMode.video) {
                          HapticFeedback.selectionClick();
                          setState(() => _mode = CameraMode.video);
                        } else if (vx < -150 && _mode != CameraMode.photo) {
                          HapticFeedback.selectionClick();
                          setState(() => _mode = CameraMode.photo);
                        }
                      },
                      child: _buildModeSelector(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Native iOS-style logarithmic curved arc ruler for camera slide-to-zoom.
class _IosZoomDialPainter extends CustomPainter {
  final double currentZoom;
  final double minZoom;
  final double maxZoom;
  final List<double> presets;
  final double pxPerOctave;

  _IosZoomDialPainter({
    required this.currentZoom,
    required this.minZoom,
    required this.maxZoom,
    required this.presets,
    required this.pxPerOctave,
  });

  List<_DialTick> _buildTicks() {
    final List<_DialTick> ticks = [];
    final Set<int> seenTenths = {};

    void addTick(double val, {required bool isMajor, String? label}) {
      if (val < minZoom - 0.01 || val > maxZoom + 0.01) return;
      final clamped = val.clamp(minZoom, maxZoom);
      final key = (clamped * 20).round();
      if (!seenTenths.add(key)) return;
      ticks.add(_DialTick(clamped, isMajor: isMajor, label: label));
    }

    // Add major preset stops first so they always win label slots
    for (final p in presets) {
      final lbl = p < 1.0
          ? p.toStringAsFixed(1).replaceFirst('0.', '.')
          : ((p - p.roundToDouble()).abs() < 0.05
              ? '${p.round()}'
              : p.toStringAsFixed(1));
      addTick(p, isMajor: true, label: lbl);
    }

    if (minZoom < 1.0) {
      for (double z = minZoom; z < 1.0; z += 0.1) {
        addTick(z, isMajor: (z - minZoom).abs() < 0.05);
      }
    }

    for (double z = 1.0; z <= math.min(maxZoom, 2.0); z += 0.1) {
      final isInt = (z - z.roundToDouble()).abs() < 0.03;
      addTick(z, isMajor: isInt, label: isInt ? '${z.round()}' : null);
    }

    for (double z = 2.2; z <= math.min(maxZoom, 4.0); z += 0.2) {
      final isInt = (z - z.roundToDouble()).abs() < 0.03;
      addTick(z, isMajor: isInt, label: isInt ? '${z.round()}' : null);
    }

    for (double z = 4.5; z <= maxZoom; z += 0.5) {
      final isInt = (z - z.roundToDouble()).abs() < 0.03;
      final showLbl = isInt && (z.round() == 5 || z.round() % 2 == 0);
      addTick(z, isMajor: isInt, label: showLbl ? '${z.round()}' : null);
    }

    return ticks;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width / 2;
    const arcRadius = 195.0;
    final arcCenter = Offset(centerX, size.height + arcRadius - 22);
    const maxHalfAngle = 0.54;
    final radPerOctave = pxPerOctave / arcRadius;

    // Subtle arc base curve
    final arcPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(0, 0),
        Offset(size.width, 0),
        [
          Colors.white.withValues(alpha: 0.0),
          Colors.white.withValues(alpha: 0.22),
          Colors.white.withValues(alpha: 0.22),
          Colors.white.withValues(alpha: 0.0),
        ],
        const [0.0, 0.22, 0.78, 1.0],
      )
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;

    canvas.drawArc(
      Rect.fromCircle(center: arcCenter, radius: arcRadius),
      -math.pi / 2 - maxHalfAngle,
      maxHalfAngle * 2,
      false,
      arcPaint,
    );

    final tickPaint = Paint()..strokeCap = StrokeCap.round;

    for (final tick in _buildTicks()) {
      final octaveDiff = math.log(tick.zoom / currentZoom) / math.ln2;
      final angleOffset = octaveDiff * radPerOctave;
      if (angleOffset.abs() > maxHalfAngle) continue;

      final angle = -math.pi / 2 + angleOffset;
      final edgeRatio = (angleOffset.abs() / maxHalfAngle).clamp(0.0, 1.0);
      final fade = (1.0 - math.pow(edgeRatio, 2.2)).clamp(0.0, 1.0);

      final innerR = tick.isMajor ? arcRadius - 10 : arcRadius - 5;
      final outerR = tick.isMajor ? arcRadius + 4 : arcRadius + 2;

      final p1 = Offset(
        arcCenter.dx + innerR * math.cos(angle),
        arcCenter.dy + innerR * math.sin(angle),
      );
      final p2 = Offset(
        arcCenter.dx + outerR * math.cos(angle),
        arcCenter.dy + outerR * math.sin(angle),
      );

      tickPaint.color = Colors.white.withValues(
        alpha: (tick.isMajor ? 0.92 : 0.42) * fade,
      );
      tickPaint.strokeWidth = tick.isMajor ? 1.8 : 1.0;
      canvas.drawLine(p1, p2, tickPaint);

      if (tick.label != null && fade > 0.22) {
        final labelR = arcRadius + 16;
        final labelPos = Offset(
          arcCenter.dx + labelR * math.cos(angle),
          arcCenter.dy + labelR * math.sin(angle),
        );
        final tp = TextPainter(
          text: TextSpan(
            text: tick.label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.78 * fade),
              fontSize: 10,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();

        canvas.save();
        canvas.translate(labelPos.dx, labelPos.dy);
        canvas.rotate(angle + math.pi / 2);
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
        canvas.restore();
      }
    }

    // Center fixed iOS yellow needle
    final needlePaint = Paint()
      ..color = const Color(0xFFFFCC00)
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;

    final n1 = Offset(centerX, arcCenter.dy - arcRadius + 14);
    final n2 = Offset(centerX, arcCenter.dy - arcRadius - 10);
    canvas.drawLine(n1, n2, needlePaint);
  }

  @override
  bool shouldRepaint(covariant _IosZoomDialPainter oldDelegate) {
    return oldDelegate.currentZoom != currentZoom ||
        oldDelegate.minZoom != minZoom ||
        oldDelegate.maxZoom != maxZoom;
  }
}

class _DialTick {
  final double zoom;
  final bool isMajor;
  final String? label;

  const _DialTick(this.zoom, {required this.isMajor, this.label});
}
