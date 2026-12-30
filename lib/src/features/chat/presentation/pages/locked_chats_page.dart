import 'dart:async';
import 'dart:convert';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:securecalc/src/core/network/network_exceptions.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/utils/app_toast.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';
import 'package:securecalc/src/core/widgets/vault_edge_panel_wrapper.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/services/local_chat_storage.dart';

import '../../domain/models/server_models.dart';
import '../../domain/services/e2e_crypto_service.dart';
import '../../domain/services/server_api_service.dart';
import '../../domain/services/server_chat_manager.dart';
import '../../domain/utils/forward_marker.dart';
import '../widgets/conversation_tile.dart';
import '../widgets/locked_chat_pin_sheets.dart';
import '../widgets/sticker_picker_panel.dart';
import 'chat_detail_page.dart';

class LockedChatsPage extends StatefulWidget {
  final String lockPin;
  final ServerChatListPageModel? initialPage;
  final bool isDuressMode;

  const LockedChatsPage({
    super.key,
    this.lockPin = '',
    this.initialPage,
    this.isDuressMode = false,
  });

  /// Formats a human-readable last-message preview for a locked [ServerChatModel],
  /// decrypting ciphertext, stripping forward/envelope wrappers, and formatting
  /// attachments, locations, calls, stickers, and system updates cleanly.
  static String formatChatPreview(
    ServerChatModel chat, {
    ChatConversation? localConv,
  }) {
    final serverTime = DateTime.tryParse(
      chat.lastMessageCreatedAt ?? chat.updatedAt ?? '',
    )?.toLocal();
    final localTime = localConv != null
        ? (localConv.messages.isNotEmpty
            ? localConv.messages.last.timestamp
            : localConv.lastActivityAt)
        : null;
    final hasServerPayload = (chat.lastMessage?.trim().isNotEmpty == true) ||
        (chat.lastMessageCiphertext?.trim().isNotEmpty == true) ||
        (chat.lastMessageFilePath?.trim().isNotEmpty == true) ||
        (chat.lastMessageMsgType?.trim().isNotEmpty == true);
    final isLocalFresh = localConv != null &&
        (!hasServerPayload ||
            (localTime != null &&
                (serverTime == null || !localTime.isBefore(serverTime))));

    if (isLocalFresh) {
      final candidate = localConv.messages.isNotEmpty
          ? localConv.messages.last.previewText
          : localConv.lastMessage;
      final formattedLocal = _sanitizePreviewString(
        candidate,
        chatId: chat.id,
        msgType: chat.lastMessageMsgType,
        fileType: chat.lastMessageFileType,
        fileName: chat.lastMessageFileName,
        filePath: chat.lastMessageFilePath,
        callType: chat.lastMessageCallType,
        callStatus: chat.lastMessageCallStatus,
      );
      if (formattedLocal != null && formattedLocal.isNotEmpty) {
        return formattedLocal;
      }
    }

    if (chat.lastMessageIsDeleted) {
      return 'This message was deleted';
    }

    final msgType = chat.lastMessageMsgType?.toLowerCase().trim();
    if (msgType == 'location' || msgType == 'live_location') {
      final rawLoc = chat.lastMessage ?? '';
      final isLive = msgType == 'live_location' ||
          rawLoc.contains('"is_live":true') ||
          rawLoc.contains('"isLive":true');
      return isLive ? '📍 Live location' : '📍 Location';
    }

    final candidates = <String>[
      if (chat.lastMessage != null &&
          chat.lastMessage!.trim().isNotEmpty &&
          chat.lastMessage!.trim().toLowerCase() != 'null' &&
          chat.lastMessage!.trim() != '[Encrypted]')
        chat.lastMessage!,
      if (chat.lastMessageCiphertext != null &&
          chat.lastMessageCiphertext!.trim().isNotEmpty &&
          chat.lastMessageCiphertext!.trim().toLowerCase() != 'null')
        chat.lastMessageCiphertext!,
    ];

    String decryptedText = '';
    for (final rawCandidate in candidates) {
      final resolved = _decryptAndUnwrap(rawCandidate, chat.id);
      if (resolved.isNotEmpty && !resolved.startsWith('ENC:v1:')) {
        decryptedText = resolved;
        break;
      }
      if (decryptedText.isEmpty) {
        decryptedText = resolved;
      }
    }

    if (msgType == 'system') {
      final sanitized = _sanitizePreviewString(
        decryptedText,
        chatId: chat.id,
        msgType: 'system',
      );
      return (sanitized != null && sanitized.isNotEmpty)
          ? sanitized
          : 'Group update';
    }

    if (msgType == 'call' ||
        chat.lastMessageCallStatus != null ||
        chat.lastMessageCallType != null) {
      return _formatCallPreview(
        decryptedText: decryptedText,
        callType: chat.lastMessageCallType,
        callStatus: chat.lastMessageCallStatus,
      );
    }

    final attachmentPreview = _formatAttachmentPreview(
      filePath: chat.lastMessageFilePath,
      fileName: chat.lastMessageFileName,
      fileType: chat.lastMessageFileType,
      msgType: msgType,
      captionText: decryptedText,
    );
    if (attachmentPreview != null) {
      return attachmentPreview;
    }

    final sanitized = _sanitizePreviewString(
      decryptedText,
      chatId: chat.id,
      msgType: msgType,
      fileType: chat.lastMessageFileType,
      fileName: chat.lastMessageFileName,
      filePath: chat.lastMessageFilePath,
      callType: chat.lastMessageCallType,
      callStatus: chat.lastMessageCallStatus,
    );
    if (sanitized != null && sanitized.isNotEmpty) {
      return sanitized;
    }

    if (candidates.any((c) => c.trim().startsWith('ENC:v1:'))) {
      return 'Encrypted message';
    }

    return 'No messages yet';
  }

  static String _decryptAndUnwrap(String rawInput, int chatId) {
    final cleaned = cleanMessageContentString(rawInput);
    if (cleaned.isEmpty) return '';
    final secretKey = 'chat_key_$chatId';
    var decrypted = stripFwdMarker(
      E2eCryptoService.instance.decryptText(cleaned, secretKey),
    ).trim();

    if (decrypted.startsWith('{') && decrypted.endsWith('}')) {
      try {
        final decoded = jsonDecode(decrypted);
        if (decoded is Map) {
          final isLoc = decoded.containsKey('latitude') ||
              decoded.containsKey('longitude') ||
              decoded.containsKey('location_id');
          if (!isLoc) {
            final inner = decoded['ciphertext'] ??
                decoded['encrypted_message'] ??
                decoded['message'] ??
                decoded['text'] ??
                decoded['content'];
            if (inner != null &&
                inner.toString().trim().isNotEmpty &&
                inner.toString().trim().toLowerCase() != 'null') {
              decrypted = stripFwdMarker(
                E2eCryptoService.instance.decryptText(
                  inner.toString().trim(),
                  secretKey,
                ),
              ).trim();
            }
          }
        }
      } catch (_) {}
    }

    return decrypted;
  }

  static String? _sanitizePreviewString(
    String rawText, {
    required int chatId,
    String? msgType,
    String? fileType,
    String? fileName,
    String? filePath,
    String? callType,
    String? callStatus,
  }) {
    final text = rawText.trim();
    if (text.isEmpty || text.toLowerCase() == 'null') return null;

    if (text.startsWith('ENC:v1:')) {
      final decrypted = _decryptAndUnwrap(text, chatId);
      if (decrypted.isEmpty || decrypted.startsWith('ENC:v1:')) {
        return 'Encrypted message';
      }
      return _sanitizePreviewString(
        decrypted,
        chatId: chatId,
        msgType: msgType,
        fileType: fileType,
        fileName: fileName,
        filePath: filePath,
        callType: callType,
        callStatus: callStatus,
      );
    }

    final stripped = stripFwdMarker(text).trim();
    if (stripped.isEmpty) return null;

    if (stripped.startsWith('stk_') || fileType?.toLowerCase() == 'sticker') {
      for (final pack in StickerData.packs) {
        for (final sticker in pack.stickers) {
          if (sticker.id == stripped) {
            return '${sticker.emoji} Sticker';
          }
        }
      }
      return 'Sticker';
    }

    if (stripped.startsWith('{')) {
      try {
        final decoded = jsonDecode(stripped);
        if (decoded is Map) {
          if (decoded.containsKey('latitude') ||
              decoded.containsKey('longitude') ||
              decoded.containsKey('location_id')) {
            final isLive = decoded['is_live'] == true ||
                decoded['isLive'] == true ||
                msgType == 'live_location';
            return isLive ? '📍 Live location' : '📍 Location';
          }
          if (decoded.containsKey('call_type') ||
              decoded.containsKey('callType') ||
              decoded.containsKey('call_status') ||
              decoded.containsKey('callStatus') ||
              decoded.containsKey('call_id')) {
            return _formatCallPreview(
              decryptedText: (decoded['message'] ?? decoded['text'] ?? '').toString(),
              callType: (decoded['call_type'] ?? decoded['callType'] ?? callType)
                  ?.toString(),
              callStatus:
                  (decoded['call_status'] ?? decoded['callStatus'] ?? callStatus)
                      ?.toString(),
            );
          }
          final inner = decoded['message'] ??
              decoded['text'] ??
              decoded['content'] ??
              decoded['ciphertext'];
          if (inner != null &&
              inner.toString().trim().isNotEmpty &&
              inner.toString().trim().toLowerCase() != 'null') {
            return _sanitizePreviewString(
              _decryptAndUnwrap(inner.toString(), chatId),
              chatId: chatId,
              msgType: msgType,
              fileType: fileType,
              fileName: fileName,
              filePath: filePath,
              callType: callType,
              callStatus: callStatus,
            );
          }
          final attachmentFallback = _formatAttachmentPreview(
            filePath: (decoded['file_path'] ?? decoded['filePath'] ?? filePath)
                ?.toString(),
            fileName: (decoded['file_name'] ?? decoded['fileName'] ?? fileName)
                ?.toString(),
            fileType: (decoded['file_type'] ?? decoded['fileType'] ?? fileType)
                ?.toString(),
            msgType: (decoded['msg_type'] ?? decoded['msgType'] ?? msgType)
                ?.toString(),
            captionText: '',
          );
          if (attachmentFallback != null) return attachmentFallback;
          return 'Message';
        }
      } catch (_) {
        final unwrapped = cleanMessageContentString(stripped);
        if (unwrapped.isNotEmpty && unwrapped != stripped && !unwrapped.startsWith('{')) {
          return _sanitizePreviewString(
            unwrapped,
            chatId: chatId,
            msgType: msgType,
            fileType: fileType,
            fileName: fileName,
            filePath: filePath,
            callType: callType,
            callStatus: callStatus,
          );
        }
        return formatDisplayLastMessage(stripped).startsWith('{')
            ? 'Message'
            : formatDisplayLastMessage(stripped);
      }
    }

    return formatDisplayLastMessage(normalizeChatMessageText(stripped));
  }

  static String _formatCallPreview({
    required String decryptedText,
    String? callType,
    String? callStatus,
  }) {
    final lowerText = decryptedText.toLowerCase();
    final isVideo = (callType ?? '').toLowerCase() == 'video' ||
        lowerText.contains('video');
    final icon = isVideo ? '📹' : '📞';
    final status = (callStatus ?? '').toLowerCase().trim();
    final isMissed = status == 'missed' ||
        status == 'rejected' ||
        status == 'declined' ||
        status == 'no answer' ||
        status == 'cancelled' ||
        lowerText.contains('missed') ||
        lowerText.contains('declined') ||
        lowerText.contains('rejected') ||
        lowerText.contains('no answer');
    if (isMissed) {
      return '$icon Missed ${isVideo ? 'video' : 'voice'} call';
    }
    if (decryptedText.trim().isNotEmpty && !decryptedText.trim().startsWith('{')) {
      return '$icon ${normalizeChatMessageText(decryptedText.trim())}';
    }
    return '$icon ${isVideo ? 'Video call' : 'Voice call'}';
  }

  static String? _formatAttachmentPreview({
    String? filePath,
    String? fileName,
    String? fileType,
    String? msgType,
    required String captionText,
  }) {
    final hasFile = (filePath != null && filePath.trim().isNotEmpty) ||
        (fileName != null && fileName.trim().isNotEmpty);
    final mt = (msgType ?? '').toLowerCase().trim();
    final isMediaMsgType = mt == 'image' ||
        mt == 'photo' ||
        mt == 'video' ||
        mt == 'audio' ||
        mt == 'voice' ||
        mt == 'document' ||
        mt == 'file';

    if (!hasFile && !isMediaMsgType) return null;

    final inferred = (inferAttachmentType(
              fileType: fileType,
              fileName: fileName,
              filePath: filePath,
            ) ??
            mt)
        .toLowerCase();

    final cleanCaption = captionText.trim();
    final hasCustomCaption = cleanCaption.isNotEmpty &&
        !cleanCaption.startsWith('{') &&
        !cleanCaption.startsWith('ENC:v1:') &&
        cleanCaption != '[Attachment]' &&
        cleanCaption != 'Photo' &&
        cleanCaption != 'Video' &&
        cleanCaption != 'Sent a photo' &&
        cleanCaption != 'Sent a video' &&
        cleanCaption != 'Sent an attachment' &&
        !cleanCaption.startsWith('http://') &&
        !cleanCaption.startsWith('https://') &&
        !cleanCaption.startsWith('uploads/') &&
        !cleanCaption.startsWith('api/');

    if (inferred.contains('image') || mt == 'image' || mt == 'photo') {
      return hasCustomCaption ? '📷 Photo: $cleanCaption' : '📷 Photo';
    }
    if (inferred.contains('video') || mt == 'video') {
      return hasCustomCaption ? '🎥 Video: $cleanCaption' : '🎥 Video';
    }
    if (inferred.contains('audio') || mt == 'audio' || mt == 'voice') {
      return '🎙️ Voice message';
    }
    if (fileName != null && fileName.trim().isNotEmpty) {
      return '📄 ${fileName.trim()}';
    }
    return '📎 Attachment';
  }

  @override
  State<LockedChatsPage> createState() => _LockedChatsPageState();
}

class _LockedChatsPageState extends State<LockedChatsPage> {
  final ScrollController _scrollController = ScrollController();
  final List<ServerChatModel> _lockedChats = [];

  late String _activePin = widget.lockPin;
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  int _currentPage = 1;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    if (!widget.isDuressMode && widget.initialPage != null) {
      _lockedChats.addAll(widget.initialPage!.chats);
      _hasMore = widget.initialPage!.hasMore;
      _isLoading = false;
      _syncLockedToLocalStorage(widget.initialPage!.chats);
    } else {
      _fetchLockedChats();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.hasClients &&
        _scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 200) {
      _loadMoreLockedChats();
    }
  }

  void _syncLockedToLocalStorage(List<ServerChatModel> chats) {
    final lockedIds = chats.map((c) => c.id.toString()).toSet();
    final currentConvs = List<ChatConversation>.from(
      LocalChatStorage.instance.conversationsNotifier.value,
    );
    var updated = false;
    for (var i = 0; i < currentConvs.length; i++) {
      if (lockedIds.contains(currentConvs[i].id)) {
        if (!currentConvs[i].isLocked) {
          currentConvs[i] = currentConvs[i].copyWith(isLocked: true);
          updated = true;
        }
      }
    }
    if (updated) {
      unawaited(LocalChatStorage.instance.replaceConversations(currentConvs));
    }
  }

  Future<void> _fetchLockedChats() async {
    if (widget.isDuressMode) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _lockedChats.clear();
          _hasMore = false;
        });
      }
      return;
    }

    if (_activePin.isEmpty) {
      _activePin = ServerChatManager.instance.sessionLockPin ?? '';
    }
    if (_activePin.isEmpty) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    if (mounted) setState(() => _isLoading = true);

    try {
      _currentPage = 1;
      final res = await ServerApiService.instance.getLockedChats(
        pin: _activePin,
        page: 1,
        limit: 20,
      );
      if (mounted) {
        setState(() {
          _lockedChats.clear();
          _lockedChats.addAll(res.chats);
          _hasMore = res.hasMore;
          _isLoading = false;
        });
        _syncLockedToLocalStorage(res.chats);
      }
    } on ApiException catch (e) {
      debugPrint('[LockedChatsPage] Fetch API error: $e');
      if (mounted) {
        setState(() => _isLoading = false);
        AppToast.show(e.message, isError: true);
        if (e.statusCode == 401 || e.statusCode == 403 || e.isRateLimited) {
          ServerChatManager.instance.clearSessionLockPin();
          Navigator.of(context).pop();
        }
      }
    } catch (e) {
      debugPrint('[LockedChatsPage] Fetch error: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        AppToast.show('Failed to load locked chats', isError: true);
      }
    }
  }

  Future<void> _loadMoreLockedChats() async {
    if (widget.isDuressMode ||
        _isLoadingMore ||
        !_hasMore ||
        _activePin.isEmpty) {
      return;
    }

    if (mounted) setState(() => _isLoadingMore = true);

    try {
      final nextPage = _currentPage + 1;
      final res = await ServerApiService.instance.getLockedChats(
        pin: _activePin,
        page: nextPage,
        limit: 20,
      );
      if (mounted) {
        setState(() {
          _currentPage = nextPage;
          _lockedChats.addAll(res.chats);
          _hasMore = res.hasMore;
          _isLoadingMore = false;
        });
      }
    } catch (e) {
      debugPrint('[LockedChatsPage] Load more error: $e');
      if (mounted) {
        setState(() => _isLoadingMore = false);
      }
    }
  }

  String _getDisplayName(ServerChatModel chat) {
    if (chat.isGroup) {
      return (chat.groupName != null && chat.groupName!.isNotEmpty)
          ? chat.groupName!
          : 'Group Chat';
    }

    final currentUserId = ServerApiService.instance.currentUserId;
    final peer = chat.members.firstWhere(
      (m) => m.id != currentUserId,
      orElse: () => chat.members.isNotEmpty ? chat.members.first : UserModel(id: 0, name: 'Contact'),
    );

    return peer.name.isNotEmpty && !peer.name.startsWith('User #')
        ? peer.name
        : (peer.phone ?? peer.email ?? 'Contact');
  }

  String? _getDisplayAvatar(ServerChatModel chat) {
    if (chat.isGroup) {
      return chat.groupAvatar;
    }
    final currentUserId = ServerApiService.instance.currentUserId;
    final peer = chat.members.firstWhere(
      (m) => m.id != currentUserId,
      orElse: () => chat.members.isNotEmpty ? chat.members.first : UserModel(id: 0, name: ''),
    );
    return peer.avatar;
  }

  String _getDecryptedLastMessage(ServerChatModel chat) {
    final localConvs = LocalChatStorage.instance.conversationsNotifier.value;
    ChatConversation? matchedLocal;
    for (final c in localConvs) {
      if (c.id == chat.id.toString()) {
        matchedLocal = c;
        break;
      }
    }
    return LockedChatsPage.formatChatPreview(chat, localConv: matchedLocal);
  }

  String _formatChatTime(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';
    final parsed = DateTime.tryParse(raw)?.toLocal();
    if (parsed == null) return '';
    final now = DateTime.now();
    final day = DateTime(parsed.year, parsed.month, parsed.day);
    final today = DateTime(now.year, now.month, now.day);
    if (day == today) {
      final hour24 = parsed.hour;
      final hour = hour24 > 12 ? hour24 - 12 : (hour24 == 0 ? 12 : hour24);
      final min = parsed.minute.toString().padLeft(2, '0');
      final period = hour24 >= 12 ? 'PM' : 'AM';
      return '$hour:$min $period';
    }
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    if (parsed.year == now.year) return '${parsed.day}/${parsed.month}';
    return '${parsed.day}/${parsed.month}/${parsed.year}';
  }

  void _showChatOptionsDialog(ServerChatModel chat) {
    final displayName = _getDisplayName(chat);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showCupertinoModalPopup(
      context: context,
      builder: (modalContext) => CupertinoActionSheet(
        title: Text(
          displayName,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppTheme.primaryText(isDark),
          ),
        ),
        message: const Text('Choose an action for this locked conversation.'),
        actions: [
          CupertinoActionSheetAction(
            isDefaultAction: true,
            onPressed: () {
              Navigator.of(modalContext).pop();
              _unlockChat(chat);
            },
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(CupertinoIcons.lock_open, size: 20),
                SizedBox(width: 8),
                Text('Unlock Chat'),
              ],
            ),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(modalContext).pop(),
          child: const Text('Cancel'),
        ),
      ),
    );
  }

  Future<void> _unlockChat(ServerChatModel chat) async {
    final displayName = _getDisplayName(chat);
    final success = await LockedChatPinFlow.unlockChatWithFlow(
      context,
      chatId: chat.id,
      chatName: displayName,
      knownPin: _activePin.isNotEmpty ? _activePin : null,
    );
    if (success && mounted) {
      final latestPin = ServerChatManager.instance.sessionLockPin;
      setState(() {
        if (latestPin != null && latestPin.isNotEmpty) {
          _activePin = latestPin;
        }
        _lockedChats.removeWhere((c) => c.id == chat.id);
      });
    }
  }

  Future<void> _manageLockPin() async {
    final updated = await LockedChatPinFlow.showManagePinFlow(context);
    if (updated && mounted) {
      final latestPin = ServerChatManager.instance.sessionLockPin;
      if (latestPin != null && latestPin.isNotEmpty) {
        setState(() => _activePin = latestPin);
      }
    }
  }

  void _openChatDetail(ServerChatModel chat) async {
    final list = LocalChatStorage.instance.conversationsNotifier.value;
    final conv = list.firstWhere(
      (c) => c.id == chat.id.toString(),
      orElse: () => ChatConversation(
        backgroundUrl: chat.backgroundUrl,
        isBlocked: chat.isBlocked,
        myRole: chat.myRole,
        isCreator: chat.isCreator,
        id: chat.id.toString(),
        name: _getDisplayName(chat),
        avatarUrl: _getDisplayAvatar(chat) ?? '',
        lastMessage: _getDecryptedLastMessage(chat),
        lastMessageTime: '',
        isGroup: chat.isGroup,
        isLocked: true,
        messages: const [],
      ),
    );

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => VaultEdgePanelWrapper(
          isDuressMode: widget.isDuressMode,
          child: ChatDetailPage(conversation: conv),
        ),
      ),
    );

    _fetchLockedChats();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: AppTheme.chatCanvas(isDark),
      appBar: AppBar(
        backgroundColor: AppTheme.glassSurface(isDark),
        elevation: 0,
        leading: IconButton(
          icon: Icon(CupertinoIcons.chevron_left, color: AppTheme.primaryColor),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(CupertinoIcons.lock_fill, size: 18, color: AppTheme.primaryColor),
            const SizedBox(width: 8),
            Text(
              _lockedChats.isNotEmpty
                  ? 'Locked Chats (${_lockedChats.length})'
                  : 'Locked Chats',
              style: TextStyle(
                color: AppTheme.primaryText(isDark),
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          if (!widget.isDuressMode)
            IconButton(
              tooltip: 'Change Locked Chat PIN',
              icon: Icon(
                CupertinoIcons.lock_shield,
                color: AppTheme.primaryColor,
                size: 22,
              ),
              onPressed: _manageLockPin,
            ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CupertinoActivityIndicator(radius: 14))
          : _lockedChats.isEmpty
              ? RefreshIndicator(
                  onRefresh: _fetchLockedChats,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      SizedBox(
                        height: MediaQuery.of(context).size.height * 0.6,
                        child: Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: AppTheme.primaryColor.withValues(alpha: 0.12),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  CupertinoIcons.lock_fill,
                                  size: 44,
                                  color: AppTheme.primaryColor,
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'No Locked Chats',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.secondaryText(isDark),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Chats you lock will appear here.',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: AppTheme.secondaryText(isDark),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _fetchLockedChats,
                  child: ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: _lockedChats.length + (_isLoadingMore ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == _lockedChats.length) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(child: CupertinoActivityIndicator(radius: 12)),
                        );
                      }

                      final chat = _lockedChats[index];
                      final displayName = _getDisplayName(chat);
                      final avatarUrl = _getDisplayAvatar(chat);
                      final lastMsgText = _getDecryptedLastMessage(chat);
                      final timeText = _formatChatTime(
                        chat.lastMessageCreatedAt ?? chat.updatedAt,
                      );
                      final hasUnread = chat.unreadCount > 0;

                      return Column(
                        children: [
                          InkWell(
                            onLongPress: () => _showChatOptionsDialog(chat),
                            onTap: () => _openChatDetail(chat),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  IosAvatar(
                                    name: displayName,
                                    imagePath: avatarUrl,
                                    size: 52,
                                    showOnline: false,
                                    isGroup: chat.isGroup,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                displayName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: hasUnread
                                                      ? FontWeight.w700
                                                      : FontWeight.w600,
                                                  color: AppTheme.primaryText(
                                                    isDark,
                                                  ),
                                                  letterSpacing: -0.3,
                                                ),
                                              ),
                                            ),
                                            if (timeText.isNotEmpty) ...[
                                              const SizedBox(width: 8),
                                              Text(
                                                timeText,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: hasUnread
                                                      ? FontWeight.w600
                                                      : FontWeight.w400,
                                                  color: hasUnread
                                                      ? AppTheme.primaryColor
                                                      : AppTheme.secondaryText(
                                                          isDark,
                                                        ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: EmojiText(
                                                lastMsgText,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  color: hasUnread
                                                      ? AppTheme.primaryText(
                                                          isDark,
                                                        )
                                                      : AppTheme.secondaryText(
                                                          isDark,
                                                        ),
                                                  fontWeight: hasUnread
                                                      ? FontWeight.w500
                                                      : FontWeight.w400,
                                                ),
                                              ),
                                            ),
                                            if (hasUnread) ...[
                                              const SizedBox(width: 8),
                                              Container(
                                                constraints:
                                                    const BoxConstraints(
                                                  minWidth: 20,
                                                  minHeight: 20,
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 5.5,
                                                  vertical: 1.5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: AppTheme.primaryColor,
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                ),
                                                alignment: Alignment.center,
                                                child: Text(
                                                  chat.unreadCount > 99
                                                      ? '99+'
                                                      : '${chat.unreadCount}',
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    height: 1.1,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  GestureDetector(
                                    onTap: () => _unlockChat(chat),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 11,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.primaryColor
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            CupertinoIcons.lock_open,
                                            size: 13.5,
                                            color: AppTheme.primaryColor,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            'Unlock',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                              color: AppTheme.primaryColor,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    padding: const EdgeInsets.only(left: 4),
                                    constraints: const BoxConstraints(
                                      minWidth: 32,
                                      minHeight: 32,
                                    ),
                                    icon: Icon(
                                      CupertinoIcons.ellipsis,
                                      color: AppTheme.secondaryText(isDark),
                                      size: 19,
                                    ),
                                    onPressed: () =>
                                        _showChatOptionsDialog(chat),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (index < _lockedChats.length - 1)
                            Padding(
                              padding: const EdgeInsets.only(left: 80),
                              child: Divider(
                                height: 0.5,
                                thickness: 0.5,
                                color: AppTheme.listDivider(isDark),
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
