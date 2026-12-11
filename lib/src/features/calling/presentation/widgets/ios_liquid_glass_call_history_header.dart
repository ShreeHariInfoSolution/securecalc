import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

/// Native iOS Liquid Glass Call History floating header backed by UIKit
/// `UIGlassEffect` / `UIGlassContainerEffect` (iOS 26+) with Edit pill,
/// interactive `All | Missed` Liquid Glass droplet segmented pill, and circular
/// Filter button (with Clear All & filter popup menus).
class IosLiquidGlassCallHistoryHeader extends StatefulWidget {
  final String filter; // 'all' | 'missed'
  final bool isDark;
  final bool isSelectionMode;
  final int selectedCount;
  final int totalCount;
  final int missedCount;
  final bool allFilteredSelected;
  final String userName;
  final String? avatarPath;
  final String? authToken;
  final double topInset;
  final ValueChanged<String> onFilterChanged;
  final VoidCallback onSelectModeRequested;
  final VoidCallback onClearAllRequested;
  final VoidCallback onSelectAllToggle;
  final VoidCallback onDoneSelection;

  const IosLiquidGlassCallHistoryHeader({
    super.key,
    required this.filter,
    required this.isDark,
    required this.isSelectionMode,
    required this.selectedCount,
    required this.totalCount,
    required this.missedCount,
    required this.allFilteredSelected,
    required this.userName,
    this.avatarPath,
    this.authToken,
    this.topInset = 0,
    required this.onFilterChanged,
    required this.onSelectModeRequested,
    required this.onClearAllRequested,
    required this.onSelectAllToggle,
    required this.onDoneSelection,
  });

  @override
  State<IosLiquidGlassCallHistoryHeader> createState() =>
      _IosLiquidGlassCallHistoryHeaderState();
}

class _IosLiquidGlassCallHistoryHeaderState
    extends State<IosLiquidGlassCallHistoryHeader> {
  static const String viewType =
      'com.shis.securecalc/liquid_glass_call_history_header';

  MethodChannel? _channel;

  Map<String, dynamic> _buildStateParams() {
    return <String, dynamic>{
      'filter': widget.filter,
      'isDark': widget.isDark,
      'isSelectionMode': widget.isSelectionMode,
      'selectedCount': widget.selectedCount,
      'totalCount': widget.totalCount,
      'missedCount': widget.missedCount,
      'allFilteredSelected': widget.allFilteredSelected,
      'userName': widget.userName,
      'avatarPath': widget.avatarPath ?? '',
      'authToken': widget.authToken ?? '',
      'topInset': widget.topInset,
    };
  }

  void _onPlatformViewCreated(int viewId) {
    final channel = MethodChannel('${viewType}_$viewId');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      switch (call.method) {
        case 'onFilterChanged':
          final args = call.arguments;
          if (args is Map && args['filter'] is String) {
            widget.onFilterChanged(args['filter'] as String);
          }
          break;
        case 'onSelectModeRequested':
          widget.onSelectModeRequested();
          break;
        case 'onClearAllRequested':
          widget.onClearAllRequested();
          break;
        case 'onSelectAllToggle':
          widget.onSelectAllToggle();
          break;
        case 'onDoneSelection':
          widget.onDoneSelection();
          break;
      }
    });
  }

  @override
  void didUpdateWidget(covariant IosLiquidGlassCallHistoryHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filter != widget.filter ||
        oldWidget.isDark != widget.isDark ||
        oldWidget.isSelectionMode != widget.isSelectionMode ||
        oldWidget.selectedCount != widget.selectedCount ||
        oldWidget.totalCount != widget.totalCount ||
        oldWidget.missedCount != widget.missedCount ||
        oldWidget.allFilteredSelected != widget.allFilteredSelected ||
        oldWidget.userName != widget.userName ||
        oldWidget.avatarPath != widget.avatarPath ||
        oldWidget.authToken != widget.authToken ||
        oldWidget.topInset != widget.topInset) {
      unawaited(
        _channel?.invokeMethod('updateState', _buildStateParams()),
      );
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final headerHeight = widget.topInset + 56.0;
    final fadeHeight = headerHeight + 24.0;

    return SizedBox(
      height: headerHeight,
      width: double.infinity,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Progressive top-to-bottom frosted blur + gradient scrim
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: fadeHeight,
            child: IgnorePointer(
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black,
                    Colors.black,
                    Color(0x99000000),
                    Colors.transparent,
                  ],
                  stops: [0.0, 0.44, 0.76, 1.0],
                ).createShader(bounds),
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.0, 0.42, 0.78, 1.0],
                          colors: widget.isDark
                              ? [
                                  const Color(0xFF0A0A0C).withValues(alpha: 0.92),
                                  const Color(0xFF101012).withValues(alpha: 0.76),
                                  const Color(0xFF121214).withValues(alpha: 0.36),
                                  const Color(0xFF121214).withValues(alpha: 0.0),
                                ]
                              : [
                                  const Color(0xFFF6F6F9).withValues(alpha: 0.94),
                                  const Color(0xFFF4F4F8).withValues(alpha: 0.78),
                                  const Color(0xFFF2F2F7).withValues(alpha: 0.38),
                                  const Color(0xFFF2F2F7).withValues(alpha: 0.0),
                                ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Native iOS Liquid Glass pills (Edit, All|Missed, Filter).
          // Give 16pt extra bottom headroom so the hold-to-magnify glass lens
          // can expand vertically beyond the 44pt capsule without clipping;
          // Swift's point(inside:) keeps hits strictly inside the pills.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            bottom: -16,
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
          ),
        ],
      ),
    );
  }
}
