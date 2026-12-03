import 'dart:async';
import 'dart:ui';


import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/utils/app_toast.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';
import 'package:securecalc/src/core/widgets/shake_panic_wrapper.dart';
import 'package:securecalc/src/core/widgets/vault_edge_panel_wrapper.dart';
import 'package:securecalc/src/features/calculator/presentation/pages/calculator_page.dart';
import 'package:securecalc/src/features/calling/presentation/pages/call_history_view.dart';
import 'package:securecalc/src/features/private_folder/presentation/pages/private_folder_page.dart';

import '../../domain/entities/chat_conversation.dart';
import '../../domain/services/local_chat_storage.dart';
import '../../domain/services/attachment_cache_service.dart';
import '../../domain/services/server_api_service.dart';
import '../../domain/services/server_chat_manager.dart';
import '../../domain/services/chat_invite_service.dart';
import '../widgets/conversation_tile.dart';
import '../widgets/chat_peek_preview_dialog.dart';
import '../widgets/ios_liquid_glass_tab_bar.dart';
import '../../domain/services/bot_assistant_service.dart';
import '../../../calculator/domain/calculator_logic.dart';
import 'archived_list_page.dart';
import 'bot_chat_detail_page.dart';
import 'chat_detail_page.dart';
import 'deleted_chats_page.dart';
import 'locked_chats_page.dart';
import 'secret_settings_page.dart';
import 'share/scan_qr_page.dart';
import 'share/share_qr_page.dart';



enum ConversationFilter { all, unread, favourites, groups }

class ConversationListPage extends StatefulWidget {
  final bool isDuressMode;

  const ConversationListPage({super.key, this.isDuressMode = false});

  @override
  State<ConversationListPage> createState() => _ConversationListPageState();
}

class _ConversationListPageState extends State<ConversationListPage> with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<CallHistoryViewState> _callHistoryKey = GlobalKey<CallHistoryViewState>();
  late final PageController _pageController;

  ConversationFilter _filter = ConversationFilter.all;
  int _selectedTabIndex = 0;
  bool _showFilterChips = false;
  bool _isSyncing = false;
  bool _isLockedChatsUnlocked = false;

  int _currentChatPage = 1;
  bool _hasMoreChats = true;
  bool _isLoadingMoreChats = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pageController = PageController(initialPage: _selectedTabIndex);
    _scrollController.addListener(_onScroll);
    _searchController.addListener(_onSearchChanged);
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _warmAttachmentCache();
    _refreshServerChats();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pageController.dispose();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      if (_isLockedChatsUnlocked) {
        setState(() {
          _isLockedChatsUnlocked = false;
        });
      }
    }
  }

  void _onSearchChanged() {
    final query = _searchController.text.trim();
    final secretPasscode = CalculatorLogic.secretPasscode.trim();

    if (!widget.isDuressMode &&
        secretPasscode.isNotEmpty &&
        (query == secretPasscode || query == '$secretPasscode=')) {
      _searchController.clear();
      _searchFocusNode.unfocus();
      FocusManager.instance.primaryFocus?.unfocus();

      if (!_isLockedChatsUnlocked) {
        setState(() {
          _isLockedChatsUnlocked = true;
        });
        HapticFeedback.mediumImpact();
        AppToast.show('Locked chats revealed');
      }
      return;
    }

    setState(() {});
  }

  void _onSearchFocusChanged() {
    setState(() {});
  }

  Future<void> _warmAttachmentCache() async {
    await AttachmentCacheService.instance.warmUp();
    if (mounted) setState(() {});
  }

  void _onScroll() {
    if (_scrollController.hasClients) {
      final offset = _scrollController.offset;
      if (offset < -10) {
        if (!_showFilterChips) {
          setState(() => _showFilterChips = true);
        }
      } else if (offset > 40 &&
          _filter == ConversationFilter.all &&
          _searchController.text.isEmpty &&
          !_searchFocusNode.hasFocus) {
        if (_showFilterChips) {
          setState(() => _showFilterChips = false);
        }
      }

      if (_scrollController.position.pixels >=
          _scrollController.position.maxScrollExtent - 200) {
        _loadMoreChats();
      }
    }
  }

  Future<void> _refreshServerChats() async {
    if (widget.isDuressMode) return;
    if (mounted) setState(() => _isSyncing = true);
    try {
      _currentChatPage = 1;
      _hasMoreChats = true;
      final chats = await ServerChatManager.instance.syncChats(
        page: 1,
        limit: 20,
      );
      if (mounted) {
        setState(() {
          _hasMoreChats = chats.length >= 20;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _isSyncing = false);
      }
    }
  }

  Future<void> _loadMoreChats() async {
    if (widget.isDuressMode || _isLoadingMoreChats || !_hasMoreChats) return;
    if (mounted) setState(() => _isLoadingMoreChats = true);
    try {
      final nextPage = _currentChatPage + 1;
      final chats = await ServerChatManager.instance.syncChats(
        page: nextPage,
        limit: 20,
        append: true,
      );
      if (mounted) {
        setState(() {
          _currentChatPage = nextPage;
          _hasMoreChats = chats.length >= 20;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _isLoadingMoreChats = false);
      }
    }
  }

  void _showMoreOptionsMenu(BuildContext context) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (dialogContext, anim1, anim2) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final topPadding = MediaQuery.paddingOf(context).top;

        return Stack(
          children: [
            GestureDetector(
              onTap: () => Navigator.of(dialogContext).pop(),
              behavior: HitTestBehavior.opaque,
              child: Container(color: Colors.transparent),
            ),
            Positioned(
              left: 14,
              top: topPadding + 48,
              child: Material(
                color: Colors.transparent,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 25, sigmaY: 25),
                    child: Container(
                      width: 210,
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xDD2C2C2E)
                            : const Color(0xEEF8F8F8),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.12)
                              : Colors.black.withValues(alpha: 0.08),
                          width: 0.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.2),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Option 1: Calculator
                          InkWell(
                            onTap: () {
                              Navigator.of(dialogContext).pop();
                              FocusManager.instance.primaryFocus?.unfocus();
                              SystemChannels.textInput.invokeMethod('TextInput.hide');
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (context) => const CalculatorPage(),
                                ),
                              );
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    CupertinoIcons.number,
                                    size: 18,
                                    color: AppTheme.primaryText(isDark),
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    'Calculator',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w500,
                                      color: AppTheme.primaryText(isDark),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Divider(
                            height: 0.5,
                            thickness: 0.5,
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.1)
                                : Colors.black.withValues(alpha: 0.08),
                          ),

                          // Option 2: Private Vault
                          InkWell(
                            onTap: () {
                              Navigator.of(dialogContext).pop();
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (context) =>
                                      const PrivateFolderPage(),
                                ),
                              );
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    CupertinoIcons.folder,
                                    size: 18,
                                    color: AppTheme.primaryText(isDark),
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    'Private Vault',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w500,
                                      color: AppTheme.primaryText(isDark),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Divider(
                            height: 0.5,
                            thickness: 0.5,
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.1)
                                : Colors.black.withValues(alpha: 0.08),
                          ),

                          // Option 3: Deleted Chats
                          InkWell(
                            onTap: () {
                              Navigator.of(dialogContext).pop();
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (context) => DeletedChatsPage(
                                    isDuressMode: widget.isDuressMode,
                                  ),
                                ),
                              );
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    CupertinoIcons.trash,
                                    size: 18,
                                    color: AppTheme.primaryText(isDark),
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    'Deleted Chats',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w500,
                                      color: AppTheme.primaryText(isDark),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _startChatFromCode(String value) async {
    final targetId = ChatInvite.targetUserIdFrom(value);
    if (targetId == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Invalid code or link')));
      return;
    }
    try {
      final conv = await DirectChatStarter.instance.start(targetId);
      if (mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) => VaultEdgePanelWrapper(
              isDuressMode: widget.isDuressMode,
              child: ChatDetailPage(conversation: conv),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppToast.userFriendlyMessage(e))),
        );
      }
    }
  }

  void _showPasteCodeSheet() {
    final controller = TextEditingController();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? AppTheme.darkSurface
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          MediaQuery.of(sheetContext).viewInsets.bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Paste profile code',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Enter code or user ID...',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  final text = controller.text.trim();
                  Navigator.pop(sheetContext);
                  if (text.isNotEmpty) _startChatFromCode(text);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryColor,
                ),
                child: const Text(
                  'Start Chat',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showNewChatActionsSheet() {
    final userId = ServerApiService.instance.currentUserId;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? AppTheme.darkSurface
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.subtitleGrey.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'New chat',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                // ListTile(
                //   leading: const Icon(
                //     CupertinoIcons.person_crop_circle_badge_plus,
                //   ),
                //   title: const Text('Find a user'),
                //   subtitle: const Text('Search registered SecureCalc users'),
                //   onTap: () {
                //     Navigator.of(sheetContext).pop();
                //     _showUserSearchSheet(context);
                //   },
                // ),
                // ListTile(leading: const Icon(CupertinoIcons.person_3), title: const Text('New group'), subtitle: const Text('Create a secure group chat'), onTap: () { Navigator.of(sheetContext).pop(); _showCreateGroupSheet(context); }),
                ListTile(
                  leading: const Icon(CupertinoIcons.qrcode_viewfinder),
                  title: const Text('Scan QR code'),
                  subtitle: const Text('Scan someone’s SecureCalc profile'),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    final value = await Navigator.of(context).push<String>(
                      MaterialPageRoute(builder: (_) => const ScanQrPage()),
                    );
                    if (value != null && mounted) _startChatFromCode(value);
                  },
                ),
                ListTile(
                  leading: const Icon(CupertinoIcons.doc_on_clipboard),
                  title: const Text('Paste profile code'),
                  subtitle: const Text('Paste a code or numeric user ID'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _showPasteCodeSheet();
                  },
                ),
                if (userId != null)
                  ListTile(
                    leading: const Icon(CupertinoIcons.qrcode),
                    title: const Text('Share my profile'),
                    subtitle: const Text(
                      'Show QR code, copy code, or share link',
                    ),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ShareQrPage(
                            title: 'My profile QR',
                            subtitle: 'Let someone scan this code to start a secure chat with you.',
                            shareLink: ChatInvite.forUser(userId),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showChatPeekPreview(BuildContext context, ChatConversation conv, Rect origin) {
    showGeneralDialog(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (dialogContext, _, __) {
        return ChatPeekPreviewDialog(
          conversation: conv,
          originRect: origin,
          hostContext: context,
          isDuressMode: widget.isDuressMode,
          onOpenChat: () {
            Navigator.of(dialogContext).pop();
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => VaultEdgePanelWrapper(
                  isDuressMode: widget.isDuressMode,
                  child: ChatDetailPage(conversation: conv),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _onBottomTabTapped(int index) {
    if (_selectedTabIndex != index) {
      setState(() {
        _selectedTabIndex = index;
        _isLockedChatsUnlocked = false;
      });
      _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
      if (index == 1) {
        CallHistoryViewState.markMissedCallsAsSeen();
        _callHistoryKey.currentState?.loadCallHistory();
      }
    }
  }

  Widget _buildFloatingGlassBottomBar(bool isDark, int unreadTotal) {
    if (widget.isDuressMode) {
      return const SizedBox.shrink();
    }

    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final currentUser = ServerApiService.instance.currentUser;
    final profileImage = currentUser?.avatarUrl ?? AppPreferences.getProfileImagePath();
    final profileName = currentUser?.name ?? '';

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final resolvedAvatar = resolveAvatarUrl(profileImage);
      final cachedOrResolvedAvatar = resolvedAvatar != null
          ? (AttachmentCacheService.instance.resolveLocalPathSync(resolvedAvatar) ??
              resolvedAvatar)
          : profileImage;

      return Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: bottomPadding + 96,
        child: ValueListenableBuilder<int>(
          valueListenable: CallHistoryViewState.missedCallsNotifier,
          builder: (context, missedCallsCount, _) {
            return IosLiquidGlassTabBar(
              selectedIndex: _selectedTabIndex,
              isDark: isDark,
              primaryColor: AppTheme.primaryColor,
              chatsBadge: unreadTotal,
              callsBadge: missedCallsCount,
              avatarPath: cachedOrResolvedAvatar,
              authToken: ServerApiService.instance.authToken,
              bottomInset: bottomPadding,
              onTabSelected: _onBottomTabTapped,
            );
          },
        ),
      );
    }

    return Positioned(
      left: 18,
      right: 18,
      bottom: bottomPadding > 0 ? bottomPadding + 6 : 14,
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 25, sigmaY: 25),
            child: Container(
              height: 62,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xDD1C1C1E)
                    : Colors.white.withValues(alpha: 0.88),
                borderRadius: BorderRadius.circular(32),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.black.withValues(alpha: 0.10),
                  width: 0.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: isDark ? 0.35 : 0.10,
                    ),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _buildBottomBarNavItem(
                      index: 0,
                      icon: CupertinoIcons.chat_bubble_2_fill,
                      inactiveIcon: CupertinoIcons.chat_bubble_2,
                      label: 'Chats',
                      badgeCount: unreadTotal,
                      isDark: isDark,
                    ),
                  ),
                  Expanded(
                    child: ValueListenableBuilder<int>(
                      valueListenable: CallHistoryViewState.missedCallsNotifier,
                      builder: (context, missedCallsCount, _) {
                        return _buildBottomBarNavItem(
                          index: 1,
                          icon: CupertinoIcons.phone_fill,
                          inactiveIcon: CupertinoIcons.phone,
                          label: 'Calls',
                          badgeCount: missedCallsCount,
                          isDark: isDark,
                        );
                      },
                    ),
                  ),
                  Expanded(
                    child: _buildBottomBarNavItem(
                      index: 2,
                      icon: CupertinoIcons.person_crop_circle_fill,
                      inactiveIcon: CupertinoIcons.person_crop_circle,
                      label: 'Profile',
                      badgeCount: 0,
                      isDark: isDark,
                      avatarPath: profileImage,
                      userName: profileName,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBarNavItem({
    required int index,
    required IconData icon,
    required IconData inactiveIcon,
    required String label,
    required int badgeCount,
    required bool isDark,
    String? avatarPath,
    String? userName,
  }) {
    final isSelected = _selectedTabIndex == index;
    final hasAvatar = avatarPath != null && avatarPath.trim().isNotEmpty;

    Widget iconWidget;
    if (index == 2 && hasAvatar) {
      iconWidget = Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: isSelected
              ? Border.all(color: AppTheme.primaryColor, width: 2.0)
              : null,
        ),
        child: IosAvatar(
          name: userName ?? '',
          imagePath: avatarPath,
          size: 24,
          showOnline: false,
        ),
      );
    } else {
      iconWidget = Icon(
        isSelected ? icon : inactiveIcon,
        size: 24,
        color: isSelected
            ? AppTheme.primaryColor
            : AppTheme.secondaryText(isDark),
      );
    }

    return GestureDetector(
      onTap: () => _onBottomTabTapped(index),
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: isSelected
              ? AppTheme.primaryColor.withValues(alpha: isDark ? 0.20 : 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(24),
        ),
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                iconWidget,
                if (badgeCount > 0)
                  Positioned(
                    top: -4,
                    right: -8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF3B30),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      constraints: const BoxConstraints(
                        minWidth: 16,
                        minHeight: 16,
                      ),
                      child: Text(
                        badgeCount > 99 ? '99+' : '$badgeCount',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected
                    ? AppTheme.primaryColor
                    : AppTheme.secondaryText(isDark),
                letterSpacing: -0.1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChatsView(
    BuildContext context,
    bool isDark,
    List<ChatConversation> conversations,
  ) {
    final activeConversations = conversations
        .where((c) => !c.isArchived && !c.isLocked)
        .toList();
    final lockedConversations = conversations
        .where((c) => c.isLocked)
        .toList();
    final lockedTotal = lockedConversations.length;
    final lockedUnreadChatsCount = lockedConversations
        .where((c) => c.unreadCount > 0)
        .length;
    final archivedTotal = conversations
        .where((c) => c.isArchived)
        .length;
    final archivedUnreadChatsCount = conversations
        .where((c) => c.isArchived && c.unreadCount > 0)
        .length;

    final query = _searchController.text.trim().toLowerCase();
    final filtered =
        activeConversations.where((conv) {
          final matchesQuery =
              conv.name.toLowerCase().contains(query) ||
              conv.lastMessage.toLowerCase().contains(query);

          if (_filter == ConversationFilter.unread) {
            return matchesQuery && conv.unreadCount > 0;
          } else if (_filter == ConversationFilter.favourites) {
            return matchesQuery && conv.isPinned;
          } else if (_filter == ConversationFilter.groups) {
            return matchesQuery && conv.isGroup;
          }
          return matchesQuery;
        }).toList()..sort((a, b) {
          if (a.isPinned != b.isPinned) {
            return a.isPinned ? -1 : 1;
          }
          final aTime = a.lastActivityAt?.millisecondsSinceEpoch ?? 0;
          final bTime = b.lastActivityAt?.millisecondsSinceEpoch ?? 0;
          return bTime.compareTo(aTime);
        });

    final unreadTotal = conversations.fold<int>(
      0,
      (sum, c) => sum + c.unreadCount,
    );
    final groupTotal = conversations
        .where((c) => c.isGroup && !c.isArchived)
        .length;

    final showFilterChips =
        !widget.isDuressMode &&
        (_showFilterChips ||
            _filter != ConversationFilter.all ||
            _searchFocusNode.hasFocus ||
            _searchController.text.isNotEmpty);

    return CustomScrollView(
      controller: _scrollController,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: [
        // iOS Collapsing Large Title Header & Search/Filters
        SliverPersistentHeader(
          pinned: true,
          delegate: _IosMessagesHeaderDelegate(
            topPadding: MediaQuery.paddingOf(context).top,
            isDark: isDark,
            isSyncing: _isSyncing,
            isDuressMode: widget.isDuressMode,
            unreadTotal: unreadTotal,
            groupTotal: groupTotal,
            filter: _filter,
            showFilterChips: showFilterChips,
            searchController: _searchController,
            searchFocusNode: _searchFocusNode,
            onFilterSelected: (f) => setState(() => _filter = f),
            onMoreTap: () => _showMoreOptionsMenu(context),
            onNewChatTap: () => _showNewChatActionsSheet(),
          ),
        ),

        // Cupertino Pull-to-Refresh
        CupertinoSliverRefreshControl(onRefresh: _refreshServerChats),

        // Conversation Tiles List + Locked Chats Banner + Archived Row
        if (filtered.isEmpty && archivedTotal == 0 && !_isLockedChatsUnlocked)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      CupertinoIcons.chat_bubble_2,
                      size: 48,
                      color: AppTheme.secondaryText(isDark),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _searchController.text.isNotEmpty
                          ? 'No results for "${_searchController.text}"'
                          : 'No Conversations Yet',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.secondaryText(isDark),
                      ),
                    ),
                    if (!widget.isDuressMode) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Tap the + button above to search users and start messaging.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: AppTheme.secondaryText(isDark),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.only(bottom: 100),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final int lockedOffset = _isLockedChatsUnlocked ? 1 : 0;

                  // Locked Chats Banner (when passcode is typed in search)
                  if (_isLockedChatsUnlocked && index == 0) {
                    return Column(
                      children: [
                        InkWell(
                          onTap: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (context) => LockedChatsPage(
                                  isDuressMode: widget.isDuressMode,
                                ),
                              ),
                            );
                            if (mounted) {
                              setState(() {
                                _isLockedChatsUnlocked = false;
                              });
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16.0,
                              vertical: 12.0,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(6),
                                  decoration: const BoxDecoration(
                                    color: AppTheme.primaryColor,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    CupertinoIcons.lock_fill,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Locked Chats',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.primaryText(isDark),
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        lockedTotal > 0
                                            ? '$lockedTotal locked conversation${lockedTotal == 1 ? "" : "s"}'
                                            : 'Tap to view locked chats',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: AppTheme.secondaryText(isDark),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (lockedUnreadChatsCount > 0) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primaryColor,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '$lockedUnreadChatsCount',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ] else if (lockedTotal > 0) ...[
                                  Text(
                                    '$lockedTotal',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                      color: AppTheme.secondaryText(isDark),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Icon(
                                  CupertinoIcons.chevron_right,
                                  size: 16,
                                  color: AppTheme.secondaryText(isDark),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Divider(
                          height: 0.5,
                          thickness: 0.5,
                          color: AppTheme.listDivider(isDark),
                          indent: 54,
                        ),
                      ],
                    );
                  }

                  // Archived Row
                  if (index == lockedOffset) {
                    return Column(
                      children: [
                        InkWell(
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (context) => ArchivedListPage(
                                  isDuressMode: widget.isDuressMode,
                                ),
                              ),
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16.0,
                              vertical: 12.0,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  CupertinoIcons.archivebox,
                                  size: 22,
                                  color: AppTheme.secondaryText(isDark),
                                ),
                                const SizedBox(width: 16),
                                Text(
                                  'Archived',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.primaryText(isDark),
                                  ),
                                ),
                                const Spacer(),
                                if (archivedUnreadChatsCount > 0) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primaryColor,
                                      borderRadius:
                                          BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '$archivedUnreadChatsCount',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ] else if (archivedTotal > 0) ...[
                                  Text(
                                    '$archivedTotal',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                      color: AppTheme.secondaryText(
                                        isDark,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        Divider(
                          height: 0.5,
                          thickness: 0.5,
                          color: AppTheme.listDivider(isDark),
                          indent: 54,
                        ),
                      ],
                    );
                  }

                  final convIndex = index - 1 - lockedOffset;
                  if (convIndex == filtered.length) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              AppTheme.primaryColor,
                            ),
                          ),
                        ),
                      ),
                    );
                  }

                  final conv = filtered[convIndex];
                  return Builder(
                    builder: (tileCtx) => GestureDetector(
                      onLongPress: () {
                        final box = tileCtx.findRenderObject() as RenderBox?;
                        final rect = box != null
                            ? (box.localToGlobal(Offset.zero) & box.size)
                            : Rect.zero;
                        HapticFeedback.mediumImpact();
                        _showChatPeekPreview(context, conv, rect);
                      },
                      child: ConversationTile(
                      conversation: conv,
                      isTyping: conv.isTyping,
                      showDivider: convIndex < filtered.length - 1,
                      onTap: () {
                        FocusScope.of(context).unfocus();
                        if (conv.id == BotAssistantService.botId) {
                          BotChatDetailPage.open(
                            context,
                            conversation: conv,
                          );
                          return;
                        }
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (context) => VaultEdgePanelWrapper(
                              isDuressMode: widget.isDuressMode,
                              child: ChatDetailPage(conversation: conv),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                );
                },
                childCount:
                    1 + (_isLockedChatsUnlocked ? 1 : 0) + filtered.length + (_isLoadingMoreChats ? 1 : 0),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ShakePanicWrapper(
      child: Scaffold(
        backgroundColor: AppTheme.chatCanvas(isDark),
        body: ValueListenableBuilder<List<ChatConversation>>(
          valueListenable: LocalChatStorage.instance.conversationsNotifier,
          builder: (context, rawConversations, _) {
            final conversations = widget.isDuressMode
                ? <ChatConversation>[]
                : rawConversations;

            final unreadTotal = conversations.fold<int>(
              0,
              (sum, c) => sum + c.unreadCount,
            );

            if (widget.isDuressMode) {
              return _buildChatsView(context, isDark, conversations);
            }

            return Stack(
              children: [
                PageView(
                  controller: _pageController,
                  physics: const BouncingScrollPhysics(),
                  onPageChanged: (index) {
                    if (_selectedTabIndex != index) {
                      setState(() {
                        _selectedTabIndex = index;
                      });
                      if (index == 1) {
                        _callHistoryKey.currentState?.loadCallHistory();
                      }
                    }
                  },
                  children: [
                    _buildChatsView(context, isDark, conversations),
                    CallHistoryView(
                      key: _callHistoryKey,
                      isDuressMode: widget.isDuressMode,
                    ),
                    const SecretSettingsPage(showBackButton: false),
                  ],
                ),
                _buildFloatingGlassBottomBar(isDark, unreadTotal),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _IosMessagesHeaderDelegate extends SliverPersistentHeaderDelegate {
  final double topPadding;
  final bool isDark;
  final bool isSyncing;
  final bool isDuressMode;
  final int unreadTotal;
  final int groupTotal;
  final ConversationFilter filter;
  final bool showFilterChips;
  final TextEditingController searchController;
  final FocusNode searchFocusNode;
  final Function(ConversationFilter) onFilterSelected;
  final VoidCallback onMoreTap;
  final VoidCallback onNewChatTap;

  _IosMessagesHeaderDelegate({
    required this.topPadding,
    required this.isDark,
    required this.isSyncing,
    required this.isDuressMode,
    required this.unreadTotal,
    required this.groupTotal,
    required this.filter,
    required this.showFilterChips,
    required this.searchController,
    required this.searchFocusNode,
    required this.onFilterSelected,
    required this.onMoreTap,
    required this.onNewChatTap,
  });

  @override
  double get minExtent => 56.0 + topPadding;

  @override
  double get maxExtent =>
      ((showFilterChips && !isDuressMode) ? 208.0 : 160.0) + topPadding;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final maxScroll = maxExtent - minExtent;
    final progress = (shrinkOffset / maxScroll).clamp(0.0, 1.0);

    final largeTitleOpacity = (1.0 - (shrinkOffset / 48.0)).clamp(0.0, 1.0);
    final smallTitleOpacity = ((shrinkOffset - 34.0) / 26.0).clamp(0.0, 1.0);

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          color: AppTheme.glassSurface(isDark),
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: AppTheme.glassBorder(isDark)
                      .withValues(alpha: progress * 0.8),
                  width: 0.5,
                ),
              ),
            ),
            padding: EdgeInsets.only(top: topPadding),
            child: Stack(
              children: [
                // Top Action Bar
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 56,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16.0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Left: More actions button
                        if (!isDuressMode)
                          GestureDetector(
                            onTap: onMoreTap,
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF2C2C2E)
                                    : const Color(0xFFE9E9EF),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                CupertinoIcons.ellipsis,
                                size: 21,
                                color: AppTheme.primaryText(isDark),
                              ),
                            ),
                          )
                        else
                          const SizedBox(width: 40),

                        // Centered Small Title "Chats" (Fades in on scroll)
                        Opacity(
                          opacity: smallTitleOpacity,
                          child: Text(
                            'Chats',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.primaryText(isDark),
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),

                        // Right: Compose button
                        if (!isDuressMode)
                          GestureDetector(
                            onTap: onNewChatTap,
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: const BoxDecoration(
                                color: AppTheme.primaryColor,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                CupertinoIcons.add,
                                size: 23,
                                color: Colors.white,
                              ),
                            ),
                          )
                        else
                          const SizedBox(width: 40),
                      ],
                    ),
                  ),
                ),

                // Collapsing Section: Large Title "Chats", Search Bar & Filter Chips
                Positioned(
                  top: 56,
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Opacity(
                    opacity: largeTitleOpacity,
                    child: Transform.translate(
                      offset: Offset(0, -shrinkOffset * 0.4),
                      child: ClipRect(
                        child: SingleChildScrollView(
                          physics: const NeverScrollableScrollPhysics(),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16.0,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Large Title "Chats"
                                Text(
                                  'Chats',
                                  style: TextStyle(
                                    fontSize: 34,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: -0.9,
                                    color: AppTheme.primaryText(isDark),
                                  ),
                                ),
                                const SizedBox(height: 10),

                                // Search bar
                                Container(
                                  height: 40,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 13,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF2C2C2E)
                                        : const Color(0xFFE9E9EF),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        CupertinoIcons.search,
                                        size: 18,
                                        color: AppTheme.secondaryText(isDark),
                                      ),
                                      const SizedBox(width: 9),
                                      Expanded(
                                        child: TextField(
                                          controller: searchController,
                                          focusNode: searchFocusNode,
                                          textCapitalization: TextCapitalization.sentences,
                                          textInputAction: TextInputAction.search,
                                          keyboardType: TextInputType.text,
                                          onSubmitted: (_) => searchFocusNode.unfocus(),
                                          style: TextStyle(
                                            fontSize: 15,
                                            color: AppTheme.primaryText(isDark),
                                          ),
                                          decoration: InputDecoration(
                                            hintText: 'Search conversations',
                                            hintStyle: TextStyle(
                                              fontSize: 15,
                                              color: AppTheme.secondaryText(
                                                isDark,
                                              ),
                                            ),
                                            border: InputBorder.none,
                                            isDense: true,
                                            contentPadding: EdgeInsets.zero,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),

                                // Horizontal Filter Chips
                                if (showFilterChips) ...[
                                  const SizedBox(height: 10),
                                  SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    physics: const BouncingScrollPhysics(),
                                    child: Row(
                                      children: [
                                        _buildFilterPill(
                                          context: context,
                                          isDark: isDark,
                                          label: 'All',
                                          isSelected:
                                              filter == ConversationFilter.all,
                                          onTap: () => onFilterSelected(
                                            ConversationFilter.all,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        _buildFilterPill(
                                          context: context,
                                          isDark: isDark,
                                          label: unreadTotal > 0
                                              ? 'Unread $unreadTotal'
                                              : 'Unread',
                                          isSelected:
                                              filter ==
                                              ConversationFilter.unread,
                                          onTap: () => onFilterSelected(
                                            ConversationFilter.unread,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        _buildFilterPill(
                                          context: context,
                                          isDark: isDark,
                                          label: 'Favourites',
                                          isSelected:
                                              filter ==
                                              ConversationFilter.favourites,
                                          onTap: () => onFilterSelected(
                                            ConversationFilter.favourites,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        _buildFilterPill(
                                          context: context,
                                          isDark: isDark,
                                          label: groupTotal > 0
                                              ? 'Groups $groupTotal'
                                              : 'Groups',
                                          isSelected:
                                              filter ==
                                              ConversationFilter.groups,
                                          onTap: () => onFilterSelected(
                                            ConversationFilter.groups,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        _buildFilterPill(
                                          context: context,
                                          isDark: isDark,
                                          label: 'Communities',
                                          isSelected: false,
                                          onTap: () {},
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 12),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterPill({
    required BuildContext context,
    required bool isDark,
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final activeBg = isDark ? const Color(0xFF105E4E) : const Color(0xFFD8FDD2);
    final activeTextColor = isDark
        ? const Color(0xFF25D366)
        : const Color(0xFF075E54);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected
              ? activeBg
              : (isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7)),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected
                ? activeTextColor.withValues(alpha: 0.5)
                : Colors.transparent,
            width: 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: isSelected
                ? activeTextColor
                : AppTheme.secondaryText(isDark),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_IosMessagesHeaderDelegate oldDelegate) {
    return oldDelegate.topPadding != topPadding ||
        oldDelegate.isDark != isDark ||
        oldDelegate.isSyncing != isSyncing ||
        oldDelegate.unreadTotal != unreadTotal ||
        oldDelegate.groupTotal != groupTotal ||
        oldDelegate.filter != filter ||
        oldDelegate.showFilterChips != showFilterChips;
  }
}
