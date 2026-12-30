import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/features/calling/presentation/widgets/call_history_widgets.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';

CallHistoryModel _makeLog({
  required int id,
  int callerId = 1,
  int calleeId = 2,
  String callType = 'voice',
  String status = 'ended',
  required DateTime createdAt,
  DateTime? answeredAt,
  DateTime? endedAt,
  String callerName = 'Me',
  String calleeName = 'Alice Morgan',
}) {
  return CallHistoryModel(
    id: id,
    callerId: callerId,
    calleeId: calleeId,
    callType: callType,
    status: status,
    createdAt: createdAt.toIso8601String(),
    answeredAt: answeredAt?.toIso8601String(),
    endedAt: endedAt?.toIso8601String(),
    callerName: callerName,
    calleeName: calleeName,
  );
}

void main() {
  group('Call history grouping & formatting', () {
    test('groups logs into Today, Yesterday, This Week, and Earlier', () {
      final now = DateTime(2026, 12, 27, 14, 0);
      final logs = [
        _makeLog(id: 1, createdAt: DateTime(2026, 12, 27, 12, 30)),
        _makeLog(id: 2, createdAt: DateTime(2026, 12, 26, 18, 0)),
        _makeLog(id: 3, createdAt: DateTime(2026, 12, 23, 9, 15)),
        _makeLog(id: 4, createdAt: DateTime(2026, 12, 10, 20, 0)),
      ];

      final sections = groupCallLogsByDate(logs, now: now);
      expect(sections.map((s) => s.title).toList(), [
        'Today',
        'Yesterday',
        'This Week',
        'Earlier',
      ]);
      expect(sections[0].logs.single.id, 1);
      expect(sections[1].logs.single.id, 2);
      expect(sections[2].logs.single.id, 3);
      expect(sections[3].logs.single.id, 4);
    });

    test('formats durations and status labels concisely', () {
      expect(formatCallDurationCompact(0), '0s');
      expect(formatCallDurationCompact(45), '45s');
      expect(formatCallDurationCompact(134), '2m 14s');
      expect(formatCallDurationCompact(3660), '1h 1m');

      final missed = _makeLog(
        id: 1,
        status: 'missed',
        createdAt: DateTime(2026, 12, 27, 12, 0),
      );
      expect(callLogStatusLabel(missed, isOutgoing: false), 'Missed');
      expect(callLogStatusLabel(missed, isOutgoing: true), 'No answer');
    });
  });

  group('Adaptive call history widgets', () {
    testWidgets('CallHistoryLogRow supports compact single action and medium dual actions', (tester) async {
      final log = _makeLog(
        id: 10,
        callType: 'video',
        createdAt: DateTime(2026, 12, 27, 11, 5),
        answeredAt: DateTime(2026, 12, 27, 11, 5),
        endedAt: DateTime(2026, 12, 27, 11, 7, 14),
      );

      var voiceTapped = false;
      var videoTapped = false;

      // Compact phone width: single video action button
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: CallHistoryLogRow(
              log: log,
              peerName: 'Alice Morgan',
              peerAvatar: '',
              sectionTitle: 'Today',
              isOutgoing: true,
              isDark: false,
              isFirst: true,
              isLast: true,
              isSelected: false,
              isSelectionMode: false,
              showDualActions: false,
              onTap: () {},
              onVoiceCallTap: () => voiceTapped = true,
              onVideoCallTap: () => videoTapped = true,
              onLongPress: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('Alice Morgan'), findsOneWidget);
      expect(find.text('Outgoing · Video · 2m 14s'), findsOneWidget);
      expect(find.byTooltip('Video call'), findsOneWidget);
      expect(find.byTooltip('Voice call'), findsNothing);

      await tester.tap(find.byTooltip('Video call'));
      expect(videoTapped, isTrue);

      // Medium tablet width: dual voice + video action buttons
      tester.view.physicalSize = const Size(700, 1024);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: CallHistoryLogRow(
              log: log,
              peerName: 'Alice Morgan',
              peerAvatar: '',
              sectionTitle: 'Today',
              isOutgoing: true,
              isDark: true,
              isFirst: true,
              isLast: true,
              isSelected: false,
              isSelectionMode: false,
              showDualActions: true,
              onTap: () {},
              onVoiceCallTap: () => voiceTapped = true,
              onVideoCallTap: () => videoTapped = true,
              onLongPress: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byTooltip('Voice call'), findsOneWidget);
      expect(find.byTooltip('Video call'), findsOneWidget);
      await tester.tap(find.byTooltip('Voice call'));
      expect(voiceTapped, isTrue);
    });

    testWidgets('CallHistoryPeerDetailPane renders stats, actions, and timeline without overflow', (tester) async {
      final logs = [
        _makeLog(
          id: 1,
          callerId: 2,
          calleeId: 1,
          callType: 'video',
          status: 'missed',
          createdAt: DateTime(2026, 12, 27, 12, 0),
        ),
        _makeLog(
          id: 2,
          callType: 'voice',
          createdAt: DateTime(2026, 12, 27, 10, 0),
          answeredAt: DateTime(2026, 12, 27, 10, 0),
          endedAt: DateTime(2026, 12, 27, 10, 3, 20),
        ),
      ];
      final summary = CallHistoryPeerSummary(
        peerId: 2,
        name: 'Alice Morgan',
        avatar: '',
        latestLog: logs.first,
        logs: logs,
      );

      CallHistoryModel? deleted;
      var msgTapped = false;

      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Row(
              children: [
                const SizedBox(width: 420),
                Expanded(
                  child: CallHistoryPeerDetailPane(
                    summary: summary,
                    currentUserId: 1,
                    isDark: true,
                    onVoiceCall: () {},
                    onVideoCall: () {},
                    onMessage: () => msgTapped = true,
                    onDeleteLog: (log) => deleted = log,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Alice Morgan'), findsOneWidget);
      expect(find.text('3m 20s'), findsOneWidget);
      expect(find.text('Talk Time'), findsOneWidget);
      expect(find.text('CALL TIMELINE'), findsOneWidget);

      await tester.tap(find.text('Message'));
      expect(msgTapped, isTrue);

      await tester.tap(find.byTooltip('Delete call log').first);
      expect(deleted?.id, 1);
    });

    testWidgets('Quick redial strip, filter bar, skeleton, and empty state render cleanly', (tester) async {
      final log = _makeLog(
        id: 7,
        callType: 'voice',
        createdAt: DateTime(2026, 12, 27, 9, 0),
      );
      final peer = CallHistoryPeerSummary(
        peerId: 2,
        name: 'Alice Morgan',
        avatar: '',
        latestLog: log,
        logs: [log],
      );

      var filterChanged = CallHistoryMediaFilter.all;
      var emptyActionFired = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  CallHistoryMediaFilterBar(
                    selected: CallHistoryMediaFilter.all,
                    totalCount: 12,
                    voiceCount: 8,
                    videoCount: 4,
                    isDark: false,
                    onChanged: (next) => filterChanged = next,
                  ),
                  CallHistoryQuickRedialStrip(
                    peers: [peer],
                    isDark: false,
                    onTapPeer: (_) {},
                  ),
                  const CallHistorySkeletonList(itemCount: 3),
                  CallHistoryEmptyState(
                    icon: CupertinoIcons.search,
                    title: 'No Matching Calls',
                    message: 'Try another search term.',
                    actionLabel: 'Clear Search',
                    onAction: () => emptyActionFired = true,
                    isDark: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('Video'));
      expect(filterChanged, CallHistoryMediaFilter.video);

      await tester.ensureVisible(find.text('Clear Search'));
      await tester.tap(find.text('Clear Search'));
      expect(emptyActionFired, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
