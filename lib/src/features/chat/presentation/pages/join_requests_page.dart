import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/network/network_exceptions.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../core/widgets/ios_avatar.dart';
import '../../domain/models/server_models.dart';
import '../../domain/services/server_api_service.dart';
import '../../domain/services/server_chat_manager.dart';

class JoinRequestsPage extends StatefulWidget {
  final int chatId;
  final String groupName;

  const JoinRequestsPage({
    super.key,
    required this.chatId,
    required this.groupName,
  });

  @override
  State<JoinRequestsPage> createState() => _JoinRequestsPageState();
}

class _JoinRequestsPageState extends State<JoinRequestsPage> {
  final ScrollController _scrollController = ScrollController();

  List<GroupJoinRequestModel> _requests = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  int _page = 1;
  String? _error;

  final Set<int> _actingIds = <int>{};
  StreamSubscription? _newReqSub;
  StreamSubscription? _reviewedReqSub;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _subscribeSocketEvents();
    _loadRequests(reset: true);
  }

  @override
  void dispose() {
    _newReqSub?.cancel();
    _reviewedReqSub?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _subscribeSocketEvents() {
    _newReqSub = ServerChatManager.instance.onGroupJoinRequest.listen((data) {
      final rawChatId =
          data['chat_head_id'] ?? data['chatHeadId'] ?? data['chat_id'];
      final eventChatId = int.tryParse(rawChatId?.toString() ?? '');
      if (eventChatId != widget.chatId || !mounted) return;

      final reqId = int.tryParse(
        (data['request_id'] ?? data['requestId'] ?? data['id'])?.toString() ??
            '',
      );
      final rawUser = data['user'];
      if (reqId != null && rawUser is Map) {
        final newItem = GroupJoinRequestModel(
          id: reqId,
          createdAt:
              (data['created_at'] ?? data['createdAt'])?.toString() ??
              DateTime.now().toIso8601String(),
          user: UserModel.fromJson(Map<String, dynamic>.from(rawUser)),
        );
        if (!_requests.any((r) => r.id == reqId)) {
          setState(() {
            _requests = [newItem, ..._requests];
          });
        }
      } else {
        _loadRequests(reset: true);
      }
    });

    _reviewedReqSub = ServerChatManager.instance.onGroupJoinRequestReviewed
        .listen((data) {
          final rawChatId =
              data['chat_head_id'] ?? data['chatHeadId'] ?? data['chat_id'];
          final eventChatId = int.tryParse(rawChatId?.toString() ?? '');
          if (eventChatId != widget.chatId || !mounted) return;

          final reqId = int.tryParse(
            (data['request_id'] ?? data['requestId'] ?? data['id'])
                    ?.toString() ??
                '',
          );
          if (reqId != null) {
            setState(() {
              _requests.removeWhere((r) => r.id == reqId);
            });
          }
        });
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 160) {
      if (!_loading && !_loadingMore && _hasMore) {
        _loadRequests(reset: false);
      }
    }
  }

  Future<void> _loadRequests({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _page = 1;
      });
    } else {
      setState(() => _loadingMore = true);
    }

    final nextPage = reset ? 1 : (_page + 1);
    try {
      final res = await ServerApiService.instance.getJoinRequests(
        widget.chatId,
        status: 'pending',
        page: nextPage,
        limit: 30,
      );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _requests = res.items;
        } else {
          final seen = _requests.map((r) => r.id).toSet();
          _requests = [
            ..._requests,
            ...res.items.where((r) => !seen.contains(r.id)),
          ];
        }
        _page = res.pagination.page;
        _hasMore = res.pagination.hasMore;
        _loading = false;
        _loadingMore = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = AppToast.userFriendlyMessage(e);
      });
    }
  }

  Future<void> _handleReview(
    GroupJoinRequestModel request, {
    required bool approve,
  }) async {
    if (_actingIds.contains(request.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _actingIds.add(request.id));

    try {
      if (approve) {
        await ServerApiService.instance.approveJoinRequest(
          chatId: widget.chatId,
          requestId: request.id,
        );
      } else {
        await ServerApiService.instance.rejectJoinRequest(
          chatId: widget.chatId,
          requestId: request.id,
        );
      }
      if (!mounted) return;
      setState(() {
        _actingIds.remove(request.id);
        _requests.removeWhere((r) => r.id == request.id);
      });
      AppToast.show(
        approve
            ? '${request.user.name} added to group'
            : 'Request from ${request.user.name} declined',
      );
      unawaited(ServerChatManager.instance.syncChats());
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _actingIds.remove(request.id));
      AppToast.show(e.message, isError: e.statusCode != 409);
      if (e.statusCode == 409 || e.statusCode == 404) {
        setState(() {
          _requests.removeWhere((r) => r.id == request.id);
        });
        unawaited(_loadRequests(reset: true));
      } else if (e.statusCode == 403) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _actingIds.remove(request.id));
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    }
  }

  String _formatDate(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkBackground : AppTheme.lightBackground;
    final surface = isDark ? AppTheme.darkSurface : Colors.white;

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Join Requests',
              style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.w700),
            ),
            Text(
              widget.groupName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: AppTheme.secondaryText(isDark),
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () => _loadRequests(reset: true),
        child: _loading
            ? const Center(child: CupertinoActivityIndicator())
            : _error != null
            ? ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      children: [
                        Icon(
                          CupertinoIcons.exclamationmark_circle,
                          size: 42,
                          color: AppTheme.secondaryText(isDark),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppTheme.secondaryText(isDark),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: () => _loadRequests(reset: true),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : _requests.isEmpty
            ? ListView(
                children: [
                  SizedBox(
                    height: MediaQuery.sizeOf(context).height * 0.55,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              CupertinoIcons.person_badge_plus,
                              size: 48,
                              color: AppTheme.secondaryText(
                                isDark,
                              ).withValues(alpha: 0.7),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'No Pending Requests',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryText(isDark),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'New requests from users scanning the group QR or invite link will appear here.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: AppTheme.secondaryText(isDark),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : ListView.separated(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                itemCount: _requests.length + (_loadingMore ? 1 : 0),
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  if (index == _requests.length) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(child: CupertinoActivityIndicator()),
                    );
                  }
                  final req = _requests[index];
                  final isBusy = _actingIds.contains(req.id);
                  final when = _formatDate(req.createdAt);

                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.black.withValues(alpha: 0.05),
                        width: 0.6,
                      ),
                    ),
                    child: Row(
                      children: [
                        IosAvatar(
                          name: req.user.name,
                          imagePath: req.user.avatar,
                          size: 46,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                req.user.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.primaryText(isDark),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                [
                                  if ((req.user.phone ?? '').isNotEmpty)
                                    req.user.phone!,
                                  if (when.isNotEmpty) when,
                                ].join(' • '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: AppTheme.secondaryText(isDark),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (isBusy)
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 16),
                            child: CupertinoActivityIndicator(),
                          )
                        else ...[
                          IconButton(
                            tooltip: 'Decline',
                            onPressed: () => _handleReview(req, approve: false),
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.redAccent.withValues(
                                alpha: isDark ? 0.16 : 0.10,
                              ),
                              foregroundColor: Colors.redAccent,
                            ),
                            icon: const Icon(CupertinoIcons.xmark, size: 18),
                          ),
                          const SizedBox(width: 6),
                          IconButton(
                            tooltip: 'Approve',
                            onPressed: () => _handleReview(req, approve: true),
                            style: IconButton.styleFrom(
                              backgroundColor: AppTheme.primaryColor,
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(
                              CupertinoIcons.checkmark,
                              size: 18,
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }
}
