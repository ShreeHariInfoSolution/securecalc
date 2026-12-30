import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'chat_theme/chat_theme_models.dart';

/// Native UIKit iOS 26 Apple Liquid Glass chat composer backed by
/// `UIGlassContainerEffect` + `UIGlassEffect` with native `UITextView`,
/// floating reply/edit glass banner, spring-merging GIF/Camera/Mic/Send
/// buttons, and interactive Apple Messages voice recording bars.
class IosLiquidGlassComposerShell extends StatefulWidget {
  final TextEditingController inputController;
  final FocusNode inputFocusNode;
  final bool isDark;
  final ChatThemeChromeColors? themeChrome;
  final double circleSize;
  final double gap;
  final double cornerRadius;
  final double extraTop;
  final bool menuOpen;
  final bool gifOpen;
  final bool isEditing;
  final bool hasBanner;
  final String bannerKind;
  final String bannerTitle;
  final String bannerSubtitle;
  final String? bannerThumbnailPath;
  final String voiceState;
  final int voiceElapsedMs;
  final bool voiceIsPaused;
  final double voiceDragDx;
  final double voiceCancelProgress;
  final double voiceLockProgress;
  final List<double> voiceLevels;
  final VoidCallback onPlusTap;
  final VoidCallback onGifTap;
  final VoidCallback onCameraTap;
  final VoidCallback onSendTap;
  final VoidCallback onCancelBanner;
  final ValueChanged<String> onTextChanged;
  final ValueChanged<double> onHeightChanged;
  final ValueChanged<Offset> onVoiceDown;
  final ValueChanged<Offset> onVoiceMove;
  final VoidCallback onVoiceUp;
  final VoidCallback onVoiceCancel;
  final VoidCallback onVoiceTogglePause;
  final VoidCallback onVoiceSend;

  const IosLiquidGlassComposerShell({
    super.key,
    required this.inputController,
    required this.inputFocusNode,
    required this.isDark,
    this.themeChrome,
    this.circleSize = 48.0,
    this.gap = 10.0,
    this.cornerRadius = 24.0,
    this.extraTop = 0.0,
    this.menuOpen = false,
    this.gifOpen = false,
    this.isEditing = false,
    this.hasBanner = false,
    this.bannerKind = 'reply',
    this.bannerTitle = '',
    this.bannerSubtitle = '',
    this.bannerThumbnailPath,
    this.voiceState = 'idle',
    this.voiceElapsedMs = 0,
    this.voiceIsPaused = false,
    this.voiceDragDx = 0.0,
    this.voiceCancelProgress = 0.0,
    this.voiceLockProgress = 0.0,
    this.voiceLevels = const [],
    required this.onPlusTap,
    required this.onGifTap,
    required this.onCameraTap,
    required this.onSendTap,
    required this.onCancelBanner,
    required this.onTextChanged,
    required this.onHeightChanged,
    required this.onVoiceDown,
    required this.onVoiceMove,
    required this.onVoiceUp,
    required this.onVoiceCancel,
    required this.onVoiceTogglePause,
    required this.onVoiceSend,
  });

  @override
  State<IosLiquidGlassComposerShell> createState() =>
      _IosLiquidGlassComposerShellState();
}

class _IosLiquidGlassComposerShellState
    extends State<IosLiquidGlassComposerShell> {
  static const String viewType =
      'com.shis.securecalc/liquid_glass_composer_shell';

  MethodChannel? _channel;
  late String _lastSyncedText = widget.inputController.text;
  bool _nativeFocused = false;
  bool _syncingFocusFromNative = false;

  @override
  void initState() {
    super.initState();
    widget.inputController.addListener(_handleControllerTextChanged);
    widget.inputFocusNode.addListener(_handleFocusNodeChanged);
  }

  void _handleControllerTextChanged() {
    final text = widget.inputController.text;
    if (text == _lastSyncedText) return;
    _lastSyncedText = text;
    _pushState();
  }

  void _handleFocusNodeChanged() {
    if (_syncingFocusFromNative) return;
    final hasFocus = widget.inputFocusNode.hasFocus;
    if (hasFocus && !_nativeFocused) {
      unawaited(_channel?.invokeMethod('focus'));
    } else if (!hasFocus && _nativeFocused) {
      unawaited(_channel?.invokeMethod('unfocus'));
    }
  }

  ChatThemeChromeColors get _effectiveChrome =>
      widget.themeChrome ??
      ChatThemeChromeColors.resolve(isDark: widget.isDark);

  Map<String, dynamic> _buildStateParams() {
    final chrome = _effectiveChrome;
    final levels = widget.voiceLevels.length > 80
        ? widget.voiceLevels.sublist(widget.voiceLevels.length - 80)
        : widget.voiceLevels;
    return <String, dynamic>{
      'isDark': widget.isDark,
      'useDarkChrome': chrome.useDarkChrome,
      'accentColor': chrome.readableAccent.toARGB32(),
      'sendColor': chrome.bubbleColor.toARGB32(),
      'sendForegroundColor': chrome.bubbleForeground.toARGB32(),
      'glassTintColor': chrome.iosComposerGlassTint.toARGB32(),
      'circleSize': widget.circleSize,
      'gap': widget.gap,
      'cornerRadius': widget.cornerRadius,
      'extraTop': widget.extraTop,
      'menuOpen': widget.menuOpen,
      'gifOpen': widget.gifOpen,
      'isEditing': widget.isEditing,
      'hasBanner': widget.hasBanner,
      'bannerKind': widget.bannerKind,
      'bannerTitle': widget.bannerTitle,
      'bannerSubtitle': widget.bannerSubtitle,
      'bannerThumbnailPath': widget.bannerThumbnailPath ?? '',
      'voiceState': widget.voiceState,
      'voiceElapsedMs': widget.voiceElapsedMs,
      'voiceIsPaused': widget.voiceIsPaused,
      'voiceDragDx': widget.voiceDragDx,
      'voiceCancelProgress': widget.voiceCancelProgress,
      'voiceLockProgress': widget.voiceLockProgress,
      'voiceLevels': levels,
      'text': widget.inputController.text,
    };
  }

  void _pushState() {
    unawaited(_channel?.invokeMethod('updateState', _buildStateParams()));
  }

  void _onPlatformViewCreated(int viewId) {
    final channel = MethodChannel('${viewType}_$viewId');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      switch (call.method) {
        case 'onPlusTap':
          widget.onPlusTap();
          break;
        case 'onGifTap':
          widget.onGifTap();
          break;
        case 'onCameraTap':
          widget.onCameraTap();
          break;
        case 'onSendTap':
          widget.onSendTap();
          break;
        case 'onCancelBanner':
          widget.onCancelBanner();
          break;
        case 'onTextChanged':
          final args = call.arguments;
          final text = (args is Map ? args['text'] as String? : null) ?? '';
          _lastSyncedText = text;
          if (widget.inputController.text != text) {
            widget.inputController.value = TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
            );
          }
          widget.onTextChanged(text);
          break;
        case 'onFocusChanged':
          final args = call.arguments;
          final focused = (args is Map ? args['focused'] as bool? : null) ?? false;
          _nativeFocused = focused;
          _syncingFocusFromNative = true;
          try {
            if (focused && !widget.inputFocusNode.hasFocus) {
              widget.inputFocusNode.requestFocus();
            } else if (!focused && widget.inputFocusNode.hasFocus) {
              widget.inputFocusNode.unfocus();
            }
          } finally {
            _syncingFocusFromNative = false;
          }
          break;
        case 'onHeightChanged':
          final args = call.arguments;
          final h = (args is Map ? args['pillHeight'] as num? : null)?.toDouble();
          if (h != null) {
            widget.onHeightChanged(h);
          }
          break;
        case 'onVoiceDown':
          final args = call.arguments as Map?;
          final x = (args?['x'] as num?)?.toDouble() ?? 0.0;
          final y = (args?['y'] as num?)?.toDouble() ?? 0.0;
          widget.onVoiceDown(Offset(x, y));
          break;
        case 'onVoiceMove':
          final args = call.arguments as Map?;
          final x = (args?['x'] as num?)?.toDouble() ?? 0.0;
          final y = (args?['y'] as num?)?.toDouble() ?? 0.0;
          widget.onVoiceMove(Offset(x, y));
          break;
        case 'onVoiceUp':
          widget.onVoiceUp();
          break;
        case 'onVoiceCancel':
          widget.onVoiceCancel();
          break;
        case 'onVoiceTogglePause':
          widget.onVoiceTogglePause();
          break;
        case 'onVoiceSend':
          widget.onVoiceSend();
          break;
      }
    });
    _pushState();
    if (widget.inputFocusNode.hasFocus && !_nativeFocused) {
      unawaited(channel.invokeMethod('focus'));
    }
  }

  @override
  void didUpdateWidget(covariant IosLiquidGlassComposerShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.inputController != widget.inputController) {
      oldWidget.inputController.removeListener(_handleControllerTextChanged);
      _lastSyncedText = widget.inputController.text;
      widget.inputController.addListener(_handleControllerTextChanged);
    }
    if (oldWidget.inputFocusNode != widget.inputFocusNode) {
      oldWidget.inputFocusNode.removeListener(_handleFocusNodeChanged);
      widget.inputFocusNode.addListener(_handleFocusNodeChanged);
    }

    if (oldWidget.isDark != widget.isDark ||
        oldWidget.themeChrome != widget.themeChrome ||
        oldWidget.circleSize != widget.circleSize ||
        oldWidget.gap != widget.gap ||
        oldWidget.cornerRadius != widget.cornerRadius ||
        oldWidget.extraTop != widget.extraTop ||
        oldWidget.menuOpen != widget.menuOpen ||
        oldWidget.gifOpen != widget.gifOpen ||
        oldWidget.isEditing != widget.isEditing ||
        oldWidget.hasBanner != widget.hasBanner ||
        oldWidget.bannerKind != widget.bannerKind ||
        oldWidget.bannerTitle != widget.bannerTitle ||
        oldWidget.bannerSubtitle != widget.bannerSubtitle ||
        oldWidget.bannerThumbnailPath != widget.bannerThumbnailPath ||
        oldWidget.voiceState != widget.voiceState ||
        oldWidget.voiceElapsedMs != widget.voiceElapsedMs ||
        oldWidget.voiceIsPaused != widget.voiceIsPaused ||
        oldWidget.voiceDragDx != widget.voiceDragDx ||
        oldWidget.voiceCancelProgress != widget.voiceCancelProgress ||
        oldWidget.voiceLockProgress != widget.voiceLockProgress ||
        !listEquals(oldWidget.voiceLevels, widget.voiceLevels)) {
      _pushState();
    }
  }

  @override
  void dispose() {
    widget.inputController.removeListener(_handleControllerTextChanged);
    widget.inputFocusNode.removeListener(_handleFocusNodeChanged);
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.inputFocusNode,
      child: UiKitView(
        viewType: viewType,
        layoutDirection: TextDirection.ltr,
        creationParams: _buildStateParams(),
        creationParamsCodec: const StandardMessageCodec(),
        hitTestBehavior: PlatformViewHitTestBehavior.translucent,
        gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
          Factory<EagerGestureRecognizer>(() => EagerGestureRecognizer()),
        },
        onPlatformViewCreated: _onPlatformViewCreated,
      ),
    );
  }
}
