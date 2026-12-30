import 'dart:async';
import 'dart:ui';


import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/network/network_exceptions.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/utils/app_toast.dart';
import 'package:securecalc/src/core/widgets/apple_liquid_glass_popup_menu.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';
import 'package:securecalc/src/core/widgets/shake_panic_wrapper.dart';
import 'package:securecalc/src/core/widgets/vault_edge_panel_wrapper.dart';
import 'package:securecalc/src/features/calculator/presentation/pages/calculator_page.dart';
import 'package:securecalc/src/features/calling/presentation/pages/call_history_view.dart';
import 'package:securecalc/src/features/invite/presentation/pages/invite_page.dart';
import 'package:securecalc/src/features/private_folder/presentation/pages/private_folder_page.dart';
import 'package:securecalc/src/features/subscription/domain/services/subscription_service.dart';
import 'package:securecalc/src/features/subscription/presentation/pages/pro_paywall_sheet.dart';

import 'package:securecalc/src/app.dart' show appRouteObserver;
import '../../domain/entities/chat_conversation.dart';
import '../../domain/models/server_models.dart';
import '../../domain/services/call_service.dart';
import '../../domain/services/local_chat_storage.dart';
import '../../domain/services/attachment_cache_service.dart';
import '../../domain/services/notification_readiness_service.dart';
import '../../domain/services/server_api_service.dart';
import '../../domain/services/server_chat_manager.dart';
import '../../domain/services/chat_invite_service.dart';
import '../../domain/services/socket_chat_service.dart';
import '../widgets/bubble/media/media_meta_store.dart';
import '../widgets/conversation_tile.dart';
import '../widgets/chat_peek_preview_dialog.dart';
import '../widgets/create_group_sheet.dart';
import '../widgets/first_time_connect_guide_dialog.dart';
import '../widgets/group_invite_preview_sheet.dart';
import '../widgets/ios_liquid_glass_tab_bar.dart';
import '../widgets/locked_chat_pin_sheets.dart';
import '../widgets/swipe_to_archive_tile.dart';
import '../widgets/notification_readiness_widgets.dart';
import '../../domain/services/bot_assistant_service.dart';
import 'archived_list_page.dart';
import 'bot_chat_detail_page.dart';
import 'chat_detail_page.dart';
import 'deleted_chats_page.dart';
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

class _ConversationListPageState extends State<ConversationListPage>
    with WidgetsBindingObserver, RouteAware, SingleTickerProviderStateMixin {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<CallHistoryViewState> _callHistoryKey = GlobalKey<CallHistoryViewState>();
  final GlobalKey _moreButtonKey = GlobalKey();
  final GlobalKey _newChatButtonKey = GlobalKey();
  late final PageController _pageController;
  final ValueNotifier<bool> _isPeekPreviewOpen = ValueNotifier<bool>(false);

  late final AnimationController _lockedBannerController;
  late final Animation<double> _lockedBannerSizeAnim;
  late final Animation<Offset> _lockedBannerSlideAnim;
  late final Animation<double> _lockedBannerFadeAnim;

  ConversationFilter _filter = ConversationFilter.all;
  int _selectedTabIndex = 0;
  bool _showFilterChips = false;
  bool _isSyncing = false;
  bool _isLockedChatsUnlocked = false;
  String? _revealedLockPin;
  ServerChatListPageModel? _revealedLockedPage;
  bool _isVerifyingLockPin = false;
  String? _verifyingPinValue;
  String? _pendingSubmitPin;
  String? _lastFailedSearchPin;
  Timer? _pinSearchDebounceTimer;
  bool _openingLockedChats = false;
  bool _isFirstTimeGuideOpen = false;
  ModalRoute<void>? _subscribedRoute;

  int _currentChatPage = 1;
  bool _hasMoreChats = true;
  bool _isLoadingMoreChats = false;
  String? _activeSwipedChatId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lockedBannerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      reverseDuration: const Duration(milliseconds: 220),
    );
    _lockedBannerSizeAnim = CurvedAnimation(
      parent: _lockedBannerController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _lockedBannerSlideAnim = Tween<Offset>(
      begin: const Offset(0, -0.65),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _lockedBannerController,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      ),
    );
    _lockedBannerFadeAnim = CurvedAnimation(
      parent: _lockedBannerController,
      curve: const Interval(0.08, 1.0, curve: Curves.easeOut),
      reverseCurve: Curves.easeIn,
    );
    _pageController = PageController(initialPage: _selectedTabIndex);
    _scrollController.addListener(_onScroll);
    _searchController.addListener(_onSearchChanged);
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _warmAttachmentCache();
    _refreshServerChats();
    if (!widget.isDuressMode) {
      unawaited(_refreshLockStatus());
      unawaited(NotificationReadinessService.instance.refresh(force: true));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeShowFirstTimeConnectGuide();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is ModalRoute<void> && route != _subscribedRoute) {
      if (_subscribedRoute != null) {
        appRouteObserver.unsubscribe(this);
      }
      _subscribedRoute = route;
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    if (_subscribedRoute != null) {
      appRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    _pinSearchDebounceTimer?.cancel();
    _hideLockedBanner(clearSessionPin: true, updateUi: false);
    WidgetsBinding.instance.removeObserver(this);
    _lockedBannerController.dispose();
    _pageController.dispose();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    _scrollController.dispose();
    _isPeekPreviewOpen.dispose();
    super.dispose();
  }

  Future<void> _refreshLockStatus() async {
    try {
      await ServerApiService.instance.getLockPinStatus(refresh: true);
    } catch (_) {
      // Keep the last verified account's secure cache while offline.
    }
  }

  void _revealLockedBanner({
    required String pin,
    ServerChatListPageModel? page,
  }) {
    if (!mounted) return;
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      unawaited(
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        ),
      );
    }
    setState(() {
      _isLockedChatsUnlocked = true;
      _revealedLockPin = pin;
      _revealedLockedPage = page;
    });
    _lockedBannerController.forward(from: 0.0);
  }

  void _hideLockedBanner({
    bool clearSessionPin = true,
    bool updateUi = true,
  }) {
    _pinSearchDebounceTimer?.cancel();
    if (clearSessionPin) {
      ServerChatManager.instance.clearSessionLockPin();
    }
    if (_isLockedChatsUnlocked ||
        _revealedLockPin != null ||
        _revealedLockedPage != null) {
      _lockedBannerController.reset();
      if (updateUi && mounted) {
        setState(() {
          _isLockedChatsUnlocked = false;
          _revealedLockPin = null;
          _revealedLockedPage = null;
        });
      } else {
        _isLockedChatsUnlocked = false;
        _revealedLockPin = null;
        _revealedLockedPage = null;
      }
    }
  }

  @override
  void didPushNext() {
    // Any route pushed on top of ConversationListPage hides the Locked Chats banner.
    // Keep sessionPin alive ONLY while LockedChatsPage itself is open, then clear on return.
    _hideLockedBanner(clearSessionPin: !_openingLockedChats);
  }

  @override
  void didPopNext() {
    _openingLockedChats = false;
    _hideLockedBanner(clearSessionPin: true);
  }

  @override
  void didPop() {
    _openingLockedChats = false;
    _hideLockedBanner(clearSessionPin: true, updateUi: false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _hideLockedBanner(clearSessionPin: true);
    }
  }

  String _extractCleanSearchPin(String raw) {
    final query = raw.trim();
    return query.endsWith('=') ? query.substring(0, query.length - 1) : query;
  }

  void _onSearchChanged() {
    setState(() {});
    _pinSearchDebounceTimer?.cancel();

    final cleanQuery = _extractCleanSearchPin(_searchController.text);
    if (cleanQuery.isEmpty) {
      _lastFailedSearchPin = null;
      return;
    }

    if (widget.isDuressMode ||
        !RegExp(r'^\d{4,6}$').hasMatch(cleanQuery) ||
        cleanQuery == _lastFailedSearchPin) {
      return;
    }

    _pinSearchDebounceTimer = Timer(
      const Duration(milliseconds: 180),
      () => unawaited(_verifySearchLockPin(cleanQuery, fromSubmit: false)),
    );
  }

  Future<void> _onSearchSubmitted(String raw) async {
    _pinSearchDebounceTimer?.cancel();
    _searchFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();

    final cleanQuery = _extractCleanSearchPin(raw);
    if (widget.isDuressMode || !RegExp(r'^\d{4,6}$').hasMatch(cleanQuery)) {
      return;
    }

    await _verifySearchLockPin(cleanQuery, fromSubmit: true);
  }

  Future<void> _verifySearchLockPin(
    String cleanQuery, {
    required bool fromSubmit,
  }) async {
    if (!mounted || widget.isDuressMode) return;
    if (_isVerifyingLockPin) {
      if (fromSubmit && _verifyingPinValue != cleanQuery) {
        _pendingSubmitPin = cleanQuery;
      }
      return;
    }

    _isVerifyingLockPin = true;
    _verifyingPinValue = cleanQuery;
    try {
      final apiService = ServerApiService.instance;
      if (!fromSubmit && apiService.cachedLockPin?.canVerifyLocally != true) return;
      final status = await apiService.getLockPinStatus();
      if (!mounted) return;
      if (!fromSubmit &&
          _extractCleanSearchPin(_searchController.text) != cleanQuery) {
        return;
      }
      if (status.isLockedOut) {
        AppToast.show(
          'Too many incorrect PIN attempts. Please try again later.',
          isError: true,
        );
        return;
      }
      if (status.isDefault) return;

      await apiService.verifyLockPin(cleanQuery);
      if (!mounted || _extractCleanSearchPin(_searchController.text) != cleanQuery) return;

      _pendingSubmitPin = null;
      _lastFailedSearchPin = null;
      ServerChatManager.instance.setSessionLockPin(cleanQuery);
      _searchFocusNode.unfocus();
      FocusManager.instance.primaryFocus?.unfocus();
      _searchController.clear();
      _revealLockedBanner(pin: cleanQuery);
      HapticFeedback.mediumImpact();
    } on ApiException catch (e) {
      if (e.isRateLimited) {
        AppToast.show(e.message, isError: true);
      } else if (e.statusCode == 401 || e.statusCode == 403) {
        _lastFailedSearchPin = cleanQuery;
      }
    } catch (_) {
    } finally {
      _isVerifyingLockPin = false;
      _verifyingPinValue = null;
      final queuedPin = _pendingSubmitPin;
      _pendingSubmitPin = null;
      if (queuedPin != null && mounted && !_isLockedChatsUnlocked) {
        unawaited(_verifySearchLockPin(queuedPin, fromSubmit: true));
      }
    }
  }

  void _onSearchFocusChanged() {
    setState(() {});
  }

  Future<void> _warmAttachmentCache() async {
    await Future.wait([
      AttachmentCacheService.instance.warmUp(),
      MediaMetaStore.instance.warmUp(),
    ]);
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

  Future<void> _showMoreOptionsMenu() async {
    final selectedId = await AppleLiquidGlassPopupMenu.show(
      context: context,
      anchorKey: _moreButtonKey,
      preferredWidth: 222,
      alignment: AppleGlassMenuAlignment.right,
      items: const [
        AppleGlassMenuItem(
          id: 'calculator',
          title: 'Calculator',
          sfSymbol: 'number',
          icon: CupertinoIcons.number,
        ),
        AppleGlassMenuItem(
          id: 'vault',
          title: 'Private Vault',
          sfSymbol: 'folder',
          icon: CupertinoIcons.folder,
        ),
        AppleGlassMenuItem(
          id: 'deleted',
          title: 'Deleted Chats',
          sfSymbol: 'trash',
          icon: CupertinoIcons.trash,
          dividerBefore: true,
        ),
      ],
    );

    if (!mounted || selectedId == null) return;
    switch (selectedId) {
      case 'calculator':
        FocusManager.instance.primaryFocus?.unfocus();
        SystemChannels.textInput.invokeMethod('TextInput.hide');
        _hideLockedBanner();
        SocketChatService.instance.isDuressModeActive = false;
        CallService.instance.allowOverlayOverCalculator = false;
        CallService.instance.isCalculatorVisibleNotifier.value = true;
        SocketChatService.instance.disconnectIfNotAllowed();
        Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
          PageRouteBuilder(
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
            pageBuilder: (context, animation, secondaryAnimation) =>
                const CalculatorPage(),
          ),
          (route) => false,
        );
        break;
      case 'vault':
        _hideLockedBanner();
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) => const PrivateFolderPage(),
          ),
        );
        break;
      case 'deleted':
        _hideLockedBanner();
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) => DeletedChatsPage(
              isDuressMode: widget.isDuressMode,
            ),
          ),
        );
        break;
    }
  }

  Future<void> _startChatFromCode(String value) async {
    if (ChatInvite.isOutdatedGroupInvite(value)) {
      AppToast.show(
        'This link is outdated. Ask the admin for a new QR.',
        isError: true,
      );
      return;
    }

    final groupCode = ChatInvite.groupInviteCodeFrom(value);
    if (groupCode != null) {
      final conv = await GroupInvitePreviewSheet.show(
        context,
        code: groupCode,
      );
      if (conv != null && mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) => VaultEdgePanelWrapper(
              isDuressMode: widget.isDuressMode,
              child: ChatDetailPage(conversation: conv),
            ),
          ),
        );
      }
      return;
    }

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
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppTheme.overlayScrim(
        Theme.of(context).brightness == Brightness.dark,
      ),
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (sheetContext) => _PasteProfileCodeSheet(
        onSubmitCode: (code) {
          Navigator.of(sheetContext).pop();
          _startChatFromCode(code);
        },
      ),
    );
  }

  Future<void> _showPlusMenu() async {
    HapticFeedback.selectionClick();
    final isPro = SubscriptionService.instance.isPro;
    final selectedId = await AppleLiquidGlassPopupMenu.show(
      context: context,
      anchorKey: _newChatButtonKey,
      preferredWidth: 214,
      alignment: AppleGlassMenuAlignment.right,
      items: [
        const AppleGlassMenuItem(
          id: 'new_chat',
          title: 'New Chat',
          sfSymbol: 'person.badge.plus',
          icon: CupertinoIcons.person_badge_plus,
        ),
        AppleGlassMenuItem(
          id: 'new_group',
          title: 'New Group',
          sfSymbol: 'person.2.fill',
          icon: CupertinoIcons.person_2_fill,
          isMuted: !isPro,
        ),
      ],
    );
    if (!mounted || selectedId == null) return;
    if (selectedId == 'new_chat') {
      _showNewChatActionsSheet();
    } else if (selectedId == 'new_group') {
      if (!SubscriptionService.instance.isPro) {
        AppToast.show("You don't have a Pro plan. Buy Pro to get full features");
        unawaited(ProPaywallSheet.show(context));
        return;
      }
      final conv = await CreateGroupSheet.show(context);
      if (conv != null && mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) => VaultEdgePanelWrapper(
              isDuressMode: widget.isDuressMode,
              child: ChatDetailPage(conversation: conv),
            ),
          ),
        );
      }
    }
  }

  void _showNewChatActionsSheet() {
    HapticFeedback.selectionClick();
    final userId = ServerApiService.instance.currentUserId;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppTheme.overlayScrim(isDark),
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (sheetContext) => _NewChatActionsSheet(
        hasUserId: userId != null,
        onScanQr: () async {
          Navigator.of(sheetContext).pop();
          final value = await Navigator.of(context).push<String>(
            MaterialPageRoute(builder: (_) => const ScanQrPage()),
          );
          if (value != null && mounted) _startChatFromCode(value);
        },
        onPasteCode: () {
          Navigator.of(sheetContext).pop();
          _showPasteCodeSheet();
        },
        onShareProfile: userId == null
            ? null
            : () {
                Navigator.of(sheetContext).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ShareQrPage(
                      title: 'My profile QR',
                      subtitle:
                          'Let someone scan this code to start a secure chat with you.',
                      shareLink: ChatInvite.forUser(userId),
                    ),
                  ),
                );
              },
      ),
    );
  }

  Future<void> _maybeShowFirstTimeConnectGuide() async {
    if (widget.isDuressMode ||
        _isFirstTimeGuideOpen ||
        !AppPreferences.getPendingFirstTimeConnectGuide()) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted ||
        _isFirstTimeGuideOpen ||
        _selectedTabIndex != 0 ||
        !AppPreferences.getPendingFirstTimeConnectGuide()) {
      return;
    }
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      return;
    }

    _isFirstTimeGuideOpen = true;
    _isPeekPreviewOpen.value = true;
    try {
      await showGeneralDialog<void>(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        barrierLabel: 'First time guide',
        barrierColor: Colors.transparent,
        transitionDuration: const Duration(milliseconds: 220),
        transitionBuilder: (context, anim, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
          child: child,
        ),
        pageBuilder: (dialogContext, _, _) {
          return FirstTimeConnectGuideDialog(
            resolvePlusButtonRect: () {
              final ctx = _newChatButtonKey.currentContext;
              final renderObj = ctx?.findRenderObject();
              if (renderObj is RenderBox && renderObj.hasSize) {
                final topLeft = renderObj.localToGlobal(Offset.zero);
                return topLeft & renderObj.size;
              }
              return null;
            },
            onSkipOrDone: () {
              unawaited(AppPreferences.setPendingFirstTimeConnectGuide(false));
              Navigator.of(dialogContext).pop();
            },
            onOpenAddFriendSheet: () {
              unawaited(AppPreferences.setPendingFirstTimeConnectGuide(false));
              Navigator.of(dialogContext).pop();
              if (mounted) {
                _showNewChatActionsSheet();
              }
            },
            onOpenMyQrPage: () {
              unawaited(AppPreferences.setPendingFirstTimeConnectGuide(false));
              Navigator.of(dialogContext).pop();
              if (!mounted) return;
              final userId = ServerApiService.instance.currentUserId;
              if (userId == null) {
                _showNewChatActionsSheet();
                return;
              }
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ShareQrPage(
                    title: 'My profile QR',
                    subtitle:
                        'Let someone scan this code to start a secure chat with you.',
                    shareLink: ChatInvite.forUser(userId),
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      _isFirstTimeGuideOpen = false;
      if (mounted) {
        _isPeekPreviewOpen.value = false;
      }
    }
  }

  Future<void> _showChatPeekPreview(
    BuildContext context,
    ChatConversation conv,
    Rect origin,
  ) async {
    _isPeekPreviewOpen.value = true;
    try {
      await showGeneralDialog<void>(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        barrierLabel: 'Dismiss',
        barrierColor: Colors.transparent,
        transitionDuration: Duration.zero,
        pageBuilder: (dialogContext, _, _) {
          return ChatPeekPreviewDialog(
            conversation: conv,
            originRect: origin,
            hostContext: context,
            isDuressMode: widget.isDuressMode,
            onOpenChat: () {
              Navigator.of(dialogContext).pop();
              if (conv.id == BotAssistantService.botId) {
                BotChatDetailPage.open(
                  context,
                  conversation: conv,
                );
                return;
              }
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
    } finally {
      if (mounted) {
        _isPeekPreviewOpen.value = false;
      }
    }
  }

  void _onBottomTabTapped(int index) {
    if (_selectedTabIndex != index) {
      _hideLockedBanner(clearSessionPin: true, updateUi: false);
      setState(() {
        _selectedTabIndex = index;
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

    final bottomPadding = MediaQuery.viewPaddingOf(context).bottom;
    final currentUser = ServerApiService.instance.currentUser;
    final profileImage = currentUser?.avatarUrl ?? AppPreferences.getProfileImagePath();
    final profileName = currentUser?.name ?? '';

    return ValueListenableBuilder<bool>(
      valueListenable: _isPeekPreviewOpen,
      builder: (context, isPeekOpen, _) {
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS && !isPeekOpen) {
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

        final pillDecoration = BoxDecoration(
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
        );

        final pillContent = Container(
          height: 62,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: pillDecoration,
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
                  icon: CupertinoIcons.person_3_fill,
                  inactiveIcon: CupertinoIcons.person_3,
                  label: 'Invite',
                  badgeCount: 0,
                  isDark: isDark,
                ),
              ),
              Expanded(
                child: _buildBottomBarNavItem(
                  index: 3,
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
        );

        return Positioned(
          left: 18,
          right: 18,
          bottom: bottomPadding > 0 ? bottomPadding + 6 : 14,
          child: Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(32),
              child: isPeekOpen
                  ? pillContent
                  : BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 25, sigmaY: 25),
                      child: pillContent,
                    ),
            ),
          ),
        );
      },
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
    if (index == 3 && hasAvatar) {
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
    final revealedChats = _revealedLockedPage?.chats;
    final lockedTotal = revealedChats != null
        ? (_revealedLockedPage!.total > revealedChats.length
            ? _revealedLockedPage!.total
            : revealedChats.length)
        : lockedConversations.length;
    final lockedUnreadChatsCount = revealedChats != null
        ? revealedChats.where((c) => c.unreadCount > 0).length
        : lockedConversations.where((c) => c.unreadCount > 0).length;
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
            isPeekPreviewOpen: _isPeekPreviewOpen,
            moreButtonKey: _moreButtonKey,
            newChatButtonKey: _newChatButtonKey,
            onFilterSelected: (f) => setState(() => _filter = f),
            onSearchSubmitted: _onSearchSubmitted,
            onMoreTap: _showMoreOptionsMenu,
            onNewChatTap: _showPlusMenu,
          ),
        ),

        // Cupertino Pull-to-Refresh
        CupertinoSliverRefreshControl(onRefresh: _refreshServerChats),

        // Notification / Call Readiness Warning Banner (when OS permissions/channels are disabled)
        if (!widget.isDuressMode)
          SliverToBoxAdapter(
            child: NotificationReadinessBanner(isDark: isDark),
          ),

        // Animated Locked Chats Banner emerging from the search section
        if (_isLockedChatsUnlocked)
          SliverToBoxAdapter(
            child: ClipRect(
              child: SizeTransition(
                sizeFactor: _lockedBannerSizeAnim,
                alignment: Alignment.topCenter,
                child: SlideTransition(
                  position: _lockedBannerSlideAnim,
                  child: FadeTransition(
                    opacity: _lockedBannerFadeAnim,
                    child: _buildLockedChatsBanner(
                      context,
                      isDark: isDark,
                      lockedTotal: lockedTotal,
                      lockedUnreadChatsCount: lockedUnreadChatsCount,
                    ),
                  ),
                ),
              ),
            ),
          ),

        // Conversation Tiles List + Archived Row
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
            padding: EdgeInsets.only(
              bottom: 100 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  // Archived Row
                  if (index == 0) {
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

                  final convIndex = index - 1;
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
                  return SwipeToArchiveTile.archive(
                    key: ValueKey('swipe_archive_${conv.id}'),
                    id: conv.id,
                    activeSwipedId: _activeSwipedChatId,
                    rowBackgroundColor: AppTheme.chatCanvas(isDark),
                    onSwipeStarted: () {
                      FocusScope.of(context).unfocus();
                      if (_activeSwipedChatId != conv.id) {
                        setState(() => _activeSwipedChatId = conv.id);
                      }
                    },
                    onClose: () {
                      if (_activeSwipedChatId == conv.id && mounted) {
                        setState(() => _activeSwipedChatId = null);
                      }
                    },
                    onArchive: () => _archiveConversationWithUndo(conv),
                    child: Builder(
                      builder: (tileCtx) => GestureDetector(
                        onLongPress: () {
                          FocusScope.of(context).unfocus();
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
                            if (_activeSwipedChatId != null) {
                              setState(() => _activeSwipedChatId = null);
                            }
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
                    ),
                  );
                },
                childCount:
                    1 + filtered.length + (_isLoadingMoreChats ? 1 : 0),
              ),
            ),
          ),
      ],
    );
  }

  void _archiveConversationWithUndo(ChatConversation conv) {
    unawaited(LocalChatStorage.instance.setConversationArchived(conv.id, true));
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          backgroundColor:
              isDark ? const Color(0xFF2C2C2E) : const Color(0xFF1C1C1E),
          margin: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            (bottomInset > 0 ? bottomInset : 10) + 84,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          content: Text(
            '${conv.name} archived',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w500,
            ),
          ),
          action: SnackBarAction(
            label: 'Undo',
            textColor: const Color(0xFF38BDF8),
            onPressed: () {
              unawaited(
                LocalChatStorage.instance.setConversationArchived(conv.id, false),
              );
            },
          ),
        ),
      );
  }

  Widget _buildLockedChatsBanner(
    BuildContext context, {
    required bool isDark,
    required int lockedTotal,
    required int lockedUnreadChatsCount,
  }) {
    return Material(
      color: AppTheme.primaryColor.withValues(alpha: isDark ? 0.12 : 0.06),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () async {
              final pin =
                  _revealedLockPin ?? ServerChatManager.instance.sessionLockPin;
              final page = _revealedLockedPage;
              _openingLockedChats = true;
              _hideLockedBanner(clearSessionPin: false);
              try {
                await LockedChatPinFlow.openLockedChats(
                  context,
                  isDuressMode: widget.isDuressMode,
                  prefilledPin: pin,
                  preloadedPage: page,
                );
              } finally {
                _openingLockedChats = false;
                _hideLockedBanner(clearSessionPin: true);
                unawaited(ServerChatManager.instance.syncChats());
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
                    padding: const EdgeInsets.all(7),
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
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _hideLockedBanner(clearSessionPin: true, updateUi: false);
        }
      },
      child: ShakePanicWrapper(
        child: Scaffold(
          resizeToAvoidBottomInset: false,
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
                        _hideLockedBanner(
                          clearSessionPin: true,
                          updateUi: false,
                        );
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
                      const InvitePage(),
                      const SecretSettingsPage(showBackButton: false),
                    ],
                  ),
                  _buildFloatingGlassBottomBar(isDark, unreadTotal),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _NewChatActionsSheet extends StatelessWidget {
  final bool hasUserId;
  final VoidCallback onScanQr;
  final VoidCallback onPasteCode;
  final VoidCallback? onShareProfile;

  const _NewChatActionsSheet({
    required this.hasUserId,
    required this.onScanQr,
    required this.onPasteCode,
    this.onShareProfile,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final screenSize = media.size;
    final isWideViewport = screenSize.width >= 600;
    final isCompactHeight = screenSize.height < 520;

    final sheetBg = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);
    final cardBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.06);

    final radius = isWideViewport
        ? BorderRadius.circular(26)
        : const BorderRadius.vertical(top: Radius.circular(26));

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isWideViewport ? 16 : 0,
        0,
        isWideViewport ? 16 : 0,
        isWideViewport ? 16 + media.padding.bottom : 0,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: screenSize.height * 0.85),
        child: Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: radius,
            border: Border.all(color: borderColor, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
                blurRadius: 24,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            bottom: !isWideViewport,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final textScale = media.textScaler.scale(1.0);
                final useTwoColumnLayout = textScale <= 1.25 &&
                    (constraints.maxWidth >= 460 || isCompactHeight);
                final horizontalPad = constraints.maxWidth >= 420 ? 20.0 : 16.0;

                return SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    horizontalPad,
                    10,
                    horizontalPad,
                    isCompactHeight ? 14 : 20,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Drag handle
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
                      SizedBox(height: isCompactHeight ? 10 : 14),

                      // Header row
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'New Chat',
                                  style: TextStyle(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.5,
                                    color: AppTheme.primaryText(isDark),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Connect privately via QR or profile code',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: AppTheme.secondaryText(isDark),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          _SheetCloseButton(
                            isDark: isDark,
                            onTap: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                      SizedBox(height: isCompactHeight ? 14 : 18),

                      // Section: Start a conversation
                      _SheetSectionLabel(
                        text: 'START A CONVERSATION',
                        isDark: isDark,
                      ),
                      const SizedBox(height: 8),

                      if (useTwoColumnLayout)
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: _SheetActionCardTile(
                                  cardBg: cardBg,
                                  borderColor: borderColor,
                                  isDark: isDark,
                                  icon: CupertinoIcons.qrcode_viewfinder,
                                  accentColor: AppTheme.primaryColor,
                                  title: 'Scan QR Code',
                                  subtitle: 'Scan a SecureCalc profile',
                                  compactTile: true,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    onScanQr();
                                  },
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _SheetActionCardTile(
                                  cardBg: cardBg,
                                  borderColor: borderColor,
                                  isDark: isDark,
                                  icon: CupertinoIcons.doc_on_clipboard,
                                  accentColor: const Color(0xFF5856D6),
                                  title: 'Paste Profile Code',
                                  subtitle: 'Enter invite code or ID',
                                  compactTile: true,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    onPasteCode();
                                  },
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        Container(
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: borderColor, width: 0.6),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _SheetActionRow(
                                isDark: isDark,
                                icon: CupertinoIcons.qrcode_viewfinder,
                                accentColor: AppTheme.primaryColor,
                                title: 'Scan QR Code',
                                subtitle: 'Scan someone’s SecureCalc profile',
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  onScanQr();
                                },
                              ),
                              Divider(
                                height: 0.5,
                                thickness: 0.5,
                                indent: 68,
                                color: AppTheme.listDivider(isDark),
                              ),
                              _SheetActionRow(
                                isDark: isDark,
                                icon: CupertinoIcons.doc_on_clipboard,
                                accentColor: const Color(0xFF5856D6),
                                title: 'Paste Profile Code',
                                subtitle: 'Paste a code, link, or numeric user ID',
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  onPasteCode();
                                },
                              ),
                            ],
                          ),
                        ),

                      if (hasUserId && onShareProfile != null) ...[
                        SizedBox(height: isCompactHeight ? 12 : 16),
                        _SheetSectionLabel(
                          text: 'YOUR PROFILE',
                          isDark: isDark,
                        ),
                        const SizedBox(height: 8),
                        Container(
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: borderColor, width: 0.6),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: _SheetActionRow(
                            isDark: isDark,
                            icon: CupertinoIcons.qrcode,
                            accentColor: AppTheme.onlineGreen,
                            title: 'Share My Profile',
                            subtitle: 'Show QR code, copy code, or share link',
                            onTap: () {
                              HapticFeedback.selectionClick();
                              onShareProfile!();
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetSectionLabel extends StatelessWidget {
  final String text;
  final bool isDark;

  const _SheetSectionLabel({
    required this.text,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.6,
          color: AppTheme.secondaryText(isDark),
        ),
      ),
    );
  }
}

class _SheetCloseButton extends StatelessWidget {
  final bool isDark;
  final VoidCallback onTap;

  const _SheetCloseButton({
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Close',
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.black.withValues(alpha: 0.06),
                shape: BoxShape.circle,
              ),
              child: Icon(
                CupertinoIcons.xmark,
                size: 15,
                color: AppTheme.secondaryText(isDark),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetActionRow extends StatelessWidget {
  final bool isDark;
  final IconData icon;
  final Color accentColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SheetActionRow({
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
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: isDark ? 0.22 : 0.13),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  icon,
                  size: 21,
                  color: accentColor,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                        color: AppTheme.primaryText(isDark),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.secondaryText(isDark),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                CupertinoIcons.chevron_right,
                size: 16,
                color: AppTheme.secondaryText(isDark).withValues(alpha: 0.7),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetActionCardTile extends StatelessWidget {
  final Color cardBg;
  final Color borderColor;
  final bool isDark;
  final IconData icon;
  final Color accentColor;
  final String title;
  final String subtitle;
  final bool compactTile;
  final VoidCallback onTap;

  const _SheetActionCardTile({
    required this.cardBg,
    required this.borderColor,
    required this.isDark,
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.compactTile = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: borderColor, width: 0.6),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.all(compactTile ? 13 : 14),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: isDark ? 0.22 : 0.13),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, size: 20, color: accentColor),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                        color: AppTheme.primaryText(isDark),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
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
    );
  }
}

class _PasteProfileCodeSheet extends StatefulWidget {
  final ValueChanged<String> onSubmitCode;

  const _PasteProfileCodeSheet({required this.onSubmitCode});

  @override
  State<_PasteProfileCodeSheet> createState() => _PasteProfileCodeSheetState();
}

class _PasteProfileCodeSheetState extends State<_PasteProfileCodeSheet> {
  final TextEditingController _controller = TextEditingController();
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
  }

  void _onTextChanged() {
    final next = _controller.text.trim().isNotEmpty;
    if (next != _hasText) {
      setState(() => _hasText = next);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      AppToast.show('Clipboard is empty');
      return;
    }
    HapticFeedback.selectionClick();
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    HapticFeedback.lightImpact();
    widget.onSubmitCode(text);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final screenSize = media.size;
    final isWideViewport = screenSize.width >= 600;
    final isCompactHeight = screenSize.height < 520;

    final sheetBg = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);
    final fieldBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);
    final radius = isWideViewport
        ? BorderRadius.circular(26)
        : const BorderRadius.vertical(top: Radius.circular(26));

    final wideBottomPad =
        (media.viewInsets.bottom > 0
                ? media.viewInsets.bottom
                : media.padding.bottom) +
            16;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isWideViewport ? 16 : 0,
        0,
        isWideViewport ? 16 : 0,
        isWideViewport ? wideBottomPad : media.viewInsets.bottom,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: screenSize.height * 0.85),
        child: Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: radius,
            border: Border.all(color: borderColor, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
                blurRadius: 24,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            bottom: !isWideViewport,
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                isWideViewport ? 20 : 16,
                10,
                isWideViewport ? 20 : 16,
                isCompactHeight ? 14 : 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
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
                  SizedBox(height: isCompactHeight ? 10 : 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Paste Profile Code',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                                color: AppTheme.primaryText(isDark),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Enter an invite link, profile code, or user ID',
                              style: TextStyle(
                                fontSize: 13,
                                color: AppTheme.secondaryText(isDark),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      _SheetCloseButton(
                        isDark: isDark,
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    decoration: BoxDecoration(
                      color: fieldBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: borderColor, width: 0.8),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: Row(
                      children: [
                        Icon(
                          CupertinoIcons.link,
                          size: 18,
                          color: AppTheme.secondaryText(isDark),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _controller,
                            autofocus: true,
                            textInputAction: TextInputAction.go,
                            onSubmitted: (_) => _submit(),
                            style: TextStyle(
                              fontSize: 15.5,
                              color: AppTheme.primaryText(isDark),
                            ),
                            decoration: InputDecoration(
                              hintText: 'securecalc://... or user ID',
                              hintStyle: TextStyle(
                                fontSize: 15,
                                color: AppTheme.secondaryText(isDark)
                                    .withValues(alpha: 0.75),
                              ),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding:
                                  const EdgeInsets.symmetric(vertical: 11),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (_hasText)
                          GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              _controller.clear();
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                CupertinoIcons.clear_thick_circled,
                                size: 19,
                                color: AppTheme.secondaryText(isDark),
                              ),
                            ),
                          )
                        else
                          TextButton.icon(
                            onPressed: _pasteFromClipboard,
                            style: TextButton.styleFrom(
                              foregroundColor: AppTheme.primaryColor,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              backgroundColor:
                                  AppTheme.primaryColor.withValues(alpha: 0.12),
                            ),
                            icon: const Icon(
                              CupertinoIcons.doc_on_clipboard,
                              size: 14,
                            ),
                            label: const Text(
                              'Paste',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 50,
                    child: ElevatedButton(
                      onPressed: _hasText ? _submit : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryColor,
                        disabledBackgroundColor: isDark
                            ? Colors.white.withValues(alpha: 0.12)
                            : Colors.black.withValues(alpha: 0.08),
                        foregroundColor: Colors.white,
                        disabledForegroundColor:
                            AppTheme.secondaryText(isDark),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text(
                        'Start Chat',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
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
  final ValueListenable<bool> isPeekPreviewOpen;
  final GlobalKey moreButtonKey;
  final GlobalKey newChatButtonKey;
  final Function(ConversationFilter) onFilterSelected;
  final ValueChanged<String> onSearchSubmitted;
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
    required this.isPeekPreviewOpen,
    required this.moreButtonKey,
    required this.newChatButtonKey,
    required this.onFilterSelected,
    required this.onSearchSubmitted,
    required this.onMoreTap,
    required this.onNewChatTap,
  });

  static const double _topBarHeight = 54.0;

  double get _collapsibleHeight =>
      (showFilterChips && !isDuressMode) ? 102.0 : 58.0;

  @override
  double get minExtent => _topBarHeight + topPadding;

  @override
  double get maxExtent => _topBarHeight + _collapsibleHeight + topPadding;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final maxScroll = (maxExtent - minExtent).clamp(1.0, double.infinity);
    final progress = (shrinkOffset / maxScroll).clamp(0.0, 1.0);
    final searchOpacity = (1.0 - (progress * 1.35)).clamp(0.0, 1.0);

    final content = Container(
      color: AppTheme.glassSurface(isDark),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: AppTheme.glassBorder(isDark).withValues(
                alpha: 0.25 + (progress * 0.65),
              ),
              width: 0.5,
            ),
          ),
        ),
        padding: EdgeInsets.only(top: topPadding),
        child: Stack(
          children: [
            // Upper Action & Title Bar: [More]  Chats  [+]
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: _topBarHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Row(
                  children: [
                    // Left-aligned "Chats" Title on the Upper Bar
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              'Chats',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryText(isDark),
                                letterSpacing: -0.6,
                              ),
                            ),
                          ),
                          if (isSyncing) ...[
                            const SizedBox(width: 8),
                            const CupertinoActivityIndicator(radius: 7),
                          ],
                        ],
                      ),
                    ),

                    if (!isDuressMode) ...[
                      Semantics(
                        button: true,
                        label: 'More options',
                        child: Container(
                          key: moreButtonKey,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isDark
                                ? const Color(0xFF2C2C2E)
                                : const Color(0xFFE9E9EF),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.05),
                              width: 0.6,
                            ),
                          ),
                          child: Material(
                            color: Colors.transparent,
                            shape: const CircleBorder(),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                onMoreTap();
                              },
                              child: SizedBox(
                                width: 38,
                                height: 38,
                                child: Icon(
                                  CupertinoIcons.ellipsis,
                                  size: 20,
                                  color: AppTheme.primaryText(isDark),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Semantics(
                        button: true,
                        label: 'New chat',
                        child: Container(
                          key: newChatButtonKey,
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF0A84FF), Color(0xFF0066E6)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: AppTheme.primaryColor
                                    .withValues(alpha: 0.28),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Material(
                            color: Colors.transparent,
                            shape: const CircleBorder(),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                onNewChatTap();
                              },
                              child: const Center(
                                child: Icon(
                                  CupertinoIcons.add,
                                  size: 21,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Collapsing Search Bar & Filter Chips
            Positioned(
              top: _topBarHeight,
              left: 0,
              right: 0,
              bottom: 0,
              child: Opacity(
                opacity: searchOpacity,
                child: ClipRect(
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            height: 40,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF2C2C2E)
                                  : const Color(0xFFE9E9EF),
                              borderRadius: BorderRadius.circular(13),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.06)
                                    : Colors.black.withValues(alpha: 0.04),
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
                                    controller: searchController,
                                    focusNode: searchFocusNode,
                                    textCapitalization:
                                        TextCapitalization.sentences,
                                    textInputAction: TextInputAction.search,
                                    keyboardType: TextInputType.text,
                                    onSubmitted: onSearchSubmitted,
                                    style: TextStyle(
                                      fontSize: 15,
                                      color: AppTheme.primaryText(isDark),
                                    ),
                                    decoration: InputDecoration(
                                      hintText: 'Search conversations',
                                      hintStyle: TextStyle(
                                        fontSize: 15,
                                        color: AppTheme.secondaryText(isDark),
                                      ),
                                      border: InputBorder.none,
                                      isDense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  ),
                                ),
                                ValueListenableBuilder<TextEditingValue>(
                                  valueListenable: searchController,
                                  builder: (context, value, _) {
                                    if (value.text.isEmpty) {
                                      return const SizedBox.shrink();
                                    }
                                    return GestureDetector(
                                      onTap: () {
                                        HapticFeedback.selectionClick();
                                        searchController.clear();
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.only(left: 6),
                                        child: Icon(
                                          CupertinoIcons.clear_thick_circled,
                                          size: 18,
                                          color: AppTheme.secondaryText(isDark),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                          if (showFilterChips && !isDuressMode) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              height: 34,
                              child: SingleChildScrollView(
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
                                          filter == ConversationFilter.unread,
                                      onTap: () => onFilterSelected(
                                        ConversationFilter.unread,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    _buildFilterPill(
                                      context: context,
                                      isDark: isDark,
                                      label: 'Favourites',
                                      isSelected: filter ==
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
                                          filter == ConversationFilter.groups,
                                      onTap: () => onFilterSelected(
                                        ConversationFilter.groups,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return ValueListenableBuilder<bool>(
      valueListenable: isPeekPreviewOpen,
      builder: (context, disableBlur, child) {
        if (disableBlur) {
          return ColoredBox(
            color: AppTheme.chatCanvas(isDark),
            child: child,
          );
        }
        return ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: child,
          ),
        );
      },
      child: content,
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
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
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
        oldDelegate.showFilterChips != showFilterChips ||
        oldDelegate.isPeekPreviewOpen != isPeekPreviewOpen ||
        oldDelegate.moreButtonKey != moreButtonKey ||
        oldDelegate.newChatButtonKey != newChatButtonKey;
  }
}
