import 'dart:async';
import 'dart:io';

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
import '../../../subscription/domain/services/subscription_service.dart';
import '../../../subscription/presentation/pages/pro_paywall_sheet.dart';
import '../utils/group_avatar_picker.dart';

class CreateGroupSheet extends StatefulWidget {
  const CreateGroupSheet({super.key});

  static Future<ChatConversation?> show(BuildContext context) {
    if (!SubscriptionService.instance.isPro) {
      AppToast.show("You don't have a Pro plan. Buy Pro to get full features");
      return Future.value(null);
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return showModalBottomSheet<ChatConversation>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppTheme.overlayScrim(isDark),
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => const CreateGroupSheet(),
    );
  }

  @override
  State<CreateGroupSheet> createState() => _CreateGroupSheetState();
}

class _CreateGroupSheetState extends State<CreateGroupSheet> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _descController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();

  File? _avatarFile;
  String _joinMode = 'anyone'; // 'anyone' | 'approval'
  bool _submitting = false;

  final Map<int, UserModel> _selectedUsers = <int, UserModel>{};
  List<UserModel> _allUsers = [];
  List<UserModel> _users = [];
  bool _loadingUsers = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _nameController.addListener(_onFieldChanged);
    _descController.addListener(_onFieldChanged);
    _searchController.addListener(_applyFilter);
    _loadMyContacts();
  }

  @override
  void dispose() {
    _nameController.removeListener(_onFieldChanged);
    _descController.removeListener(_onFieldChanged);
    _searchController.removeListener(_applyFilter);
    _nameController.dispose();
    _descController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onFieldChanged() {
    if (mounted) setState(() {});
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
    setState(() {
      _loadingUsers = true;
      _loadError = null;
    });
    try {
      final contacts = await ServerChatManager.instance.getMyContactUsers();
      if (!mounted) return;
      _allUsers = contacts;
      _loadingUsers = false;
      _applyFilter();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingUsers = false;
        _loadError = AppToast.userFriendlyMessage(e);
      });
    }
  }

  Future<void> _pickAvatar() async {
    if (_submitting) return;
    HapticFeedback.selectionClick();
    final result = await GroupAvatarPicker.pickGroupAvatar(
      context,
      canRemove: _avatarFile != null,
    );
    if (!mounted || result == null) return;
    setState(() {
      _avatarFile = result.removed ? null : result.file;
    });
  }

  bool get _canSubmit {
    final name = _nameController.text.trim();
    return !_submitting && name.isNotEmpty && name.length <= 80;
  }

  Future<void> _createGroup() async {
    final name = _nameController.text.trim();
    final desc = _descController.text.trim();
    if (name.isEmpty) {
      AppToast.show('Please enter a group name.', isError: true);
      return;
    }
    if (name.length > 80) {
      AppToast.show('Group name must be 80 characters or fewer.', isError: true);
      return;
    }
    if (desc.length > 500) {
      AppToast.show(
        'Description must be 500 characters or fewer.',
        isError: true,
      );
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    HapticFeedback.mediumImpact();
    setState(() => _submitting = true);

    try {
      final serverChat = await ServerApiService.instance.createGroup(
        groupName: name,
        description: desc.isEmpty ? null : desc,
        joinMode: _joinMode,
        memberIds: _selectedUsers.keys.toList(),
        groupAvatarFile: _avatarFile,
      );

      if (serverChat.skippedUserIds.isNotEmpty) {
        AppToast.show(
          '${serverChat.skippedUserIds.length} selected contact(s) could not be added.',
        );
      }

      final synced = await ServerChatManager.instance.syncChats();
      ChatConversation? conv;
      for (final c in synced) {
        if (c.id == serverChat.id.toString()) {
          conv = c;
          break;
        }
      }

      conv ??= ChatConversation(
        id: serverChat.id.toString(),
        name: serverChat.groupName ?? name,
        avatarUrl: serverChat.groupAvatar ?? '',
        description: serverChat.description ?? (desc.isEmpty ? null : desc),
        lastMessage: '',
        lastMessageTime: 'Just now',
        lastActivityAt: DateTime.now(),
        isGroup: true,
        joinMode: serverChat.joinMode,
        myRole: serverChat.myRole ?? 'admin',
        isCreator: serverChat.isCreator,
        pendingRequestsCount: serverChat.pendingRequestsCount,
        memberNames: {for (final m in serverChat.members) m.id: m.name},
        messages: const [],
      );

      if (synced.every((c) => c.id != conv!.id)) {
        await LocalChatStorage.instance.createOrGetConversation(
          deviceId: conv.id,
          displayName: conv.name,
          avatarUrl: conv.avatarUrl,
          isGroup: true,
          description: conv.description,
          joinMode: conv.joinMode,
          myRole: conv.myRole,
          isCreator: conv.isCreator,
          pendingRequestsCount: conv.pendingRequestsCount,
          memberNames: conv.memberNames,
        );
      }

      if (!mounted) return;
      Navigator.of(context).pop(conv);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      AppToast.show(e.message, isError: true);
      if (e.isProRequired) {
        unawaited(SubscriptionService.instance.refreshStatus());
        final navigator = Navigator.of(context);
        navigator.pop();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (navigator.mounted) {
            unawaited(ProPaywallSheet.show(navigator.context));
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final screen = media.size;
    final isWide = screen.width >= 600;

    final sheetBg = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);
    final cardBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.06);

    final radius = isWide
        ? BorderRadius.circular(26)
        : const BorderRadius.vertical(top: Radius.circular(26));

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isWide ? 16 : 0,
        0,
        isWide ? 16 : 0,
        isWide ? (media.viewInsets.bottom + 16) : media.viewInsets.bottom,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: screen.height * 0.90),
        child: Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: radius,
            border: Border.all(color: borderColor, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.15),
                blurRadius: 24,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            bottom: !isWide,
            child: Column(
              children: [
                // Top Drag Handle + Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 14, 10),
                  child: Column(
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4.5,
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.24)
                                : Colors.black.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          TextButton(
                            onPressed: _submitting
                                ? null
                                : () => Navigator.of(context).pop(),
                            child: Text(
                              'Cancel',
                              style: TextStyle(
                                fontSize: 16,
                                color: AppTheme.secondaryText(isDark),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              'New Group',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 17.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                                color: AppTheme.primaryText(isDark),
                              ),
                            ),
                          ),
                          AnimatedOpacity(
                            duration: const Duration(milliseconds: 160),
                            opacity: _canSubmit ? 1.0 : 0.45,
                            child: TextButton(
                              onPressed: _canSubmit ? _createGroup : null,
                              child: _submitting
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CupertinoActivityIndicator(),
                                    )
                                  : const Text(
                                      'Create',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primaryColor,
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Scrollable Body
                Expanded(
                  child: CustomScrollView(
                    physics: const BouncingScrollPhysics(),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Photo + Name + Description Card
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: cardBg,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: borderColor,
                                    width: 0.6,
                                  ),
                                ),
                                child: Column(
                                  children: [
                                    Row(
                                      children: [
                                        GestureDetector(
                                          onTap: _pickAvatar,
                                          child: Stack(
                                            clipBehavior: Clip.none,
                                            children: [
                                              AnimatedSwitcher(
                                                duration: const Duration(
                                                  milliseconds: 220,
                                                ),
                                                child: _avatarFile != null
                                                    ? CircleAvatar(
                                                        key: ValueKey(
                                                          _avatarFile!.path,
                                                        ),
                                                        radius: 32,
                                                        backgroundImage:
                                                            FileImage(
                                                              _avatarFile!,
                                                            ),
                                                      )
                                                    : Container(
                                                        key: const ValueKey(
                                                          'placeholder',
                                                        ),
                                                        width: 64,
                                                        height: 64,
                                                        decoration:
                                                            BoxDecoration(
                                                              color: AppTheme
                                                                  .primaryColor
                                                                  .withValues(
                                                                    alpha:
                                                                        isDark
                                                                        ? 0.22
                                                                        : 0.12,
                                                                  ),
                                                              shape: BoxShape
                                                                  .circle,
                                                            ),
                                                        child: const Icon(
                                                          CupertinoIcons
                                                              .camera_fill,
                                                          color: AppTheme
                                                              .primaryColor,
                                                          size: 26,
                                                        ),
                                                      ),
                                              ),
                                              Positioned(
                                                right: -2,
                                                bottom: -2,
                                                child: Container(
                                                  width: 22,
                                                  height: 22,
                                                  decoration: BoxDecoration(
                                                    color:
                                                        AppTheme.primaryColor,
                                                    shape: BoxShape.circle,
                                                    border: Border.all(
                                                      color: cardBg,
                                                      width: 2,
                                                    ),
                                                  ),
                                                  child: Icon(
                                                    _avatarFile != null
                                                        ? CupertinoIcons.pencil
                                                        : CupertinoIcons.add,
                                                    size: 12,
                                                    color: Colors.white,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              TextField(
                                                controller: _nameController,
                                                enabled: !_submitting,
                                                maxLength: 80,
                                                textCapitalization:
                                                    TextCapitalization
                                                        .sentences,
                                                style: TextStyle(
                                                  fontSize: 16.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: AppTheme.primaryText(
                                                    isDark,
                                                  ),
                                                ),
                                                decoration: InputDecoration(
                                                  hintText: 'Group Name',
                                                  counterText: '',
                                                  border: InputBorder.none,
                                                  isDense: true,
                                                  hintStyle: TextStyle(
                                                    color:
                                                        AppTheme.secondaryText(
                                                          isDark,
                                                        ),
                                                  ),
                                                ),
                                              ),
                                              Align(
                                                alignment:
                                                    Alignment.centerRight,
                                                child: Text(
                                                  '${_nameController.text.trim().length}/80',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color:
                                                        AppTheme.secondaryText(
                                                          isDark,
                                                        ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                    Divider(
                                      height: 18,
                                      thickness: 0.5,
                                      color: AppTheme.listDivider(isDark),
                                    ),
                                    TextField(
                                      controller: _descController,
                                      enabled: !_submitting,
                                      maxLines: 2,
                                      minLines: 1,
                                      maxLength: 500,
                                      textCapitalization:
                                          TextCapitalization.sentences,
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: AppTheme.primaryText(isDark),
                                      ),
                                      decoration: InputDecoration(
                                        hintText:
                                            'Group description (optional)',
                                        counterText: '',
                                        border: InputBorder.none,
                                        isDense: true,
                                        hintStyle: TextStyle(
                                          color: AppTheme.secondaryText(isDark),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              const SizedBox(height: 16),

                              // Join Mode Section
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 4,
                                  bottom: 8,
                                ),
                                child: Text(
                                  'JOIN PERMISSION',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.6,
                                    color: AppTheme.secondaryText(isDark),
                                  ),
                                ),
                              ),
                              _JoinModeSelector(
                                value: _joinMode,
                                isDark: isDark,
                                cardBg: cardBg,
                                borderColor: borderColor,
                                onChanged: _submitting
                                    ? null
                                    : (mode) {
                                        HapticFeedback.selectionClick();
                                        setState(() => _joinMode = mode);
                                      },
                              ),

                              const SizedBox(height: 18),

                              // Selected Members Chips
                              AnimatedSize(
                                duration: const Duration(milliseconds: 200),
                                curve: Curves.easeOutCubic,
                                child: _selectedUsers.isEmpty
                                    ? const SizedBox.shrink()
                                    : Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              left: 4,
                                              bottom: 8,
                                            ),
                                            child: Text(
                                              'SELECTED MEMBERS (${_selectedUsers.length})',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                letterSpacing: 0.6,
                                                color: AppTheme.secondaryText(
                                                  isDark,
                                                ),
                                              ),
                                            ),
                                          ),
                                          SizedBox(
                                            height: 44,
                                            child: ListView.separated(
                                              scrollDirection: Axis.horizontal,
                                              itemCount: _selectedUsers.length,
                                              separatorBuilder: (_, __) =>
                                                  const SizedBox(width: 8),
                                              itemBuilder: (context, idx) {
                                                final user = _selectedUsers
                                                    .values
                                                    .elementAt(idx);
                                                return InputChip(
                                                  avatar: IosAvatar(
                                                    name: user.name,
                                                    imagePath: user.avatar,
                                                    size: 24,
                                                  ),
                                                  label: Text(
                                                    user.name,
                                                    style: const TextStyle(
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                    ),
                                                  ),
                                                  onDeleted: _submitting
                                                      ? null
                                                      : () {
                                                          HapticFeedback
                                                              .selectionClick();
                                                          setState(() {
                                                            _selectedUsers
                                                                .remove(
                                                                  user.id,
                                                                );
                                                          });
                                                        },
                                                  backgroundColor: cardBg,
                                                  side: BorderSide(
                                                    color: borderColor,
                                                  ),
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          20,
                                                        ),
                                                  ),
                                                );
                                              },
                                            ),
                                          ),
                                          const SizedBox(height: 14),
                                        ],
                                      ),
                              ),

                              // Add Members Header + Search Bar
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 4,
                                  bottom: 8,
                                ),
                                child: Text(
                                  'ADD MEMBERS (OPTIONAL)',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.6,
                                    color: AppTheme.secondaryText(isDark),
                                  ),
                                ),
                              ),
                              Container(
                                height: 42,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: cardBg,
                                  borderRadius: BorderRadius.circular(13),
                                  border: Border.all(
                                    color: borderColor,
                                    width: 0.6,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      CupertinoIcons.search,
                                      size: 17,
                                      color: AppTheme.secondaryText(isDark),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: TextField(
                                        controller: _searchController,
                                        enabled: !_submitting,
                                        style: TextStyle(
                                          fontSize: 15,
                                          color: AppTheme.primaryText(isDark),
                                        ),
                                        decoration: InputDecoration(
                                          hintText: 'Search contacts',
                                          border: InputBorder.none,
                                          isDense: true,
                                          hintStyle: TextStyle(
                                            color: AppTheme.secondaryText(
                                              isDark,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (_searchController.text.isNotEmpty)
                                      GestureDetector(
                                        onTap: () => _searchController.clear(),
                                        child: Icon(
                                          CupertinoIcons.clear_circled_solid,
                                          size: 17,
                                          color: AppTheme.secondaryText(isDark),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // User Directory List
                      if (_loadingUsers)
                        const SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: EdgeInsets.all(28),
                            child: Center(child: CupertinoActivityIndicator()),
                          ),
                        )
                      else if (_loadError != null)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              children: [
                                Text(
                                  _loadError!,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: AppTheme.secondaryText(isDark),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextButton(
                                  onPressed: _loadMyContacts,
                                  child: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        )
                      else if (_users.isEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Center(
                              child: Text(
                                _searchController.text.trim().isNotEmpty
                                    ? 'No matching contacts found.'
                                    : 'No contacts in your chat list yet. You can still create the group and share the QR link later.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: AppTheme.secondaryText(isDark),
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          sliver: SliverList(
                            delegate: SliverChildBuilderDelegate(
                              (context, index) {
                                final user = _users[index];
                                final isSelected = _selectedUsers.containsKey(
                                  user.id,
                                );
                                final isFirst = index == 0;
                                final isLast = index == _users.length - 1;

                                return Container(
                                  decoration: BoxDecoration(
                                    color: cardBg,
                                    borderRadius: BorderRadius.vertical(
                                      top: isFirst
                                          ? const Radius.circular(18)
                                          : Radius.zero,
                                      bottom: isLast
                                          ? const Radius.circular(18)
                                          : Radius.zero,
                                    ),
                                  ),
                                  child: Column(
                                    children: [
                                      ListTile(
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 2,
                                            ),
                                        leading: IosAvatar(
                                          name: user.name,
                                          imagePath: user.avatar,
                                          isOnline: user.isOnline,
                                          size: 42,
                                        ),
                                        title: Text(
                                          user.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 15.5,
                                            color: AppTheme.primaryText(isDark),
                                          ),
                                        ),
                                        subtitle:
                                            (user.phone ?? user.email ?? '')
                                                .isNotEmpty
                                            ? Text(
                                                user.phone ?? user.email ?? '',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  color: AppTheme.secondaryText(
                                                    isDark,
                                                  ),
                                                ),
                                              )
                                            : null,
                                        trailing: AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 160,
                                          ),
                                          width: 24,
                                          height: 24,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: isSelected
                                                ? AppTheme.primaryColor
                                                : Colors.transparent,
                                            border: Border.all(
                                              color: isSelected
                                                  ? AppTheme.primaryColor
                                                  : AppTheme.secondaryText(
                                                      isDark,
                                                    ).withValues(alpha: 0.45),
                                              width: 1.6,
                                            ),
                                          ),
                                          child: isSelected
                                              ? const Icon(
                                                  Icons.check_rounded,
                                                  size: 15,
                                                  color: Colors.white,
                                                )
                                              : null,
                                        ),
                                        onTap: _submitting
                                            ? null
                                            : () {
                                                HapticFeedback.selectionClick();
                                                setState(() {
                                                  if (isSelected) {
                                                    _selectedUsers.remove(
                                                      user.id,
                                                    );
                                                  } else {
                                                    _selectedUsers[user.id] =
                                                        user;
                                                  }
                                                });
                                              },
                                      ),
                                      if (!isLast)
                                        Divider(
                                          height: 0.5,
                                          thickness: 0.5,
                                          indent: 70,
                                          color: AppTheme.listDivider(isDark),
                                        ),
                                    ],
                                  ),
                                );
                              },
                              childCount: _users.length,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _JoinModeSelector extends StatelessWidget {
  final String value;
  final bool isDark;
  final Color cardBg;
  final Color borderColor;
  final ValueChanged<String>? onChanged;

  const _JoinModeSelector({
    required this.value,
    required this.isDark,
    required this.cardBg,
    required this.borderColor,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor, width: 0.6),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _JoinModeOptionTile(
            selected: value == 'anyone',
            isDark: isDark,
            icon: CupertinoIcons.qrcode,
            accentColor: AppTheme.onlineGreen,
            title: 'Anyone with the QR / link',
            subtitle: 'Anyone who scans or opens the link joins immediately',
            onTap: onChanged == null ? null : () => onChanged!('anyone'),
          ),
          Divider(
            height: 0.5,
            thickness: 0.5,
            indent: 58,
            color: AppTheme.listDivider(isDark),
          ),
          _JoinModeOptionTile(
            selected: value == 'approval',
            isDark: isDark,
            icon: CupertinoIcons.checkmark_shield_fill,
            accentColor: AppTheme.primaryColor,
            title: 'Admin approval required',
            subtitle: 'Users send a join request for an admin to accept',
            onTap: onChanged == null ? null : () => onChanged!('approval'),
          ),
        ],
      ),
    );
  }
}

class _JoinModeOptionTile extends StatelessWidget {
  final bool selected;
  final bool isDark;
  final IconData icon;
  final Color accentColor;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _JoinModeOptionTile({
    required this.selected,
    required this.isDark,
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? accentColor.withValues(alpha: isDark ? 0.12 : 0.06)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: isDark ? 0.20 : 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: accentColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.primaryText(isDark),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.secondaryText(isDark),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? accentColor : Colors.transparent,
                  border: Border.all(
                    color: selected
                        ? accentColor
                        : AppTheme.secondaryText(
                            isDark,
                          ).withValues(alpha: 0.4),
                    width: 1.6,
                  ),
                ),
                child: selected
                    ? const Icon(
                        Icons.check_rounded,
                        size: 14,
                        color: Colors.white,
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
