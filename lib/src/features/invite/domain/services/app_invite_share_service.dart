import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/app_invite_config.dart';

class AppInviteShareService {
  AppInviteShareService._();
  static final AppInviteShareService instance = AppInviteShareService._();

  Uint8List? _cachedPng;
  String? _cachedSignature;

  String get _currentSignature =>
      '${AppInviteConfig.appName}|${AppInviteConfig.androidPlayStoreUrl}|${AppInviteConfig.iosAppStoreUrl}';

  /// Captures the rendered features promo card widget into PNG bytes.
  Future<Uint8List?> captureFeatureCardPng(GlobalKey cardKey) async {
    final sig = _currentSignature;
    if (_cachedPng != null && _cachedSignature == sig) {
      return _cachedPng;
    }

    try {
      await WidgetsBinding.instance.endOfFrame;
      final renderObject = cardKey.currentContext?.findRenderObject();
      if (renderObject is! RenderRepaintBoundary) return null;

      if (renderObject.debugNeedsPaint) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }

      final ui.Image image = await renderObject.toImage(pixelRatio: 3.0);
      final ByteData? byteData = await image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      image.dispose();
      final bytes = byteData?.buffer.asUint8List();
      if (bytes != null) {
        _cachedPng = bytes;
        _cachedSignature = sig;
      }
      return bytes;
    } catch (e) {
      debugPrint('[AppInviteShareService] Capture PNG error: $e');
      return null;
    }
  }

  Future<File> _writeTempPromoFile(Uint8List bytes) async {
    final tempDir = await getTemporaryDirectory();
    final fileName =
        'securecalc_invite_${DateTime.now().millisecondsSinceEpoch}.png';
    final file = File('${tempDir.path}${Platform.pathSeparator}$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Opens the native OS Share Sheet with the dual-platform poster image
  /// and both Android & iOS invite links.
  Future<void> shareEverywhere({
    required GlobalKey cardKey,
    Rect? sharePositionOrigin,
  }) async {
    final text = AppInviteConfig.buildShareMessage();
    final subject = AppInviteConfig.shareSubject;
    final bytes = await captureFeatureCardPng(cardKey);

    if (bytes != null) {
      final file = await _writeTempPromoFile(bytes);
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(
              file.path,
              mimeType: 'image/png',
              name: file.path.split(Platform.pathSeparator).last,
            ),
          ],
          text: text,
          subject: subject,
          sharePositionOrigin: sharePositionOrigin,
        ),
      );
      return;
    }

    await SharePlus.instance.share(
      ShareParams(
        text: text,
        subject: subject,
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
  }
}
