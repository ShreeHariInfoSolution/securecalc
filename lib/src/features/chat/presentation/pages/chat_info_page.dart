import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/network/network_exceptions.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/utils/app_toast.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';

import '../../domain/entities/chat_conversation.dart';
import '../../domain/entities/chat_message.dart';
import '../../domain/models/server_models.dart';
import '../../domain/services/chat_media_downloader.dart';
import '../../domain/services/local_chat_storage.dart';
import '../../domain/services/server_api_service.dart';
import '../../domain/services/server_chat_manager.dart';
import '../../domain/services/socket_chat_service.dart';
import '../utils/group_avatar_picker.dart';
import '../widgets/app_video_player.dart';
import '../widgets/locked_chat_pin_sheets.dart';
import '../widgets/photo_gallery_viewer.dart';
import 'chat_media_gallery_page.dart';
import 'chat_wallpaper_page.dart';
import 'join_requests_page.dart';
import 'share/share_qr_page.dart';
import 'starred_messages_page.dart';

class _LocalPreviewMedia {
  final String id;
  final String fileName;
  final String rawUrl;
  final String fileType;
  final DateTime createdAt;
  final bool isMe;
  final String folder; // 'image', 'video', 'audio', 'doc'

  const _LocalPreviewMedia({
    required this.id,
    required this.fileName,
    required this.rawUrl,
    required this.fileType,
    required this.createdAt,
    required this.isMe,
    required this.folder,
  });

  String get fullUrl {
    if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
      return rawUrl;
    }
    if (File(rawUrl).existsSync()) return rawUrl;
    return resolveAvatarUrl(rawUrl) ?? rawUrl;
  }
}

class ChatInfoPage extends StatefulWidget {
  final ChatConversation conversation;

  const ChatInfoPage({super.key, required this.conversation});

  @override
  State<ChatInfoPage> createState() => _ChatInfoPageState();
}

class _ChatInfoPageState extends State<ChatInfoPage> {
  ServerChatModel? _details;
  bool _loading = true;
  bool _clearingChat = false;
  bool _leavingGroup = false;
  bool _deletingGroup = false;
  bool _resettingInvite = false;
  String? _error;

  // Paginated / searchable members state
  final TextEditingController _memberSearchController = TextEditingController();
  Timer? _memberSearchDebounce;
  List<UserModel> _paginatedMembers = [];
  bool _loadingMembers = false;
  bool _loadingMoreMembers = false;
  bool _hasMoreMembers = false;
  int _membersPage = 1;
  bool _usingPaginatedMembers = false;

  // Media preview strip state
  List<_LocalPreviewMedia> _mediaItems = [];
  bool _loadingMedia = true;

  late int _disappearType;
  late bool _isBlocked;
  bool _blockingUser = false;
  late bool _isLocked;
  bool _lockingChat = false;

  final List<StreamSubscription> _subs = [];

  int? get _chatId => int.tryParse(widget.conversation.id);
  bool get _isGroup => _details?.isGroup ?? widget.conversation.isGroup;

  bool get _isMyCreator =>
      _details?.isCreator ?? widget.conversation.isCreator;

  bool get _isMyAdmin {
    if (_isMyCreator) return true;
    final role = (_details?.myRole ?? widget.conversation.myRole)?.toLowerCase();
    if (role == 'admin') return true;
    final myId = ServerApiService.instance.currentUserId;
    if (myId != null && _details != null) {
      for (final m in _details!.members) {
        if (m.id == myId) return m.isAdmin;
      }
    }
    return widget.conversation.isGroupAdmin;
  }

  String get _effectiveJoinMode =>
      _details?.joinMode ?? widget.conversation.joinMode;

  bool get _canSeeInvite {
    if (!_isGroup) return false;
    final hasInvite = (_details?.inviteCode ?? '').isNotEmpty ||
        (_details?.inviteUrl ?? '').isNotEmpty;
    if (!hasInvite && !_isMyAdmin) return false;
    if (_isMyAdmin) return true;
    return _effectiveJoinMode == 'anyone' &&
        (_details?.inviteCode ?? '').isNotEmpty;
  }

  @override
  void initState() {
    super.initState();
    _disappearType = widget.conversation.disappearType;
    _isBlocked = widget.conversation.isBlocked;
    _isLocked = widget.conversation.isLocked;
    _memberSearchController.addListener(_onMemberSearchChanged);
    _subscribeLiveEvents();
    Future.microtask(() async {
      await _loadDetails();
      await _loadMedia();
    });
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _memberSearchDebounce?.cancel();
    _memberSearchController.removeListener(_onMemberSearchChanged);
    _memberSearchController.dispose();
    super.dispose();
  }

  int? _extractEventChatId(Map<String, dynamic> event) {
    final raw =
        event['chat_head_id'] ??
        event['chatHeadId'] ??
        event['chat_id'] ??
        event['chatId'] ??
        event['id'];
    return int.tryParse(raw?.toString() ?? '');
  }

  void _subscribeLiveEvents() {
    _subs.add(
      ServerChatManager.instance.onGroupUpdated.listen((event) {
        if (_extractEventChatId(event) != _chatId || !mounted) return;
        unawaited(_loadDetails(silent: true));
      }),
    );
    _subs.add(
      ServerChatManager.instance.onGroupMembersUpdated.listen((event) {
        if (_extractEventChatId(event) != _chatId || !mounted) return;
        unawaited(_loadDetails(silent: true));
      }),
    );
    _subs.add(
      ServerChatManager.instance.onGroupRoleUpdated.listen((event) {
        if (_extractEventChatId(event) != _chatId || !mounted) return;
        unawaited(_loadDetails(silent: true));
      }),
    );
    _subs.add(
      ServerChatManager.instance.onGroupJoinRequest.listen((event) {
        if (_extractEventChatId(event) != _chatId || !mounted) return;
        unawaited(_loadDetails(silent: true));
      }),
    );
    _subs.add(
      ServerChatManager.instance.onGroupJoinRequestReviewed.listen((event) {
        if (_extractEventChatId(event) != _chatId || !mounted) return;
        unawaited(_loadDetails(silent: true));
      }),
    );
    _subs.add(
      ServerChatManager.instance.onGroupRemoved.listen((event) async {
        if (_extractEventChatId(event) != _chatId || !mounted) return;
        await LocalChatStorage.instance.deleteConversation(
          widget.conversation.id,
        );
        if (!mounted) return;
        AppToast.show('You are no longer in this group');
        Navigator.of(context).pop('left_group');
      }),
    );
    _subs.add(
      SocketChatService.instance.onReconnected.listen((_) {
        if (mounted) {
          unawaited(_loadDetails(silent: true));
        }
      }),
    );
  }

  void _onMemberSearchChanged() {
    _memberSearchDebounce?.cancel();
    _memberSearchDebounce = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      final q = _memberSearchController.text.trim();
      final total = _details?.totalMembers ?? _details?.members.length ?? 0;
      if (q.isNotEmpty || total > (_details?.members.length ?? 0)) {
        unawaited(_loadPaginatedMembers(reset: true));
      } else {
        setState(() {
          _usingPaginatedMembers = false;
          _paginatedMembers = [];
        });
      }
    });
  }

  Future<void> _loadDetails({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final chatId = _chatId;
    final details = chatId == null
        ? null
        : await ServerApiService.instance.getChatDetails(chatId);
    if (!mounted) return;
    setState(() {
      if (details != null) {
        _details = details;
        _disappearType = details.disappearType;
        _isLocked = details.isLocked;
      }
      _loading = false;
      if (details == null && _details == null) {
        _error = 'Chat information could not be loaded.';
      }
    });
    if (details != null) {
      unawaited(
        LocalChatStorage.instance.updateConversation(
          widget.conversation.id,
          (cur) => cur.copyWith(
            name: details.isGroup
                ? (details.groupName ?? cur.name)
                : cur.name,
            avatarUrl: details.isGroup
                ? (details.groupAvatar ?? '')
                : cur.avatarUrl,
            description: details.description,
            joinMode: details.joinMode,
            myRole: details.myRole,
            isCreator: details.isCreator,
            pendingRequestsCount: details.pendingRequestsCount,
            disappearType: details.disappearType,
          ),
        ),
      );
      final total = details.totalMembers ?? details.members.length;
      if (total > details.members.length ||
          _memberSearchController.text.trim().isNotEmpty) {
        unawaited(_loadPaginatedMembers(reset: true));
      }
    }
  }

  Future<void> _loadPaginatedMembers({required bool reset}) async {
    final chatId = _chatId;
    if (chatId == null) return;
    if (reset) {
      setState(() {
        _loadingMembers = true;
        _membersPage = 1;
        _usingPaginatedMembers = true;
      });
    } else {
      setState(() => _loadingMoreMembers = true);
    }

    final nextPage = reset ? 1 : (_membersPage + 1);
    try {
      final res = await ServerApiService.instance.getGroupMembers(
        chatId,
        page: nextPage,
        limit: 50,
        search: _memberSearchController.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _paginatedMembers = res.members;
        } else {
          final seen = _paginatedMembers.map((m) => m.id).toSet();
          _paginatedMembers = [
            ..._paginatedMembers,
            ...res.members.where((m) => !seen.contains(m.id)),
          ];
        }
        _membersPage = res.pagination.page;
        _hasMoreMembers = res.pagination.hasMore;
        _loadingMembers = false;
        _loadingMoreMembers = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingMembers = false;
        _loadingMoreMembers = false;
      });
    }
  }

  List<UserModel> _sortedMembers(List<UserModel> raw) {
    final copy = List<UserModel>.from(raw);
    copy.sort((a, b) {
      if (a.isCreator != b.isCreator) return a.isCreator ? -1 : 1;
      if (a.isAdmin != b.isAdmin) return a.isAdmin ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return copy;
  }

  Future<void> _loadMedia() async {
    if (!mounted) return;
    setState(() => _loadingMedia = true);

    final List<_LocalPreviewMedia> items = [];
    final currentUserId = ServerApiService.instance.currentUserId;
    final chatIdStr = widget.conversation.id;
    final chatId = _chatId;

    try {
      final details =
          _details ??
          (chatId == null
              ? null
              : await ServerApiService.instance.getChatDetails(chatId));

      if (details != null && details.media.isNotEmpty) {
        for (final m in details.media) {
          final isMe = m.senderId == currentUserId;
          final targetUrl = m.url.isNotEmpty ? m.url : m.filePath;
          final filename = m.fileName.isNotEmpty
              ? m.fileName
              : _basename(targetUrl);

          final inferred =
              inferAttachmentType(
                fileType: m.fileType,
                fileName: filename,
                filePath: targetUrl,
              ) ??
              m.fileType;
          final typeLower = inferred.toLowerCase();

          String folder = 'doc';
          if (typeLower.startsWith('image') || _isImageExt(filename)) {
            folder = 'image';
          } else if (typeLower.startsWith('video') || _isVideoExt(filename)) {
            folder = 'video';
          } else if (typeLower.startsWith('audio') || _isAudioExt(filename)) {
            folder = 'audio';
          }

          items.add(
            _LocalPreviewMedia(
              id: m.id.toString(),
              fileName: filename,
              rawUrl: targetUrl,
              fileType: m.fileType,
              createdAt:
                  DateTime.tryParse(m.createdAt)?.toLocal() ?? DateTime.now(),
              isMe: isMe,
              folder: folder,
            ),
          );
        }
      }

      final localMsgs = await LocalChatStorage.instance.loadMessages(chatIdStr);
      for (final m in localMsgs) {
        final url = m.mediaUrl;
        if (url != null && url.isNotEmpty) {
          final isMe =
              m.senderId == 'user' || m.senderId == currentUserId?.toString();
          final typeLower = m.type.toLowerCase();
          final filename = m.fileName?.isNotEmpty == true
              ? m.fileName!
              : _basename(url);

          String folder = 'doc';
          if (typeLower.startsWith('image') || _isImageExt(filename)) {
            folder = 'image';
          } else if (typeLower.startsWith('video') || _isVideoExt(filename)) {
            folder = 'video';
          } else if (typeLower.startsWith('audio') || _isAudioExt(filename)) {
            folder = 'audio';
          }

          if (!items.any((x) => x.rawUrl == url || x.id == m.id)) {
            items.add(
              _LocalPreviewMedia(
                id: m.id,
                fileName: filename,
                rawUrl: url,
                fileType: m.type,
                createdAt: m.timestamp,
                isMe: isMe,
                folder: folder,
              ),
            );
          }
        }
      }

      items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    } catch (e) {
      debugPrint('[CHAT INFO] Load media error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _mediaItems = items;
          _loadingMedia = false;
        });
      }
    }
  }

  bool _isImageExt(String path) {
    final ext = path
        .split('?')
        .first
        .split('#')
        .first
        .split('.')
        .last
        .toLowerCase();
    return ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'bmp'].contains(ext);
  }

  bool _isVideoExt(String path) {
    final ext = path
        .split('?')
        .first
        .split('#')
        .first
        .split('.')
        .last
        .toLowerCase();
    return ['mp4', 'mov', 'webm', 'mkv', 'avi', '3gp'].contains(ext);
  }

  bool _isAudioExt(String path) {
    final ext = path
        .split('?')
        .first
        .split('#')
        .first
        .split('.')
        .last
        .toLowerCase();
    return ['mp3', 'm4a', 'aac', 'wav', 'ogg', 'opus', 'flac'].contains(ext);
  }

  String _basename(String path) {
    final clean = path.split('?').first.split('#').first;
    return clean.split('/').last;
  }

  Future<void> _openMediaGalleryPage({int initialTab = 0}) async {
    final chatId = _chatId;
    if (chatId == null) return;
    final displayName = _details?.isGroup == true
        ? (_details?.groupName ?? widget.conversation.name)
        : widget.conversation.name;
    final selectedMessageId = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ChatMediaGalleryPage(
          chatId: chatId,
          title: displayName,
          initialTab: initialTab,
          initialCounts: _details?.mediaCounts,
        ),
      ),
    );
    if (selectedMessageId != null && mounted) {
      Navigator.of(context).pop(selectedMessageId);
    }
  }

  Future<void> _openPreviewItem(_LocalPreviewMedia selectedItem) async {
    if (selectedItem.folder == 'video') {
      try {
        final localPath = await ChatMediaDownloader.instance.fetch(
          mediaUrl: selectedItem.rawUrl,
          chatId: widget.conversation.id,
          fileName: selectedItem.fileName,
          kind: MediaKind.video,
        );
        if (!mounted) return;
        AppVideoPlayerModal.open(
          context,
          mediaUrl: localPath,
          title: selectedItem.fileName,
        );
      } catch (e) {
        AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
      }
      return;
    }

    if (selectedItem.folder == 'image') {
      final imageItems = _mediaItems.where((x) => x.folder == 'image').toList();
      final initialIdx = imageItems
          .indexWhere((x) => x.id == selectedItem.id)
          .clamp(0, imageItems.length - 1);
      final photos = imageItems.map((item) {
        return ChatMessage(
          id: item.id,
          senderId: item.isMe
              ? (ServerApiService.instance.currentUserId?.toString() ?? 'me')
              : 'peer',
          content: item.fileName,
          timestamp: item.createdAt,
          type: 'image',
          mediaUrl: item.fullUrl,
          fileName: item.fileName,
        );
      }).toList();
      if (photos.isNotEmpty) {
        PhotoGalleryViewer.open(
          context,
          photos: photos,
          initialIndex: initialIdx,
        );
      }
      return;
    }

    unawaited(_openMediaGalleryPage(initialTab: 1));
  }

  Future<void> _showEditGroupSheet() async {
    final details = _details;
    final chatId = _chatId;
    if (details == null || chatId == null || !_isMyAdmin) return;

    final updated = await showModalBottomSheet<ServerChatModel>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppTheme.overlayScrim(
        Theme.of(context).brightness == Brightness.dark,
      ),
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => _EditGroupSheet(chatId: chatId, details: details),
    );

    if (updated != null && mounted) {
      setState(() => _details = updated);
      await LocalChatStorage.instance.updateConversation(
        widget.conversation.id,
        (cur) => cur.copyWith(
          name: updated.groupName ?? cur.name,
          avatarUrl: updated.groupAvatar ?? '',
          description: updated.description,
          joinMode: updated.joinMode,
        ),
      );
      unawaited(ServerChatManager.instance.syncChats());
    }
  }

  Future<Map<String, String?>?> _performResetInvite() async {
    final chatId = _chatId;
    if (chatId == null) return null;
    final res = await ServerApiService.instance.resetGroupInvite(chatId);
    unawaited(_loadDetails(silent: true));
    return res;
  }

  Future<void> _resetQrWithConfirm() async {
    if (_resettingInvite || !_isMyAdmin) return;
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

    setState(() => _resettingInvite = true);
    try {
      await _performResetInvite();
      if (!mounted) return;
      AppToast.show('Invite link reset');
    } on ApiException catch (e) {
      AppToast.show(e.message, isError: true);
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    } finally {
      if (mounted) setState(() => _resettingInvite = false);
    }
  }

  Future<void> _openShareQr(String displayName, String? avatar) async {
    final details = _details;
    if (details == null) return;
    final inviteUrl =
        details.inviteUrl ??
        (details.inviteCode != null
            ? 'securecalc://join?code=${details.inviteCode}&v=1'
            : null);
    if (inviteUrl == null || inviteUrl.isEmpty) {
      AppToast.show('Invite link is not available for this group.', isError: true);
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ShareQrPage(
          title: displayName,
          subtitle: _effectiveJoinMode == 'approval'
              ? 'Share this QR code or invite link. New members require admin approval.'
              : 'Share this QR code or link to let people join "$displayName".',
          shareLink: inviteUrl,
          shareWebUrl: details.inviteWebUrl,
          displayName: displayName,
          avatarPath: avatar,
          onResetInvite: _isMyAdmin ? _performResetInvite : null,
        ),
      ),
    );
  }

  Future<void> _copyInviteLink() async {
    final details = _details;
    if (details == null) return;
    final link =
        (details.inviteWebUrl != null && details.inviteWebUrl!.isNotEmpty)
        ? details.inviteWebUrl!
        : (details.inviteUrl ?? '');
    if (link.isEmpty) return;
    HapticFeedback.selectionClick();
    await Clipboard.setData(ClipboardData(text: link));
    AppToast.show('Invite link copied');
  }

  Future<void> _openJoinRequests(String displayName) async {
    final chatId = _chatId;
    if (chatId == null || !_isMyAdmin) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => JoinRequestsPage(
          chatId: chatId,
          groupName: displayName,
        ),
      ),
    );
    if (mounted) {
      unawaited(_loadDetails(silent: true));
    }
  }

  Future<void> _addMembers() async {
    final chatId = _chatId;
    if (chatId == null || _details == null || !_isMyAdmin) return;

    final existingIds = _details!.members.map((m) => m.id).toSet();
    final selectedIds = await showModalBottomSheet<List<int>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppTheme.overlayScrim(
        Theme.of(context).brightness == Brightness.dark,
      ),
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => _AddMembersSheet(existingMemberIds: existingIds),
    );
    if (selectedIds == null || selectedIds.isEmpty || !mounted) return;

    try {
      final added = await ServerApiService.instance.addGroupMembersDetailed(
        chatId: chatId,
        userIds: selectedIds,
      );
      if (!mounted) return;
      if (added.isEmpty) {
        AppToast.show('Selected users are already members');
      } else {
        AppToast.show(
          added.length == 1
              ? '1 member added'
              : '${added.length} members added',
        );
      }
      await ServerChatManager.instance.syncChats();
      await _loadDetails(silent: true);
    } on ApiException catch (e) {
      AppToast.show(e.message, isError: true);
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    }
  }

  bool _canToggleRole(UserModel member) {
    return _isMyAdmin && !member.isCreator;
  }

  bool _canRemoveMember(UserModel member) {
    final currentUserId = ServerApiService.instance.currentUserId;
    if (member.id == currentUserId) return false;
    if (member.isCreator) return false;
    if (_isMyCreator) return true;
    return _isMyAdmin && !member.isAdmin;
  }

  void _showMemberActions(UserModel member) {
    final canRole = _canToggleRole(member);
    final canRemove = _canRemoveMember(member);
    if (!canRole && !canRemove) return;

    HapticFeedback.selectionClick();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final nextRole = member.isAdmin ? 'member' : 'admin';
    final roleLabel = member.isAdmin ? 'Remove Admin' : 'Make Admin';

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: AppTheme.subtitleGrey.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              ListTile(
                leading: IosAvatar(
                  name: member.name,
                  imagePath: member.avatar,
                  size: 40,
                ),
                title: Text(
                  member.name,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  member.isCreator
                      ? 'Creator'
                      : (member.isAdmin ? 'Admin' : 'Member'),
                ),
              ),
              const Divider(height: 1),
              if (canRole)
                ListTile(
                  leading: Icon(
                    member.isAdmin
                        ? CupertinoIcons.shield_slash
                        : CupertinoIcons.shield_lefthalf_fill,
                    color: AppTheme.primaryColor,
                  ),
                  title: Text(roleLabel),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    unawaited(_updateMemberRole(member, nextRole));
                  },
                ),
              if (canRemove)
                ListTile(
                  leading: const Icon(
                    CupertinoIcons.person_badge_minus,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Remove from group',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    unawaited(_removeMember(member));
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _updateMemberRole(UserModel member, String newRole) async {
    final chatId = _chatId;
    if (chatId == null) return;
    try {
      await ServerApiService.instance.updateGroupMemberRole(
        chatId: chatId,
        userId: member.id,
        role: newRole,
      );
      if (!mounted) return;
      AppToast.show(
        newRole == 'admin'
            ? '${member.name} is now an admin'
            : '${member.name} is no longer an admin',
      );
      await _loadDetails(silent: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      final isLastAdmin =
          e.statusCode == 400 &&
          e.message.toLowerCase().contains('at least one admin');
      AppToast.show(
        isLastAdmin
            ? '${e.message} Promote another member first.'
            : e.message,
        isError: true,
      );
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    }
  }

  Future<void> _removeMember(UserModel member) async {
    final chatId = _chatId;
    if (chatId == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove member?'),
        content: Text('Remove ${member.name} from this group?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ServerApiService.instance.removeGroupMemberDetailed(
        chatId: chatId,
        userId: member.id,
      );
      if (!mounted) return;
      AppToast.show('${member.name} removed');
      await ServerChatManager.instance.syncChats();
      await _loadDetails(silent: true);
    } on ApiException catch (e) {
      AppToast.show(e.message, isError: true);
      if (e.statusCode == 403) unawaited(_loadDetails(silent: true));
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    }
  }

  Future<void> _leaveGroup() async {
    final chatId = _chatId;
    if (chatId == null || _leavingGroup) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Leave group?'),
        content: const Text(
          'You will stop receiving messages from this group.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _leavingGroup = true);
    try {
      await ServerApiService.instance.leaveGroup(chatId);
      await LocalChatStorage.instance.deleteConversation(
        widget.conversation.id,
      );
      if (!mounted) return;
      AppToast.show('Left group');
      Navigator.of(context).pop('left_group');
    } on ApiException catch (e) {
      AppToast.show(e.message, isError: true);
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    } finally {
      if (mounted) setState(() => _leavingGroup = false);
    }
  }

  Future<void> _deleteGroup() async {
    final chatId = _chatId;
    if (chatId == null || _deletingGroup || !_isMyAdmin) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Delete group?'),
        content: const Text(
          'This will permanently delete the group for all members.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deletingGroup = true);
    final ok = await ServerApiService.instance.deleteGroup(chatId);
    if (!mounted) return;
    setState(() => _deletingGroup = false);
    if (!ok) {
      AppToast.show('Could not delete group.', isError: true);
      return;
    }
    await LocalChatStorage.instance.deleteConversation(widget.conversation.id);
    if (!mounted) return;
    AppToast.show('Group deleted');
    Navigator.of(context).pop('left_group');
  }

  Future<void> _toggleLockChat() async {
    final chatIdInt = _chatId;
    if (chatIdInt == null || chatIdInt <= 0) return;
    final displayName = _details?.groupName?.isNotEmpty == true
        ? _details!.groupName!
        : widget.conversation.name;
    setState(() => _lockingChat = true);
    try {
      final success = _isLocked
          ? await LockedChatPinFlow.unlockChatWithFlow(
              context,
              chatId: chatIdInt,
              chatName: displayName,
            )
          : await LockedChatPinFlow.lockChatWithFlow(
              context,
              chatId: chatIdInt,
              chatName: displayName,
            );
      if (mounted && success) {
        setState(() => _isLocked = !_isLocked);
      }
    } finally {
      if (mounted) {
        setState(() => _lockingChat = false);
      }
    }
  }

  static const Map<int, String> _disappearingLabels = {
    0: 'off',
    1: '24 hours',
    2: '1 week',
    3: 'after read',
  };

  void _showDisappearingPicker() {
    if (_isGroup && !_isMyAdmin) {
      AppToast.show('Only group admins can change disappearing messages.');
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Text(
                  'Disappearing Messages',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  'When enabled, new messages sent in this chat will disappear after the selected duration.',
                  style: TextStyle(fontSize: 13, color: AppTheme.subtitleGrey),
                ),
              ),
              const SizedBox(height: 12),
              ..._disappearingLabels.entries.map((entry) {
                final typeKey = entry.key;
                final labelText = entry.value;
                final isSelected = _disappearType == typeKey;

                return ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  leading: Icon(
                    typeKey == 0
                        ? Icons.timer_off_outlined
                        : Icons.timer_outlined,
                    color: isSelected
                        ? AppTheme.primaryColor
                        : AppTheme.subtitleGrey,
                  ),
                  title: Text(
                    labelText,
                    style: TextStyle(
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.normal,
                      color: isSelected ? AppTheme.primaryColor : null,
                    ),
                  ),
                  trailing: isSelected
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: AppTheme.primaryColor,
                        )
                      : null,
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    final chatId = _chatId;
                    if (chatId == null) return;
                    final res = await ServerApiService.instance
                        .setDisappearingMessagesREST(
                          chatId: chatId,
                          disappearType: typeKey,
                        );
                    if (res != null && mounted) {
                      setState(() {
                        _disappearType = typeKey;
                      });
                      await LocalChatStorage.instance.updateConversation(
                        widget.conversation.id,
                        (current) => current.copyWith(disappearType: typeKey),
                      );
                      AppToast.show(
                        'Disappearing messages set to ${_disappearingLabels[typeKey]}',
                      );
                    }
                  },
                );
              }),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  String _getBubbleColorName(Color color) {
    final val = color.toARGB32();
    switch (val) {
      case 0xFF007AFF:
        return 'iOS Blue (Default)';
      case 0xFF34C759:
        return 'Emerald Green';
      case 0xFFAF52DE:
        return 'Vibrant Purple';
      case 0xFFFF9500:
        return 'Sunset Orange';
      case 0xFF30B0C7:
        return 'Ocean Teal';
      case 0xFFFF2D55:
        return 'Neon Pink';
      case 0xFFFF3B30:
        return 'Crimson Red';
      case 0xFF3A3A3C:
        return 'Dark Charcoal';
      case 0xFF5856D6:
        return 'Royal Indigo';
      case 0xFFFFCC00:
        return 'Electric Gold';
      default:
        return 'Custom Color';
    }
  }

  String _getWallpaperTypeName(String type) {
    if (type == 'custom') return 'Custom Gallery Photo';
    switch (type) {
      case 'preset_1':
        return 'Midnight Mesh';
      case 'preset_2':
        return 'Sunset Glow';
      case 'preset_3':
        return 'Emerald Forest';
      case 'preset_4':
        return 'Cyberpunk Neon';
      case 'preset_5':
        return 'Royal Velvet';
      default:
        return 'Default Canvas';
    }
  }

  void _showBubbleColorPicker() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final chatId = widget.conversation.id;
    final currentColor = AppPreferences.getChatBubbleColor(chatId: chatId);

    final colors = <Map<String, dynamic>>[
      {'name': 'iOS Blue', 'color': const Color(0xFF007AFF)},
      {'name': 'Emerald Green', 'color': const Color(0xFF34C759)},
      {'name': 'Vibrant Purple', 'color': const Color(0xFFAF52DE)},
      {'name': 'Sunset Orange', 'color': const Color(0xFFFF9500)},
      {'name': 'Ocean Teal', 'color': const Color(0xFF30B0C7)},
      {'name': 'Neon Pink', 'color': const Color(0xFFFF2D55)},
      {'name': 'Crimson Red', 'color': const Color(0xFFFF3B30)},
      {'name': 'Dark Charcoal', 'color': const Color(0xFF3A3A3C)},
      {'name': 'Royal Indigo', 'color': const Color(0xFF5856D6)},
      {'name': 'Electric Gold', 'color': const Color(0xFFFFCC00)},
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        Color selectedColor = currentColor;
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: Container(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.85,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppTheme.subtitleGrey.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Choose Bubble Color',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Select color for sent chat messages',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppTheme.subtitleGrey,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.chatCanvas(isDark),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isDark ? Colors.white12 : Colors.black12,
                          ),
                        ),
                        child: Column(
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.receivedBubble(isDark),
                                  borderRadius: const BorderRadius.only(
                                    topLeft: Radius.circular(16),
                                    topRight: Radius.circular(16),
                                    bottomRight: Radius.circular(16),
                                    bottomLeft: Radius.circular(4),
                                  ),
                                ),
                                child: Text(
                                  'Hey! How does this look?',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: isDark ? Colors.white : Colors.black,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: selectedColor,
                                  borderRadius: const BorderRadius.only(
                                    topLeft: Radius.circular(16),
                                    topRight: Radius.circular(16),
                                    bottomLeft: Radius.circular(16),
                                    bottomRight: Radius.circular(4),
                                  ),
                                ),
                                child: const Text(
                                  'Looks awesome!',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Colors.white,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      Wrap(
                        spacing: 14,
                        runSpacing: 14,
                        children: colors.map((c) {
                          final Color col = c['color'] as Color;
                          final bool isSelected =
                              (selectedColor.toARGB32() & 0x00FFFFFF) ==
                              (col.toARGB32() & 0x00FFFFFF);
                          return GestureDetector(
                            onTap: () {
                              setSheetState(() => selectedColor = col);
                            },
                            child: Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: col,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: isSelected
                                      ? Colors.white
                                      : Colors.transparent,
                                  width: 3,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: col.withValues(alpha: 0.4),
                                    blurRadius: isSelected ? 8 : 2,
                                    spreadRadius: isSelected ? 2 : 0,
                                  ),
                                ],
                              ),
                              child: isSelected
                                  ? const Icon(
                                      Icons.check_rounded,
                                      color: Colors.white,
                                      size: 22,
                                    )
                                  : null,
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Color Shade / Brightness',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            '${(HSLColor.fromColor(selectedColor).lightness * 100).round()}%',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.subtitleGrey,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        value: HSLColor.fromColor(selectedColor).lightness
                            .clamp(0.25, 0.75),
                        min: 0.25,
                        max: 0.75,
                        divisions: 20,
                        activeColor: selectedColor,
                        onChanged: (val) {
                          setSheetState(() {
                            selectedColor = HSLColor.fromColor(selectedColor)
                                .withLightness(val)
                                .toColor();
                          });
                        },
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: selectedColor,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () async {
                            await AppPreferences.setChatBubbleColor(
                              selectedColor,
                              chatId: chatId,
                            );
                            if (mounted) {
                              setState(() {});
                              Navigator.of(context).pop();
                              AppToast.show('Bubble color updated!');
                            }
                          },
                          child: const Text(
                            'Apply Bubble Color',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _clearChat() async {
    final shouldClear = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear chat?'),
        content: const Text(
          'Are you sure you want to delete all messages in this chat? This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Clear chat'),
          ),
        ],
      ),
    );
    if (shouldClear != true || !mounted) return;
    final chatId = _chatId;
    if (chatId == null) return;
    setState(() => _clearingChat = true);
    final cleared = await ServerApiService.instance.clearChatREST(chatId);
    if (!mounted) return;
    if (!cleared) {
      setState(() => _clearingChat = false);
      AppToast.show('Could not clear this chat. Please try again.', isError: true);
      return;
    }
    await LocalChatStorage.instance.clearChatMessages(widget.conversation.id);
    await LocalChatStorage.instance.updateConversation(
      widget.conversation.id,
      (conversation) => conversation.copyWith(
        lastMessage: 'No messages yet',
        lastMessageTime: '',
        unreadCount: 0,
        messages: const [],
      ),
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _blockUser() async {
    final peerUserId =
        widget.conversation.peerUserId ?? int.tryParse(widget.conversation.id);
    if (peerUserId == null || peerUserId <= 0) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Block User'),
        content: Text(
          'Are you sure you want to block ${widget.conversation.name}? They will not be able to send you messages.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              'Block',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _blockingUser = true);
    final success = await ServerChatManager.instance.blockUser(peerUserId);
    if (mounted) {
      setState(() {
        _blockingUser = false;
        if (success) _isBlocked = true;
      });
      AppToast.show(success ? 'User blocked' : 'Failed to block user');
    }
  }

  Future<void> _unblockUser() async {
    final peerUserId =
        widget.conversation.peerUserId ?? int.tryParse(widget.conversation.id);
    if (peerUserId == null || peerUserId <= 0) return;

    setState(() => _blockingUser = true);
    final success = await ServerChatManager.instance.unblockUser(peerUserId);
    if (mounted) {
      setState(() {
        _blockingUser = false;
        if (success) _isBlocked = false;
      });
      AppToast.show(success ? 'User unblocked' : 'Failed to unblock user');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final background = isDark
        ? AppTheme.darkBackground
        : AppTheme.lightBackground;
    final surface = isDark ? AppTheme.darkSurface : Colors.white;
    final details = _details;
    final currentUserId = ServerApiService.instance.currentUserId;
    final peers =
        details?.members
            .where((member) => member.id != currentUserId)
            .toList() ??
        const <UserModel>[];
    final firstPeer = peers.isNotEmpty ? peers.first : null;

    final rawMembers = _usingPaginatedMembers
        ? _paginatedMembers
        : (details?.members ?? const <UserModel>[]);
    final members = _sortedMembers(rawMembers);
    final totalMembers = details?.totalMembers ?? details?.members.length ?? 0;

    final displayName = _isGroup
        ? details?.groupName ?? widget.conversation.name
        : (peers.isNotEmpty ? peers.first.name : widget.conversation.name);

    final avatar = _isGroup
        ? (details != null
              ? (details.groupAvatar ?? '')
              : widget.conversation.avatarUrl)
        : (peers.isNotEmpty &&
                  peers.first.avatar != null &&
                  peers.first.avatar!.isNotEmpty
              ? peers.first.avatar!
              : widget.conversation.avatarUrl);

    final description = (details?.description ?? widget.conversation.description)
        ?.trim();
    final pendingCount =
        details?.pendingRequestsCount ??
        widget.conversation.pendingRequestsCount;
    final showMemberSearch =
        _isGroup && (totalMembers > 8 || _usingPaginatedMembers);

    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        toolbarHeight: 56,
        title: Text(
          _isGroup ? 'Group info' : 'Contact info',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        actions: [
          if (_isGroup && _isMyAdmin && details != null)
            TextButton(
              onPressed: _showEditGroupSheet,
              child: const Text(
                'Edit',
                style: TextStyle(
                  color: AppTheme.primaryColor,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
      body: _loading && details == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () async {
                await _loadDetails();
                await _loadMedia();
              },
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 36),
                children: [
                  // Main Contact / Group Header
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Column(
                      children: [
                        GestureDetector(
                          onTap: () {
                            showFullProfilePictureDialog(
                              context,
                              name: displayName,
                              imagePath: avatar,
                            );
                          },
                          child: IosAvatar(
                            name: displayName,
                            imagePath: avatar,
                            isOnline: _isGroup ? false : (firstPeer?.isOnline ?? false),
                            size: 96,
                            showOnline: !_isGroup,
                            isGroup: _isGroup,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          displayName,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          _isGroup
                              ? '$totalMembers ${totalMembers == 1 ? 'member' : 'members'}'
                              : (firstPeer?.isOnline == true
                                    ? 'online'
                                    : firstPeer?.phone ??
                                          firstPeer?.email ??
                                          'Calculator Chat contact'),
                          style: const TextStyle(
                            color: AppTheme.subtitleGrey,
                            fontSize: 14,
                          ),
                        ),
                        if (_isGroup) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryColor.withValues(
                                alpha: isDark ? 0.16 : 0.10,
                              ),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _effectiveJoinMode == 'approval'
                                      ? CupertinoIcons.lock_shield_fill
                                      : CupertinoIcons.qrcode,
                                  size: 13,
                                  color: AppTheme.primaryColor,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  _effectiveJoinMode == 'approval'
                                      ? 'Admin approval required'
                                      : 'Anyone with QR/link can join',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.primaryColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (description != null &&
                              description.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(
                              description,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.35,
                                color: AppTheme.secondaryText(isDark),
                              ),
                            ),
                          ],
                        ],
                        if (_loading) ...[
                          const SizedBox(height: 14),
                          const LinearProgressIndicator(minHeight: 2),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            style: const TextStyle(
                              color: AppTheme.subtitleGrey,
                            ),
                          ),
                          TextButton.icon(
                            onPressed: _loadDetails,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Retry'),
                          ),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // 1-to-1 Phone / Email Info Card
                  if (!_isGroup && peers.isNotEmpty) ...[
                    _InfoCard(
                      surface: surface,
                      children: [
                        if ((peers.first.phone ?? '').isNotEmpty)
                          _InfoRow(
                            icon: Icons.phone_outlined,
                            label: 'Phone',
                            value: peers.first.phone!,
                            last: (peers.first.email ?? '').isEmpty,
                          ),
                        if ((peers.first.email ?? '').isNotEmpty)
                          _InfoRow(
                            icon: Icons.email_outlined,
                            label: 'Email',
                            value: peers.first.email!,
                            last: true,
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Group Invite / QR & Join Requests
                  if (_isGroup && (_canSeeInvite || _isMyAdmin)) ...[
                    _InfoCard(
                      surface: surface,
                      children: [
                        if (_canSeeInvite) ...[
                          ListTile(
                            leading: const Icon(
                              CupertinoIcons.qrcode,
                              color: AppTheme.primaryColor,
                            ),
                            title: const Text(
                              'Group QR & Invite Link',
                              style: TextStyle(
                                color: AppTheme.primaryColor,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              _effectiveJoinMode == 'approval'
                                  ? 'Requires admin approval to join'
                                  : 'Anyone with this code can join',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                            trailing: const Icon(
                              Icons.chevron_right_rounded,
                              color: AppTheme.subtitleGrey,
                            ),
                            onTap: () => _openShareQr(displayName, avatar),
                          ),
                          if ((details?.inviteWebUrl ?? details?.inviteUrl ?? '')
                              .isNotEmpty) ...[
                            const Divider(height: 1, indent: 56, endIndent: 16),
                            ListTile(
                              leading: const Icon(
                                CupertinoIcons.link,
                                color: AppTheme.primaryColor,
                              ),
                              title: const Text('Copy Invite Link'),
                              onTap: _copyInviteLink,
                            ),
                          ],
                          if (_isMyAdmin) ...[
                            const Divider(height: 1, indent: 56, endIndent: 16),
                            ListTile(
                              enabled: !_resettingInvite,
                              leading: _resettingInvite
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CupertinoActivityIndicator(),
                                    )
                                  : const Icon(
                                      CupertinoIcons.refresh,
                                      color: Colors.orange,
                                    ),
                              title: const Text('Reset QR Link'),
                              subtitle: const Text(
                                'Invalidate old QR codes and links',
                                style: TextStyle(fontSize: 12),
                              ),
                              onTap: _resettingInvite
                                  ? null
                                  : _resetQrWithConfirm,
                            ),
                          ],
                        ],
                        if (_isMyAdmin) ...[
                          if (_canSeeInvite)
                            const Divider(
                              height: 1,
                              indent: 56,
                              endIndent: 16,
                            ),
                          ListTile(
                            leading: const Icon(
                              CupertinoIcons.person_badge_plus,
                              color: AppTheme.primaryColor,
                            ),
                            title: const Text(
                              'Join Requests',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              pendingCount > 0
                                  ? '$pendingCount waiting for approval'
                                  : 'Review pending requests',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (pendingCount > 0)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primaryColor,
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      '$pendingCount',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                const SizedBox(width: 4),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  color: AppTheme.subtitleGrey,
                                ),
                              ],
                            ),
                            onTap: () => _openJoinRequests(displayName),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],

                  // ─── MEDIA, DOCS & LINKS SECTION ──────────────────────────
                  _buildMediaSection(surface, isDark),

                  const SizedBox(height: 16),

                  // Starred Messages & Disappearing Messages
                  _InfoCard(
                    surface: surface,
                    children: [
                      ListTile(
                        leading: const Icon(
                          Icons.star_rounded,
                          color: Colors.amber,
                        ),
                        title: const Text('Starred Messages'),
                        subtitle: const Text(
                          'View starred messages in this chat',
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: AppTheme.subtitleGrey,
                        ),
                        onTap: () async {
                          final selectedId = await Navigator.of(context)
                              .push<String>(
                                MaterialPageRoute(
                                  builder: (_) => StarredMessagesPage(
                                    conversation: widget.conversation,
                                  ),
                                ),
                              );
                          if (selectedId != null && context.mounted) {
                            Navigator.of(context).pop(selectedId);
                          }
                        },
                      ),
                      const Divider(height: 1, indent: 16, endIndent: 16),
                      ListTile(
                        leading: const Icon(
                          Icons.timer_outlined,
                          color: AppTheme.primaryColor,
                        ),
                        title: const Text('Disappearing Messages'),
                        subtitle: Text(
                          _isGroup && !_isMyAdmin
                              ? '${_disappearingLabels[_disappearType] ?? 'off'} • Admins only'
                              : (_disappearingLabels[_disappearType] ?? 'off'),
                        ),
                        trailing: (!_isGroup || _isMyAdmin)
                            ? const Icon(
                                Icons.chevron_right_rounded,
                                color: AppTheme.subtitleGrey,
                              )
                            : null,
                        onTap: _showDisappearingPicker,
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),

                  // Chat Customization Section (Bubble Color & Wallpaper)
                  _InfoCard(
                    surface: surface,
                    children: [
                      ListTile(
                        leading: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: AppPreferences.getChatBubbleColor(
                              chatId: widget.conversation.id,
                            ),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.15),
                                blurRadius: 4,
                              ),
                            ],
                          ),
                        ),
                        title: const Text('Chat Bubble Color'),
                        subtitle: Text(
                          _getBubbleColorName(
                            AppPreferences.getChatBubbleColor(
                              chatId: widget.conversation.id,
                            ),
                          ),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: AppTheme.subtitleGrey,
                        ),
                        onTap: _showBubbleColorPicker,
                      ),
                      const Divider(height: 1, indent: 16, endIndent: 16),
                      ListTile(
                        leading: const Icon(
                          Icons.wallpaper_rounded,
                          color: AppTheme.primaryColor,
                        ),
                        title: const Text('Chat Background Wallpaper'),
                        subtitle: Text(
                          _getWallpaperTypeName(
                            AppPreferences.getWallpaperType(
                              chatId: widget.conversation.id,
                            ),
                          ),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: AppTheme.subtitleGrey,
                        ),
                        onTap: () {
                          ChatWallpaperPage.open(
                            context,
                            conversation: widget.conversation,
                          ).then((_) {
                            if (mounted) setState(() {});
                          });
                        },
                      ),
                    ],
                  ),

                  // Group Members Section
                  if (_isGroup) ...[
                    const SizedBox(height: 18),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Members · $totalMembers',
                              style: const TextStyle(
                                color: AppTheme.subtitleGrey,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (_isMyAdmin)
                            TextButton.icon(
                              onPressed: _addMembers,
                              icon: const Icon(Icons.person_add_alt_1_rounded),
                              label: const Text('Add'),
                            ),
                        ],
                      ),
                    ),
                    if (showMemberSearch) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: TextField(
                          controller: _memberSearchController,
                          decoration: InputDecoration(
                            hintText: 'Search members...',
                            prefixIcon: const Icon(
                              CupertinoIcons.search,
                              size: 18,
                            ),
                            suffixIcon: _memberSearchController.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(
                                      CupertinoIcons.xmark_circle_fill,
                                      size: 18,
                                    ),
                                    onPressed: () {
                                      _memberSearchController.clear();
                                    },
                                  )
                                : null,
                            filled: true,
                            fillColor: surface,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                    ],
                    _InfoCard(
                      surface: surface,
                      children: [
                        if (_loadingMembers && members.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(20),
                            child: Center(child: CupertinoActivityIndicator()),
                          )
                        else if (members.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(20),
                            child: Center(
                              child: Text(
                                'No matching members found',
                                style: TextStyle(color: AppTheme.subtitleGrey),
                              ),
                            ),
                          )
                        else
                          for (var i = 0; i < members.length; i++) ...[
                            if (i > 0)
                              const Divider(
                                height: 1,
                                indent: 70,
                                endIndent: 16,
                              ),
                            _buildMemberTile(
                              members[i],
                              currentUserId,
                              isDark,
                            ),
                          ],
                        if (_hasMoreMembers)
                          InkWell(
                            onTap: _loadingMoreMembers
                                ? null
                                : () => _loadPaginatedMembers(reset: false),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              child: Center(
                                child: _loadingMoreMembers
                                    ? const CupertinoActivityIndicator()
                                    : const Text(
                                        'Load more members',
                                        style: TextStyle(
                                          color: AppTheme.primaryColor,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 18),

                  // Lock / Unlock Chat Card
                  _InfoCard(
                    surface: surface,
                    children: [
                      ListTile(
                        enabled: !_lockingChat,
                        leading: _lockingChat
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                _isLocked
                                    ? CupertinoIcons.lock_open_fill
                                    : CupertinoIcons.lock_fill,
                                color: AppTheme.primaryColor,
                              ),
                        title: Text(
                          _isLocked ? 'Unlock Chat' : 'Lock Chat',
                          style: const TextStyle(
                            color: AppTheme.primaryColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          _isLocked
                              ? 'Remove conversation from locked chats'
                              : 'Hide this conversation behind passcode',
                        ),
                        onTap: _lockingChat ? null : _toggleLockChat,
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // Block / Unblock Card (1-to-1 only)
                  if (!_isGroup) ...[
                    _InfoCard(
                      surface: surface,
                      children: [
                        ListTile(
                          enabled: !_blockingUser,
                          leading: _blockingUser
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(
                                  _isBlocked
                                      ? Icons.lock_open_rounded
                                      : Icons.block_rounded,
                                  color: _isBlocked
                                      ? AppTheme.primaryColor
                                      : Colors.redAccent,
                                ),
                          title: Text(
                            _isBlocked ? 'Unblock user' : 'Block user',
                            style: TextStyle(
                              color: _isBlocked
                                  ? AppTheme.primaryColor
                                  : Colors.redAccent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            _isBlocked
                                ? 'Allow sending and receiving messages'
                                : 'Prevent this user from messaging you',
                          ),
                          onTap: _blockingUser
                              ? null
                              : (_isBlocked ? _unblockUser : _blockUser),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                  ],

                  // Clear Chat Card
                  _InfoCard(
                    surface: surface,
                    children: [
                      ListTile(
                        enabled: !_clearingChat,
                        leading: _clearingChat
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.delete_sweep_outlined,
                                color: Colors.redAccent,
                              ),
                        title: const Text(
                          'Clear chat',
                          style: TextStyle(color: Colors.redAccent),
                        ),
                        subtitle: const Text('Remove messages from this chat'),
                        onTap: _clearingChat ? null : _clearChat,
                      ),
                    ],
                  ),

                  // Leave Group & Admin-only Delete Group
                  if (_isGroup) ...[
                    const SizedBox(height: 18),
                    _InfoCard(
                      surface: surface,
                      children: [
                        ListTile(
                          enabled: !_leavingGroup,
                          leading: _leavingGroup
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CupertinoActivityIndicator(),
                                )
                              : const Icon(
                                  Icons.exit_to_app_rounded,
                                  color: Colors.redAccent,
                                ),
                          title: const Text(
                            'Leave group',
                            style: TextStyle(
                              color: Colors.redAccent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: const Text(
                            'Remove yourself from this group',
                          ),
                          onTap: _leavingGroup ? null : _leaveGroup,
                        ),
                        if (_isMyAdmin) ...[
                          const Divider(height: 1, indent: 56, endIndent: 16),
                          ListTile(
                            enabled: !_deletingGroup,
                            leading: _deletingGroup
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CupertinoActivityIndicator(),
                                  )
                                : const Icon(
                                    CupertinoIcons.trash,
                                    color: Colors.redAccent,
                                  ),
                            title: const Text(
                              'Delete group',
                              style: TextStyle(
                                color: Colors.redAccent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: const Text(
                              'Permanently delete group for all members',
                            ),
                            onTap: _deletingGroup ? null : _deleteGroup,
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _buildMemberTile(
    UserModel member,
    int? currentUserId,
    bool isDark,
  ) {
    final isSelf = member.id == currentUserId;
    final hasActions = _canToggleRole(member) || _canRemoveMember(member);
    final roleBadge = member.isCreator
        ? 'Creator'
        : (member.isAdmin ? 'Admin' : null);

    return ListTile(
      leading: IosAvatar(
        name: member.name,
        imagePath: member.avatar,
        isOnline: member.isOnline,
        size: 42,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              member.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (isSelf) ...[
            const SizedBox(width: 6),
            Text(
              '(You)',
              style: TextStyle(
                fontSize: 12.5,
                color: AppTheme.primaryColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        (member.phone ?? '').isNotEmpty
            ? member.phone!
            : (member.isOnline ? 'online' : 'member'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12.5, color: AppTheme.secondaryText(isDark)),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (roleBadge != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: (member.isCreator
                        ? const Color(0xFFFF9F0A)
                        : AppTheme.primaryColor)
                    .withValues(alpha: isDark ? 0.22 : 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                roleBadge,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: member.isCreator
                      ? const Color(0xFFFF9F0A)
                      : AppTheme.primaryColor,
                ),
              ),
            ),
          if (hasActions) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Member options',
              icon: const Icon(
                CupertinoIcons.ellipsis_vertical,
                size: 18,
                color: AppTheme.subtitleGrey,
              ),
              onPressed: () => _showMemberActions(member),
            ),
          ],
        ],
      ),
      onTap: hasActions ? () => _showMemberActions(member) : null,
      onLongPress: hasActions ? () => _showMemberActions(member) : null,
    );
  }

  // ─── MEDIA BUILDER WIDGET ──────────────────────────────────────────────────
  Widget _buildMediaSection(Color surface, bool isDark) {
    final counts = _details?.mediaCounts;
    final totalBadge = counts?.total ?? _mediaItems.length;

    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(20),
      ),
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => _openMediaGalleryPage(),
            borderRadius: BorderRadius.circular(10),
            child: Row(
              children: [
                const Icon(
                  Icons.perm_media_rounded,
                  color: AppTheme.primaryColor,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Media, Docs & Links',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (counts != null)
                        Text(
                          '${counts.media} Media • ${counts.documents} Docs • ${counts.links} Links',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.subtitleGrey,
                          ),
                        ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$totalBadge',
                    style: const TextStyle(
                      color: AppTheme.primaryColor,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Row(
                  children: [
                    Text(
                      'View All',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.primaryColor,
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: AppTheme.primaryColor,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _buildCompactMediaRow(isDark),
        ],
      ),
    );
  }

  Widget _buildCompactMediaRow(bool isDark) {
    if (_loadingMedia) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    if (_mediaItems.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Icon(
              CupertinoIcons.photo_on_rectangle,
              size: 20,
              color: AppTheme.subtitleGrey.withValues(alpha: 0.6),
            ),
            const SizedBox(width: 8),
            const Text(
              'No media shared in this chat yet.',
              style: TextStyle(color: AppTheme.subtitleGrey, fontSize: 13),
            ),
          ],
        ),
      );
    }

    final recentItems = _mediaItems.take(6).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        SizedBox(
          height: 76,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: recentItems.length + (_mediaItems.length > 6 ? 1 : 0),
            separatorBuilder: (_, index) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              if (index == recentItems.length) {
                return GestureDetector(
                  onTap: () => _openMediaGalleryPage(),
                  child: Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      color: AppTheme.primaryColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.primaryColor.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '+${_mediaItems.length - 6}',
                          style: const TextStyle(
                            color: AppTheme.primaryColor,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'View All',
                          style: TextStyle(
                            color: AppTheme.primaryColor,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }

              final item = recentItems[index];

              return GestureDetector(
                onTap: () => _openPreviewItem(item),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 76,
                    height: 76,
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.05)
                        : Colors.grey.withValues(alpha: 0.1),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (item.folder == 'image' ||
                            item.folder == 'video') ...[
                          EncryptedChatMediaThumbnail(
                            chatId: widget.conversation.id,
                            mediaUrl: item.rawUrl,
                            fileName: item.fileName,
                            fileType: item.fileType,
                            isVideo: item.folder == 'video',
                          ),
                          if (item.folder == 'video')
                            Center(
                              child: Container(
                                padding: const EdgeInsets.all(4),
                                decoration: const BoxDecoration(
                                  color: Colors.black54,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                              ),
                            ),
                        ] else ...[
                          Container(
                            color: AppTheme.primaryColor.withValues(alpha: 0.1),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  item.folder == 'audio'
                                      ? CupertinoIcons.music_note
                                      : CupertinoIcons.doc_text,
                                  color: AppTheme.primaryColor,
                                  size: 22,
                                ),
                                const SizedBox(height: 4),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: Text(
                                    item.fileName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w600,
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
            },
          ),
        ),
      ],
    );
  }
}

class _EditGroupSheet extends StatefulWidget {
  final int chatId;
  final ServerChatModel details;

  const _EditGroupSheet({required this.chatId, required this.details});

  @override
  State<_EditGroupSheet> createState() => _EditGroupSheetState();
}

class _EditGroupSheetState extends State<_EditGroupSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _descController;
  late String _joinMode;
  File? _newAvatarFile;
  bool _removeAvatar = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.details.groupName ?? '',
    );
    _descController = TextEditingController(
      text: widget.details.description ?? '',
    );
    _joinMode = widget.details.joinMode;
    _nameController.addListener(_refresh);
    _descController.addListener(_refresh);
  }

  @override
  void dispose() {
    _nameController.removeListener(_refresh);
    _descController.removeListener(_refresh);
    _nameController.dispose();
    _descController.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _pickPhoto() async {
    final hasExisting =
        _newAvatarFile != null ||
        (!_removeAvatar && (widget.details.groupAvatar ?? '').isNotEmpty);
    final res = await GroupAvatarPicker.pickGroupAvatar(
      context,
      canRemove: hasExisting,
    );
    if (res == null || !mounted) return;
    setState(() {
      if (res.removed) {
        _newAvatarFile = null;
        _removeAvatar = true;
      } else if (res.file != null) {
        _newAvatarFile = res.file;
        _removeAvatar = false;
      }
    });
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty || name.length > 80) {
      AppToast.show(
        'Group name must be between 1 and 80 characters.',
        isError: true,
      );
      return;
    }
    final desc = _descController.text.trim();
    if (desc.length > 500) {
      AppToast.show('Description max length is 500 characters.', isError: true);
      return;
    }

    setState(() => _saving = true);
    try {
      final updated = await ServerApiService.instance.updateGroup(
        chatId: widget.chatId,
        groupName: name,
        description: desc,
        joinMode: _joinMode,
        groupAvatarFile: _newAvatarFile,
        removeAvatar: _removeAvatar,
      );
      if (!mounted) return;
      AppToast.show('Group updated');
      Navigator.of(context).pop(updated);
    } on ApiException catch (e) {
      AppToast.show(e.message, isError: true);
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? AppTheme.darkSurface : const Color(0xFFF2F2F7);
    final cardBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    final existingAvatar = _removeAvatar ? null : widget.details.groupAvatar;

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      ),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: AppTheme.subtitleGrey.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                TextButton(
                  onPressed: _saving ? null : () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const Expanded(
                  child: Text(
                    'Edit Group',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton(
                  onPressed:
                      _saving || _nameController.text.trim().isEmpty
                      ? null
                      : _save,
                  child: _saving
                      ? const CupertinoActivityIndicator()
                      : const Text(
                          'Save',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Center(
              child: GestureDetector(
                onTap: _pickPhoto,
                child: Stack(
                  alignment: Alignment.bottomRight,
                  children: [
                    _newAvatarFile != null
                        ? ClipOval(
                            child: Image.file(
                              _newAvatarFile!,
                              width: 84,
                              height: 84,
                              fit: BoxFit.cover,
                            ),
                          )
                        : IosAvatar(
                            name: _nameController.text.trim().isNotEmpty
                                ? _nameController.text.trim()
                                : 'Group',
                            imagePath: existingAvatar,
                            size: 84,
                          ),
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: sheetBg, width: 2),
                      ),
                      child: const Icon(
                        CupertinoIcons.camera_fill,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Container(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(16),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Column(
                children: [
                  TextField(
                    controller: _nameController,
                    maxLength: 80,
                    decoration: const InputDecoration(
                      labelText: 'Group Name',
                      border: InputBorder.none,
                      counterText: '',
                    ),
                  ),
                  const Divider(height: 1),
                  TextField(
                    controller: _descController,
                    maxLength: 500,
                    maxLines: 3,
                    minLines: 1,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                      border: InputBorder.none,
                      counterText: '',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                      'Join Mode',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.subtitleGrey,
                      ),
                    ),
                  ),
                  RadioListTile<String>(
                    value: 'anyone',
                    groupValue: _joinMode,
                    activeColor: AppTheme.primaryColor,
                    title: const Text('Anyone with the QR/link'),
                    subtitle: const Text(
                      'Users join immediately after scanning',
                      style: TextStyle(fontSize: 12),
                    ),
                    onChanged: (v) => setState(() => _joinMode = v ?? 'anyone'),
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  RadioListTile<String>(
                    value: 'approval',
                    groupValue: _joinMode,
                    activeColor: AppTheme.primaryColor,
                    title: const Text('Admin approval required'),
                    subtitle: const Text(
                      'Admins approve requests before joining',
                      style: TextStyle(fontSize: 12),
                    ),
                    onChanged: (v) =>
                        setState(() => _joinMode = v ?? 'approval'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddMembersSheet extends StatefulWidget {
  final Set<int> existingMemberIds;

  const _AddMembersSheet({required this.existingMemberIds});

  @override
  State<_AddMembersSheet> createState() => _AddMembersSheetState();
}

class _AddMembersSheetState extends State<_AddMembersSheet> {
  final TextEditingController _searchController = TextEditingController();
  final Set<int> _selectedIds = <int>{};
  List<UserModel> _allUsers = [];
  List<UserModel> _users = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_applyFilter);
    _loadMyContacts();
  }

  @override
  void dispose() {
    _searchController.removeListener(_applyFilter);
    _searchController.dispose();
    super.dispose();
  }

  void _applyFilter() {
    if (!mounted) return;
    final query = _searchController.text.trim().toLowerCase();
    setState(() {
      if (query.isEmpty) {
        _users = _allUsers;
      } else {
        _users = _allUsers
            .where(
              (u) =>
                  u.name.toLowerCase().contains(query) ||
                  (u.phone?.toLowerCase().contains(query) ?? false) ||
                  (u.email?.toLowerCase().contains(query) ?? false),
            )
            .toList();
      }
    });
  }

  Future<void> _loadMyContacts() async {
    setState(() => _loading = true);
    try {
      final contacts = await ServerChatManager.instance.getMyContactUsers(
        excludeIds: widget.existingMemberIds,
      );
      if (!mounted) return;
      _allUsers = contacts;
      _loading = false;
      _applyFilter();
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? AppTheme.darkSurface : Colors.white;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.78,
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Column(
        children: [
          Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.only(top: 10, bottom: 6),
            decoration: BoxDecoration(
              color: AppTheme.subtitleGrey.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            child: Row(
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const Expanded(
                  child: Text(
                    'Add Members',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton(
                  onPressed: _selectedIds.isEmpty
                      ? null
                      : () => Navigator.pop(context, _selectedIds.toList()),
                  child: Text(
                    _selectedIds.isEmpty
                        ? 'Add'
                        : 'Add (${_selectedIds.length})',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search contacts...',
                prefixIcon: const Icon(CupertinoIcons.search, size: 18),
                filled: true,
                fillColor: isDark
                    ? Colors.white.withValues(alpha: 0.07)
                    : const Color(0xFFF2F2F7),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CupertinoActivityIndicator())
                : _users.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(
                        _searchController.text.trim().isNotEmpty
                            ? 'No matching contacts found.'
                            : 'No other contacts available to add.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppTheme.subtitleGrey),
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: _users.length,
                    itemBuilder: (context, index) {
                      final user = _users[index];
                      final checked = _selectedIds.contains(user.id);
                      return CheckboxListTile(
                        value: checked,
                        activeColor: AppTheme.primaryColor,
                        title: Text(user.name),
                        subtitle: user.isOnline
                            ? const Text(
                                'Online',
                                style: TextStyle(
                                  color: Colors.green,
                                  fontSize: 12.5,
                                ),
                              )
                            : null,
                        secondary: IosAvatar(
                          name: user.name,
                          imagePath: user.avatar,
                          isOnline: user.isOnline,
                          size: 42,
                        ),
                        onChanged: (val) => setState(() {
                          if (val == true) {
                            _selectedIds.add(user.id);
                          } else {
                            _selectedIds.remove(user.id);
                          }
                        }),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final Color surface;
  final List<Widget> children;

  const _InfoCard({required this.surface, required this.children});

  @override
  Widget build(BuildContext context) => Material(
    color: surface,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: Column(mainAxisSize: MainAxisSize.min, children: children),
  );
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool last;

  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.last = false,
  });

  @override
  Widget build(BuildContext context) => Column(
    children: [
      ListTile(
        leading: Icon(icon, color: AppTheme.primaryColor),
        title: Text(
          label,
          style: const TextStyle(color: AppTheme.subtitleGrey, fontSize: 12),
        ),
        subtitle: Text(value, style: const TextStyle(fontSize: 15)),
      ),
      if (!last) const Divider(height: 1, indent: 56, endIndent: 16),
    ],
  );
}
