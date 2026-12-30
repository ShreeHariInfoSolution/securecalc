import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/utils/app_toast.dart';
import 'package:securecalc/src/core/widgets/app_bottom_sheet.dart';
import 'package:securecalc/src/core/widgets/apple_liquid_glass_popup_menu.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';
import 'package:securecalc/src/core/widgets/vault_edge_panel_wrapper.dart';
import 'package:securecalc/src/features/calling/presentation/widgets/call_history_widgets.dart';
import 'package:securecalc/src/features/calling/presentation/widgets/ios_liquid_glass_call_history_header.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:securecalc/src/features/chat/domain/entities/chat_conversation.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';
import 'package:securecalc/src/features/chat/domain/services/attachment_cache_service.dart';
import 'package:securecalc/src/features/chat/domain/services/call_service.dart';
import 'package:securecalc/src/features/chat/domain/services/local_chat_storage.dart';
import 'package:securecalc/src/features/chat/domain/services/server_api_service.dart';
import 'package:securecalc/src/features/chat/presentation/pages/chat_detail_page.dart';
import 'package:securecalc/src/features/subscription/domain/services/ad_manager_service.dart';
import 'package:securecalc/src/features/subscription/domain/services/subscription_service.dart';
import 'package:securecalc/src/features/subscription/presentation/pages/pro_paywall_sheet.dart';
import 'package:securecalc/src/features/subscription/presentation/widgets/call_limit_dialog.dart';

enum CallHistoryFilter { all, missed }

class CallHistoryView extends StatefulWidget {
  final bool isDuressMode;

  const CallHistoryView({super.key, this.isDuressMode = false});

  @override
  State<CallHistoryView> createState() => CallHistoryViewState();
}

class CallHistoryViewState extends State<CallHistoryView> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  List<CallHistoryModel> _callLogs = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  int _currentPage = 1;
  bool _hasMore = true;
  CallHistoryFilter _filter = CallHistoryFilter.all;
  CallHistoryMediaFilter _mediaFilter = CallHistoryMediaFilter.all;
  final Map<int, UserModel> _userCache = {};
  int? _currentUserId;
  int? _selectedPeerId;

  // Multi-selection state
  bool _isSelectionMode = false;
  final Set<int> _selectedIds = {};
  bool _isDeleting = false;
  bool _isStartingCall = false;
  int? _activeSwipedLogId;

  static final ValueNotifier<int> missedCallsNotifier = ValueNotifier<int>(0);
  static DateTime? _lastSeenMissedCallTime;
  static const String _prefLastSeenMissedKey = 'PREF_LAST_SEEN_MISSED_CALL_TIME';

  static Future<void> markMissedCallsAsSeen() async {
    _lastSeenMissedCallTime = DateTime.now();
    missedCallsNotifier.value = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        _prefLastSeenMissedKey,
        _lastSeenMissedCallTime!.millisecondsSinceEpoch,
      );
    } catch (_) {}
  }

  static Future<void> initLastSeenTime() async {
    if (_lastSeenMissedCallTime != null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final ms = prefs.getInt(_prefLastSeenMissedKey);
      if (ms != null && ms > 0) {
        _lastSeenMissedCallTime = DateTime.fromMillisecondsSinceEpoch(ms);
      } else {
        _lastSeenMissedCallTime = DateTime.now();
        await prefs.setInt(
          _prefLastSeenMissedKey,
          _lastSeenMissedCallTime!.millisecondsSinceEpoch,
        );
      }
    } catch (_) {}
  }

  static void onNewMissedCallReceived() {
    missedCallsNotifier.value = missedCallsNotifier.value + 1;
  }

  void _updateMissedCountNotifier() async {
    await initLastSeenTime();
    if (_lastSeenMissedCallTime == null) {
      missedCallsNotifier.value = 0;
      return;
    }
    final count = _callLogs.where((l) {
      if (!l.isMissed) return false;
      return l.createdDateTime.isAfter(_lastSeenMissedCallTime!);
    }).length;
    missedCallsNotifier.value = count;
  }

  @override
  void initState() {
    super.initState();
    _currentUserId = ServerApiService.instance.currentUserId;
    _searchController.addListener(_onSearchChanged);
    _scrollController.addListener(_onScroll);
    markMissedCallsAsSeen();
    loadCallHistory();
  }

  @override
  void dispose() {
    unawaited(AppleLiquidGlassPopupMenu.dismiss());
    _searchController.removeListener(_onSearchChanged);
    _scrollController.removeListener(_onScroll);
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    if (mounted) setState(() {});
  }

  void _onScroll() {
    if (_scrollController.hasClients) {
      final maxScroll = _scrollController.position.maxScrollExtent;
      final currentScroll = _scrollController.position.pixels;
      if (maxScroll - currentScroll <= 200) {
        _loadMoreCallHistory();
      }
    }
  }

  Future<void> loadCallHistory() async {
    if (widget.isDuressMode) {
      if (mounted) {
        setState(() {
          _callLogs = [];
          _isLoading = false;
          _hasMore = false;
          _selectedIds.clear();
          _isSelectionMode = false;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _isLoading = true;
        _currentPage = 1;
        _hasMore = true;
      });
    }

    try {
      final res = await ServerApiService.instance.getCallHistoryPaginated(
        page: 1,
        limit: 20,
      );
      if (mounted) {
        setState(() {
          _callLogs = res.items;
          _hasMore = res.hasMore;
          _isLoading = false;
        });
        _updateMissedCountNotifier();
      }
      unawaited(_resolvePeerUsers(res.items));
    } catch (e) {
      debugPrint('[CALL HISTORY] Failed to load call logs: $e');
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _loadMoreCallHistory() async {
    if (_isLoading || _isLoadingMore || !_hasMore || widget.isDuressMode) {
      return;
    }

    setState(() {
      _isLoadingMore = true;
    });

    final nextPage = _currentPage + 1;
    try {
      final res = await ServerApiService.instance.getCallHistoryPaginated(
        page: nextPage,
        limit: 20,
      );
      if (mounted) {
        final existingIds = _callLogs.map((e) => e.id).toSet();
        final newItems = res.items.where((e) => !existingIds.contains(e.id)).toList();

        setState(() {
          _callLogs.addAll(newItems);
          _currentPage = nextPage;
          _hasMore = res.hasMore;
          _isLoadingMore = false;
        });
        _updateMissedCountNotifier();

        unawaited(_resolvePeerUsers(newItems));
      }
    } catch (e) {
      debugPrint('[CALL HISTORY] Load more error: $e');
      if (mounted) {
        setState(() {
          _isLoadingMore = false;
        });
      }
    }
  }

  Future<void> _resolvePeerUsers(List<CallHistoryModel> logs) async {
    final myId = _currentUserId ?? ServerApiService.instance.currentUserId;
    final peerIdsToFetch = <int>{};

    for (final log in logs) {
      final peerId = log.getPeerUserId(myId);
      if (peerId > 0 && !_userCache.containsKey(peerId)) {
        peerIdsToFetch.add(peerId);
      }
    }

    for (final peerId in peerIdsToFetch) {
      try {
        final user = await ServerApiService.instance.getUser(peerId);
        if (user != null && mounted) {
          setState(() {
            _userCache[peerId] = user;
          });
        }
      } catch (_) {}
    }
  }

  String _getPeerName(CallHistoryModel log, List<ChatConversation> conversations) {
    final myId = _currentUserId ?? ServerApiService.instance.currentUserId;
    final peerId = log.getPeerUserId(myId);

    if (log.isOutgoing(myId) && log.calleeName?.isNotEmpty == true) {
      return log.calleeName!;
    }
    if (!log.isOutgoing(myId) && log.callerName?.isNotEmpty == true) {
      return log.callerName!;
    }

    final cachedUser = _userCache[peerId];
    if (cachedUser != null && cachedUser.name.isNotEmpty && !cachedUser.name.startsWith('User #')) {
      return cachedUser.name;
    }

    final convMatch = conversations.firstWhere(
      (c) => c.peerUserId == peerId || c.id == peerId.toString(),
      orElse: () => ChatConversation(
        id: '',
        name: '',
        avatarUrl: '',
        lastMessage: '',
        lastMessageTime: '',
        unreadCount: 0,
        messages: const [],
      ),
    );
    if (convMatch.name.isNotEmpty && !convMatch.name.startsWith('User #')) {
      return convMatch.name;
    }

    if (cachedUser != null) {
      if (cachedUser.phone?.isNotEmpty == true) return cachedUser.phone!;
      if (cachedUser.email?.isNotEmpty == true) return cachedUser.email!;
    }

    return peerId > 0 ? 'User #$peerId' : 'Unknown';
  }

  String _getPeerAvatar(CallHistoryModel log, List<ChatConversation> conversations) {
    final myId = _currentUserId ?? ServerApiService.instance.currentUserId;
    final peerId = log.getPeerUserId(myId);

    if (log.isOutgoing(myId) && log.calleeAvatar?.isNotEmpty == true) {
      return log.calleeAvatar!;
    }
    if (!log.isOutgoing(myId) && log.callerAvatar?.isNotEmpty == true) {
      return log.callerAvatar!;
    }

    final cachedUser = _userCache[peerId];
    if (cachedUser?.avatar?.isNotEmpty == true) {
      return cachedUser!.avatar!;
    }

    final convMatch = conversations.firstWhere(
      (c) => c.peerUserId == peerId || c.id == peerId.toString(),
      orElse: () => ChatConversation(
        id: '',
        name: '',
        avatarUrl: '',
        lastMessage: '',
        lastMessageTime: '',
        unreadCount: 0,
        messages: const [],
      ),
    );
    return convMatch.avatarUrl;
  }

  void _makeCall(CallHistoryModel log, List<ChatConversation> conversations, CallType type) {
    if (_isSelectionMode) {
      _toggleSelection(log.id);
      return;
    }

    final myId = _currentUserId ?? ServerApiService.instance.currentUserId;
    final peerId = log.getPeerUserId(myId);
    final peerName = _getPeerName(log, conversations);
    final peerAvatar = _getPeerAvatar(log, conversations);

    int chatHeadId = log.chatHeadId ?? 0;
    if (chatHeadId <= 0) {
      final convMatch = conversations.firstWhere(
        (c) => c.peerUserId == peerId || c.id == peerId.toString(),
        orElse: () => ChatConversation(
          id: '',
          name: '',
          avatarUrl: '',
          lastMessage: '',
          lastMessageTime: '',
          unreadCount: 0,
          messages: const [],
        ),
      );
      chatHeadId = int.tryParse(convMatch.id) ?? peerId;
    }

    if (chatHeadId <= 0) {
      AppToast.show('Unable to start call: Invalid chat ID', isError: true);
      return;
    }

    unawaited(_startCallFromHistoryWithAdGate(
      chatHeadId: chatHeadId,
      type: type,
      name: peerName,
      avatar: peerAvatar,
      peerUserId: peerId,
    ));
  }

  Future<void> _startCallFromHistoryWithAdGate({
    required int chatHeadId,
    required CallType type,
    required String name,
    required String avatar,
    required int peerUserId,
  }) async {
    if (_isStartingCall) return;

    if (CallService.instance.state != CallState.idle) {
      AppToast.show('You are already in a call', isError: true);
      return;
    }

    final sub = SubscriptionService.instance;
    if (!sub.isPro && sub.remainingCallSeconds == 0) {
      unawaited(
        CallLimitDialog.show(
          context,
          serverMessage: 'Your 15-minute free call limit has been reached.',
          onUpgradeTap: () => ProPaywallSheet.show(context),
        ),
      );
      return;
    }

    _isStartingCall = true;
    try {
      final adResult = await AdManagerService.instance.showRewardedBeforeCall();
      if (adResult != PreCallAdResult.proceed) {
        if (mounted) {
          AppToast.show('Watch the full ad to start your call.', isError: true);
        }
        return;
      }
      if (CallService.instance.state != CallState.idle ||
          CallService.instance.isCalculatorVisibleNotifier.value) {
        return;
      }
      await CallService.instance.startCall(
        chatHeadId: chatHeadId,
        type: type,
        name: name,
        avatar: avatar,
        peerUserId: peerUserId,
      );
    } catch (e) {
      if (!mounted) return;
      if (e is CallException && e.isQuotaExceeded) {
        CallLimitDialog.show(
          context,
          serverMessage: e.message,
          onUpgradeTap: () => ProPaywallSheet.show(context),
        );
      } else if (e is CallException && e.isCalleeQuotaExceeded) {
        AppToast.show(e.message, isError: true);
      } else {
        AppToast.show(AppToast.userFriendlyMessage('$e'), isError: true);
      }
    } finally {
      _isStartingCall = false;
    }
  }

  // ─── Selection Mode Handlers ────────────────────────────────────────────────

  void _toggleSelectionMode() {
    setState(() {
      _isSelectionMode = !_isSelectionMode;
      if (!_isSelectionMode) {
        _selectedIds.clear();
      }
    });
  }

  void _toggleSelection(int id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _selectAll(List<CallHistoryModel> currentFilteredLogs) {
    setState(() {
      final filteredIds = currentFilteredLogs.map((e) => e.id).toSet();
      if (_selectedIds.containsAll(filteredIds) && filteredIds.isNotEmpty) {
        _selectedIds.removeAll(filteredIds);
      } else {
        _selectedIds.addAll(filteredIds);
      }
    });
  }

  // ─── API Deletion Actions ───────────────────────────────────────────────────

  Future<void> _deleteSingleLog(CallHistoryModel log) async {
    final success = await ServerApiService.instance.deleteCallHistory(ids: [log.id]);
    if (success) {
      if (mounted) {
        setState(() {
          _callLogs.removeWhere((item) => item.id == log.id);
          _selectedIds.remove(log.id);
        });
        _updateMissedCountNotifier();
      }
      AppToast.show('Call log deleted');
    } else {
      AppToast.show('Failed to delete call log', isError: true);
    }
  }

  Future<void> _deleteSelectedLogs() async {
    if (_selectedIds.isEmpty || _isDeleting) return;

    final count = _selectedIds.length;

    final confirm = await AppBottomSheet.showConfirm(
      context,
      title: 'Delete $count Call ${count == 1 ? 'Log' : 'Logs'}?',
      message:
          'Are you sure you want to delete ${count == 1 ? 'this call log' : 'the $count selected call logs'}? This action cannot be undone.',
      confirmLabel: 'Delete',
      icon: CupertinoIcons.trash_fill,
      tone: AppSheetTone.destructive,
    );

    if (confirm != true) return;

    setState(() => _isDeleting = true);

    final idsToDelete = _selectedIds.toList();
    final success = await ServerApiService.instance.deleteCallHistory(ids: idsToDelete);

    if (mounted) {
      setState(() => _isDeleting = false);
      if (success) {
        setState(() {
          _callLogs.removeWhere((item) => idsToDelete.contains(item.id));
          _selectedIds.clear();
          _isSelectionMode = false;
        });
        _updateMissedCountNotifier();
        AppToast.show(count == 1 ? 'Call log deleted' : '$count call logs deleted');
      } else {
        AppToast.show('Failed to delete selected call logs', isError: true);
      }
    }
  }

  Future<void> _confirmClearAll() async {
    if (_callLogs.isEmpty || _isDeleting) return;

    final confirm = await AppBottomSheet.showConfirm(
      context,
      title: 'Clear Call History?',
      message:
          'Are you sure you want to clear all call history? This action cannot be undone.',
      confirmLabel: 'Clear All',
      icon: CupertinoIcons.trash_fill,
      tone: AppSheetTone.destructive,
    );

    if (confirm != true) return;

    setState(() => _isDeleting = true);

    final success = await ServerApiService.instance.deleteCallHistory(clearAll: true);

    if (mounted) {
      setState(() => _isDeleting = false);
      if (success) {
        setState(() {
          _callLogs.clear();
          _selectedIds.clear();
          _isSelectionMode = false;
        });
        _updateMissedCountNotifier();
        AppToast.show('Call history cleared');
      } else {
        AppToast.show('Failed to clear call history', isError: true);
      }
    }
  }

  Future<void> _confirmDeleteSingle(CallHistoryModel log) async {
    final confirm = await AppBottomSheet.showConfirm(
      context,
      title: 'Delete Call Log?',
      message: 'Are you sure you want to delete this call log?',
      confirmLabel: 'Delete',
      icon: CupertinoIcons.trash_fill,
      tone: AppSheetTone.destructive,
    );

    if (confirm == true) {
      await _deleteSingleLog(log);
    }
  }

  void _openMessageThread(CallHistoryModel log, List<ChatConversation> conversations) {
    final myId = _currentUserId ?? ServerApiService.instance.currentUserId;
    final peerId = log.getPeerUserId(myId);
    final peerName = _getPeerName(log, conversations);
    final peerAvatar = _getPeerAvatar(log, conversations);

    final convMatch = conversations.firstWhere(
      (c) => c.peerUserId == peerId || c.id == peerId.toString() || c.id == log.chatHeadId?.toString(),
      orElse: () => ChatConversation(
        id: (log.chatHeadId ?? peerId).toString(),
        name: peerName,
        avatarUrl: peerAvatar,
        lastMessage: '',
        lastMessageTime: '',
        unreadCount: 0,
        messages: const [],
      ),
    );

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => VaultEdgePanelWrapper(
          isDuressMode: widget.isDuressMode,
          child: ChatDetailPage(conversation: convMatch),
        ),
      ),
    );
  }

  Future<void> _showGlassPopupMenu(
    BuildContext tileContext,
    CallHistoryModel log,
    List<ChatConversation> conversations,
  ) async {
    final selectedId = await AppleLiquidGlassPopupMenu.show(
      context: context,
      anchorContext: tileContext,
      preferredWidth: 215,
      alignment: AppleGlassMenuAlignment.left,
      items: const [
        AppleGlassMenuItem(
          id: 'message',
          title: 'Message',
          sfSymbol: 'bubble.left.fill',
          icon: CupertinoIcons.chat_bubble_fill,
          showChevron: true,
        ),
        AppleGlassMenuItem(
          id: 'call',
          title: 'Call',
          sfSymbol: 'phone.fill',
          icon: CupertinoIcons.phone_fill,
          showChevron: true,
        ),
        AppleGlassMenuItem(
          id: 'video',
          title: 'Video',
          sfSymbol: 'video.fill',
          icon: CupertinoIcons.videocam_fill,
          showChevron: true,
        ),
        AppleGlassMenuItem(
          id: 'select',
          title: 'Select',
          sfSymbol: 'checkmark.circle',
          icon: CupertinoIcons.checkmark_circle,
          dividerBefore: true,
        ),
        AppleGlassMenuItem(
          id: 'delete',
          title: 'Delete',
          sfSymbol: 'trash',
          icon: CupertinoIcons.trash,
          isDestructive: true,
          dividerBefore: true,
        ),
      ],
    );

    if (!mounted || selectedId == null) return;
    switch (selectedId) {
      case 'message':
        _openMessageThread(log, conversations);
        break;
      case 'call':
        _makeCall(log, conversations, CallType.voice);
        break;
      case 'video':
        _makeCall(log, conversations, CallType.video);
        break;
      case 'select':
        setState(() {
          _isSelectionMode = true;
          _selectedIds.add(log.id);
        });
        break;
      case 'delete':
        _confirmDeleteSingle(log);
        break;
    }
  }

  List<CallHistoryPeerSummary> _buildPeerSummaries(
    List<CallHistoryModel> logs,
    List<ChatConversation> conversations,
  ) {
    final myId = _currentUserId ?? ServerApiService.instance.currentUserId;
    final byPeer = <int, List<CallHistoryModel>>{};
    final order = <int>[];

    for (final log in logs) {
      final peerId = log.getPeerUserId(myId);
      final key = peerId > 0 ? peerId : -log.id;
      if (!byPeer.containsKey(key)) {
        byPeer[key] = [];
        order.add(key);
      }
      byPeer[key]!.add(log);
    }

    return order.map((key) {
      final peerLogs = byPeer[key]!;
      final latest = peerLogs.first;
      return CallHistoryPeerSummary(
        peerId: key,
        name: _getPeerName(latest, conversations),
        avatar: _getPeerAvatar(latest, conversations),
        latestLog: latest,
        logs: peerLogs,
      );
    }).toList(growable: false);
  }

  // ─── Call Log Row Builder ───────────────────────────────────────────────────

  Widget _buildCallLogTile({
    required CallHistoryModel log,
    required List<ChatConversation> conversations,
    required String sectionTitle,
    required bool isDark,
    required bool isFirst,
    required bool isLast,
    required double horizontalMargin,
    required bool showDualActions,
    required bool isExpandedLayout,
    required int? activePeerId,
  }) {
    final myId = _currentUserId ?? ServerApiService.instance.currentUserId;
    final peerId = log.getPeerUserId(myId);
    final summaryKey = peerId > 0 ? peerId : -log.id;
    final isOutgoing = log.isOutgoing(myId);
    final isVideo = log.callType.toLowerCase() == 'video';
    final peerName = _getPeerName(log, conversations);
    final peerAvatar = _getPeerAvatar(log, conversations);
    final isSelected = _selectedIds.contains(log.id);
    final isActivePeer = isExpandedLayout &&
        !_isSelectionMode &&
        activePeerId != null &&
        activePeerId == summaryKey;

    final row = CallHistoryLogRow(
      log: log,
      peerName: peerName,
      peerAvatar: peerAvatar,
      sectionTitle: sectionTitle,
      isOutgoing: isOutgoing,
      isDark: isDark,
      isFirst: isFirst,
      isLast: isLast,
      isSelected: isSelected,
      isActivePeer: isActivePeer,
      isSelectionMode: _isSelectionMode,
      showDualActions: showDualActions,
      horizontalMargin: horizontalMargin,
      onTap: () {
        if (_isSelectionMode) {
          _toggleSelection(log.id);
        } else if (isExpandedLayout) {
          setState(() => _selectedPeerId = summaryKey);
        } else {
          _makeCall(
            log,
            conversations,
            isVideo ? CallType.video : CallType.voice,
          );
        }
      },
      onVoiceCallTap: () => _makeCall(log, conversations, CallType.voice),
      onVideoCallTap: () => _makeCall(log, conversations, CallType.video),
      onLongPress: (tileContext) =>
          _showGlassPopupMenu(tileContext, log, conversations),
    );

    if (_isSelectionMode) {
      return row;
    }

    return AppleSlideToDelete(
      key: ValueKey('call_log_${log.id}'),
      id: log.id,
      horizontalMargin: horizontalMargin,
      activeSwipedId: _activeSwipedLogId,
      onSwipeStarted: () {
        if (_activeSwipedLogId != log.id) {
          setState(() {
            _activeSwipedLogId = log.id;
          });
        }
      },
      enabled: !_isSelectionMode,
      onConfirmDelete: () async {
        return await AppBottomSheet.showConfirm(
          context,
          title: 'Delete Call Log?',
          message: 'Are you sure you want to delete this call log?',
          confirmLabel: 'Delete',
          icon: CupertinoIcons.trash_fill,
          tone: AppSheetTone.destructive,
        );
      },
      onDelete: () {
        _deleteSingleLog(log);
      },
      child: row,
    );
  }

  Widget _buildIosTitleAndSearch(
    bool isDark, {
    double horizontalPadding = 16,
  }) {
    return Padding(
      padding: EdgeInsets.fromLTRB(horizontalPadding, 4, horizontalPadding, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Calls',
            style: TextStyle(
              fontSize: 34,
              fontWeight: FontWeight.w800,
              color: AppTheme.primaryText(isDark),
              letterSpacing: -0.8,
              height: 1.12,
            ),
          ),
          const SizedBox(height: 10),
          _buildSearchField(isDark),
        ],
      ),
    );
  }

  Widget _buildSearchField(bool isDark) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 13),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1C1C1E) : const Color(0xFFE7E7EE),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.04),
          width: 0.6,
        ),
      ),
      child: Row(
        children: [
          Icon(
            CupertinoIcons.search,
            size: 18,
            color: AppTheme.secondaryText(isDark),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _searchController,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.search,
              style: TextStyle(
                fontSize: 15.5,
                color: AppTheme.primaryText(isDark),
              ),
              decoration: InputDecoration(
                hintText: 'Search calls',
                hintStyle: TextStyle(
                  fontSize: 15.5,
                  color: AppTheme.secondaryText(isDark),
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _searchController,
            builder: (context, value, _) {
              if (value.text.isEmpty) {
                return const SizedBox.shrink();
              }
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  _searchController.clear();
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topPadding = MediaQuery.paddingOf(context).top;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final isIos = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

    return ValueListenableBuilder<List<ChatConversation>>(
      valueListenable: LocalChatStorage.instance.conversationsNotifier,
      builder: (context, rawConversations, _) {
        final conversations = widget.isDuressMode
            ? <ChatConversation>[]
            : rawConversations;

        final query = _searchController.text.trim().toLowerCase();

        final scopeLogs = _callLogs.where((log) {
          final peerName = _getPeerName(log, conversations).toLowerCase();
          final matchesQuery = query.isEmpty || peerName.contains(query);
          if (!matchesQuery) return false;
          if (_filter == CallHistoryFilter.missed) {
            return log.isMissed;
          }
          return true;
        }).toList();

        final voiceCount = scopeLogs
            .where((l) => l.callType.toLowerCase() != 'video')
            .length;
        final videoCount = scopeLogs.length - voiceCount;

        final filteredLogs = scopeLogs.where((log) {
          final isVideo = log.callType.toLowerCase() == 'video';
          if (_mediaFilter == CallHistoryMediaFilter.voice) return !isVideo;
          if (_mediaFilter == CallHistoryMediaFilter.video) return isVideo;
          return true;
        }).toList();

        final missedCount = _callLogs.where((l) => l.isMissed).length;
        final allFilteredSelected = filteredLogs.isNotEmpty &&
            _selectedIds.containsAll(filteredLogs.map((e) => e.id));

        final sections = groupCallLogsByDate(filteredLogs);
        final listEntries = <_CallListEntry>[];
        for (final section in sections) {
          listEntries.add(_CallListEntry.header(section.title, section.logs.length));
          for (var i = 0; i < section.logs.length; i++) {
            listEntries.add(
              _CallListEntry.row(
                sectionTitle: section.title,
                log: section.logs[i],
                isFirst: i == 0,
                isLast: i == section.logs.length - 1,
              ),
            );
          }
        }

        final peerSummaries = _buildPeerSummaries(
          _filter == CallHistoryFilter.missed ? filteredLogs : _callLogs,
          conversations,
        );
        final filteredSummaries = _buildPeerSummaries(filteredLogs, conversations);
        final quickRedialPeers = _buildPeerSummaries(_callLogs, conversations)
            .take(8)
            .toList(growable: false);

        final currentUser = ServerApiService.instance.currentUser;
        final rawUserName = (currentUser?.name.trim().isNotEmpty == true)
            ? currentUser!.name.trim()
            : AppPreferences.getDisplayName();
        final rawAvatar =
            currentUser?.avatarUrl ?? AppPreferences.getProfileImagePath();
        final resolvedAvatarUrl = resolveAvatarUrl(rawAvatar);
        final cachedOrResolvedAvatar = resolvedAvatarUrl != null
            ? (AttachmentCacheService.instance
                    .resolveLocalPathSync(resolvedAvatarUrl) ??
                resolvedAvatarUrl)
            : rawAvatar;

        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final isExpanded = width >= 840;
            final isMedium = width >= 600 && !isExpanded;
            final horizontalPadding = isExpanded ? 16.0 : (isMedium ? 24.0 : 16.0);
            final showDualActions = isMedium;

            CallHistoryPeerSummary? activeSummary;
            if (isExpanded && filteredSummaries.isNotEmpty) {
              activeSummary = filteredSummaries.firstWhere(
                (s) => s.peerId == _selectedPeerId,
                orElse: () => peerSummaries.firstWhere(
                  (s) => s.peerId == _selectedPeerId,
                  orElse: () => filteredSummaries.first,
                ),
              );
            }

            Widget buildScrollBody({required bool inSplitPane}) {
              final listBottomPadding = _isSelectionMode
                  ? (164.0 + bottomPadding)
                  : (104.0 + bottomPadding);

              final scrollView = CustomScrollView(
                controller: _scrollController,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                physics: isIos
                    ? const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics(),
                      )
                    : const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (isIos) ...[
                    SliverToBoxAdapter(
                      child: SizedBox(height: topPadding + 56),
                    ),
                    CupertinoSliverRefreshControl(onRefresh: loadCallHistory),
                    SliverToBoxAdapter(
                      child: _buildIosTitleAndSearch(
                        isDark,
                        horizontalPadding: horizontalPadding,
                      ),
                    ),
                  ] else ...[
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _CallHistoryHeaderDelegate(
                        topPadding: topPadding,
                        horizontalPadding: horizontalPadding,
                        isDark: isDark,
                        filter: _filter,
                        isSelectionMode: _isSelectionMode,
                        selectedCount: _selectedIds.length,
                        totalCount: filteredLogs.length,
                        missedCount: missedCount,
                        allFilteredSelected: allFilteredSelected,
                        onFilterChanged: (f) => setState(() => _filter = f),
                        onToggleSelectionMode: _toggleSelectionMode,
                        onSelectAllToggle: () => _selectAll(filteredLogs),
                        onClearAllTap: _confirmClearAll,
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          horizontalPadding,
                          10,
                          horizontalPadding,
                          6,
                        ),
                        child: _buildSearchField(isDark),
                      ),
                    ),
                  ],

                  if (!_isLoading && _callLogs.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2, bottom: 4),
                        child: CallHistoryMediaFilterBar(
                          selected: _mediaFilter,
                          totalCount: scopeLogs.length,
                          voiceCount: voiceCount,
                          videoCount: videoCount,
                          isDark: isDark,
                          horizontalPadding: horizontalPadding,
                          onChanged: (next) =>
                              setState(() => _mediaFilter = next),
                        ),
                      ),
                    ),

                  if (!_isLoading &&
                      !_isSelectionMode &&
                      query.isEmpty &&
                      _filter == CallHistoryFilter.all &&
                      _mediaFilter == CallHistoryMediaFilter.all &&
                      quickRedialPeers.length >= 2)
                    SliverToBoxAdapter(
                      child: CallHistoryQuickRedialStrip(
                        peers: quickRedialPeers,
                        isDark: isDark,
                        horizontalPadding: horizontalPadding,
                        onTapPeer: (peer) {
                          if (isExpanded) {
                            setState(() => _selectedPeerId = peer.peerId);
                          } else {
                            final isVideo =
                                peer.latestLog.callType.toLowerCase() == 'video';
                            _makeCall(
                              peer.latestLog,
                              conversations,
                              isVideo ? CallType.video : CallType.voice,
                            );
                          }
                        },
                      ),
                    ),

                  if (_isLoading)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 120),
                        child: CallHistorySkeletonList(
                          horizontalMargin: horizontalPadding,
                        ),
                      ),
                    )
                  else if (filteredLogs.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _buildEmptyState(query, isDark),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.only(bottom: listBottomPadding),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            if (index < listEntries.length) {
                              final entry = listEntries[index];
                              if (entry.isHeader) {
                                return CallHistorySectionHeader(
                                  title: entry.sectionTitle,
                                  count: entry.sectionCount,
                                  isDark: isDark,
                                  horizontalPadding: horizontalPadding,
                                );
                              }
                              return _buildCallLogTile(
                                log: entry.log!,
                                conversations: conversations,
                                sectionTitle: entry.sectionTitle,
                                isDark: isDark,
                                isFirst: entry.isFirst,
                                isLast: entry.isLast,
                                horizontalMargin: horizontalPadding,
                                showDualActions: showDualActions,
                                isExpandedLayout: isExpanded,
                                activePeerId: activeSummary?.peerId,
                              );
                            }
                            return Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: CallHistorySkeletonList(
                                itemCount: 2,
                                horizontalMargin: horizontalPadding,
                              ),
                            );
                          },
                          childCount:
                              listEntries.length + (_isLoadingMore ? 1 : 0),
                        ),
                      ),
                    ),
                ],
              );

              final content = isIos
                  ? scrollView
                  : RefreshIndicator(
                      onRefresh: loadCallHistory,
                      edgeOffset: topPadding + 104,
                      color: AppTheme.primaryColor,
                      child: scrollView,
                    );

              if (!inSplitPane && isMedium) {
                return Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: content,
                  ),
                );
              }
              return content;
            }

            final dividerColor = isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.07);

            return Stack(
              children: [
                if (isExpanded)
                  Row(
                    children: [
                      SizedBox(
                        width: (width * 0.42).clamp(380.0, 440.0),
                        child: buildScrollBody(inSplitPane: true),
                      ),
                      VerticalDivider(
                        width: 1,
                        thickness: 0.8,
                        color: dividerColor,
                      ),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            top: isIos ? topPadding + 56 : topPadding,
                          ),
                          child: CallHistoryPeerDetailPane(
                            summary: activeSummary,
                            currentUserId:
                                _currentUserId ?? ServerApiService.instance.currentUserId,
                            isDark: isDark,
                            onVoiceCall: activeSummary == null
                                ? () {}
                                : () => _makeCall(
                                      activeSummary!.latestLog,
                                      conversations,
                                      CallType.voice,
                                    ),
                            onVideoCall: activeSummary == null
                                ? () {}
                                : () => _makeCall(
                                      activeSummary!.latestLog,
                                      conversations,
                                      CallType.video,
                                    ),
                            onMessage: activeSummary == null
                                ? () {}
                                : () => _openMessageThread(
                                      activeSummary!.latestLog,
                                      conversations,
                                    ),
                            onDeleteLog: _confirmDeleteSingle,
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  buildScrollBody(inSplitPane: false),

                // Floating Native iOS 26 Liquid Glass Call History Header (Edit | All/Missed | Filter)
                if (isIos)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: isExpanded
                        ? null
                        : 0,
                    width: isExpanded
                        ? (width * 0.42).clamp(380.0, 440.0)
                        : null,
                    child: IosLiquidGlassCallHistoryHeader(
                      filter:
                          _filter == CallHistoryFilter.missed ? 'missed' : 'all',
                      isDark: isDark,
                      isSelectionMode: _isSelectionMode,
                      selectedCount: _selectedIds.length,
                      totalCount: _callLogs.length,
                      missedCount: missedCount,
                      allFilteredSelected: allFilteredSelected,
                      userName: rawUserName,
                      avatarPath: cachedOrResolvedAvatar,
                      authToken: ServerApiService.instance.authToken,
                      topInset: topPadding,
                      onFilterChanged: (next) {
                        setState(() {
                          _filter = next == 'missed'
                              ? CallHistoryFilter.missed
                              : CallHistoryFilter.all;
                        });
                      },
                      onSelectModeRequested: () {
                        if (!_isSelectionMode && _callLogs.isNotEmpty) {
                          setState(() {
                            _isSelectionMode = true;
                            _selectedIds.clear();
                          });
                        }
                      },
                      onClearAllRequested: _confirmClearAll,
                      onSelectAllToggle: () => _selectAll(filteredLogs),
                      onDoneSelection: _toggleSelectionMode,
                    ),
                  ),

                // Adaptive Selection Mode Bottom Floating Delete Action Bar
                if (_isSelectionMode)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: (bottomPadding > 0 ? bottomPadding : 10) + 84,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 480),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(24),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xEE1C1C1E)
                                    : Colors.white.withValues(alpha: 0.94),
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: AppTheme.glassBorder(isDark),
                                  width: 0.6,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.25),
                                    blurRadius: 18,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Row(
                                children: [
                                  TextButton(
                                    onPressed: () => _selectAll(filteredLogs),
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      minimumSize: Size.zero,
                                    ),
                                    child: Text(
                                      allFilteredSelected ? 'Clear' : 'All',
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primaryColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    child: Text(
                                      '${_selectedIds.length} Selected',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primaryText(isDark),
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                  CupertinoButton(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 10,
                                    ),
                                    color: const Color(0xFFFF3B30),
                                    disabledColor: const Color(0xFFFF3B30)
                                        .withValues(alpha: 0.38),
                                    borderRadius: BorderRadius.circular(16),
                                    onPressed:
                                        (_selectedIds.isNotEmpty && !_isDeleting)
                                            ? _deleteSelectedLogs
                                            : null,
                                    child: _isDeleting
                                        ? const CupertinoActivityIndicator(
                                            color: Colors.white,
                                          )
                                        : Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(
                                                CupertinoIcons.trash,
                                                size: 16,
                                                color: Colors.white,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                'Delete (${_selectedIds.length})',
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white,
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
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildEmptyState(String query, bool isDark) {
    if (query.isNotEmpty) {
      return CallHistoryEmptyState(
        icon: CupertinoIcons.search,
        title: 'No Matching Calls',
        message: 'No calls matched "$query". Try another name.',
        actionLabel: 'Clear Search',
        onAction: () => _searchController.clear(),
        isDark: isDark,
      );
    }
    if (_mediaFilter != CallHistoryMediaFilter.all) {
      final isVideo = _mediaFilter == CallHistoryMediaFilter.video;
      return CallHistoryEmptyState(
        icon: isVideo
            ? CupertinoIcons.video_camera
            : CupertinoIcons.phone,
        title: isVideo ? 'No Video Calls' : 'No Voice Calls',
        message: isVideo
            ? 'Video calls matching your current filter will appear here.'
            : 'Voice calls matching your current filter will appear here.',
        actionLabel: 'Show All Calls',
        onAction: () => setState(() => _mediaFilter = CallHistoryMediaFilter.all),
        isDark: isDark,
      );
    }
    if (_filter == CallHistoryFilter.missed) {
      return CallHistoryEmptyState(
        icon: Icons.phone_missed_rounded,
        title: 'No Missed Calls',
        message: 'You are all caught up on voice and video calls.',
        actionLabel: 'View All Calls',
        onAction: () => setState(() => _filter = CallHistoryFilter.all),
        isDark: isDark,
      );
    }
    return CallHistoryEmptyState(
      icon: CupertinoIcons.phone_fill,
      title: 'No Call History',
      message: 'Voice and video calls you make or receive will appear here.',
      isDark: isDark,
    );
  }
}

class _CallListEntry {
  final String sectionTitle;
  final int sectionCount;
  final CallHistoryModel? log;
  final bool isFirst;
  final bool isLast;

  const _CallListEntry._({
    required this.sectionTitle,
    required this.sectionCount,
    this.log,
    this.isFirst = false,
    this.isLast = false,
  });

  bool get isHeader => log == null;

  factory _CallListEntry.header(String title, int count) =>
      _CallListEntry._(sectionTitle: title, sectionCount: count);

  factory _CallListEntry.row({
    required String sectionTitle,
    required CallHistoryModel log,
    required bool isFirst,
    required bool isLast,
  }) =>
      _CallListEntry._(
        sectionTitle: sectionTitle,
        sectionCount: 0,
        log: log,
        isFirst: isFirst,
        isLast: isLast,
      );
}

class _CallHistoryHeaderDelegate extends SliverPersistentHeaderDelegate {
  final double topPadding;
  final double horizontalPadding;
  final bool isDark;
  final CallHistoryFilter filter;
  final bool isSelectionMode;
  final int selectedCount;
  final int totalCount;
  final int missedCount;
  final bool allFilteredSelected;
  final ValueChanged<CallHistoryFilter> onFilterChanged;
  final VoidCallback onToggleSelectionMode;
  final VoidCallback onSelectAllToggle;
  final VoidCallback onClearAllTap;

  _CallHistoryHeaderDelegate({
    required this.topPadding,
    this.horizontalPadding = 16,
    required this.isDark,
    required this.filter,
    required this.isSelectionMode,
    required this.selectedCount,
    required this.totalCount,
    required this.missedCount,
    required this.allFilteredSelected,
    required this.onFilterChanged,
    required this.onToggleSelectionMode,
    required this.onSelectAllToggle,
    required this.onClearAllTap,
  });

  @override
  double get minExtent => 104.0 + topPadding;

  @override
  double get maxExtent => 104.0 + topPadding;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: EdgeInsets.only(
            top: topPadding,
            left: horizontalPadding,
            right: horizontalPadding,
            bottom: 8,
          ),
          decoration: BoxDecoration(
            color: AppTheme.glassSurface(isDark),
            border: Border(
              bottom: BorderSide(
                color: AppTheme.glassBorder(isDark),
                width: 0.5,
              ),
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              // Header Title & Action Bar
              Row(
                children: [
                  if (isSelectionMode) ...[
                    // Select All Action
                    GestureDetector(
                      onTap: onSelectAllToggle,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE9E9EF),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              allFilteredSelected
                                  ? CupertinoIcons.checkmark_square_fill
                                  : CupertinoIcons.square,
                              size: 16,
                              color: AppTheme.primaryColor,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              allFilteredSelected ? 'Deselect All' : 'Select All',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.primaryColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '$selectedCount Selected',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryText(isDark),
                      ),
                    ),
                    const Spacer(),
                    // Cancel Selection Mode
                    GestureDetector(
                      onTap: onToggleSelectionMode,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryColor.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Text(
                          'Cancel',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryColor,
                          ),
                        ),
                      ),
                    ),
                  ] else ...[
                    Text(
                      'Calls',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.primaryText(isDark),
                        letterSpacing: -0.6,
                      ),
                    ),
                    const Spacer(),
                    if (totalCount > 0)
                      _GlassPill(
                        tint: const Color(0xFFFF3B30),
                        isDark: isDark,
                        onTap: onClearAllTap,
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(CupertinoIcons.trash, size: 14, color: Color(0xFFFF3B30)),
                            SizedBox(width: 5),
                            Text(
                              'Clear All',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFFF3B30),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
              const SizedBox(height: 10),

              // Segmented Pill Filter (All | Missed)
              Container(
                height: 34,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF2C2C2E)
                      : const Color(0xFFE5E5EA),
                  borderRadius: BorderRadius.circular(17),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _buildFilterTab(
                        title: 'All',
                        isSelected: filter == CallHistoryFilter.all,
                        onTap: () => onFilterChanged(CallHistoryFilter.all),
                      ),
                    ),
                    Expanded(
                      child: _buildFilterTab(
                        title: 'Missed',
                        badgeCount: missedCount,
                        isSelected: filter == CallHistoryFilter.missed,
                        onTap: () => onFilterChanged(CallHistoryFilter.missed),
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

  Widget _buildFilterTab({
    required String title,
    int? badgeCount,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark ? const Color(0xFF3A3A3C) : Colors.white)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(15),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.08),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Center(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected
                      ? AppTheme.primaryText(isDark)
                      : AppTheme.secondaryText(isDark),
                ),
              ),
              if (badgeCount != null && badgeCount > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF3B30),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$badgeCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _CallHistoryHeaderDelegate oldDelegate) {
    return oldDelegate.filter != filter ||
        oldDelegate.horizontalPadding != horizontalPadding ||
        oldDelegate.isDark != isDark ||
        oldDelegate.isSelectionMode != isSelectionMode ||
        oldDelegate.selectedCount != selectedCount ||
        oldDelegate.totalCount != totalCount ||
        oldDelegate.missedCount != missedCount ||
        oldDelegate.allFilteredSelected != allFilteredSelected;
  }
}

class CallHistoryShimmerTile extends StatefulWidget {
  const CallHistoryShimmerTile({super.key});

  @override
  State<CallHistoryShimmerTile> createState() => _CallHistoryShimmerTileState();
}

class _CallHistoryShimmerTileState extends State<CallHistoryShimmerTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseColor = isDark
        ? const Color(0xFF2C2C2E)
        : const Color(0xFFE5E5EA);
    final highlightColor = isDark
        ? const Color(0xFF3A3A3C)
        : const Color(0xFFF2F2F7);

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0x991C1C1E) : Colors.white.withValues(alpha: 0.82),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: AppTheme.glassBorder(isDark),
              width: 0.6,
            ),
          ),
          child: Row(
            children: [
              _buildShimmerBox(
                width: 48,
                height: 48,
                borderRadius: 24,
                baseColor: baseColor,
                highlightColor: highlightColor,
              ),
              const SizedBox(width: 14),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildShimmerBox(
                      width: 120,
                      height: 16,
                      borderRadius: 8,
                      baseColor: baseColor,
                      highlightColor: highlightColor,
                    ),
                    const SizedBox(height: 8),
                    _buildShimmerBox(
                      width: 160,
                      height: 12,
                      borderRadius: 6,
                      baseColor: baseColor,
                      highlightColor: highlightColor,
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 8),

              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _buildShimmerBox(
                    width: 55,
                    height: 12,
                    borderRadius: 6,
                    baseColor: baseColor,
                    highlightColor: highlightColor,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildShimmerBox(
                        width: 30,
                        height: 30,
                        borderRadius: 15,
                        baseColor: baseColor,
                        highlightColor: highlightColor,
                      ),
                      const SizedBox(width: 8),
                      _buildShimmerBox(
                        width: 30,
                        height: 30,
                        borderRadius: 15,
                        baseColor: baseColor,
                        highlightColor: highlightColor,
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildShimmerBox({
    required double width,
    required double height,
    required double borderRadius,
    required Color baseColor,
    required Color highlightColor,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment(-1.8 + (_controller.value * 3.6), 0),
            end: Alignment(-0.8 + (_controller.value * 3.6), 0),
            colors: [
              baseColor,
              highlightColor,
              baseColor,
            ],
            stops: const [0.2, 0.5, 0.8],
          ),
        ),
      ),
    );
  }
}

/// Apple/iOS style swipable tile that reveals a rounded stretching delete pill button.
class AppleSlideToDelete extends StatefulWidget {
  final int id;
  final int? activeSwipedId;
  final VoidCallback onSwipeStarted;
  final Widget child;
  final Future<bool?> Function() onConfirmDelete;
  final VoidCallback onDelete;
  final bool enabled;
  final double horizontalMargin;

  const AppleSlideToDelete({
    super.key,
    required this.id,
    required this.activeSwipedId,
    required this.onSwipeStarted,
    required this.child,
    required this.onConfirmDelete,
    required this.onDelete,
    this.enabled = true,
    this.horizontalMargin = 16,
  });

  @override
  State<AppleSlideToDelete> createState() => _AppleSlideToDeleteState();
}

class _AppleSlideToDeleteState extends State<AppleSlideToDelete>
    with SingleTickerProviderStateMixin {
  static const double _bubble = 54.0;
  static const double _gap = 10.0;
  static const double _openOffset = _bubble + _gap;

  late final AnimationController _c; // value = how far the row is dragged (px)
  bool _isDeleting = false;
  bool _pastFull = false;
  double _lastRowWidth = 360.0;

  @override
  void initState() {
    super.initState();
    _c = AnimationController.unbounded(vsync: this, value: 0);
  }

  @override
  void didUpdateWidget(AppleSlideToDelete oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activeSwipedId != widget.id &&
        oldWidget.activeSwipedId == widget.id &&
        _c.value > 0 &&
        !_isDeleting) {
      _springTo(0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  TickerFuture _springTo(double target, {double velocity = 0}) {
    return _c.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 380, damping: 32),
        _c.value,
        target,
        velocity,
      ),
    );
  }

  Future<void> _triggerDelete() async {
    if (_isDeleting) return;
    _isDeleting = true;
    _springTo(_openOffset);

    final confirm = await widget.onConfirmDelete();
    if (!mounted) return;

    if (confirm == true) {
      await _springTo(_lastRowWidth);
      if (mounted) widget.onDelete();
    } else {
      _isDeleting = false;
      _springTo(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.hasBoundedWidth && constraints.maxWidth > 0
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        _lastRowWidth = w;
        final fullThreshold = w * 0.5;
        final maxBubble = math.max(_bubble, w - (widget.horizontalMargin * 2));

        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: (_) => _c.stop(),
          onHorizontalDragUpdate: (d) {
            if (_isDeleting) return;
            if (_c.value <= 0 && d.delta.dx < 0) widget.onSwipeStarted();

            final v = math.max(0.0, _c.value - d.delta.dx);
            _c.value = v;

            final past = v >= fullThreshold;
            if (past != _pastFull) {
              _pastFull = past;
              HapticFeedback.mediumImpact();
            }
          },
          onHorizontalDragEnd: (d) {
            if (_isDeleting) return;
            final vel = -(d.primaryVelocity ?? 0); // + = moving left (opening)

            if (_c.value >= fullThreshold || vel > 1400) {
              _pastFull = false;
              _triggerDelete();
            } else if (_c.value > _openOffset / 2 || vel > 300) {
              _springTo(_openOffset, velocity: vel);
            } else {
              _springTo(0, velocity: vel);
            }
          },
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _c,
              child: widget.child,
              builder: (context, child) {
                final o = math.max(0.0, _c.value);
                final progress = (o / _openOffset).clamp(0.0, 1.0);
                final bubbleWidth = o <= _openOffset
                    ? _bubble
                    : (o - _gap).clamp(_bubble, maxBubble);
                final isOpen = o > 1;

                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (o > 0)
                      Positioned(
                        right: widget.horizontalMargin,
                        top: 0,
                        bottom: 0,
                        child: Center(
                          child: Opacity(
                            opacity: progress,
                            child: Transform.scale(
                              scale: 0.45 + 0.55 * progress,
                              alignment: Alignment.centerRight,
                              child: _GlassDeleteBubble(
                                width: bubbleWidth,
                                height: _bubble,
                                onTap: _triggerDelete,
                              ),
                            ),
                          ),
                        ),
                      ),
                    Transform.translate(
                      offset: Offset(-o, 0),
                      child: isOpen
                          ? GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _springTo(0),
                              child: AbsorbPointer(child: child),
                            )
                          : child,
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

/// Apple iOS 26 red liquid-glass delete bubble that stretches into a pill
class _GlassDeleteBubble extends StatelessWidget {
  final double width;
  final double height;
  final VoidCallback onTap;

  const _GlassDeleteBubble({
    required this.width,
    required this.height,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const red = Color(0xFFFF3B30);
    final radius = BorderRadius.circular(height / 2);
    final double stretchProgress =
        ((width - height) / 110.0).clamp(0.0, 1.0).toDouble();
    final double iconLeft =
        (lerpDouble((width - 22.0) / 2.0, 22.0, stretchProgress) ?? 22.0)
            .clamp(16.0, math.max(16.0, width - 38.0));

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: red.withValues(alpha: 0.34),
              blurRadius: 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: radius,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    const Color(0xFFFF453A).withValues(alpha: 0.96),
                    red.withValues(alpha: 0.94),
                  ],
                ),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.36),
                  width: 0.8,
                ),
              ),
              child: Stack(
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: height * 0.45,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.white.withValues(alpha: 0.28),
                            Colors.white.withValues(alpha: 0.0),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: iconLeft,
                    top: 0,
                    bottom: 0,
                    child: const Center(
                      child: Icon(
                        CupertinoIcons.trash_fill,
                        color: Colors.white,
                        size: 22,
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

/// Proper Apple Liquid Glass pill button with frosted blur & liquid specular highlights
class _GlassPill extends StatefulWidget {
  final Color tint;
  final bool isDark;
  final VoidCallback onTap;
  final Widget child;

  const _GlassPill({
    required this.tint,
    required this.isDark,
    required this.onTap,
    required this.child,
  });

  @override
  State<_GlassPill> createState() => _GlassPillState();
}

class _GlassPillState extends State<_GlassPill> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(20);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? 0.93 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: widget.isDark ? 0.25 : 0.08),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: radius,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.white.withValues(alpha: widget.isDark ? 0.16 : 0.55),
                      widget.tint.withValues(alpha: widget.isDark ? 0.12 : 0.08),
                    ],
                  ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: widget.isDark ? 0.22 : 0.65),
                    width: 0.7,
                  ),
                ),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
