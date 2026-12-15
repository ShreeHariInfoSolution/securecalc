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
import 'package:securecalc/src/core/widgets/apple_liquid_glass_popup_menu.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';
import 'package:securecalc/src/core/widgets/vault_edge_panel_wrapper.dart';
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
  final Map<int, UserModel> _userCache = {};
  int? _currentUserId;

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
        CallLimitDialog.show(context, serverMessage: e.message);
      } else if (e is CallException && e.isCalleeQuotaExceeded) {
        AppToast.show(e.message, isError: true);
      } else {
        AppToast.show(AppToast.userFriendlyMessage('$e'), isError: true);
      }
    } finally {
      _isStartingCall = false;
    }
  }

  String _formatCallDate(DateTime date) {
    final now = DateTime.now();
    final localDate = date.toLocal();

    final hour12 = localDate.hour == 0
        ? 12
        : (localDate.hour > 12 ? localDate.hour - 12 : localDate.hour);
    final period = localDate.hour >= 12 ? 'PM' : 'AM';
    final minuteStr = localDate.minute.toString().padLeft(2, '0');
    final timeStr = '$hour12:$minuteStr $period';

    if (localDate.year == now.year &&
        localDate.month == now.month &&
        localDate.day == now.day) {
      return timeStr;
    }
    final yesterday = now.subtract(const Duration(days: 1));
    if (localDate.year == yesterday.year &&
        localDate.month == yesterday.month &&
        localDate.day == yesterday.day) {
      return 'Yesterday, $timeStr';
    }

    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[localDate.month - 1]} ${localDate.day}, $timeStr';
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

    final confirm = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text('Delete $count Call ${count == 1 ? 'Log' : 'Logs'}?'),
        content: Text(
          'Are you sure you want to delete ${count == 1 ? 'this call log' : 'the $count selected call logs'}? This action cannot be undone.',
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(context, false),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            child: const Text('Delete'),
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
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

    final confirm = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('Clear Call History?'),
        content: const Text(
          'Are you sure you want to clear all call history? This action cannot be undone.',
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(context, false),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            child: const Text('Clear All'),
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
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
    final confirm = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('Delete Call Log?'),
        content: const Text(
          'Are you sure you want to delete this call log?',
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(context, false),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            child: const Text('Delete'),
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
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

  // ─── Call Log Tile Builder ──────────────────────────────────────────────────

  Widget _buildCallLogTile({
    required CallHistoryModel log,
    required List<ChatConversation> conversations,
    required bool isDark,
  }) {
    final myId = _currentUserId ?? ServerApiService.instance.currentUserId;
    final isOutgoing = log.isOutgoing(myId);
    final isVideo = log.callType.toLowerCase() == 'video';
    final isMissed = log.isMissed;
    final peerName = _getPeerName(log, conversations);
    final peerAvatar = _getPeerAvatar(log, conversations);

    final Color statusColor;
    final IconData directionIcon;

    if (isMissed) {
      statusColor = const Color(0xFFFF3B30);
      directionIcon = isVideo
          ? Icons.videocam_off_rounded
          : Icons.phone_missed_rounded;
    } else if (isOutgoing) {
      statusColor = const Color(0xFF34C759);
      directionIcon = isVideo
          ? Icons.videocam_rounded
          : Icons.call_made_rounded;
    } else {
      statusColor = const Color(0xFF34C759);
      directionIcon = isVideo
          ? Icons.videocam_rounded
          : Icons.call_received_rounded;
    }

    final directionText = isMissed
        ? (isVideo ? 'Missed video call' : 'Missed voice call')
        : (isOutgoing
            ? (isVideo ? 'Outgoing video call' : 'Outgoing voice call')
            : (isVideo ? 'Incoming video call' : 'Incoming voice call'));

    final durationStr = log.formattedDuration;
    final fullStatusText = (durationStr.isNotEmpty && durationStr != 'Ended' && durationStr != '0s' && !isMissed)
        ? '$directionText • $durationStr'
        : directionText;

    final isSelected = _selectedIds.contains(log.id);

    final tileContent = Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: BoxDecoration(
        color: isSelected
            ? (isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE5F0FF))
            : (isDark
                ? const Color(0x991C1C1E)
                : Colors.white.withValues(alpha: 0.82)),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isSelected
              ? AppTheme.primaryColor
              : AppTheme.glassBorder(isDark),
          width: isSelected ? 1.5 : 0.6,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: isDark ? 0.25 : 0.04,
            ),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: Builder(
          builder: (tileContext) {
            return InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => _makeCall(
                log,
                conversations,
                isVideo ? CallType.video : CallType.voice,
              ),
              onLongPress: () => _showGlassPopupMenu(tileContext, log, conversations),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
              children: [
                // Selection Checkbox in Multi-Select Mode
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: _isSelectionMode ? 32 : 0,
                  child: _isSelectionMode
                      ? Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Icon(
                            isSelected
                                ? CupertinoIcons.checkmark_circle_fill
                                : CupertinoIcons.circle,
                            color: isSelected
                                ? AppTheme.primaryColor
                                : AppTheme.secondaryText(isDark),
                            size: 22,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),

                // User Avatar
                IosAvatar(
                  name: peerName,
                  imagePath: peerAvatar,
                  size: 48,
                ),
                const SizedBox(width: 14),

                // Peer Name & Call Info
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        peerName,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: isMissed
                              ? const Color(0xFFFF3B30)
                              : AppTheme.primaryText(isDark),
                          letterSpacing: -0.3,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Icon(
                            directionIcon,
                            size: 14,
                            color: statusColor,
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              fullStatusText,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: isMissed
                                    ? const Color(0xFFFF3B30).withValues(alpha: 0.9)
                                    : AppTheme.secondaryText(isDark),
                                fontWeight: isMissed
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(width: 8),

                // Date/Time & Call Icon Button (matching call type)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _formatCallDate(log.createdDateTime),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.secondaryText(isDark),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (!_isSelectionMode)
                      GestureDetector(
                        onTap: () => _makeCall(
                          log,
                          conversations,
                          isVideo ? CallType.video : CallType.voice,
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: isVideo
                                ? const Color(0xFF34C759).withValues(alpha: 0.12)
                                : AppTheme.primaryColor.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            isVideo ? Icons.videocam_rounded : Icons.phone_rounded,
                            size: 18,
                            color: isVideo
                                ? const Color(0xFF34C759)
                                : AppTheme.primaryColor,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  ),
);

    // Swipe-to-delete widget when NOT in multi-selection mode
    if (_isSelectionMode) {
      return tileContent;
    }

    return AppleSlideToDelete(
      key: ValueKey('call_log_${log.id}'),
      id: log.id,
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
        return await showCupertinoDialog<bool>(
          context: context,
          builder: (context) => CupertinoAlertDialog(
            title: const Text('Delete Call Log?'),
            content: const Text(
              'Are you sure you want to delete this call log?',
            ),
            actions: [
              CupertinoDialogAction(
                child: const Text('Cancel'),
                onPressed: () => Navigator.pop(context, false),
              ),
              CupertinoDialogAction(
                isDestructiveAction: true,
                child: const Text('Delete'),
                onPressed: () => Navigator.pop(context, true),
              ),
            ],
          ),
        );
      },
      onDelete: () {
        _deleteSingleLog(log);
      },
      child: tileContent,
    );
  }

  Widget _buildIosTitleAndSearch(bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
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
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF2C2C2E)
                  : const Color(0xFFE9E9EF),
              borderRadius: BorderRadius.circular(20),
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
                      hintText: 'Search',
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
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topPadding = MediaQuery.paddingOf(context).top;
    final isIos = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

    return ValueListenableBuilder<List<ChatConversation>>(
      valueListenable: LocalChatStorage.instance.conversationsNotifier,
      builder: (context, rawConversations, _) {
        final conversations = widget.isDuressMode
            ? <ChatConversation>[]
            : rawConversations;

        final query = _searchController.text.trim().toLowerCase();

        final filteredLogs = _callLogs.where((log) {
          final peerName = _getPeerName(log, conversations).toLowerCase();
          final matchesQuery = query.isEmpty || peerName.contains(query);

          if (_filter == CallHistoryFilter.missed) {
            return matchesQuery && log.isMissed;
          }
          return matchesQuery;
        }).toList();

        final missedCount = _callLogs.where((l) => l.isMissed).length;

        final allFilteredSelected = filteredLogs.isNotEmpty &&
            _selectedIds.containsAll(filteredLogs.map((e) => e.id));

        final currentUser = ServerApiService.instance.currentUser;
        final rawUserName = (currentUser?.name.trim().isNotEmpty == true)
            ? currentUser!.name.trim()
            : AppPreferences.getDisplayName();
        final rawAvatar = currentUser?.avatarUrl ?? AppPreferences.getProfileImagePath();
        final resolvedAvatarUrl = resolveAvatarUrl(rawAvatar);
        final cachedOrResolvedAvatar = resolvedAvatarUrl != null
            ? (AttachmentCacheService.instance.resolveLocalPathSync(resolvedAvatarUrl) ??
                resolvedAvatarUrl)
            : rawAvatar;

        return Stack(
          children: [
            CustomScrollView(
              controller: _scrollController,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: [
                if (isIos) ...[
                  SliverToBoxAdapter(
                    child: SizedBox(height: topPadding + 56),
                  ),
                  CupertinoSliverRefreshControl(onRefresh: loadCallHistory),
                  SliverToBoxAdapter(
                    child: _buildIosTitleAndSearch(isDark),
                  ),
                ] else ...[
                  // Android persistent header (kept as-is)
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: _CallHistoryHeaderDelegate(
                      topPadding: topPadding,
                      isDark: isDark,
                      filter: _filter,
                      searchController: _searchController,
                      isSelectionMode: _isSelectionMode,
                      selectedCount: _selectedIds.length,
                      totalCount: filteredLogs.length,
                      missedCount: missedCount,
                      allFilteredSelected: allFilteredSelected,
                      onFilterChanged: (f) => setState(() => _filter = f),
                      onRefresh: loadCallHistory,
                      onToggleSelectionMode: _toggleSelectionMode,
                      onSelectAllToggle: () => _selectAll(filteredLogs),
                      onClearAllTap: _confirmClearAll,
                    ),
                  ),
                  CupertinoSliverRefreshControl(onRefresh: loadCallHistory),
                ],

                // Call log items
                if (_isLoading)
                  SliverPadding(
                    padding: const EdgeInsets.only(top: 8, bottom: 120),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => const CallHistoryShimmerTile(),
                        childCount: 8,
                      ),
                    ),
                  )
                else if (filteredLogs.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF2C2C2E)
                                    : const Color(0xFFF2F2F7),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                _filter == CallHistoryFilter.missed
                                    ? Icons.phone_missed_rounded
                                    : CupertinoIcons.phone_fill,
                                size: 34,
                                color: AppTheme.secondaryText(isDark),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              _filter == CallHistoryFilter.missed
                                  ? 'No Missed Calls'
                                  : 'No Call History',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.primaryText(isDark),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _filter == CallHistoryFilter.missed
                                  ? 'You have no missed voice or video calls.'
                                  : 'Voice and video calls you make or receive will appear here.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: AppTheme.secondaryText(isDark),
                              ),
                            ),
                            const SizedBox(height: 70),
                          ],
                        ),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.only(
                      top: 8,
                      bottom: _isSelectionMode
                          ? (160 + (MediaQuery.paddingOf(context).bottom > 0 ? MediaQuery.paddingOf(context).bottom : 0))
                          : (100 + (MediaQuery.paddingOf(context).bottom > 0 ? MediaQuery.paddingOf(context).bottom : 0)),
                    ),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          if (index < filteredLogs.length) {
                            final log = filteredLogs[index];
                            return _buildCallLogTile(
                              log: log,
                              conversations: conversations,
                              isDark: isDark,
                            );
                          }
                          return const CallHistoryShimmerTile();
                        },
                        childCount: filteredLogs.length + (_isLoadingMore ? 2 : 0),
                      ),
                    ),
                  ),
              ],
            ),

            // Floating Native iOS 26 Liquid Glass Call History Header (Edit | All/Missed | Filter)
            if (isIos)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IosLiquidGlassCallHistoryHeader(
                  filter: _filter == CallHistoryFilter.missed ? 'missed' : 'all',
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

            // Selection Mode Bottom Floating Delete Action Bar
            if (_isSelectionMode)
              Positioned(
                left: 16,
                right: 16,
                bottom: (MediaQuery.paddingOf(context).bottom > 0
                        ? MediaQuery.paddingOf(context).bottom
                        : 10) +
                    84,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xEE1C1C1E)
                            : Colors.white.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: AppTheme.glassBorder(isDark),
                          width: 0.6,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.3),
                            blurRadius: 16,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Text(
                            '${_selectedIds.length} Selected',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryText(isDark),
                            ),
                          ),
                          const Spacer(),
                          CupertinoButton(
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                            color: const Color(0xFFFF3B30),
                            disabledColor: const Color(0xFFFF3B30).withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(16),
                            onPressed: (_selectedIds.isNotEmpty && !_isDeleting)
                                ? _deleteSelectedLogs
                                : null,
                            child: _isDeleting
                                ? const CupertinoActivityIndicator(color: Colors.white)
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
          ],
        );
      },
    );
  }
}

class _CallHistoryHeaderDelegate extends SliverPersistentHeaderDelegate {
  final double topPadding;
  final bool isDark;
  final CallHistoryFilter filter;
  final TextEditingController searchController;
  final bool isSelectionMode;
  final int selectedCount;
  final int totalCount;
  final int missedCount;
  final bool allFilteredSelected;
  final ValueChanged<CallHistoryFilter> onFilterChanged;
  final Future<void> Function() onRefresh;
  final VoidCallback onToggleSelectionMode;
  final VoidCallback onSelectAllToggle;
  final VoidCallback onClearAllTap;

  _CallHistoryHeaderDelegate({
    required this.topPadding,
    required this.isDark,
    required this.filter,
    required this.searchController,
    required this.isSelectionMode,
    required this.selectedCount,
    required this.totalCount,
    required this.missedCount,
    required this.allFilteredSelected,
    required this.onFilterChanged,
    required this.onRefresh,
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
          padding: EdgeInsets.only(top: topPadding, left: 16, right: 16, bottom: 8),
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

  const AppleSlideToDelete({
    super.key,
    required this.id,
    required this.activeSwipedId,
    required this.onSwipeStarted,
    required this.child,
    required this.onConfirmDelete,
    required this.onDelete,
    this.enabled = true,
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
      final w = MediaQuery.sizeOf(context).width;
      await _springTo(w);
      if (mounted) widget.onDelete();
    } else {
      _isDeleting = false;
      _springTo(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    final w = MediaQuery.sizeOf(context).width;
    final fullThreshold = w * 0.5;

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
      child: AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          final o = math.max(0.0, _c.value);
          final progress = (o / _openOffset).clamp(0.0, 1.0);
          // Circle at rest, smoothly stretches into a capsule pill on deeper swipe
          final bubbleWidth = o <= _openOffset
              ? _bubble
              : (o - _gap).clamp(_bubble, w - 32);
          final isOpen = o > 1;

          return Stack(
            clipBehavior: Clip.none,
            children: [
              if (o > 0)
                Positioned(
                  right: 16, // same as tile's horizontal margin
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
                        onTap: () => _springTo(0), // tap row = close, no call
                        child: AbsorbPointer(child: child),
                      )
                    : child,
              ),
            ],
          );
        },
      ),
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
