import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../../../../core/theme/app_theme.dart';
import '../../../../../../core/utils/app_toast.dart';
import '../../../../../../core/widgets/ios_avatar.dart';
import '../../../../domain/services/chat_audio_playback.dart';
import '../../../../domain/services/local_chat_storage.dart';
import '../../../../domain/services/server_api_service.dart';
import '../media/media_controller.dart';
import '../media/media_overlays.dart';

class AudioBubbleContent extends StatefulWidget {
  final MediaController controller;
  final String? chatId;
  final String? senderName;
  final bool isMe;
  final bool isDark;
  final Widget timestampWidget;

  const AudioBubbleContent({
    super.key,
    required this.controller,
    required this.chatId,
    required this.senderName,
    required this.isMe,
    required this.isDark,
    required this.timestampWidget,
  });

  @override
  State<AudioBubbleContent> createState() => _AudioBubbleContentState();
}

class _AudioBubbleContentState extends State<AudioBubbleContent> {
  Duration? _audioDuration;

  String get _audioKey =>
      '${widget.chatId ?? ''}|${widget.controller.displayFileName}';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onMediaChanged);
    _loadDurationIfNeeded();
  }

  @override
  void didUpdateWidget(covariant AudioBubbleContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ctlChanged = oldWidget.controller != widget.controller;
    final keyChanged =
        oldWidget.chatId != widget.chatId ||
        oldWidget.controller.displayFileName != widget.controller.displayFileName;
    if (ctlChanged) {
      oldWidget.controller.removeListener(_onMediaChanged);
      widget.controller.addListener(_onMediaChanged);
    }
    if (ctlChanged || keyChanged) {
      _audioDuration = null;
      _loadDurationIfNeeded();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onMediaChanged);
    super.dispose();
  }

  void _onMediaChanged() {
    _loadDurationIfNeeded();
  }

  void _loadDurationIfNeeded() {
    if (_audioDuration != null && _audioDuration! > Duration.zero) return;
    final key = _audioKey;
    final cached = AudioDurationCache.get(key);
    if (cached != null && cached > Duration.zero) {
      _audioDuration = cached;
      return;
    }
    if (!widget.controller.isReady) return;
    final path = widget.controller.path;
    if (path != null && path.isNotEmpty) {
      AudioDurationCache.fetch(key, path).then((dur) {
        if (dur != null && dur > Duration.zero && mounted && _audioKey == key) {
          setState(() => _audioDuration = dur);
        }
      });
    }
  }

  String? get _senderAvatar {
    if (widget.isMe) {
      final user = ServerApiService.instance.currentUser;
      if (user?.avatar?.isNotEmpty == true) return user!.avatar!;
      return null;
    }
    final convs = LocalChatStorage.instance.conversationsNotifier.value;
    final chatId = widget.chatId;
    if (chatId != null && chatId.isNotEmpty) {
      for (final c in convs) {
        if (c.id == chatId || c.peerUserId.toString() == chatId) {
          if (c.avatarUrl.isNotEmpty) return c.avatarUrl;
        }
      }
    }
    final sName = widget.senderName;
    if (sName != null && sName.isNotEmpty) {
      for (final c in convs) {
        if (c.name.toLowerCase() == sName.toLowerCase()) {
          if (c.avatarUrl.isNotEmpty) return c.avatarUrl;
        }
      }
    }
    return null;
  }

  String get _senderName {
    if (widget.isMe) {
      final user = ServerApiService.instance.currentUser;
      if (user != null &&
          user.name.isNotEmpty &&
          !user.name.startsWith('User #')) {
        return user.name;
      }
      return 'You';
    }
    if (widget.senderName != null && widget.senderName!.isNotEmpty) {
      return widget.senderName!;
    }
    final chatId = widget.chatId;
    if (chatId != null && chatId.isNotEmpty) {
      final convs = LocalChatStorage.instance.conversationsNotifier.value;
      for (final c in convs) {
        if (c.id == chatId || c.peerUserId.toString() == chatId) {
          if (c.name.isNotEmpty) return c.name;
        }
      }
    }
    return 'User';
  }

  Future<void> _togglePlayback() async {
    try {
      final path = await widget.controller.download();
      if (path == null) {
        throw Exception(
          widget.controller.errorMessage ?? 'Could not download voice message.',
        );
      }
      await ChatAudioPlayback.instance.toggle(key: _audioKey, path: path);
    } catch (error) {
      AppToast.show(
        AppToast.userFriendlyMessage('Could not play voice message: $error'),
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final iconColor = widget.isMe ? Colors.white : AppTheme.primaryColor;
    final trackColor = widget.isMe
        ? Colors.white
        : (widget.isDark ? Colors.white70 : AppTheme.primaryColor);
    final subtitleColor = widget.isMe
        ? Colors.white.withValues(alpha: 0.8)
        : AppTheme.secondaryText(widget.isDark);

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final hasLocal = widget.controller.isReady;
        final downloading = widget.controller.isDownloading;
        final failed = widget.controller.phase == MediaPhase.failed ||
            widget.controller.phase == MediaPhase.decryptFailed;

        return ValueListenableBuilder<ChatAudioState>(
          valueListenable: ChatAudioPlayback.instance.state,
          builder: (context, s, _) {
            final isActive = s.key == _audioKey;
            final isPlaying = isActive && s.isPlaying;
            final cachedDur = AudioDurationCache.get(_audioKey);
            final totalDuration = (isActive && s.duration > Duration.zero)
                ? s.duration
                : (_audioDuration ?? cachedDur ?? Duration.zero);

            final position = isActive ? s.position : Duration.zero;
            final maxDur = totalDuration.inMilliseconds > 0
                ? totalDuration.inMilliseconds.toDouble()
                : 1.0;
            final curPos =
                position.inMilliseconds.toDouble().clamp(0.0, maxDur);
            final shownTime =
                (isActive && (isPlaying || position > Duration.zero))
                    ? position
                    : totalDuration;

            return Container(
              width: MediaQuery.sizeOf(context).width * 0.72,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              color: Colors.transparent,
              child: Row(
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      IosAvatar(
                        name: _senderName,
                        imagePath: _senderAvatar,
                        size: 40,
                      ),
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: Container(
                          padding: const EdgeInsets.all(2.5),
                          decoration: BoxDecoration(
                            color: widget.isDark
                                ? const Color(0xFF1C1C1E)
                                : Colors.white,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            CupertinoIcons.mic_fill,
                            size: 11,
                            color: widget.isMe
                                ? AppTheme.primaryColor
                                : const Color(0xFF34C759),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: downloading ? null : _togglePlayback,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: iconColor.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                      ),
                      child: downloading
                          ? Padding(
                              padding: const EdgeInsets.all(8),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: iconColor,
                              ),
                            )
                          : Icon(
                              isPlaying
                                  ? CupertinoIcons.pause_fill
                                  : (hasLocal
                                      ? CupertinoIcons.play_fill
                                      : Icons.download_rounded),
                              color: iconColor,
                              size: 20,
                            ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 10,
                            ),
                            activeTrackColor: trackColor,
                            inactiveTrackColor:
                                trackColor.withValues(alpha: 0.3),
                            thumbColor: trackColor,
                          ),
                          child: Slider(
                            min: 0.0,
                            max: maxDur,
                            value: curPos,
                            onChanged: (hasLocal && isActive)
                                ? (v) => ChatAudioPlayback.instance.seek(
                                      _audioKey,
                                      Duration(milliseconds: v.toInt()),
                                    )
                                : null,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                hasLocal
                                    ? (shownTime > Duration.zero
                                        ? formatMediaDuration(shownTime)
                                        : '0:00')
                                    : (downloading
                                        ? 'Downloading...'
                                        : (failed ? 'Tap to retry' : 'Tap to load')),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: subtitleColor,
                                ),
                              ),
                              widget.timestampWidget,
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
