import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';

enum CallHistoryMediaFilter { all, voice, video }

class CallHistorySection {
  final String title;
  final List<CallHistoryModel> logs;

  const CallHistorySection({
    required this.title,
    required this.logs,
  });
}

class CallHistoryPeerSummary {
  final int peerId;
  final String name;
  final String avatar;
  final CallHistoryModel latestLog;
  final List<CallHistoryModel> logs;

  const CallHistoryPeerSummary({
    required this.peerId,
    required this.name,
    required this.avatar,
    required this.latestLog,
    required this.logs,
  });

  int get missedCount => logs.where((l) => l.isMissed).length;
  int get totalDurationSeconds {
    var total = 0;
    for (final log in logs) {
      total += callLogDurationSeconds(log);
    }
    return total;
  }
}

int callLogDurationSeconds(CallHistoryModel log) {
  if (log.answeredAt == null || log.endedAt == null) return 0;
  try {
    final start = DateTime.parse(log.answeredAt!).toLocal();
    final end = DateTime.parse(log.endedAt!).toLocal();
    final secs = end.difference(start).inSeconds;
    return secs > 0 ? secs : 0;
  } catch (_) {
    return 0;
  }
}

String formatCallDurationCompact(int totalSeconds) {
  if (totalSeconds <= 0) return '0s';
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return minutes > 0 ? '${hours}h ${minutes}m' : '${hours}h';
  }
  if (minutes > 0) {
    return seconds > 0 ? '${minutes}m ${seconds}s' : '${minutes}m';
  }
  return '${seconds}s';
}

String callLogStatusLabel(CallHistoryModel log, {required bool isOutgoing}) {
  final status = log.status.toLowerCase().trim();
  if (log.isMissed) {
    if (status == 'declined' || status == 'rejected') return 'Declined';
    if (status == 'cancelled' && isOutgoing) return 'Cancelled';
    if (status == 'busy') return 'Busy';
    return isOutgoing ? 'No answer' : 'Missed';
  }
  return isOutgoing ? 'Outgoing' : 'Incoming';
}

String formatCallTimeForSection(DateTime date, {required String sectionTitle}) {
  final local = date.toLocal();
  final hour12 =
      local.hour == 0 ? 12 : (local.hour > 12 ? local.hour - 12 : local.hour);
  final period = local.hour >= 12 ? 'PM' : 'AM';
  final minute = local.minute.toString().padLeft(2, '0');
  final timeStr = '$hour12:$minute $period';

  if (sectionTitle == 'Today' || sectionTitle == 'Yesterday') {
    return timeStr;
  }
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  if (sectionTitle == 'This Week') {
    return weekdays[local.weekday - 1];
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
  return '${months[local.month - 1]} ${local.day}';
}

String formatCallFullTimestamp(DateTime date) {
  final now = DateTime.now();
  final local = date.toLocal();
  final hour12 =
      local.hour == 0 ? 12 : (local.hour > 12 ? local.hour - 12 : local.hour);
  final period = local.hour >= 12 ? 'PM' : 'AM';
  final minute = local.minute.toString().padLeft(2, '0');
  final timeStr = '$hour12:$minute $period';

  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
  final diffDays = today.difference(day).inDays;

  if (diffDays == 0) return 'Today, $timeStr';
  if (diffDays == 1) return 'Yesterday, $timeStr';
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
  if (local.year == now.year) {
    return '${months[local.month - 1]} ${local.day}, $timeStr';
  }
  return '${months[local.month - 1]} ${local.day}, ${local.year}';
}

List<CallHistorySection> groupCallLogsByDate(
  List<CallHistoryModel> logs, {
  DateTime? now,
}) {
  if (logs.isEmpty) return const [];
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);

  final buckets = <String, List<CallHistoryModel>>{
    'Today': [],
    'Yesterday': [],
    'This Week': [],
    'Earlier': [],
  };

  for (final log in logs) {
    final local = log.createdDateTime.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    final diffDays = today.difference(day).inDays;

    if (diffDays <= 0) {
      buckets['Today']!.add(log);
    } else if (diffDays == 1) {
      buckets['Yesterday']!.add(log);
    } else if (diffDays < 7) {
      buckets['This Week']!.add(log);
    } else {
      buckets['Earlier']!.add(log);
    }
  }

  return buckets.entries
      .where((e) => e.value.isNotEmpty)
      .map((e) => CallHistorySection(title: e.key, logs: e.value))
      .toList(growable: false);
}

class CallHistoryMediaFilterBar extends StatelessWidget {
  final CallHistoryMediaFilter selected;
  final int totalCount;
  final int voiceCount;
  final int videoCount;
  final bool isDark;
  final double horizontalPadding;
  final ValueChanged<CallHistoryMediaFilter> onChanged;

  const CallHistoryMediaFilterBar({
    super.key,
    required this.selected,
    required this.totalCount,
    required this.voiceCount,
    required this.videoCount,
    required this.isDark,
    this.horizontalPadding = 16,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: Row(
        children: [
          _FilterChipPill(
            label: 'All',
            count: totalCount,
            icon: CupertinoIcons.list_bullet,
            selected: selected == CallHistoryMediaFilter.all,
            accentColor: AppTheme.primaryColor,
            isDark: isDark,
            onTap: () => onChanged(CallHistoryMediaFilter.all),
          ),
          const SizedBox(width: 8),
          _FilterChipPill(
            label: 'Voice',
            count: voiceCount,
            icon: CupertinoIcons.phone_fill,
            selected: selected == CallHistoryMediaFilter.voice,
            accentColor: AppTheme.primaryColor,
            isDark: isDark,
            onTap: () => onChanged(CallHistoryMediaFilter.voice),
          ),
          const SizedBox(width: 8),
          _FilterChipPill(
            label: 'Video',
            count: videoCount,
            icon: CupertinoIcons.video_camera_solid,
            selected: selected == CallHistoryMediaFilter.video,
            accentColor: AppTheme.onlineGreen,
            isDark: isDark,
            onTap: () => onChanged(CallHistoryMediaFilter.video),
          ),
        ],
      ),
    );
  }
}

class _FilterChipPill extends StatelessWidget {
  final String label;
  final int count;
  final IconData icon;
  final bool selected;
  final Color accentColor;
  final bool isDark;
  final VoidCallback onTap;

  const _FilterChipPill({
    required this.label,
    required this.count,
    required this.icon,
    required this.selected,
    required this.accentColor,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? accentColor.withValues(alpha: isDark ? 0.24 : 0.14)
        : (isDark ? const Color(0xFF1C1C1E) : Colors.white);
    final borderColor = selected
        ? accentColor.withValues(alpha: 0.45)
        : (isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.06));
    final fg = selected ? accentColor : AppTheme.secondaryText(isDark);

    return Semantics(
      button: true,
      selected: selected,
      label: '$label calls, $count',
      child: Material(
        color: bg,
        shape: StadiumBorder(
          side: BorderSide(color: borderColor, width: selected ? 1.0 : 0.6),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 13.5, color: fg),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? AppTheme.primaryText(isDark) : fg,
                    letterSpacing: -0.1,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: selected
                        ? accentColor
                        : AppTheme.secondaryText(isDark).withValues(alpha: 0.78),
                    fontFeatures: const [FontFeature.tabularFigures()],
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

class CallHistoryQuickRedialStrip extends StatelessWidget {
  final List<CallHistoryPeerSummary> peers;
  final bool isDark;
  final double horizontalPadding;
  final ValueChanged<CallHistoryPeerSummary> onTapPeer;

  const CallHistoryQuickRedialStrip({
    super.key,
    required this.peers,
    required this.isDark,
    this.horizontalPadding = 16,
    required this.onTapPeer,
  });

  @override
  Widget build(BuildContext context) {
    if (peers.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding + 4,
            10,
            horizontalPadding,
            8,
          ),
          child: Text(
            'RECENT',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
              color: AppTheme.secondaryText(isDark),
            ),
          ),
        ),
        SizedBox(
          height: 86,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
            itemCount: peers.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              final peer = peers[index];
              final isVideo =
                  peer.latestLog.callType.toLowerCase() == 'video';
              final isMissed = peer.latestLog.isMissed;
              final badgeColor = isMissed
                  ? const Color(0xFFFF3B30)
                  : (isVideo ? AppTheme.onlineGreen : AppTheme.primaryColor);
              final firstName = peer.name.trim().split(RegExp(r'\s+')).first;

              return Semantics(
                button: true,
                label: 'Call ${peer.name}',
                child: InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onTapPeer(peer);
                  },
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    width: 62,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            IosAvatar(
                              name: peer.name,
                              imagePath: peer.avatar,
                              size: 52,
                              showOnline: false,
                            ),
                            Positioned(
                              right: -1,
                              bottom: -1,
                              child: Container(
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: badgeColor,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: isDark
                                        ? AppTheme.darkBackground
                                        : AppTheme.lightBackground,
                                    width: 2,
                                  ),
                                ),
                                child: Icon(
                                  isVideo
                                      ? CupertinoIcons.video_camera_solid
                                      : CupertinoIcons.phone_fill,
                                  size: 10,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          firstName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isMissed
                                ? const Color(0xFFFF3B30)
                                : AppTheme.primaryText(isDark),
                            letterSpacing: -0.1,
                          ),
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
  }
}

class CallHistorySectionHeader extends StatelessWidget {
  final String title;
  final int count;
  final bool isDark;
  final double horizontalPadding;

  const CallHistorySectionHeader({
    super.key,
    required this.title,
    required this.count,
    required this.isDark,
    this.horizontalPadding = 16,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding + 6,
        14,
        horizontalPadding + 6,
        7,
      ),
      child: Row(
        children: [
          Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.65,
              color: AppTheme.secondaryText(isDark),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '· $count',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.secondaryText(isDark).withValues(alpha: 0.65),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class CallHistoryLogRow extends StatelessWidget {
  final CallHistoryModel log;
  final String peerName;
  final String peerAvatar;
  final String sectionTitle;
  final bool isOutgoing;
  final bool isDark;
  final bool isFirst;
  final bool isLast;
  final bool isSelected;
  final bool isActivePeer;
  final bool isSelectionMode;
  final bool showDualActions;
  final double horizontalMargin;
  final VoidCallback onTap;
  final VoidCallback onVoiceCallTap;
  final VoidCallback onVideoCallTap;
  final void Function(BuildContext tileContext) onLongPress;

  const CallHistoryLogRow({
    super.key,
    required this.log,
    required this.peerName,
    required this.peerAvatar,
    required this.sectionTitle,
    required this.isOutgoing,
    required this.isDark,
    required this.isFirst,
    required this.isLast,
    required this.isSelected,
    this.isActivePeer = false,
    required this.isSelectionMode,
    this.showDualActions = false,
    this.horizontalMargin = 16,
    required this.onTap,
    required this.onVoiceCallTap,
    required this.onVideoCallTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final isVideo = log.callType.toLowerCase() == 'video';
    final isMissed = log.isMissed;
    const missedRed = Color(0xFFFF3B30);
    final statusColor = isMissed
        ? missedRed
        : (isVideo ? AppTheme.onlineGreen : AppTheme.secondaryText(isDark));
    final directionIcon = isMissed
        ? (isOutgoing
            ? CupertinoIcons.phone_arrow_up_right
            : CupertinoIcons.phone_arrow_down_left)
        : (isOutgoing
            ? CupertinoIcons.phone_arrow_up_right
            : CupertinoIcons.phone_arrow_down_left);

    final statusLabel = callLogStatusLabel(log, isOutgoing: isOutgoing);
    final secs = callLogDurationSeconds(log);
    final durationLabel =
        (!isMissed && secs > 0) ? formatCallDurationCompact(secs) : null;
    final badgeColor =
        isMissed ? missedRed : (isVideo ? AppTheme.onlineGreen : AppTheme.primaryColor);

    final cardColor = isSelected
        ? (isDark
            ? AppTheme.primaryColor.withValues(alpha: 0.22)
            : AppTheme.primaryColor.withValues(alpha: 0.10))
        : isActivePeer
            ? (isDark
                ? const Color(0xFF252528)
                : const Color(0xFFEAF2FF))
            : (isDark ? const Color(0xFF1C1C1E) : Colors.white);

    final borderRadius = BorderRadius.vertical(
      top: Radius.circular(isFirst ? 20 : 0),
      bottom: Radius.circular(isLast ? 20 : 0),
    );
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    final cardBorderColor = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.04);

    return Container(
      margin: EdgeInsets.symmetric(horizontal: horizontalMargin),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: borderRadius,
        border: Border(
          left: BorderSide(
            color: isSelected ? AppTheme.primaryColor : cardBorderColor,
            width: isSelected ? 1.2 : 0.6,
          ),
          right: BorderSide(
            color: isSelected ? AppTheme.primaryColor : cardBorderColor,
            width: isSelected ? 1.2 : 0.6,
          ),
          top: isFirst
              ? BorderSide(
                  color: isSelected ? AppTheme.primaryColor : cardBorderColor,
                  width: isSelected ? 1.2 : 0.6,
                )
              : BorderSide.none,
          bottom: isLast
              ? BorderSide(
                  color: isSelected ? AppTheme.primaryColor : cardBorderColor,
                  width: isSelected ? 1.2 : 0.6,
                )
              : BorderSide.none,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: borderRadius,
        clipBehavior: Clip.antiAlias,
        child: Builder(
          builder: (tileContext) {
            return Semantics(
              button: true,
              label:
                  '$peerName, $statusLabel ${isVideo ? 'video' : 'voice'} call${durationLabel != null ? ', $durationLabel' : ''}',
              child: InkWell(
                onTap: onTap,
                onLongPress: () => onLongPress(tileContext),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      child: Row(
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            width: isSelectionMode ? 32 : 0,
                            child: isSelectionMode
                                ? Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: Icon(
                                      isSelected
                                          ? CupertinoIcons.checkmark_circle_fill
                                          : CupertinoIcons.circle,
                                      size: 22,
                                      color: isSelected
                                          ? AppTheme.primaryColor
                                          : AppTheme.secondaryText(isDark),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                          // Avatar with subtle call-type corner badge
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              IosAvatar(
                                name: peerName,
                                imagePath: peerAvatar,
                                size: 46,
                                showOnline: false,
                              ),
                              Positioned(
                                right: -2,
                                bottom: -2,
                                child: Container(
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    color: badgeColor,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: cardColor,
                                      width: 1.8,
                                    ),
                                  ),
                                  child: Icon(
                                    isVideo
                                        ? CupertinoIcons.video_camera_solid
                                        : CupertinoIcons.phone_fill,
                                    size: 9.5,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  peerName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: isMissed
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: isMissed
                                        ? missedRed
                                        : AppTheme.primaryText(isDark),
                                    letterSpacing: -0.25,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Row(
                                  children: [
                                    Icon(
                                      directionIcon,
                                      size: 12.5,
                                      color: statusColor,
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        [
                                          statusLabel,
                                          isVideo ? 'Video' : 'Voice',
                                          ?durationLabel,
                                        ].join(' · '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: isMissed
                                              ? missedRed.withValues(alpha: 0.88)
                                              : AppTheme.secondaryText(isDark),
                                          fontWeight: isMissed
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                formatCallTimeForSection(
                                  log.createdDateTime,
                                  sectionTitle: sectionTitle,
                                ),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: AppTheme.secondaryText(isDark),
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              if (!isSelectionMode) ...[
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (showDualActions) ...[
                                      _ActionIconButton(
                                        icon: CupertinoIcons.phone_fill,
                                        color: AppTheme.primaryColor,
                                        tooltip: 'Voice call',
                                        onTap: onVoiceCallTap,
                                      ),
                                      const SizedBox(width: 6),
                                      _ActionIconButton(
                                        icon: CupertinoIcons.video_camera_solid,
                                        color: AppTheme.onlineGreen,
                                        tooltip: 'Video call',
                                        onTap: onVideoCallTap,
                                      ),
                                    ] else
                                      _ActionIconButton(
                                        icon: isVideo
                                            ? CupertinoIcons.video_camera_solid
                                            : CupertinoIcons.phone_fill,
                                        color: isVideo
                                            ? AppTheme.onlineGreen
                                            : AppTheme.primaryColor,
                                        tooltip: isVideo
                                            ? 'Video call'
                                            : 'Voice call',
                                        onTap: isVideo
                                            ? onVideoCallTap
                                            : onVoiceCallTap,
                                      ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (!isLast)
                      Padding(
                        padding: EdgeInsets.only(
                          left: isSelectionMode ? 105 : 73,
                        ),
                        child: Divider(
                          height: 0.6,
                          thickness: 0.6,
                          color: dividerColor,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ActionIconButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;

  const _ActionIconButton({
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: color.withValues(alpha: 0.13),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(icon, size: 16, color: color),
          ),
        ),
      ),
    );
  }
}

/// Right-hand inspector pane rendered on expanded widths (`>= 840dp`).
class CallHistoryPeerDetailPane extends StatelessWidget {
  final CallHistoryPeerSummary? summary;
  final int? currentUserId;
  final bool isDark;
  final VoidCallback onVoiceCall;
  final VoidCallback onVideoCall;
  final VoidCallback onMessage;
  final ValueChanged<CallHistoryModel> onDeleteLog;

  const CallHistoryPeerDetailPane({
    super.key,
    required this.summary,
    required this.currentUserId,
    required this.isDark,
    required this.onVoiceCall,
    required this.onVideoCall,
    required this.onMessage,
    required this.onDeleteLog,
  });

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final cardBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);

    if (s == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: cardBg,
                  shape: BoxShape.circle,
                  border: Border.all(color: borderColor, width: 0.8),
                ),
                child: Icon(
                  CupertinoIcons.phone,
                  size: 30,
                  color: AppTheme.secondaryText(isDark),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Select a call',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryText(isDark),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'View call history, duration stats, and quick actions.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: AppTheme.secondaryText(isDark),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final totalDur = s.totalDurationSeconds;
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 110),
      children: [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: borderColor, width: 0.7),
          ),
          child: Column(
            children: [
              IosAvatar(
                name: s.name,
                imagePath: s.avatar,
                size: 84,
                showOnline: false,
              ),
              const SizedBox(height: 14),
              Text(
                s.name,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: AppTheme.primaryText(isDark),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _DetailActionPill(
                      icon: CupertinoIcons.chat_bubble_fill,
                      label: 'Message',
                      color: AppTheme.primaryColor,
                      isDark: isDark,
                      onTap: onMessage,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _DetailActionPill(
                      icon: CupertinoIcons.phone_fill,
                      label: 'Call',
                      color: AppTheme.primaryColor,
                      isDark: isDark,
                      onTap: onVoiceCall,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _DetailActionPill(
                      icon: CupertinoIcons.video_camera_solid,
                      label: 'Video',
                      color: AppTheme.onlineGreen,
                      isDark: isDark,
                      onTap: onVideoCall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _SummaryStatTile(
                      label: 'Calls',
                      value: '${s.logs.length}',
                      isDark: isDark,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _SummaryStatTile(
                      label: 'Missed',
                      value: '${s.missedCount}',
                      valueColor: s.missedCount > 0
                          ? const Color(0xFFFF3B30)
                          : null,
                      isDark: isDark,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _SummaryStatTile(
                      label: 'Talk Time',
                      value: formatCallDurationCompact(totalDur),
                      isDark: isDark,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 8),
          child: Text(
            'CALL TIMELINE',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.65,
              color: AppTheme.secondaryText(isDark),
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: borderColor, width: 0.7),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < s.logs.length; i++) ...[
                _DetailTimelineRow(
                  log: s.logs[i],
                  isOutgoing: s.logs[i].isOutgoing(currentUserId),
                  isDark: isDark,
                  onDelete: () => onDeleteLog(s.logs[i]),
                ),
                if (i < s.logs.length - 1)
                  Padding(
                    padding: const EdgeInsets.only(left: 52),
                    child: Divider(
                      height: 0.6,
                      thickness: 0.6,
                      color: borderColor,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _DetailActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool isDark;
  final VoidCallback onTap;

  const _DetailActionPill({
    required this.icon,
    required this.label,
    required this.color,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withValues(alpha: isDark ? 0.18 : 0.11),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(height: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryStatTile extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;
  final bool isDark;

  const _SummaryStatTile({
    required this.label,
    required this.value,
    this.valueColor,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: valueColor ?? AppTheme.primaryText(isDark),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppTheme.secondaryText(isDark),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailTimelineRow extends StatelessWidget {
  final CallHistoryModel log;
  final bool isOutgoing;
  final bool isDark;
  final VoidCallback onDelete;

  const _DetailTimelineRow({
    required this.log,
    required this.isOutgoing,
    required this.isDark,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final isVideo = log.callType.toLowerCase() == 'video';
    final isMissed = log.isMissed;
    const missedRed = Color(0xFFFF3B30);
    final accent = isMissed
        ? missedRed
        : (isVideo ? AppTheme.onlineGreen : AppTheme.primaryColor);
    final secs = callLogDurationSeconds(log);
    final duration =
        (!isMissed && secs > 0) ? formatCallDurationCompact(secs) : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isOutgoing
                  ? CupertinoIcons.phone_arrow_up_right
                  : CupertinoIcons.phone_arrow_down_left,
              size: 14,
              color: accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${callLogStatusLabel(log, isOutgoing: isOutgoing)} ${isVideo ? 'Video' : 'Voice'} Call',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: isMissed ? missedRed : AppTheme.primaryText(isDark),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    formatCallFullTimestamp(log.createdDateTime),
                    ?duration,
                  ].join(' · '),
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.secondaryText(isDark),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Delete call log',
            onPressed: onDelete,
            icon: Icon(
              CupertinoIcons.trash,
              size: 17,
              color: AppTheme.secondaryText(isDark),
            ),
          ),
        ],
      ),
    );
  }
}

class CallHistoryEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool isDark;

  const CallHistoryEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1C1C1E) : Colors.white,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.06),
                  width: 0.8,
                ),
              ),
              child: Icon(
                icon,
                size: 32,
                color: AppTheme.secondaryText(isDark),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: AppTheme.primaryText(isDark),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.35,
                color: AppTheme.secondaryText(isDark),
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              CupertinoButton(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                color: AppTheme.primaryColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(20),
                onPressed: onAction,
                child: Text(
                  actionLabel!,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryColor,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 64),
          ],
        ),
      ),
    );
  }
}

/// Shared-controller shimmer skeleton matching the inset-grouped card design.
class CallHistorySkeletonList extends StatefulWidget {
  final int itemCount;
  final double horizontalMargin;

  const CallHistorySkeletonList({
    super.key,
    this.itemCount = 7,
    this.horizontalMargin = 16,
  });

  @override
  State<CallHistorySkeletonList> createState() =>
      _CallHistorySkeletonListState();
}

class _CallHistorySkeletonListState extends State<CallHistorySkeletonList>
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
    final cardBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    final base = isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA);
    final highlight =
        isDark ? const Color(0xFF3A3A3C) : const Color(0xFFF2F2F7);
    final divider = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final beginX = -1.8 + (_controller.value * 3.6);
        final endX = beginX + 1.0;

        Widget box(double w, double h, double r) {
          return Container(
            width: w,
            height: h,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(r),
              gradient: LinearGradient(
                begin: Alignment(beginX, 0),
                end: Alignment(endX, 0),
                colors: [base, highlight, base],
                stops: const [0.2, 0.5, 0.8],
              ),
            ),
          );
        }

        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: widget.horizontalMargin,
            vertical: 8,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 8),
                child: box(62, 12, 6),
              ),
              Container(
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: divider, width: 0.6),
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < widget.itemCount; i++) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        child: Row(
                          children: [
                            box(46, 46, 23),
                            const SizedBox(width: 13),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  box(i.isEven ? 132 : 108, 15, 7),
                                  const SizedBox(height: 8),
                                  box(i.isEven ? 156 : 124, 12, 6),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                box(48, 11, 5),
                                const SizedBox(height: 8),
                                box(34, 34, 17),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (i < widget.itemCount - 1)
                        Padding(
                          padding: const EdgeInsets.only(left: 73),
                          child: Divider(
                            height: 0.6,
                            thickness: 0.6,
                            color: divider,
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
