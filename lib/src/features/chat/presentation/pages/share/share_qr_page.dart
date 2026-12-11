import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../../core/config/app_preferences.dart';
import '../../../../../core/theme/app_theme.dart';
import '../../../../../core/utils/app_toast.dart';
import '../../../../../core/widgets/ios_avatar.dart';
import '../../../domain/entities/chat_conversation.dart';
import '../../../domain/entities/chat_message.dart';
import '../../../domain/services/attachment_cache_service.dart';
import '../../../domain/services/bot_assistant_service.dart';
import '../../../domain/services/local_chat_storage.dart';
import '../../../domain/services/outgoing_attachment_manager.dart';
import '../../../domain/services/server_api_service.dart';

class _QrCardTheme {
  final String name;
  final List<Color> frameGradient;
  final Color eyeColor;
  final Color moduleColor;
  final Color badgeBg;

  const _QrCardTheme({
    required this.name,
    required this.frameGradient,
    required this.eyeColor,
    required this.moduleColor,
    required this.badgeBg,
  });
}

const List<_QrCardTheme> _qrThemes = [
  _QrCardTheme(
    name: 'Ocean',
    frameGradient: [Color(0xFF007AFF), Color(0xFF0A4FD5)],
    eyeColor: Color(0xFF0066EE),
    moduleColor: Color(0xFF0D1B2A),
    badgeBg: Color(0xFFEAF3FF),
  ),
  _QrCardTheme(
    name: 'Indigo',
    frameGradient: [Color(0xFF6366F1), Color(0xFF4338CA)],
    eyeColor: Color(0xFF4F46E5),
    moduleColor: Color(0xFF151430),
    badgeBg: Color(0xFFEEF2FF),
  ),
  _QrCardTheme(
    name: 'Emerald',
    frameGradient: [Color(0xFF10B981), Color(0xFF047857)],
    eyeColor: Color(0xFF059669),
    moduleColor: Color(0xFF06281E),
    badgeBg: Color(0xFFECFDF5),
  ),
  _QrCardTheme(
    name: 'Graphite',
    frameGradient: [Color(0xFF3A3A3C), Color(0xFF141416)],
    eyeColor: Color(0xFF1C1C1E),
    moduleColor: Color(0xFF09090B),
    badgeBg: Color(0xFFF2F2F7),
  ),
];

class ShareQrPage extends StatefulWidget {
  final String title;
  final String subtitle;
  final String shareLink;
  final String? shareWebUrl;
  final String? displayName;
  final String? avatarPath;
  final Future<Map<String, String?>?> Function()? onResetInvite;

  const ShareQrPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.shareLink,
    this.shareWebUrl,
    this.displayName,
    this.avatarPath,
    this.onResetInvite,
  });

  @override
  State<ShareQrPage> createState() => _ShareQrPageState();
}

class _ShareQrPageState extends State<ShareQrPage> {
  final GlobalKey _qrCardKey = GlobalKey();

  int _selectedThemeIndex = 0;
  bool _isSharingImage = false;
  bool _isDownloadingImage = false;
  bool _isSendingToChat = false;
  bool _isResettingInvite = false;
  bool _copiedLink = false;
  String? _resolvedLocalAvatar;
  Timer? _copyResetTimer;
  late String _shareLink;
  String? _shareWebUrl;

  bool get _isGroupInvite => _shareLink.startsWith('securecalc://join');

  String get _effectiveDisplayName {
    if (widget.displayName != null && widget.displayName!.trim().isNotEmpty) {
      return widget.displayName!.trim();
    }
    if (_isGroupInvite) {
      return widget.title;
    }
    final userName = ServerApiService.instance.currentUser?.name.trim() ?? '';
    if (userName.isNotEmpty) return userName;
    final prefName = AppPreferences.getDisplayName().trim();
    if (prefName.isNotEmpty && prefName != 'Profile') return prefName;
    return 'SecureCalc User';
  }

  String? get _rawAvatarPath {
    if (widget.avatarPath != null && widget.avatarPath!.trim().isNotEmpty) {
      return widget.avatarPath!.trim();
    }
    if (_isGroupInvite) return null;
    final serverAvatar =
        ServerApiService.instance.currentUser?.avatarUrl.trim() ?? '';
    if (serverAvatar.isNotEmpty) return serverAvatar;
    final prefAvatar = AppPreferences.getProfileImagePath()?.trim() ?? '';
    return prefAvatar.isNotEmpty ? prefAvatar : null;
  }

  String get _fallbackShareWebLink => _shareLink
      .replaceFirst(
        'securecalc://',
        'https://realragnardev-dot-com.github.io/deep/?',
      )
      .replaceFirst('chat?', '')
      .replaceFirst('join?', '');

  String get _effectiveShareWebLink {
    final explicit = _shareWebUrl?.trim() ?? '';
    return explicit.isNotEmpty ? explicit : _fallbackShareWebLink;
  }

  @override
  void initState() {
    super.initState();
    _shareLink = widget.shareLink;
    _shareWebUrl = widget.shareWebUrl;
    _resolveAvatarLocally();
  }

  @override
  void didUpdateWidget(covariant ShareQrPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shareLink != widget.shareLink ||
        oldWidget.shareWebUrl != widget.shareWebUrl) {
      _shareLink = widget.shareLink;
      _shareWebUrl = widget.shareWebUrl;
    }
  }

  @override
  void dispose() {
    _copyResetTimer?.cancel();
    super.dispose();
  }

  Future<void> _resolveAvatarLocally() async {
    final resolved = resolveAvatarUrl(_rawAvatarPath);
    if (resolved == null) return;

    if (!resolved.startsWith('http://') && !resolved.startsWith('https://')) {
      if (File(resolved).existsSync() && mounted) {
        setState(() => _resolvedLocalAvatar = resolved);
      }
      return;
    }

    final cachedSync =
        AttachmentCacheService.instance.resolveLocalPathSync(resolved);
    if (cachedSync != null && File(cachedSync).existsSync()) {
      if (mounted) setState(() => _resolvedLocalAvatar = cachedSync);
      return;
    }

    final cachedAsync =
        await AttachmentCacheService.instance.resolveLocalPath(resolved);
    if (cachedAsync != null && File(cachedAsync).existsSync() && mounted) {
      setState(() => _resolvedLocalAvatar = cachedAsync);
    }
  }

  Future<Uint8List?> _captureQrCardPng() async {
    try {
      await WidgetsBinding.instance.endOfFrame;
      final renderObject = _qrCardKey.currentContext?.findRenderObject();
      if (renderObject is! RenderRepaintBoundary) return null;

      if (renderObject.debugNeedsPaint) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }

      final ui.Image image = await renderObject.toImage(pixelRatio: 3.0);
      final ByteData? byteData =
          await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return byteData?.buffer.asUint8List();
    } catch (e) {
      debugPrint('[ShareQrPage] Capture QR error: $e');
      return null;
    }
  }

  String _sanitizedFileBase() {
    final clean = _effectiveDisplayName
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return clean.isEmpty ? 'securecalc_qr' : 'securecalc_${clean}_qr';
  }

  Future<void> _shareQrImage() async {
    if (_isSharingImage) return;
    HapticFeedback.mediumImpact();
    setState(() => _isSharingImage = true);

    try {
      final bytes = await _captureQrCardPng();
      if (bytes == null) {
        AppToast.show('Could not prepare QR image.', isError: true);
        return;
      }

      final tempDir = await getTemporaryDirectory();
      final fileName =
          '${_sanitizedFileBase()}_${DateTime.now().millisecondsSinceEpoch}.png';
      final file = File('${tempDir.path}${Platform.pathSeparator}$fileName');
      await file.writeAsBytes(bytes, flush: true);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'image/png', name: fileName)],
          text: _isGroupInvite
              ? 'Scan this QR code or open this link to join "$_effectiveDisplayName" on SecureCalc:\n$_effectiveShareWebLink'
              : 'Scan my QR code or open this link to connect on SecureCalc:\n$_effectiveShareWebLink',
          subject: _isGroupInvite
              ? 'SecureCalc Group QR'
              : 'SecureCalc Profile QR',
        ),
      );
    } catch (e) {
      debugPrint('[ShareQrPage] Share image error: $e');
      AppToast.show('Unable to share QR code image.', isError: true);
    } finally {
      if (mounted) setState(() => _isSharingImage = false);
    }
  }

  Future<void> _downloadQrImage() async {
    if (_isDownloadingImage) return;
    HapticFeedback.mediumImpact();
    setState(() => _isDownloadingImage = true);

    try {
      final bytes = await _captureQrCardPng();
      if (bytes == null) {
        AppToast.show('Could not generate QR image.', isError: true);
        return;
      }

      final baseName = _sanitizedFileBase();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final fileName = '${baseName}_$ts.png';

      File? savedFile;
      if (Platform.isAndroid) {
        final publicDownloads = Directory('/storage/emulated/0/Download');
        if (publicDownloads.existsSync()) {
          try {
            final candidate = File(
              '${publicDownloads.path}${Platform.pathSeparator}$fileName',
            );
            await candidate.writeAsBytes(bytes, flush: true);
            savedFile = candidate;
          } catch (_) {
            savedFile = null;
          }
        }
      }

      if (savedFile == null) {
        Directory? targetDir;
        try {
          targetDir = await getDownloadsDirectory();
        } catch (_) {}
        targetDir ??= await getApplicationDocumentsDirectory();
        if (!targetDir.existsSync()) {
          await targetDir.create(recursive: true);
        }
        final candidate = File(
          '${targetDir.path}${Platform.pathSeparator}$fileName',
        );
        await candidate.writeAsBytes(bytes, flush: true);
        savedFile = candidate;
      }

      if (!mounted) return;
      AppToast.show(
        Platform.isAndroid
            ? 'QR saved to Downloads: ${savedFile.path.split(Platform.pathSeparator).last}'
            : 'QR image saved: ${savedFile.path.split(Platform.pathSeparator).last}',
      );
    } catch (e) {
      debugPrint('[ShareQrPage] Download error: $e');
      AppToast.show('Failed to save QR image.', isError: true);
    } finally {
      if (mounted) setState(() => _isDownloadingImage = false);
    }
  }

  Future<void> _sendQrImageToChat() async {
    if (_isSendingToChat) return;
    HapticFeedback.selectionClick();
    setState(() => _isSendingToChat = true);

    Uint8List? bytes;
    try {
      bytes = await _captureQrCardPng();
    } finally {
      if (mounted) setState(() => _isSendingToChat = false);
    }

    if (!mounted || bytes == null) {
      AppToast.show('Could not capture QR image.', isError: true);
      return;
    }

    final selectedChats = await showModalBottomSheet<List<ChatConversation>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (_) => const _SendQrToChatSheet(),
    );

    if (selectedChats == null || selectedChats.isEmpty || !mounted) return;

    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final attachDir = Directory(
        '${docsDir.path}${Platform.pathSeparator}chat_attachments',
      );
      if (!attachDir.existsSync()) {
        await attachDir.create(recursive: true);
      }

      final fileName = '${_sanitizedFileBase()}.png';
      const caption = 'Scan my QR code to connect on SecureCalc';

      for (final conv in selectedChats) {
        final stagedFile = File(
          '${attachDir.path}${Platform.pathSeparator}out_${DateTime.now().microsecondsSinceEpoch}_$fileName',
        );
        await stagedFile.writeAsBytes(bytes, flush: true);

        final localMsgId =
            'local_upload_${DateTime.now().millisecondsSinceEpoch}_${math.Random().nextInt(9999)}';
        final now = DateTime.now();

        final localMsg = ChatMessage(
          id: localMsgId,
          senderId: 'user',
          content: caption,
          timestamp: now,
          type: 'image/png',
          mediaUrl: stagedFile.path,
          fileName: fileName,
          status: 'sending',
          isRead: false,
          isDelivered: false,
        );

        await LocalChatStorage.instance.saveMessage(
          deviceId: conv.id,
          peerName: conv.name,
          message: localMsg,
          peerUserId: conv.peerUserId,
        );

        OutgoingAttachmentManager.instance.enqueue(
          OutgoingJob(
            localId: localMsgId,
            chatId: conv.id,
            peerName: conv.name,
            peerUserId: conv.peerUserId,
            file: stagedFile,
            fileName: fileName,
            fileType: 'image/png',
            messageText: caption,
            secretKey: 'chat_key_${conv.id}',
            localTimestamp: now,
            isHd: true,
          ),
        );
      }

      AppToast.show(
        selectedChats.length == 1
            ? 'QR image sent to ${selectedChats.first.name}'
            : 'QR image sent to ${selectedChats.length} chats',
      );
    } catch (e) {
      debugPrint('[ShareQrPage] Send to chat error: $e');
      AppToast.show('Failed to send QR image to chat.', isError: true);
    }
  }

  Future<void> _copyCode() async {
    HapticFeedback.selectionClick();
    final copyValue = _isGroupInvite ? _effectiveShareWebLink : _shareLink;
    await Clipboard.setData(ClipboardData(text: copyValue));
    if (!mounted) return;
    _copyResetTimer?.cancel();
    setState(() => _copiedLink = true);
    AppToast.show(
      _isGroupInvite
          ? 'Invite link copied to clipboard'
          : 'Profile code copied to clipboard',
    );
    _copyResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copiedLink = false);
    });
  }

  Future<void> _confirmAndResetInvite() async {
    final handler = widget.onResetInvite;
    if (handler == null || _isResettingInvite) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Reset QR Link?'),
        content: const Text('Old QR codes and links stop working.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isResettingInvite = true);
    try {
      final result = await handler();
      if (!mounted || result == null) return;
      final newUrl = result['invite_url']?.trim();
      final newWebUrl = result['invite_web_url']?.trim();
      setState(() {
        if (newUrl != null && newUrl.isNotEmpty) {
          _shareLink = newUrl;
        }
        if (newWebUrl != null && newWebUrl.isNotEmpty) {
          _shareWebUrl = newWebUrl;
        }
      });
      AppToast.show('Invite link reset');
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    } finally {
      if (mounted) setState(() => _isResettingInvite = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = _qrThemes[_selectedThemeIndex];
    final activeAccent = theme.frameGradient.first;
    final media = MediaQuery.of(context);

    return Scaffold(
      backgroundColor:
          isDark ? AppTheme.darkBackground : AppTheme.lightBackground,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Subtle ambient background glow matching the selected QR theme
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -0.45),
                    radius: 1.05,
                    colors: [
                      activeAccent.withValues(alpha: isDark ? 0.18 : 0.12),
                      (isDark
                              ? AppTheme.darkBackground
                              : AppTheme.lightBackground)
                          .withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),

          SafeArea(
            child: Column(
              children: [
                // Top Bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        tooltip: 'Back',
                        icon: Icon(
                          CupertinoIcons.back,
                          color: AppTheme.primaryText(isDark),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          widget.title,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: AppTheme.primaryText(isDark),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: _copyCode,
                        tooltip: 'Copy code',
                        icon: Icon(
                          _copiedLink
                              ? CupertinoIcons.check_mark_circled_solid
                              : CupertinoIcons.doc_on_clipboard,
                          size: 21,
                          color: _copiedLink
                              ? AppTheme.onlineGreen
                              : AppTheme.primaryText(isDark),
                        ),
                      ),
                    ],
                  ),
                ),

                // Scrollable Adaptive Content
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final isCompactHeight = constraints.maxHeight < 560;
                      final qrSide = math
                          .min(
                            constraints.maxWidth - 96,
                            isCompactHeight ? 195.0 : 236.0,
                          )
                          .clamp(176.0, 248.0);

                      return SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          20,
                          isCompactHeight ? 6 : 12,
                          20,
                          math.max(20, media.padding.bottom + 12),
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.subtitle,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    height: 1.35,
                                    color: AppTheme.secondaryText(isDark),
                                  ),
                                ),
                                SizedBox(height: isCompactHeight ? 14 : 20),

                                // Shareable Premium QR Card
                                RepaintBoundary(
                                  key: _qrCardKey,
                                  child: _PremiumQrCard(
                                    theme: theme,
                                    qrData: _shareLink,
                                    qrSide: qrSide,
                                    displayName: _effectiveDisplayName,
                                    isGroupInvite: _isGroupInvite,
                                    rawAvatarPath: _rawAvatarPath,
                                    localAvatarPath: _resolvedLocalAvatar,
                                  ),
                                ),

                                SizedBox(height: isCompactHeight ? 14 : 18),

                                // Color Theme Selector Pills
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: List.generate(_qrThemes.length, (i) {
                                    final item = _qrThemes[i];
                                    final selected = i == _selectedThemeIndex;
                                    return Semantics(
                                      button: true,
                                      selected: selected,
                                      label: '${item.name} theme',
                                      child: GestureDetector(
                                        onTap: () {
                                          HapticFeedback.selectionClick();
                                          setState(() => _selectedThemeIndex = i);
                                        },
                                        child: AnimatedContainer(
                                          duration:
                                              const Duration(milliseconds: 200),
                                          margin: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                          ),
                                          padding: const EdgeInsets.all(3),
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: selected
                                                  ? item.frameGradient.first
                                                  : Colors.transparent,
                                              width: 2,
                                            ),
                                          ),
                                          child: Container(
                                            width: 24,
                                            height: 24,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              gradient: LinearGradient(
                                                colors: item.frameGradient,
                                                begin: Alignment.topLeft,
                                                end: Alignment.bottomRight,
                                              ),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: item.frameGradient.first
                                                      .withValues(alpha: 0.28),
                                                  blurRadius: 6,
                                                  offset: const Offset(0, 2),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }),
                                ),

                                SizedBox(height: isCompactHeight ? 16 : 22),

                                // Primary Actions: Share QR Image + Send in Chat
                                Row(
                                  children: [
                                    Expanded(
                                      child: _PrimaryActionButton(
                                        icon: CupertinoIcons.share,
                                        label: 'Share QR',
                                        isLoading: _isSharingImage,
                                        gradient: theme.frameGradient,
                                        onTap: _shareQrImage,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: _SecondaryActionButton(
                                        icon: CupertinoIcons.paperplane_fill,
                                        label: 'Send Image',
                                        isLoading: _isSendingToChat,
                                        isDark: isDark,
                                        accentColor: activeAccent,
                                        onTap: _sendQrImageToChat,
                                      ),
                                    ),
                                  ],
                                ),

                                const SizedBox(height: 12),

                                // Secondary Utility Row: Download + Copy Code
                                Row(
                                  children: [
                                    Expanded(
                                      child: _CompactUtilityTile(
                                        icon:
                                            CupertinoIcons.arrow_down_to_line,
                                        label: _isDownloadingImage
                                            ? 'Saving...'
                                            : 'Download',
                                        isLoading: _isDownloadingImage,
                                        isDark: isDark,
                                        onTap: _downloadQrImage,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: _CompactUtilityTile(
                                        icon: _copiedLink
                                            ? CupertinoIcons.check_mark
                                            : CupertinoIcons.doc_on_clipboard,
                                        label: _copiedLink
                                            ? 'Copied!'
                                            : (_isGroupInvite
                                                  ? 'Copy Link'
                                                  : 'Copy Code'),
                                        isDark: isDark,
                                        accentColor: _copiedLink
                                            ? AppTheme.onlineGreen
                                            : null,
                                        onTap: _copyCode,
                                      ),
                                    ),
                                  ],
                                ),
                                if (widget.onResetInvite != null) ...[
                                  const SizedBox(height: 12),
                                  SizedBox(
                                    width: double.infinity,
                                    child: _CompactUtilityTile(
                                      icon: CupertinoIcons.refresh,
                                      label: _isResettingInvite
                                          ? 'Resetting QR...'
                                          : 'Reset QR Link',
                                      isLoading: _isResettingInvite,
                                      isDark: isDark,
                                      accentColor: Colors.redAccent,
                                      onTap: _confirmAndResetInvite,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PremiumQrCard extends StatelessWidget {
  final _QrCardTheme theme;
  final String qrData;
  final double qrSide;
  final String displayName;
  final bool isGroupInvite;
  final String? rawAvatarPath;
  final String? localAvatarPath;

  const _PremiumQrCard({
    required this.theme,
    required this.qrData,
    required this.qrSide,
    required this.displayName,
    required this.isGroupInvite,
    required this.rawAvatarPath,
    required this.localAvatarPath,
  });

  @override
  Widget build(BuildContext context) {
    final centerBadgeSize = (qrSide * 0.23).clamp(44.0, 60.0);

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        gradient: LinearGradient(
          colors: theme.frameGradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: theme.frameGradient.first.withValues(alpha: 0.28),
            blurRadius: 26,
            offset: const Offset(0, 14),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(14),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
        ),
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Card Identity Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: theme.badgeBg,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isGroupInvite
                        ? CupertinoIcons.person_3_fill
                        : CupertinoIcons.lock_shield_fill,
                    size: 14,
                    color: theme.eyeColor,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      isGroupInvite
                          ? 'SECURECALC GROUP'
                          : 'SECURECALC PROFILE',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.7,
                        color: theme.eyeColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              displayName,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 14),

            // High-Contrast Styled QR Code with Centered Profile Avatar / App Icon
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: const Color(0xFFE5E7EB),
                  width: 1,
                ),
              ),
              child: SizedBox(
                width: qrSide,
                height: qrSide,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    QrImageView(
                      data: qrData,
                      version: QrVersions.auto,
                      errorCorrectionLevel: QrErrorCorrectLevel.H,
                      size: qrSide,
                      padding: EdgeInsets.zero,
                      backgroundColor: Colors.white,
                      gapless: true,
                      eyeStyle: QrEyeStyle(
                        eyeShape: QrEyeShape.circle,
                        color: theme.eyeColor,
                      ),
                      dataModuleStyle: QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.circle,
                        color: theme.moduleColor,
                      ),
                    ),
                    _QrCenterAvatarBadge(
                      size: centerBadgeSize,
                      accentColor: theme.eyeColor,
                      isGroupInvite: isGroupInvite,
                      rawAvatarPath: rawAvatarPath,
                      localAvatarPath: localAvatarPath,
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: Image.asset(
                    'assets/icons/app_icon.png',
                    width: 18,
                    height: 18,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(width: 7),
                const Text(
                  'Scan with SecureCalc',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF64748B),
                    letterSpacing: -0.1,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _QrCenterAvatarBadge extends StatelessWidget {
  final double size;
  final Color accentColor;
  final bool isGroupInvite;
  final String? rawAvatarPath;
  final String? localAvatarPath;

  const _QrCenterAvatarBadge({
    required this.size,
    required this.accentColor,
    required this.isGroupInvite,
    required this.rawAvatarPath,
    required this.localAvatarPath,
  });

  @override
  Widget build(BuildContext context) {
    final innerSize = size - 8;
    final resolved = resolveAvatarUrl(rawAvatarPath);
    final isNetwork = resolved != null &&
        (resolved.startsWith('http://') || resolved.startsWith('https://'));

    Widget appIconFallback() => ClipOval(
          child: Image.asset(
            'assets/icons/app_icon.png',
            width: innerSize,
            height: innerSize,
            fit: BoxFit.cover,
          ),
        );

    Widget centerContent;
    if (isGroupInvite) {
      centerContent = appIconFallback();
    } else if (localAvatarPath != null && File(localAvatarPath!).existsSync()) {
      centerContent = ClipOval(
        child: Image.file(
          File(localAvatarPath!),
          width: innerSize,
          height: innerSize,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => appIconFallback(),
        ),
      );
    } else if (resolved != null && !isNetwork && File(resolved).existsSync()) {
      centerContent = ClipOval(
        child: Image.file(
          File(resolved),
          width: innerSize,
          height: innerSize,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => appIconFallback(),
        ),
      );
    } else if (resolved != null && isNetwork) {
      centerContent = ClipOval(
        child: Image.network(
          resolved,
          width: innerSize,
          height: innerSize,
          fit: BoxFit.cover,
          headers: ServerApiService.instance.authToken != null
              ? {
                  'Authorization':
                      'Bearer ${ServerApiService.instance.authToken}',
                }
              : null,
          errorBuilder: (_, _, _) => appIconFallback(),
        ),
      );
    } else {
      centerContent = appIconFallback();
    }

    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(
          color: accentColor.withValues(alpha: 0.22),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: centerContent,
    );
  }
}

class _PrimaryActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isLoading;
  final List<Color> gradient;
  final VoidCallback onTap;

  const _PrimaryActionButton({
    required this.icon,
    required this.label,
    required this.isLoading,
    required this.gradient,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        height: 52,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: gradient,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: gradient.first.withValues(alpha: 0.30),
              blurRadius: 12,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: InkWell(
          onTap: isLoading ? null : onTap,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (isLoading)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              else
                Icon(icon, size: 19, color: Colors.white),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SecondaryActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isLoading;
  final bool isDark;
  final Color accentColor;
  final VoidCallback onTap;

  const _SecondaryActionButton({
    required this.icon,
    required this.label,
    required this.isLoading,
    required this.isDark,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: accentColor.withValues(alpha: 0.35),
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: isLoading ? null : onTap,
        child: SizedBox(
          height: 52,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (isLoading)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: accentColor,
                  ),
                )
              else
                Icon(icon, size: 18, color: accentColor),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: accentColor,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactUtilityTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isDark;
  final bool isLoading;
  final Color? accentColor;
  final VoidCallback onTap;

  const _CompactUtilityTile({
    required this.icon,
    required this.label,
    required this.isDark,
    required this.onTap,
    this.isLoading = false,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    final fg = accentColor ?? AppTheme.primaryText(isDark);
    final border = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.06);

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: border, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: isLoading ? null : onTap,
        child: SizedBox(
          height: 46,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (isLoading)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                )
              else
                Icon(icon, size: 17, color: fg),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SendQrToChatSheet extends StatefulWidget {
  const _SendQrToChatSheet();

  @override
  State<_SendQrToChatSheet> createState() => _SendQrToChatSheetState();
}

class _SendQrToChatSheetState extends State<_SendQrToChatSheet> {
  final Set<String> _selectedIds = {};
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final isWide = media.size.width >= 600;
    final sheetBg = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);
    final cardBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final bottomInset = media.viewInsets.bottom;

    final bottomPadding = isWide
        ? (bottomInset > 0 ? bottomInset : media.padding.bottom) + 16
        : bottomInset;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isWide ? 16 : 0,
        0,
        isWide ? 16 : 0,
        bottomPadding,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.78),
        child: Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: isWide
                ? BorderRadius.circular(24)
                : const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            bottom: !isWide,
            child: ValueListenableBuilder<List<ChatConversation>>(
              valueListenable: LocalChatStorage.instance.conversationsNotifier,
              builder: (context, conversations, _) {
                final eligible = conversations.where((c) {
                  if (c.id == BotAssistantService.botId || c.isBlocked) {
                    return false;
                  }
                  if (int.tryParse(c.id) == null) return false;
                  if (_query.trim().isEmpty) return true;
                  return c.name
                      .toLowerCase()
                      .contains(_query.trim().toLowerCase());
                }).toList();

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 10),
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white24 : Colors.black12,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Send QR Image',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryText(isDark),
                              ),
                            ),
                          ),
                          if (_selectedIds.isNotEmpty)
                            FilledButton(
                              onPressed: () {
                                HapticFeedback.mediumImpact();
                                final targets = conversations
                                    .where((c) => _selectedIds.contains(c.id))
                                    .toList();
                                Navigator.of(context).pop(targets);
                              },
                              style: FilledButton.styleFrom(
                                backgroundColor: AppTheme.primaryColor,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 8,
                                ),
                              ),
                              child: Text('Send (${_selectedIds.length})'),
                            )
                          else
                            IconButton(
                              onPressed: () => Navigator.of(context).pop(),
                              icon: Icon(
                                CupertinoIcons.xmark,
                                size: 19,
                                color: AppTheme.secondaryText(isDark),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                      child: TextField(
                        onChanged: (v) => setState(() => _query = v),
                        style: TextStyle(color: AppTheme.primaryText(isDark)),
                        decoration: InputDecoration(
                          hintText: 'Search chats...',
                          prefixIcon: Icon(
                            CupertinoIcons.search,
                            size: 18,
                            color: AppTheme.secondaryText(isDark),
                          ),
                          filled: true,
                          fillColor: cardBg,
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    Flexible(
                      child: eligible.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.all(32),
                              child: Text(
                                'No matching chats found',
                                style: TextStyle(
                                  color: AppTheme.secondaryText(isDark),
                                ),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              physics: const BouncingScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                              itemCount: eligible.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 6),
                              itemBuilder: (context, index) {
                                final conv = eligible[index];
                                final isSelected =
                                    _selectedIds.contains(conv.id);
                                return Material(
                                  color: cardBg,
                                  borderRadius: BorderRadius.circular(14),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      setState(() {
                                        if (isSelected) {
                                          _selectedIds.remove(conv.id);
                                        } else {
                                          _selectedIds.add(conv.id);
                                        }
                                      });
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                      child: Row(
                                        children: [
                                          IosAvatar(
                                            name: conv.name,
                                            imagePath: conv.avatarUrl,
                                            size: 42,
                                            isOnline: conv.isOnline,
                                            showOnline: !conv.isGroup,
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Text(
                                              conv.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 15.5,
                                                fontWeight: FontWeight.w600,
                                                color: AppTheme.primaryText(
                                                    isDark),
                                              ),
                                            ),
                                          ),
                                          Icon(
                                            isSelected
                                                ? CupertinoIcons
                                                    .check_mark_circled_solid
                                                : CupertinoIcons.circle,
                                            color: isSelected
                                                ? AppTheme.primaryColor
                                                : AppTheme.secondaryText(isDark),
                                            size: 22,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
