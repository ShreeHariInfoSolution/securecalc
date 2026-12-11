import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/network/network_exceptions.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../core/widgets/ios_avatar.dart';
import '../../domain/entities/chat_conversation.dart';
import '../../domain/models/server_models.dart';
import '../../domain/services/local_chat_storage.dart';
import '../../domain/services/server_api_service.dart';
import '../../domain/services/server_chat_manager.dart';

class GroupInvitePreviewSheet extends StatefulWidget {
  final String code;

  const GroupInvitePreviewSheet({super.key, required this.code});

  /// Shows the group invite preview sheet and returns a [ChatConversation]
  /// when the user joins or opens an existing group chat.
  static Future<ChatConversation?> show(
    BuildContext context, {
    required String code,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return showModalBottomSheet<ChatConversation>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppTheme.overlayScrim(isDark),
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (_) => GroupInvitePreviewSheet(code: code),
    );
  }

  @override
  State<GroupInvitePreviewSheet> createState() =>
      _GroupInvitePreviewSheetState();
}

class _GroupInvitePreviewSheetState extends State<GroupInvitePreviewSheet> {
  GroupJoinPreviewModel? _preview;
  bool _loading = true;
  bool _acting = false;
  String? _error;
  StreamSubscription? _reviewSub;

  @override
  void initState() {
    super.initState();
    _subscribeReviewEvents();
    _loadPreview();
  }

  @override
  void dispose() {
    _reviewSub?.cancel();
    super.dispose();
  }

  void _subscribeReviewEvents() {
    _reviewSub = ServerChatManager.instance.onGroupJoinRequestReviewed.listen((
      data,
    ) {
      final preview = _preview;
      if (preview == null || !mounted) return;
      final chatId = int.tryParse(
        (data['chat_head_id'] ?? data['chatHeadId'] ?? data['chat_id'])
                ?.toString() ??
            '',
      );
      if (chatId != preview.chatHeadId) return;

      final targetUserId = int.tryParse(
        (data['user_id'] ?? data['userId'])?.toString() ?? '',
      );
      final myId = ServerApiService.instance.currentUserId;
      if (targetUserId != null && myId != null && targetUserId != myId) return;

      final status = data['status']?.toString();
      if (status == 'approved') {
        setState(() {
          _preview = GroupJoinPreviewModel(
            chatHeadId: preview.chatHeadId,
            groupName: preview.groupName,
            groupAvatar: preview.groupAvatar,
            description: preview.description,
            totalMembers: preview.totalMembers + 1,
            joinMode: preview.joinMode,
            isMember: true,
            myRequestStatus: 'none',
          );
        });
        AppToast.show('Your request to join "${preview.groupName}" was approved!');
      } else if (status == 'rejected' || status == 'cancelled') {
        setState(() {
          _preview = GroupJoinPreviewModel(
            chatHeadId: preview.chatHeadId,
            groupName: preview.groupName,
            groupAvatar: preview.groupAvatar,
            description: preview.description,
            totalMembers: preview.totalMembers,
            joinMode: preview.joinMode,
            isMember: false,
            myRequestStatus: status == 'rejected' ? 'rejected' : 'none',
          );
        });
      }
    });
  }

  Future<void> _loadPreview() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final preview = await ServerApiService.instance.previewGroupInvite(
        widget.code,
      );
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = AppToast.userFriendlyMessage(e);
      });
    }
  }

  Future<ChatConversation> _resolveConversation(
    GroupJoinPreviewModel preview, {
    ServerChatModel? serverChat,
  }) async {
    final idStr = preview.chatHeadId.toString();
    final chats = await ServerChatManager.instance.syncChats();
    for (final c in chats) {
      if (c.id == idStr) return c;
    }

    final displayName = serverChat?.groupName ?? preview.groupName;
    final avatar = serverChat?.groupAvatar ?? preview.groupAvatar ?? '';

    await LocalChatStorage.instance.createOrGetConversation(
      deviceId: idStr,
      displayName: displayName,
      avatarUrl: avatar,
      isGroup: true,
      description: serverChat?.description ?? preview.description,
      joinMode: serverChat?.joinMode ?? preview.joinMode,
      myRole: serverChat?.myRole ?? 'member',
      isCreator: serverChat?.isCreator ?? false,
    );

    final cached = await LocalChatStorage.instance.loadConversations();
    return cached.firstWhere(
      (c) => c.id == idStr,
      orElse: () => ChatConversation(
        id: idStr,
        name: displayName,
        avatarUrl: avatar,
        lastMessage: 'Tap to start chatting',
        lastMessageTime: 'Just now',
        isGroup: true,
        description: serverChat?.description ?? preview.description,
        joinMode: serverChat?.joinMode ?? preview.joinMode,
        myRole: serverChat?.myRole ?? 'member',
        isCreator: serverChat?.isCreator ?? false,
        messages: const [],
      ),
    );
  }

  Future<void> _openExistingChat() async {
    final preview = _preview;
    if (preview == null || _acting) return;
    setState(() => _acting = true);
    try {
      await LocalChatStorage.instance.clearClearedAt(
        preview.chatHeadId.toString(),
      );
      final conv = await _resolveConversation(preview);
      if (!mounted) return;
      Navigator.of(context).pop(conv);
    } catch (e) {
      if (!mounted) return;
      setState(() => _acting = false);
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    }
  }

  Future<void> _joinOrRequest() async {
    final preview = _preview;
    if (preview == null || _acting) return;
    HapticFeedback.selectionClick();
    setState(() => _acting = true);

    try {
      final result = await ServerApiService.instance.joinGroupByCode(
        widget.code,
      );
      if (!mounted) return;

      if (result.status == 'joined' || result.status == 'already_member') {
        await LocalChatStorage.instance.clearClearedAt(
          preview.chatHeadId.toString(),
        );
        final conv = await _resolveConversation(
          preview,
          serverChat: result.chat,
        );
        if (!mounted) return;
        Navigator.of(context).pop(conv);
        return;
      }

      if (result.status == 'pending_approval' ||
          result.status == 'already_requested') {
        setState(() {
          _acting = false;
          _preview = GroupJoinPreviewModel(
            chatHeadId: preview.chatHeadId,
            groupName: preview.groupName,
            groupAvatar: preview.groupAvatar,
            description: preview.description,
            totalMembers: preview.totalMembers,
            joinMode: preview.joinMode,
            isMember: false,
            myRequestStatus: 'pending',
          );
        });
        AppToast.show('Request sent to admins');
        return;
      }

      setState(() => _acting = false);
      unawaited(_loadPreview());
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _acting = false);
      AppToast.show(e.message, isError: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _acting = false);
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    }
  }

  Future<void> _cancelPendingRequest() async {
    final preview = _preview;
    if (preview == null || _acting) return;
    HapticFeedback.selectionClick();
    setState(() => _acting = true);

    try {
      await ServerApiService.instance.cancelMyJoinRequest(preview.chatHeadId);
      if (!mounted) return;
      setState(() {
        _acting = false;
        _preview = GroupJoinPreviewModel(
          chatHeadId: preview.chatHeadId,
          groupName: preview.groupName,
          groupAvatar: preview.groupAvatar,
          description: preview.description,
          totalMembers: preview.totalMembers,
          joinMode: preview.joinMode,
          isMember: false,
          myRequestStatus: 'none',
        );
      });
      AppToast.show('Join request cancelled');
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _acting = false);
      AppToast.show(e.message, isError: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _acting = false);
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? AppTheme.darkSurface : Colors.white;
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      ),
      padding: EdgeInsets.fromLTRB(24, 12, 24, 20 + bottomPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.only(bottom: 18),
            decoration: BoxDecoration(
              color: AppTheme.subtitleGrey.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 44),
              child: CupertinoActivityIndicator(radius: 14),
            )
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      CupertinoIcons.exclamationmark_triangle_fill,
                      color: Colors.redAccent,
                      size: 28,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.primaryText(isDark),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryColor,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text(
                        'Close',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (_preview != null) ...[
            IosAvatar(
              name: _preview!.groupName,
              imagePath: _preview!.groupAvatar,
              size: 84,
              showOnline: false,
              isGroup: true,
            ),
            const SizedBox(height: 14),
            Text(
              _preview!.groupName,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: AppTheme.primaryText(isDark),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${_preview!.totalMembers} ${_preview!.totalMembers == 1 ? 'member' : 'members'} • ${_preview!.joinMode == 'approval' ? 'Admin approval required' : 'Anyone with invite can join'}',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                color: AppTheme.secondaryText(isDark),
              ),
            ),
            if ((_preview!.description ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                _preview!.description!.trim(),
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.35,
                  color: AppTheme.secondaryText(isDark),
                ),
              ),
            ],
            const SizedBox(height: 22),
            if (_preview!.isMember)
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _acting ? null : _openExistingChat,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryColor,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                  ),
                  child: _acting
                      ? const CupertinoActivityIndicator(color: Colors.white)
                      : const Text(
                          'Open chat',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              )
            else if (_preview!.myRequestStatus == 'pending') ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.primaryColor.withValues(
                    alpha: isDark ? 0.16 : 0.09,
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: const [
                    Icon(
                      CupertinoIcons.clock_fill,
                      size: 16,
                      color: AppTheme.primaryColor,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Request pending',
                      style: TextStyle(
                        color: AppTheme.primaryColor,
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton(
                  onPressed: _acting ? null : _cancelPendingRequest,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                    side: BorderSide(
                      color: Colors.redAccent.withValues(alpha: 0.45),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: _acting
                      ? const CupertinoActivityIndicator()
                      : const Text(
                          'Cancel request',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
            ] else
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _acting ? null : _joinOrRequest,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryColor,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                  ),
                  child: _acting
                      ? const CupertinoActivityIndicator(color: Colors.white)
                      : Text(
                          _preview!.joinMode == 'approval'
                              ? 'Request to join'
                              : 'Join group',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
