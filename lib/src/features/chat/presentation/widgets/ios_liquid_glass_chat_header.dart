import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

class IosLiquidGlassChatHeaderMenuItem {
  final String id;
  final String title;
  final String sfSymbol;
  final bool isDestructive;

  const IosLiquidGlassChatHeaderMenuItem({
    required this.id,
    required this.title,
    required this.sfSymbol,
    this.isDestructive = false,
  });

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'title': title,
      'sfSymbol': sfSymbol,
      'isDestructive': isDestructive,
    };
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is IosLiquidGlassChatHeaderMenuItem &&
            other.id == id &&
            other.title == title &&
            other.sfSymbol == sfSymbol &&
            other.isDestructive == isDestructive);
  }

  @override
  int get hashCode => Object.hash(id, title, sfSymbol, isDestructive);
}

/// Native iOS Liquid Glass chat screen header backed by UIKit `UIGlassEffect` /
/// `UIGlassContainerEffect` (iOS 26+) with back pill (plus unread count badge),
/// central profile pill that spring-morphs into a Liquid Glass popup menu, and
/// right-side Video + Voice call glass pill.
class IosLiquidGlassChatHeader extends StatefulWidget {
  final String chatName;
  final String? avatarPath;
  final String? authToken;
  final String statusText;
  final String statusKind; // 'typing', 'online', 'offline', 'none'
  final int unreadCount;
  final bool isDark;
  final bool showVideoCall;
  final bool showVoiceCall;
  final double topInset;
  final List<IosLiquidGlassChatHeaderMenuItem> menuItems;
  final VoidCallback onBackTap;
  final VoidCallback? onVideoCallTap;
  final VoidCallback? onVoiceCallTap;
  final ValueChanged<String> onMenuAction;

  const IosLiquidGlassChatHeader({
    super.key,
    required this.chatName,
    this.avatarPath,
    this.authToken,
    this.statusText = '',
    this.statusKind = 'none',
    this.unreadCount = 0,
    required this.isDark,
    this.showVideoCall = true,
    this.showVoiceCall = true,
    this.topInset = 0,
    required this.menuItems,
    required this.onBackTap,
    this.onVideoCallTap,
    this.onVoiceCallTap,
    required this.onMenuAction,
  });

  @override
  State<IosLiquidGlassChatHeader> createState() =>
      _IosLiquidGlassChatHeaderState();
}

class _IosLiquidGlassChatHeaderState extends State<IosLiquidGlassChatHeader> {
  static const String viewType = 'com.shis.securecalc/liquid_glass_chat_header';

  MethodChannel? _channel;

  Map<String, dynamic> _buildStateParams() {
    return <String, dynamic>{
      'chatName': widget.chatName,
      'avatarPath': widget.avatarPath ?? '',
      'authToken': widget.authToken ?? '',
      'statusText': widget.statusText,
      'statusKind': widget.statusKind,
      'unreadCount': widget.unreadCount,
      'isDark': widget.isDark,
      'showVideoCall': widget.showVideoCall,
      'showVoiceCall': widget.showVoiceCall,
      'topInset': widget.topInset,
      'menuItems': widget.menuItems.map((item) => item.toMap()).toList(),
    };
  }

  void _onPlatformViewCreated(int viewId) {
    final channel = MethodChannel('${viewType}_$viewId');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      switch (call.method) {
        case 'onBackTap':
          widget.onBackTap();
          break;
        case 'onVideoCallTap':
          widget.onVideoCallTap?.call();
          break;
        case 'onVoiceCallTap':
          widget.onVoiceCallTap?.call();
          break;
        case 'onMenuAction':
          final args = call.arguments;
          if (args is Map && args['action'] is String) {
            widget.onMenuAction(args['action'] as String);
          }
          break;
      }
    });
  }

  @override
  void didUpdateWidget(covariant IosLiquidGlassChatHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatName != widget.chatName ||
        oldWidget.avatarPath != widget.avatarPath ||
        oldWidget.authToken != widget.authToken ||
        oldWidget.statusText != widget.statusText ||
        oldWidget.statusKind != widget.statusKind ||
        oldWidget.unreadCount != widget.unreadCount ||
        oldWidget.isDark != widget.isDark ||
        oldWidget.showVideoCall != widget.showVideoCall ||
        oldWidget.showVoiceCall != widget.showVoiceCall ||
        oldWidget.topInset != widget.topInset ||
        !listEquals(oldWidget.menuItems, widget.menuItems)) {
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
          // Top-to-bottom progressive frosted blur + gradient scrim (high at top -> 0 at bottom)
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

          // Native iOS Liquid Glass pills (Back, Profile, Video + Voice Call)
          Positioned.fill(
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
