import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../../core/config/app_preferences.dart';
import '../../../../../core/theme/app_theme.dart';
import '../../../domain/services/chat_invite_service.dart';
import '../../../domain/services/server_api_service.dart';
import 'share_qr_page.dart';

class ScanQrPage extends StatefulWidget {
  const ScanQrPage({super.key});

  @override
  State<ScanQrPage> createState() => _ScanQrPageState();
}

class _ScanQrPageState extends State<ScanQrPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final bool _isAndroid =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  late final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.normal,
    detectionTimeoutMs: 250,
    // On Android, request permission explicitly under isPickerActive before starting
    // CameraX so the permission dialog never locks to Calculator or races start().
    autoStart: !_isAndroid,
  );
  final ImagePicker _picker = ImagePicker();

  late final AnimationController _scanLineController;
  Timer? _feedbackTimer;
  Completer<void>? _resumeCompleter;

  bool _handled = false;
  bool _scanSucceeded = false;
  bool _isAnalyzingImage = false;
  bool _isRequestingPermission = false;
  bool _isOpeningSettings = false;
  bool _isStartingCamera = false;
  bool _isOpeningMyQr = false;
  bool _androidPermissionDenied = false;
  bool _androidPermissionPermanentlyDenied = false;
  bool _androidStartRetried = false;
  int _zoomStep = 0; // 0 => 1x, 1 => 1.5x, 2 => 2x
  String? _statusMessage;
  bool _statusIsError = false;

  static const List<double> _zoomScales = [0.0, 0.3, 0.6];
  static const List<String> _zoomLabels = ['1×', '1.5×', '2×'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scanLineController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
    if (_isAndroid) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_handled) {
          unawaited(_initAndroidScanner());
        }
      });
    }
  }

  Future<void> _initAndroidScanner() async {
    if (!_isAndroid || !mounted || _handled) return;
    final status = await Permission.camera.status;
    if (!mounted || _handled) return;
    if (status.isGranted || status.isLimited) {
      setState(() {
        _androidPermissionDenied = false;
        _androidPermissionPermanentlyDenied = false;
      });
      await _waitForResumedIfNeeded();
      await _startAndroidCamera();
      return;
    }
    await _requestAndroidCameraPermission();
  }

  Future<void> _requestAndroidCameraPermission() async {
    if (!_isAndroid || !mounted || _handled || _isRequestingPermission) return;
    _isRequestingPermission = true;
    AppPreferences.isPickerActive = true;
    try {
      final status = await Permission.camera.request();
      if (!mounted || _handled) return;
      if (status.isGranted || status.isLimited) {
        setState(() {
          _androidPermissionDenied = false;
          _androidPermissionPermanentlyDenied = false;
        });
      } else {
        setState(() {
          _androidPermissionDenied = true;
          _androidPermissionPermanentlyDenied = status.isPermanentlyDenied;
        });
        return;
      }
    } catch (e) {
      debugPrint('[SCAN QR PERMISSION ERROR] $e');
      if (mounted) {
        setState(() {
          _androidPermissionDenied = true;
          _androidPermissionPermanentlyDenied = false;
        });
      }
      return;
    } finally {
      _isRequestingPermission = false;
      AppPreferences.isPickerActive = false;
    }

    // Wait for MainActivity to finish resuming after the system permission dialog
    // closes before binding CameraX preview + SurfaceProducer.
    await _waitForResumedIfNeeded();
    if (mounted && !_handled) {
      await _startAndroidCamera();
    }
  }

  Future<void> _waitForResumedIfNeeded() async {
    if (!_isAndroid || !mounted || _handled) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      final completer = Completer<void>();
      _resumeCompleter = completer;
      try {
        await completer.future.timeout(const Duration(milliseconds: 800));
      } catch (_) {
        // Proceed after timeout so camera never stays stuck waiting forever.
      } finally {
        if (identical(_resumeCompleter, completer)) {
          _resumeCompleter = null;
        }
      }
    }
    if (!mounted || _handled) return;
    final nextFrame = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!nextFrame.isCompleted) nextFrame.complete();
    });
    await nextFrame.future;
  }

  Future<void> _startAndroidCamera() async {
    if (!_isAndroid ||
        !mounted ||
        _handled ||
        _isStartingCamera ||
        _isRequestingPermission ||
        _isOpeningSettings ||
        _isAnalyzingImage ||
        _isOpeningMyQr ||
        _androidPermissionDenied) {
      return;
    }
    if (_controller.value.isRunning || _controller.value.isStarting) {
      return;
    }

    _isStartingCamera = true;
    try {
      await _controller.start();
      if (!mounted || _handled) return;
      final state = _controller.value;
      if (state.isRunning && state.error == null) {
        _androidStartRetried = false;
        return;
      }
      if (state.error?.errorCode == MobileScannerErrorCode.permissionDenied) {
        final permStatus = await Permission.camera.status;
        if (!mounted || _handled) return;
        setState(() {
          _androidPermissionDenied = true;
          _androidPermissionPermanentlyDenied = permStatus.isPermanentlyDenied;
        });
        return;
      }
      if (!_androidStartRetried && state.error != null) {
        _androidStartRetried = true;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (!mounted || _handled) return;
        try {
          await _controller.stop();
        } catch (_) {}
        await _controller.start();
        if (_controller.value.isRunning && _controller.value.error == null) {
          _androidStartRetried = false;
        }
      }
    } catch (e) {
      debugPrint('[SCAN QR START ERROR] $e');
      if (!_androidStartRetried && mounted && !_handled) {
        _androidStartRetried = true;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (!mounted || _handled) return;
        try {
          await _controller.stop();
        } catch (_) {}
        try {
          await _controller.start();
          if (_controller.value.isRunning && _controller.value.error == null) {
            _androidStartRetried = false;
          }
        } catch (retryError) {
          debugPrint('[SCAN QR RETRY ERROR] $retryError');
        }
      }
    } finally {
      _isStartingCamera = false;
    }
  }

  Future<bool> _openCameraSettings() async {
    if (!_isAndroid) {
      return openAppSettings();
    }
    _isOpeningSettings = true;
    AppPreferences.isPickerActive = true;
    final opened = await openAppSettings();
    if (!opened) {
      _isOpeningSettings = false;
      AppPreferences.isPickerActive = false;
    }
    return opened;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_handled) return;
    if (!_isAndroid) {
      switch (state) {
        case AppLifecycleState.resumed:
          if (!_controller.value.isRunning && !_controller.value.isStarting) {
            unawaited(_controller.start());
          }
        case AppLifecycleState.inactive:
          if (_controller.value.hasCameraPermission &&
              _controller.value.isRunning) {
            unawaited(_controller.stop());
          }
        case AppLifecycleState.paused:
        case AppLifecycleState.hidden:
        case AppLifecycleState.detached:
          break;
      }
      return;
    }

    switch (state) {
      case AppLifecycleState.resumed:
        if (_resumeCompleter != null && !_resumeCompleter!.isCompleted) {
          _resumeCompleter!.complete();
        }
        if (_isOpeningSettings) {
          _isOpeningSettings = false;
          AppPreferences.isPickerActive = false;
          unawaited(_initAndroidScanner());
          return;
        }
        if (_isRequestingPermission || _isAnalyzingImage || _isOpeningMyQr) {
          return;
        }
        if (!_androidPermissionDenied &&
            !_controller.value.isRunning &&
            !_controller.value.isStarting) {
          unawaited(_startAndroidCamera());
        }
      case AppLifecycleState.inactive:
        if (_isRequestingPermission ||
            _isOpeningSettings ||
            AppPreferences.isPickerActive) {
          return;
        }
        if (_controller.value.hasCameraPermission &&
            _controller.value.isRunning) {
          unawaited(_controller.stop());
        }
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_resumeCompleter != null && !_resumeCompleter!.isCompleted) {
      _resumeCompleter!.complete();
    }
    if (_isAndroid && (_isRequestingPermission || _isOpeningSettings)) {
      AppPreferences.isPickerActive = false;
    }
    _feedbackTimer?.cancel();
    _scanLineController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _showStatusBanner(String message, {bool isError = false}) {
    _feedbackTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _statusMessage = message;
      _statusIsError = isError;
    });
    _feedbackTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted) {
        setState(() => _statusMessage = null);
      }
    });
  }

  Future<void> _handleDecodedValue(String rawValue) async {
    if (_handled) return;
    final value = rawValue.trim();
    if (value.isEmpty) return;

    if (ChatInvite.isOutdatedGroupInvite(value)) {
      HapticFeedback.lightImpact();
      _showStatusBanner(
        'This link is outdated. Ask the admin for a new QR.',
        isError: true,
      );
      return;
    }

    final groupCode = ChatInvite.groupInviteCodeFrom(value);
    final targetId = ChatInvite.targetUserIdFrom(value);

    if (groupCode == null && targetId == null) {
      HapticFeedback.lightImpact();
      _showStatusBanner('Not a SecureCalc QR code', isError: true);
      return;
    }

    if (targetId != null) {
      final currentUserId = ServerApiService.instance.currentUserId;
      if (currentUserId != null && targetId == currentUserId) {
        HapticFeedback.lightImpact();
        _showStatusBanner('That’s your own profile QR code');
        return;
      }
    }

    _handled = true;
    HapticFeedback.mediumImpact();
    _scanLineController.stop();
    if (mounted) {
      setState(() {
        _scanSucceeded = true;
        _statusMessage =
            groupCode != null ? 'Group invite detected' : 'Profile detected';
        _statusIsError = false;
      });
    }

    await _controller.stop();
    await Future<void>.delayed(const Duration(milliseconds: 180));
    if (mounted) {
      Navigator.of(context).pop(value);
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw != null && raw.trim().isNotEmpty) {
        unawaited(_handleDecodedValue(raw));
        return;
      }
    }
  }

  Future<void> _pickAndAnalyzePhoto() async {
    if (_isAnalyzingImage || _handled) return;
    HapticFeedback.selectionClick();
    setState(() => _isAnalyzingImage = true);
    AppPreferences.isPickerActive = true;

    try {
      final XFile? file = await _picker.pickImage(source: ImageSource.gallery);
      if (file == null) {
        return;
      }

      final capture = await _controller.analyzeImage(
        file.path,
        formats: const [BarcodeFormat.qrCode],
      );
      if (!mounted) return;

      final code = capture?.barcodes
          .map((b) => b.rawValue?.trim() ?? '')
          .firstWhere((v) => v.isNotEmpty, orElse: () => '');

      if (code == null || code.isEmpty) {
        HapticFeedback.lightImpact();
        _showStatusBanner('No QR code found in selected photo', isError: true);
        return;
      }

      await _handleDecodedValue(code);
    } on UnsupportedError {
      _showStatusBanner(
        'Scanning from photos is unavailable on this device',
        isError: true,
      );
    } catch (_) {
      _showStatusBanner('Could not read QR code from photo', isError: true);
    } finally {
      AppPreferences.isPickerActive = false;
      if (mounted) {
        setState(() => _isAnalyzingImage = false);
      }
      if (_isAndroid && mounted && !_handled && !_androidPermissionDenied) {
        unawaited(_startAndroidCamera());
      }
    }
  }

  Future<void> _cycleZoom() async {
    if (!_controller.value.isRunning || _handled) return;
    HapticFeedback.selectionClick();
    final nextStep = (_zoomStep + 1) % _zoomScales.length;
    setState(() => _zoomStep = nextStep);
    try {
      await _controller.setZoomScale(_zoomScales[nextStep]);
    } catch (_) {}
  }

  Future<void> _openMyQr() async {
    final userId = ServerApiService.instance.currentUserId;
    if (userId == null || _handled) return;
    HapticFeedback.selectionClick();
    _isOpeningMyQr = true;
    await _controller.stop();
    if (!mounted) {
      _isOpeningMyQr = false;
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ShareQrPage(
          title: 'My profile QR',
          subtitle:
              'Let someone scan this code to start a secure chat with you.',
          shareLink: ChatInvite.forUser(userId),
        ),
      ),
    );
    _isOpeningMyQr = false;
    if (mounted && !_handled) {
      if (_isAndroid) {
        unawaited(_startAndroidCamera());
      } else {
        unawaited(_controller.start());
      }
    }
  }

  Rect _computeScanWindow(Size size) {
    final isLandscape = size.width > size.height;
    final side = math.min(
      size.width * (isLandscape ? 0.38 : 0.68),
      size.height * (isLandscape ? 0.56 : 0.38),
    ).clamp(185.0, 290.0);
    final centerY = isLandscape ? size.height * 0.48 : size.height * 0.43;
    return Rect.fromCenter(
      center: Offset(size.width / 2, centerY),
      width: side,
      height: side,
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId = ServerApiService.instance.currentUserId;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: LayoutBuilder(
          builder: (context, constraints) {
            final viewportSize = constraints.biggest;
            final isLandscape = viewportSize.width > viewportSize.height;
            final scanRect = _computeScanWindow(viewportSize);

            return Stack(
              fit: StackFit.expand,
              children: [
                // Live Camera Preview
                MobileScanner(
                  controller: _controller,
                  fit: BoxFit.cover,
                  tapToFocus: true,
                  scanWindow: kIsWeb ? null : scanRect,
                  scanWindowUpdateThreshold: 8.0,
                  onDetect: _onDetect,
                  placeholderBuilder: (_) => const _ScannerLoadingView(),
                  errorBuilder: (_, error) => _ScannerErrorView(
                    error: error,
                    onPickPhoto: _pickAndAnalyzePhoto,
                    onOpenSettings: _openCameraSettings,
                    onRetryPermission: _isAndroid &&
                            error.errorCode ==
                                MobileScannerErrorCode.permissionDenied &&
                            !_androidPermissionPermanentlyDenied
                        ? _requestAndroidCameraPermission
                        : null,
                  ),
                  overlayBuilder: (_, previewConstraints) {
                    final r = _computeScanWindow(previewConstraints.biggest);
                    return _ScannerViewfinderOverlay(
                      scanRect: r,
                      scanLineAnimation: _scanLineController,
                      scanSucceeded: _scanSucceeded,
                    );
                  },
                ),

                if (_isAndroid && _androidPermissionDenied)
                  Positioned.fill(
                    child: _ScannerErrorView(
                      error: const MobileScannerException(
                        errorCode: MobileScannerErrorCode.permissionDenied,
                      ),
                      onPickPhoto: _pickAndAnalyzePhoto,
                      onOpenSettings: _openCameraSettings,
                      onRetryPermission: !_androidPermissionPermanentlyDenied
                          ? _requestAndroidCameraPermission
                          : null,
                    ),
                  ),

                // Top Frosted Glass Header
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        isLandscape ? 8 : 10,
                        16,
                        8,
                      ),
                      child: ValueListenableBuilder<MobileScannerState>(
                        valueListenable: _controller,
                        builder: (context, state, _) {
                          final torchUnavailable =
                              state.torchState == TorchState.unavailable;
                          final torchOn = state.torchState == TorchState.on;
                          final canSwitchCamera =
                              state.availableCameras == null ||
                              state.availableCameras! > 1;

                          return Row(
                            children: [
                              _GlassCircleButton(
                                icon: CupertinoIcons.xmark,
                                tooltip: 'Close',
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  Navigator.of(context).pop();
                                },
                              ),
                              const Spacer(),
                              _GlassPill(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      CupertinoIcons.lock_shield_fill,
                                      size: 14,
                                      color: AppTheme.primaryColor,
                                    ),
                                    const SizedBox(width: 6),
                                    const Text(
                                      'Scan QR Code',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: -0.2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Spacer(),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (!torchUnavailable) ...[
                                    _GlassCircleButton(
                                      icon: torchOn
                                          ? CupertinoIcons.bolt_fill
                                          : CupertinoIcons.bolt,
                                      tooltip: 'Toggle flashlight',
                                      isActive: torchOn,
                                      activeColor: const Color(0xFFFFD60A),
                                      onTap: () {
                                        HapticFeedback.selectionClick();
                                        _controller.toggleTorch();
                                      },
                                    ),
                                    if (canSwitchCamera)
                                      const SizedBox(width: 8),
                                  ],
                                  if (canSwitchCamera)
                                    _GlassCircleButton(
                                      icon: CupertinoIcons.camera_rotate,
                                      tooltip: 'Switch camera',
                                      onTap: () {
                                        HapticFeedback.selectionClick();
                                        _controller.switchCamera();
                                      },
                                    ),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),

                // Inline Status Feedback Pill (just below scan frame)
                if (_statusMessage != null)
                  Positioned(
                    top: scanRect.bottom + 14,
                    left: 24,
                    right: 24,
                    child: Center(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        child: _GlassPill(
                          key: ValueKey(_statusMessage),
                          tintColor: _scanSucceeded
                              ? AppTheme.onlineGreen.withValues(alpha: 0.30)
                              : _statusIsError
                                  ? const Color(0xFFFF453A)
                                      .withValues(alpha: 0.28)
                                  : null,
                          borderColor: _scanSucceeded
                              ? AppTheme.onlineGreen.withValues(alpha: 0.65)
                              : _statusIsError
                                  ? const Color(0xFFFF453A)
                                      .withValues(alpha: 0.60)
                                  : null,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _scanSucceeded
                                    ? CupertinoIcons.check_mark_circled_solid
                                    : _statusIsError
                                        ? CupertinoIcons.exclamationmark_circle
                                        : CupertinoIcons.info_circle,
                                size: 15,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Text(
                                  _statusMessage!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                // Bottom Guidance & Action Dock
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        20,
                        8,
                        20,
                        isLandscape ? 12 : 20,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!isLandscape) ...[
                                Text(
                                  'Align the QR code inside the frame',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.94),
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Scanning opens a chat or group invite automatically',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.66),
                                    fontSize: 12.5,
                                  ),
                                ),
                                const SizedBox(height: 16),
                              ],
                              ValueListenableBuilder<MobileScannerState>(
                                valueListenable: _controller,
                                builder: (context, state, _) {
                                  return _BottomGlassDock(
                                    isAnalyzingImage: _isAnalyzingImage,
                                    canZoom: state.isRunning,
                                    zoomLabel: _zoomLabels[_zoomStep],
                                    onPickPhoto: _pickAndAnalyzePhoto,
                                    onCycleZoom: _cycleZoom,
                                    onOpenMyQr: currentUserId != null
                                        ? _openMyQr
                                        : null,
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ScannerViewfinderOverlay extends StatelessWidget {
  final Rect scanRect;
  final Animation<double> scanLineAnimation;
  final bool scanSucceeded;

  const _ScannerViewfinderOverlay({
    required this.scanRect,
    required this.scanLineAnimation,
    required this.scanSucceeded,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        CustomPaint(
          painter: _ViewfinderPainter(
            scanRect: scanRect,
            accentColor:
                scanSucceeded ? AppTheme.onlineGreen : AppTheme.primaryColor,
            scanSucceeded: scanSucceeded,
          ),
        ),
        if (!scanSucceeded)
          Positioned.fromRect(
            rect: scanRect,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: AnimatedBuilder(
                animation: scanLineAnimation,
                builder: (context, _) {
                  final t = Curves.easeInOutSine.transform(
                    scanLineAnimation.value,
                  );
                  final travel = scanRect.height - 36;
                  return Stack(
                    children: [
                      Positioned(
                        top: 16 + (travel * t),
                        left: 14,
                        right: 14,
                        child: Container(
                          height: 2.5,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(99),
                            gradient: LinearGradient(
                              colors: [
                                AppTheme.primaryColor.withValues(alpha: 0.0),
                                AppTheme.primaryColor.withValues(alpha: 0.95),
                                Colors.white.withValues(alpha: 0.95),
                                AppTheme.primaryColor.withValues(alpha: 0.95),
                                AppTheme.primaryColor.withValues(alpha: 0.0),
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: AppTheme.primaryColor
                                    .withValues(alpha: 0.65),
                                blurRadius: 12,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          )
        else
          Positioned.fromRect(
            rect: scanRect,
            child: Center(
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: AppTheme.onlineGreen.withValues(alpha: 0.92),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.onlineGreen.withValues(alpha: 0.45),
                      blurRadius: 20,
                    ),
                  ],
                ),
                child: const Icon(
                  CupertinoIcons.check_mark,
                  color: Colors.white,
                  size: 34,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ViewfinderPainter extends CustomPainter {
  final Rect scanRect;
  final Color accentColor;
  final bool scanSucceeded;

  _ViewfinderPainter({
    required this.scanRect,
    required this.accentColor,
    required this.scanSucceeded,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final fullPath = Path()..addRect(Offset.zero & size);
    final cutoutRRect = RRect.fromRectAndRadius(
      scanRect,
      const Radius.circular(26),
    );
    final cutoutPath = Path()..addRRect(cutoutRRect);

    final scrimPath = Path.combine(
      PathOperation.difference,
      fullPath,
      cutoutPath,
    );

    canvas.drawPath(
      scrimPath,
      Paint()..color = Colors.black.withValues(alpha: 0.58),
    );

    // Subtle glass border around cutout
    canvas.drawRRect(
      cutoutRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = Colors.white.withValues(alpha: scanSucceeded ? 0.5 : 0.20),
    );

    // Corner brackets
    final bracketPaint = Paint()
      ..color = accentColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.2
      ..strokeCap = StrokeCap.round;

    const r = 26.0;
    const arm = 26.0;
    final l = scanRect.left;
    final t = scanRect.top;
    final ri = scanRect.right;
    final b = scanRect.bottom;

    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(l, t + r + arm)
        ..lineTo(l, t + r)
        ..arcToPoint(Offset(l + r, t), radius: const Radius.circular(r))
        ..lineTo(l + r + arm, t),
      bracketPaint,
    );

    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(ri - r - arm, t)
        ..lineTo(ri - r, t)
        ..arcToPoint(Offset(ri, t + r), radius: const Radius.circular(r))
        ..lineTo(ri, t + r + arm),
      bracketPaint,
    );

    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(ri, b - r - arm)
        ..lineTo(ri, b - r)
        ..arcToPoint(Offset(ri - r, b), radius: const Radius.circular(r))
        ..lineTo(ri - r - arm, b),
      bracketPaint,
    );

    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(l + r + arm, b)
        ..lineTo(l + r, b)
        ..arcToPoint(Offset(l, b - r), radius: const Radius.circular(r))
        ..lineTo(l, b - r - arm),
      bracketPaint,
    );
  }

  @override
  bool shouldRepaint(_ViewfinderPainter oldDelegate) {
    return oldDelegate.scanRect != scanRect ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.scanSucceeded != scanSucceeded;
  }
}

class _GlassCircleButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isActive;
  final Color? activeColor;

  const _GlassCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isActive = false,
    this.activeColor,
  });

  @override
  Widget build(BuildContext context) {
    final active = activeColor ?? AppTheme.primaryColor;
    return Tooltip(
      message: tooltip,
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Material(
            color: isActive
                ? active.withValues(alpha: 0.25)
                : Colors.black.withValues(alpha: 0.42),
            shape: CircleBorder(
              side: BorderSide(
                color: isActive
                    ? active.withValues(alpha: 0.65)
                    : Colors.white.withValues(alpha: 0.18),
                width: 0.8,
              ),
            ),
            child: InkWell(
              onTap: onTap,
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: 42,
                height: 42,
                child: Icon(
                  icon,
                  size: 20,
                  color: isActive ? active : Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassPill extends StatelessWidget {
  final Widget child;
  final Color? tintColor;
  final Color? borderColor;

  const _GlassPill({
    super.key,
    required this.child,
    this.tintColor,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(99),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: tintColor ?? Colors.black.withValues(alpha: 0.44),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: borderColor ?? Colors.white.withValues(alpha: 0.18),
              width: 0.8,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _BottomGlassDock extends StatelessWidget {
  final bool isAnalyzingImage;
  final bool canZoom;
  final String zoomLabel;
  final VoidCallback onPickPhoto;
  final VoidCallback onCycleZoom;
  final VoidCallback? onOpenMyQr;

  const _BottomGlassDock({
    required this.isAnalyzingImage,
    required this.canZoom,
    required this.zoomLabel,
    required this.onPickPhoto,
    required this.onCycleZoom,
    this.onOpenMyQr,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF1C1C1E).withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.16),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              Expanded(
                child: _DockActionButton(
                  icon: CupertinoIcons.photo_on_rectangle,
                  label: isAnalyzingImage ? 'Reading...' : 'Photos',
                  isLoading: isAnalyzingImage,
                  onTap: isAnalyzingImage ? null : onPickPhoto,
                ),
              ),
              _DockDivider(),
              Expanded(
                child: _DockActionButton(
                  icon: CupertinoIcons.zoom_in,
                  label: 'Zoom $zoomLabel',
                  enabled: canZoom,
                  onTap: canZoom ? onCycleZoom : null,
                ),
              ),
              if (onOpenMyQr != null) ...[
                _DockDivider(),
                Expanded(
                  child: _DockActionButton(
                    icon: CupertinoIcons.qrcode,
                    label: 'My QR',
                    onTap: onOpenMyQr,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DockDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 0.6,
      height: 28,
      color: Colors.white.withValues(alpha: 0.14),
    );
  }
}

class _DockActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool enabled;
  final bool isLoading;

  const _DockActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.enabled = true,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = enabled ? Colors.white : Colors.white.withValues(alpha: 0.38);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isLoading)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              else
                Icon(icon, size: 21, color: fg),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScannerLoadingView extends StatelessWidget {
  const _ScannerLoadingView();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CupertinoActivityIndicator(radius: 14, color: Colors.white),
          const SizedBox(height: 14),
          Text(
            'Starting camera...',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.75),
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _ScannerErrorView extends StatelessWidget {
  final MobileScannerException error;
  final VoidCallback onPickPhoto;
  final Future<bool> Function() onOpenSettings;
  final VoidCallback? onRetryPermission;

  const _ScannerErrorView({
    required this.error,
    required this.onPickPhoto,
    required this.onOpenSettings,
    this.onRetryPermission,
  });

  @override
  Widget build(BuildContext context) {
    final isPermissionDenied =
        error.errorCode == MobileScannerErrorCode.permissionDenied;

    return Container(
      color: const Color(0xFF0B0B0D),
      alignment: Alignment.center,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 72, 24, 96),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: const Color(0xFF1C1C1E),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.12),
              width: 0.8,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: (isPermissionDenied
                          ? AppTheme.primaryColor
                          : const Color(0xFFFF9F0A))
                      .withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isPermissionDenied
                      ? CupertinoIcons.camera_fill
                      : CupertinoIcons.exclamationmark_triangle_fill,
                  size: 26,
                  color: isPermissionDenied
                      ? AppTheme.primaryColor
                      : const Color(0xFFFF9F0A),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                isPermissionDenied
                    ? 'Camera Access Needed'
                    : 'Camera Unavailable',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                isPermissionDenied
                    ? (onRetryPermission != null
                        ? 'Allow camera access to scan SecureCalc profile QR codes, or import a QR screenshot from Photos.'
                        : 'Allow camera access in Settings to scan SecureCalc profile QR codes, or import a QR screenshot from Photos.')
                    : 'The camera could not be started (${error.errorCode.name}). You can still scan a QR code from your photo library.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.7),
                  fontSize: 13.5,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 20),
              if (isPermissionDenied && onRetryPermission != null) ...[
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: onRetryPermission,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryColor,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(CupertinoIcons.camera_fill, size: 18),
                    label: const Text(
                      'Allow Camera',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ] else if (isPermissionDenied) ...[
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: onOpenSettings,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryColor,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(CupertinoIcons.settings, size: 18),
                    label: const Text(
                      'Open Settings',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              SizedBox(
                width: double.infinity,
                height: 46,
                child: OutlinedButton.icon(
                  onPressed: onPickPhoto,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.22),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(
                    CupertinoIcons.photo_on_rectangle,
                    size: 18,
                  ),
                  label: const Text(
                    'Scan from Photos',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
          ),
        ),
      ),
    );
  }
}
