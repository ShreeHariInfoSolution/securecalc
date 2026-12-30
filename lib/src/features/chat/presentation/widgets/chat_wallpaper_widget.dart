import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import '../../../../core/config/shared_chat_theme.dart';

import 'package:flutter/material.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/features/chat/domain/services/server_api_service.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

String? resolveBackgroundUrl(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final trimmed = raw.trim();
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    return trimmed;
  }

  final apiBase = ServerApiService.baseUrl.replaceFirst(RegExp(r'/+$'), '');
  final origin = apiBase.replaceFirst(RegExp(r'/api$'), '');

  if (trimmed.startsWith('/calculatorchat/')) {
    return Uri.parse(apiBase).resolve(trimmed).toString();
  }
  if (trimmed.startsWith('/api/')) return '$origin$trimmed';
  if (trimmed.startsWith('/files/')) return '$apiBase$trimmed';
  if (trimmed.startsWith('/uploads/')) return '$origin$trimmed';
  if (trimmed.startsWith('/')) {
    if (trimmed.contains('/data/') || trimmed.contains('/storage/')) {
      return trimmed;
    }
    return '$origin$trimmed';
  }

  final clean = trimmed.replaceFirst(RegExp(r'^/+'), '');
  if (clean.startsWith('api/')) return '$origin/$clean';
  if (clean.startsWith('files/')) return '$apiBase/$clean';
  if (clean.startsWith('uploads/')) return '$origin/$clean';

  if (RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(trimmed) ||
      trimmed.startsWith('/data/') ||
      trimmed.startsWith('/storage/') ||
      trimmed.startsWith('/Users/')) {
    return trimmed;
  }
  return '$apiBase/files/$clean';
}

class ChatWallpaperWidget extends StatelessWidget {
  final String? chatId;
  final bool isDark;
  final String? backgroundUrl;
  final double? dimOverride;

  const ChatWallpaperWidget({
    super.key,
    this.chatId,
    required this.isDark,
    this.backgroundUrl,
    this.dimOverride,
  });

  @override
  Widget build(BuildContext context) {
    final id = chatId;
    if (id == null) return _buildLayers(context, SharedChatTheme.empty);
    return ValueListenableBuilder<SharedChatTheme>(
      valueListenable: SharedChatThemes.active.listen(id),
      builder: (context, theme, _) => _buildLayers(context, theme),
    );
  }

  Widget _buildLayers(BuildContext context, SharedChatTheme theme) {
    final url = resolveBackgroundUrl(AppPreferences.chatBackground(chatId, backgroundUrl));
    if (url == null) return _personal();
    final cacheId = '${SharedChatThemes.active.accountId}|$chatId|${theme.version}|$url';
    return Stack(
      fit: StackFit.expand,
      children: [
        _personal(),
        _CachedBackground(
          key: ValueKey(cacheId),
          cacheId: cacheId,
          url: url,
          dim: dimOverride ?? AppPreferences.getWallpaperDim(chatId: chatId),
        ),
      ],
    );
  }

  Widget _personal() {
    return ValueListenableBuilder<String>(
      valueListenable: AppPreferences.chatWallpaperNotifier,
      builder: (context, _, _) {
        final type = AppPreferences.getWallpaperType(chatId: chatId);
        final customPath = AppPreferences.getWallpaperPath(chatId: chatId);
        final dim = AppPreferences.getWallpaperDim(chatId: chatId);

        Widget content;

        if (type == 'custom' &&
            customPath != null &&
            customPath.isNotEmpty &&
            File(customPath).existsSync()) {
          content = Image.file(
            File(customPath),
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            errorBuilder: (context, error, stackTrace) =>
                Container(color: AppTheme.chatCanvas(isDark)),
          );
        } else if (type.startsWith('preset_')) {
          content = buildPresetWallpaper(type, isDark);
        } else {
          return Container(color: AppTheme.chatCanvas(isDark));
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            content,
            // Dimming overlay for optimal readability
            if (dim > 0.0)
              Container(color: Colors.black.withValues(alpha: dim)),
          ],
        );
      },
    );
  }

  static Widget buildPresetWallpaper(String type, bool isDark) {
    switch (type) {
      case 'preset_1': // Midnight Mesh
        return _AmbientMeshWallpaper(
          colors: const [
            Color(0xFF090D1F),
            Color(0xFF17184A),
            Color(0xFF0A4D8C),
          ],
          topGlow: const Color(0xFF38BDF8),
          bottomGlow: const Color(0xFF6366F1),
        );
      case 'preset_2': // Sunset Glow
        return _AmbientMeshWallpaper(
          colors: const [
            Color(0xFF280D36),
            Color(0xFF6F1639),
            Color(0xFFB83344),
            Color(0xFFEE7B54),
          ],
          topGlow: const Color(0xFFFF8A65),
          bottomGlow: const Color(0xFF9C27B0),
        );
      case 'preset_3': // Emerald Forest
        return _AmbientMeshWallpaper(
          colors: const [
            Color(0xFF032119),
            Color(0xFF064E3B),
            Color(0xFF0D7C5F),
          ],
          topGlow: const Color(0xFF34D399),
          bottomGlow: const Color(0xFF065F46),
        );
      case 'preset_4': // Cyberpunk Neon
        return _AmbientMeshWallpaper(
          colors: const [
            Color(0xFF1B0230),
            Color(0xFF4A0A54),
            Color(0xFFA91079),
          ],
          topGlow: const Color(0xFFEC4899),
          bottomGlow: const Color(0xFF06B6D4),
        );
      case 'preset_5': // Royal Velvet
        return _AmbientMeshWallpaper(
          colors: const [
            Color(0xFF12002B),
            Color(0xFF2D0659),
            Color(0xFF4C1D95),
          ],
          topGlow: const Color(0xFFA78BFA),
          bottomGlow: const Color(0xFF6D28D9),
        );
      case 'preset_6': // Arctic Aurora
        return _AmbientMeshWallpaper(
          colors: const [
            Color(0xFF041C2C),
            Color(0xFF0B3C49),
            Color(0xFF16697A),
          ],
          topGlow: const Color(0xFF2DD4BF),
          bottomGlow: const Color(0xFF38BDF8),
        );
      case 'preset_7': // Ocean Dusk
        return _AmbientMeshWallpaper(
          colors: isDark
              ? const [Color(0xFF0A192F), Color(0xFF112240), Color(0xFF1D4ED8)]
              : const [Color(0xFF0F2B46), Color(0xFF1E4E79), Color(0xFF2B7A9E)],
          topGlow: const Color(0xFF60A5FA),
          bottomGlow: const Color(0xFF2563EB),
        );
      case 'preset_8': // Rose Quartz
        return _AmbientMeshWallpaper(
          colors: isDark
              ? const [Color(0xFF2C1022), Color(0xFF52183A), Color(0xFF7D244E)]
              : const [Color(0xFF4B1D3F), Color(0xFF8C2F5B), Color(0xFFC2597C)],
          topGlow: const Color(0xFFF472B6),
          bottomGlow: const Color(0xFFFB7185),
        );
      case 'preset_9': // Obsidian Slate
        return _AmbientMeshWallpaper(
          colors: isDark
              ? const [Color(0xFF0B0D10), Color(0xFF181C23), Color(0xFF262C36)]
              : const [Color(0xFF1F242D), Color(0xFF323946), Color(0xFF4B5563)],
          topGlow: const Color(0xFF94A3B8),
          bottomGlow: const Color(0xFF475569),
        );
      default:
        return Container(color: AppTheme.chatCanvas(isDark));
    }
  }
}

class _AmbientMeshWallpaper extends StatelessWidget {
  final List<Color> colors;
  final Color topGlow;
  final Color bottomGlow;

  const _AmbientMeshWallpaper({
    required this.colors,
    required this.topGlow,
    required this.bottomGlow,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors,
            ),
          ),
        ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.75, -0.70),
                radius: 1.05,
                colors: [
                  topGlow.withValues(alpha: 0.28),
                  topGlow.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.80, 0.72),
                radius: 1.15,
                colors: [
                  bottomGlow.withValues(alpha: 0.24),
                  bottomGlow.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CachedBackground extends StatefulWidget {
  final String url;
  final String cacheId;
  final double dim;
  const _CachedBackground({super.key, required this.url, required this.cacheId, required this.dim});

  @override
  State<_CachedBackground> createState() => _CachedBackgroundState();
}

class _CachedBackgroundState extends State<_CachedBackground> {
  late final Future<File?> _image = _load();

  Future<File?> _load() async {
    try {
      final uri = Uri.parse(widget.url);
      if (uri.scheme != 'https' && uri.scheme != 'http') return null;
      final api = ServerApiService.instance;
      final token = api.authToken;
      final key = sha256.convert(utf8.encode(widget.cacheId));
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/wallpaper_$key');
      if (await file.exists()) return file;
      final response = await http.get(uri, headers: {
        if (uri.origin == Uri.parse(ServerApiService.baseUrl).origin && token != null) ...{
          'Authorization': 'Bearer $token',
          'X-Chat-Theme-Version': '1',
        },
      }).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) return null;
      final tmp = File('${file.path}.${DateTime.now().microsecondsSinceEpoch}');
      await tmp.writeAsBytes(response.bodyBytes);
      return await tmp.rename(file.path);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<File?>(
    future: _image,
    builder: (context, snap) {
      final file = snap.data;
      if (file == null) return const SizedBox.shrink();
      return Image.file(file, fit: BoxFit.cover,
        color: Colors.black.withValues(alpha: widget.dim),
        colorBlendMode: BlendMode.srcATop,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    },
  );
}
