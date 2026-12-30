import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../../../core/config/shared_chat_theme.dart';
import 'package:securecalc/src/core/config/app_preferences.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/ui/vault_page_route.dart';
import 'package:securecalc/src/core/widgets/glass_kit.dart';
import 'package:securecalc/src/core/widgets/ios_avatar.dart';
import 'package:securecalc/src/features/chat/domain/models/server_models.dart';
import 'package:securecalc/src/features/chat/domain/services/attachment_cache_service.dart';
import 'package:securecalc/src/features/chat/domain/services/server_api_service.dart';
import 'package:securecalc/src/features/chat/presentation/controllers/message_info_controller.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/chat_bubble.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/location_chat_bubble.dart';
import 'package:securecalc/src/features/chat/presentation/widgets/sticker_picker_panel.dart';

import '../../domain/entities/chat_conversation.dart';
import '../../domain/entities/chat_message.dart';
import '../widgets/chat_wallpaper_widget.dart';

class MessageInfoPage extends StatefulWidget {
  final ChatMessage message;
  final ChatConversation conversation;
  final MessageInfoController? controller;

  const MessageInfoPage({
    super.key,
    required this.message,
    required this.conversation,
    this.controller,
  });

  /// Pushes the MessageInfoPage with a native iOS interactive slide transition.
  static Future<void> open(
    BuildContext context, {
    required ChatMessage message,
    required ChatConversation conversation,
  }) {
    return Navigator.of(context).push(
      VaultPageRoute<void>(
        builder: (context) => MessageInfoPage(
          message: message,
          conversation: conversation,
        ),
      ),
    );
  }

  @override
  State<MessageInfoPage> createState() => _MessageInfoPageState();
}

class _MessageInfoPageState extends State<MessageInfoPage> {
  late final MessageInfoController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ??
        MessageInfoController(
          message: widget.message,
          conversation: widget.conversation,
        );
    if (_controller.status == MessageInfoStatus.initial) {
      _controller.load();
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  String _formatTimeOnly(DateTime dt) {
    final local = dt.toLocal();
    final hour =
        local.hour > 12 ? local.hour - 12 : (local.hour == 0 ? 12 : local.hour);
    final minute = local.minute.toString().padLeft(2, '0');
    final period = local.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
  }

  String _formatDateAndTime(DateTime dt) {
    final local = dt.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final msgDate = DateTime(local.year, local.month, local.day);

    final timeStr = _formatTimeOnly(local);

    if (msgDate == today) {
      return 'Today at $timeStr';
    } else if (msgDate == yesterday) {
      return 'Yesterday at $timeStr';
    } else {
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
      return '${months[local.month - 1]} ${local.day}, ${local.year} at $timeStr';
    }
  }

  String _formatDateChip(DateTime dt) {
    final local = dt.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final msgDate = DateTime(local.year, local.month, local.day);

    if (msgDate == today) {
      return 'Today';
    } else if (msgDate == yesterday) {
      return 'Yesterday';
    } else {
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
      return '${months[local.month - 1]} ${local.day}, ${local.year}';
    }
  }

  String _resolveRemoteMediaUrl(String url) {
    if (url.startsWith('http://') || url.startsWith('https://')) {
      return url;
    }
    final baseUrl = ServerApiService.baseUrl;
    final cleanPath = url.startsWith('/') ? url.substring(1) : url;
    return '$baseUrl/$cleanPath';
  }

  Widget _buildMessagePreview(
    BuildContext context,
    bool isDark,
    Color bubbleColor,
    DateTime createdTime,
  ) {
    final message = widget.message;
    final content = _controller.displayContent;
    final isRead = _controller.isRead;
    final isDelivered = _controller.isDelivered || isRead;

    final isLocation = message.type == 'location' ||
        message.type == 'live_location' ||
        message.msgType == 'location' ||
        message.msgType == 'live_location' ||
        (content.trim().startsWith('{') &&
            (content.contains('"latitude"') ||
                content.contains('"location_id"')));

    if (isLocation) {
      return LocationMessageBubble(
        rawMessage: content,
        messageId: message.id,
        isMe: true,
        isDark: isDark,
        chatHeadId: int.tryParse(widget.conversation.id) ?? 0,
        timestamp: Text(
          _formatTimeOnly(createdTime),
          style: const TextStyle(fontSize: 10, color: Colors.white70),
        ),
      );
    }

    final url = (message.mediaUrl ?? _controller.info?.filePath ?? '').trim();
    final attachmentType =
        (message.type.isNotEmpty ? message.type : (_controller.info?.msgType ?? ''))
            .toLowerCase()
            .trim();
    final name = (message.fileName ?? _controller.info?.fileName ?? '')
        .toLowerCase()
        .trim();

    final isImage = attachmentType.contains('image') ||
        attachmentType == 'photo' ||
        ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic'].any((ext) =>
            url.toLowerCase().contains('.$ext') || name.endsWith('.$ext'));

    final isVideo = attachmentType.contains('video') ||
        ['mp4', 'mov', 'avi', 'mkv', 'webm'].any((ext) =>
            url.toLowerCase().contains('.$ext') || name.endsWith('.$ext'));

    final isDarkBubble = bubbleColor.computeLuminance() < 0.5;
    final bubbleFg = isDarkBubble ? Colors.white : Colors.black87;
    final bubbleFg2 = isDarkBubble ? Colors.white70 : Colors.black54;

    if (isImage) {
      return _buildImageMediaPreview(
        context,
        url,
        content,
        bubbleColor,
        createdTime,
        isRead,
        isDelivered,
      );
    }

    if (isVideo) {
      return _buildVideoMediaPreview(
        context,
        url,
        content,
        bubbleColor,
        createdTime,
        isRead,
        isDelivered,
      );
    }

    return CustomPaint(
      painter: IMessageBubblePainter(
        color: bubbleColor,
        isOutgoing: true,
        showTail: true,
      ),
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.72,
        ),
        padding: const EdgeInsets.fromLTRB(11, 7, 16, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            EmojiText(
              content,
              style: TextStyle(
                fontSize: 15,
                color: bubbleFg,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _formatTimeOnly(createdTime),
                  style: TextStyle(
                    fontSize: 10,
                    color: bubbleFg2,
                  ),
                ),
                const SizedBox(width: 3),
                Icon(
                  (isRead || isDelivered)
                      ? Icons.done_all_rounded
                      : Icons.done_rounded,
                  size: 13,
                  color: isRead ? const Color(0xFF53BDEB) : bubbleFg2,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImageMediaPreview(
    BuildContext context,
    String url,
    String content,
    Color bubbleColor,
    DateTime createdTime,
    bool isRead,
    bool isDelivered,
  ) {
    final isDarkBubble = bubbleColor.computeLuminance() < 0.5;
    final bubbleFg = isDarkBubble ? Colors.white : Colors.black87;
    final bubbleFg2 = isDarkBubble ? Colors.white70 : Colors.black54;

    Widget imgWidget;
    if (url.isNotEmpty &&
        !url.startsWith('http://') &&
        !url.startsWith('https://') &&
        File(url).existsSync()) {
      imgWidget = Image.file(
        File(url),
        fit: BoxFit.cover,
        width: double.infinity,
        height: 180,
      );
    } else if (url.isNotEmpty) {
      final cached = AttachmentCacheService.instance.resolveLocalPathSync(url);
      if (cached != null && File(cached).existsSync()) {
        imgWidget = Image.file(
          File(cached),
          fit: BoxFit.cover,
          width: double.infinity,
          height: 180,
        );
      } else {
        final remoteUrl = _resolveRemoteMediaUrl(url);
        imgWidget = Image.network(
          remoteUrl,
          fit: BoxFit.cover,
          width: double.infinity,
          height: 180,
          errorBuilder: (context, error, stackTrace) => Container(
            height: 120,
            color: Colors.black12,
            child: const Center(
              child: Icon(
                Icons.broken_image_rounded,
                color: Colors.grey,
                size: 30,
              ),
            ),
          ),
        );
      }
    } else {
      imgWidget = Container(
        height: 120,
        color: Colors.black12,
        child: const Center(
          child: Icon(Icons.image_rounded, color: Colors.grey, size: 30),
        ),
      );
    }

    final hasCaption = content.isNotEmpty &&
        content != 'Photo' &&
        content != '[Attachment]' &&
        !content.startsWith('http://') &&
        !content.startsWith('https://');

    return CustomPaint(
      painter: IMessageBubblePainter(
        color: bubbleColor,
        isOutgoing: true,
        showTail: true,
      ),
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.72,
        ),
        padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: imgWidget,
            ),
            if (hasCaption) ...[
              const SizedBox(height: 5),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    content,
                    style: TextStyle(
                      fontSize: 14,
                      color: bubbleFg,
                    ),
                  ),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.only(right: 4, bottom: 2, top: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _formatTimeOnly(createdTime),
                    style: TextStyle(
                      fontSize: 10,
                      color: bubbleFg2,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(
                    (isRead || isDelivered)
                        ? Icons.done_all_rounded
                        : Icons.done_rounded,
                    size: 13,
                    color: isRead ? const Color(0xFF53BDEB) : bubbleFg2,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVideoMediaPreview(
    BuildContext context,
    String url,
    String content,
    Color bubbleColor,
    DateTime createdTime,
    bool isRead,
    bool isDelivered,
  ) {
    final isDarkBubble = bubbleColor.computeLuminance() < 0.5;
    final bubbleFg = isDarkBubble ? Colors.white : Colors.black87;
    final bubbleFg2 = isDarkBubble ? Colors.white70 : Colors.black54;

    return CustomPaint(
      painter: IMessageBubblePainter(
        color: bubbleColor,
        isOutgoing: true,
        showTail: true,
      ),
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.72,
        ),
        padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                height: 180,
                width: double.infinity,
                color: Colors.black,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (url.isNotEmpty && File(url).existsSync())
                      Image.file(
                        File(url),
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: 180,
                      )
                    else
                      const Icon(
                        Icons.movie_rounded,
                        color: Colors.white38,
                        size: 48,
                      ),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.5),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 32,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (content.isNotEmpty && content != 'Video') ...[
              const SizedBox(height: 5),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    content,
                    style: TextStyle(
                      fontSize: 14,
                      color: bubbleFg,
                    ),
                  ),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.only(right: 4, bottom: 2, top: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _formatTimeOnly(createdTime),
                    style: TextStyle(
                      fontSize: 10,
                      color: bubbleFg2,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(
                    (isRead || isDelivered)
                        ? Icons.done_all_rounded
                        : Icons.done_rounded,
                    size: 13,
                    color: isRead ? const Color(0xFF53BDEB) : bubbleFg2,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReceiptCard({
    required bool isDark,
    required Color cardSurface,
    required List<Widget> children,
  }) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: cardSurface,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      ),
    );
  }

  Widget _buildSectionLabel({
    required String title,
    required IconData icon,
    required Color iconColor,
    required Color secondaryTextColor,
    int? count,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
      child: Row(
        children: [
          Icon(icon, size: 16, color: iconColor),
          const SizedBox(width: 6),
          Text(
            count != null ? '$title ($count)' : title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: secondaryTextColor,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUserReceiptTile({
    required UserModel user,
    required DateTime? timestamp,
    required String? subtitleLabel,
    required Color primaryTextColor,
    required Color secondaryTextColor,
  }) {
    final avatar = user.profileVisible ? user.avatar : null;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      leading: IosAvatar(
        name: user.name,
        imagePath: avatar,
        isOnline: user.profileVisible && user.isOnline,
        showOnline: user.profileVisible,
        size: 40,
      ),
      title: Text(
        user.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: primaryTextColor,
        ),
      ),
      subtitle: subtitleLabel != null
          ? Text(
              subtitleLabel,
              style: TextStyle(
                fontSize: 12,
                color: secondaryTextColor,
              ),
            )
          : null,
      trailing: Text(
        timestamp != null ? _formatDateAndTime(timestamp) : '—',
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: secondaryTextColor,
        ),
      ),
    );
  }

  Widget _buildSummaryReceiptsCard({
    required bool isDark,
    required Color cardSurface,
    required Color primaryTextColor,
    required Color secondaryTextColor,
    required Color dividerColor,
  }) {
    final readTime = _controller.readAt;
    final deliveredTime = _controller.deliveredAt;
    final isLoading = _controller.isLoading && !_controller.hasLoadedFromServer;
    final isGroup = widget.conversation.isGroup;
    final total = _controller.groupTotalRecipients;
    final readCount = _controller.readBy.length;
    final deliveredCount = _controller.groupDeliveredReceipts.length;

    String? readSubtitle;
    String? deliveredSubtitle;
    if (isGroup && total > 0) {
      readSubtitle = readCount == 0
          ? 'Not read yet'
          : (readCount >= total ? 'Read by all ($total)' : '$readCount of $total');
      deliveredSubtitle = deliveredCount == 0
          ? 'Not delivered yet'
          : (deliveredCount >= total
              ? 'Delivered to all ($total)'
              : '$deliveredCount of $total');
    }

    return _buildReceiptCard(
      isDark: isDark,
      cardSurface: cardSurface,
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 6,
          ),
          leading: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF53BDEB).withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.done_all_rounded,
              color: Color(0xFF53BDEB),
              size: 20,
            ),
          ),
          title: Text(
            'Read',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: primaryTextColor,
            ),
          ),
          subtitle: readSubtitle != null
              ? Text(
                  readSubtitle,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: secondaryTextColor,
                  ),
                )
              : null,
          trailing: isLoading && readTime == null
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  readTime != null ? _formatDateAndTime(readTime) : '—',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: secondaryTextColor,
                    fontWeight: FontWeight.w500,
                  ),
                ),
        ),
        Divider(
          height: 0.5,
          indent: 58,
          endIndent: 16,
          color: dividerColor,
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 6,
          ),
          leading: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: (isDark ? Colors.white : Colors.black)
                  .withValues(alpha: 0.06),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.done_all_rounded,
              color: isDark ? Colors.white60 : Colors.black45,
              size: 20,
            ),
          ),
          title: Text(
            'Delivered',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: primaryTextColor,
            ),
          ),
          subtitle: deliveredSubtitle != null
              ? Text(
                  deliveredSubtitle,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: secondaryTextColor,
                  ),
                )
              : null,
          trailing: isLoading && deliveredTime == null
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  deliveredTime != null
                      ? _formatDateAndTime(deliveredTime)
                      : '—',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: secondaryTextColor,
                    fontWeight: FontWeight.w500,
                  ),
                ),
        ),
      ],
    );
  }

  List<Widget> _buildDetailedReceiptsSections({
    required bool isDark,
    required Color cardSurface,
    required Color primaryTextColor,
    required Color secondaryTextColor,
    required Color dividerColor,
  }) {
    if (!widget.conversation.isGroup) return const [];

    final readBy = _controller.readBy;
    final deliveredTo = _controller.groupDeliveredReceipts;
    final remaining = _controller.remaining;
    final sections = <Widget>[];

    // Read by section
    sections.add(
      _buildSectionLabel(
        title: 'Read by',
        icon: Icons.done_all_rounded,
        iconColor: const Color(0xFF53BDEB),
        secondaryTextColor: secondaryTextColor,
        count: readBy.length,
      ),
    );
    if (readBy.isEmpty) {
      sections.add(
        _buildReceiptCard(
          isDark: isDark,
          cardSurface: cardSurface,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _controller.isLoading
                      ? 'Checking read receipts...'
                      : 'Not read yet',
                  style: TextStyle(fontSize: 14, color: secondaryTextColor),
                ),
              ),
            ),
          ],
        ),
      );
    } else {
      sections.add(
        _buildReceiptCard(
          isDark: isDark,
          cardSurface: cardSurface,
          children: [
            for (int i = 0; i < readBy.length; i++) ...[
              _buildUserReceiptTile(
                user: readBy[i].user,
                timestamp: readBy[i].readAt,
                subtitleLabel: readBy[i].deliveredAt != null
                    ? 'Delivered ${_formatDateAndTime(readBy[i].deliveredAt!)}'
                    : null,
                primaryTextColor: primaryTextColor,
                secondaryTextColor: secondaryTextColor,
              ),
              if (i < readBy.length - 1)
                Divider(
                  height: 0.5,
                  indent: 68,
                  endIndent: 16,
                  color: dividerColor,
                ),
            ],
          ],
        ),
      );
    }
    sections.add(const SizedBox(height: 18));

    // Delivered to section
    sections.add(
      _buildSectionLabel(
        title: 'Delivered to',
        icon: Icons.done_all_rounded,
        iconColor: isDark ? Colors.white60 : Colors.black45,
        secondaryTextColor: secondaryTextColor,
        count: deliveredTo.length,
      ),
    );
    if (deliveredTo.isEmpty) {
      sections.add(
        _buildReceiptCard(
          isDark: isDark,
          cardSurface: cardSurface,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _controller.isLoading
                      ? 'Checking delivery status...'
                      : 'Not delivered yet',
                  style: TextStyle(fontSize: 14, color: secondaryTextColor),
                ),
              ),
            ),
          ],
        ),
      );
    } else {
      sections.add(
        _buildReceiptCard(
          isDark: isDark,
          cardSurface: cardSurface,
          children: [
            for (int i = 0; i < deliveredTo.length; i++) ...[
              _buildUserReceiptTile(
                user: deliveredTo[i].user,
                timestamp:
                    deliveredTo[i].deliveredAt ?? deliveredTo[i].readAt,
                subtitleLabel: deliveredTo[i].readAt != null
                    ? 'Read ${_formatDateAndTime(deliveredTo[i].readAt!)}'
                    : 'Not read yet',
                primaryTextColor: primaryTextColor,
                secondaryTextColor: secondaryTextColor,
              ),
              if (i < deliveredTo.length - 1)
                Divider(
                  height: 0.5,
                  indent: 68,
                  endIndent: 16,
                  color: dividerColor,
                ),
            ],
          ],
        ),
      );
    }
    sections.add(const SizedBox(height: 18));

    // Remaining recipients section
    if (remaining.isNotEmpty) {
      sections.add(
        _buildSectionLabel(
          title: 'Remaining',
          icon: Icons.schedule_rounded,
          iconColor: secondaryTextColor,
          secondaryTextColor: secondaryTextColor,
          count: remaining.length,
        ),
      );
      sections.add(
        _buildReceiptCard(
          isDark: isDark,
          cardSurface: cardSurface,
          children: [
            for (int i = 0; i < remaining.length; i++) ...[
              _buildUserReceiptTile(
                user: remaining[i],
                timestamp: null,
                subtitleLabel: 'Pending delivery',
                primaryTextColor: primaryTextColor,
                secondaryTextColor: secondaryTextColor,
              ),
              if (i < remaining.length - 1)
                Divider(
                  height: 0.5,
                  indent: 68,
                  endIndent: 16,
                  color: dividerColor,
                ),
            ],
          ],
        ),
      );
      sections.add(const SizedBox(height: 18));
    }

    return sections;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: SharedChatThemes.active.listen(widget.conversation.id),
    builder: (context, _) => _buildPage(context),
  );

  Widget _buildPage(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor =
        isDark ? AppTheme.darkBackground : const Color(0xFFF2F2F7);
    final cardSurface = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    final primaryTextColor = AppTheme.primaryText(isDark);
    final secondaryTextColor = AppTheme.secondaryText(isDark);
    final dividerColor = AppTheme.listDivider(isDark);
    final bubbleColor =
        AppPreferences.getChatBubbleColor(chatId: widget.conversation.id);

    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: AppBar(
        backgroundColor: backgroundColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        leading: Padding(
          padding: const EdgeInsets.all(8.0),
          child: Material(
            color:
                isDark ? Colors.white.withValues(alpha: 0.12) : Colors.white,
            shape: const CircleBorder(),
            elevation: isDark ? 0 : 1,
            shadowColor: Colors.black12,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => Navigator.of(context).pop(),
              child: Center(
                child: Icon(
                  Icons.arrow_back_ios_new_rounded,
                  size: 18,
                  color: primaryTextColor,
                ),
              ),
            ),
          ),
        ),
        title: Column(
          children: [
            Text(
              'Message Info',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: primaryTextColor,
              ),
            ),
            Text(
              widget.conversation.name,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                color: secondaryTextColor,
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final createdTime =
                (_controller.createdAt ?? widget.message.timestamp).toLocal();

            return RefreshIndicator(
              onRefresh: _controller.load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                children: [
                  // Top Preview Container with Wallpaper Background
                  Container(
                    constraints: const BoxConstraints(minHeight: 180),
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isDark ? 0.30 : 0.08,
                          ),
                          blurRadius: 16,
                          offset: const Offset(0, 4),
                        ),
                      ],
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.14)
                            : Colors.white,
                        width: 0.8,
                      ),
                    ),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: ChatWallpaperWidget(
                            chatId: widget.conversation.id,
                            isDark: isDark,
                            backgroundUrl: widget.conversation.backgroundUrl,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 152),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                GlassSurface(
                                  radius: 12,
                                  blurEnabled: false,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 4,
                                  ),
                                  child: Text(
                                    _formatDateChip(createdTime),
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: primaryTextColor,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: _buildMessagePreview(
                                    context,
                                    isDark,
                                    bubbleColor,
                                    createdTime,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),

                  if (_controller.isLoading && !_controller.hasLoadedFromServer)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: ClipRRect(
                        borderRadius: BorderRadius.all(Radius.circular(4)),
                        child: LinearProgressIndicator(minHeight: 2.5),
                      ),
                    ),

                  if (_controller.status == MessageInfoStatus.error &&
                      _controller.errorMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.redAccent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: Colors.redAccent.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.cloud_off_rounded,
                              size: 18,
                              color: Colors.redAccent,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _controller.errorMessage!,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Colors.redAccent,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _controller.load,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    ),

                  _buildSummaryReceiptsCard(
                    isDark: isDark,
                    cardSurface: cardSurface,
                    primaryTextColor: primaryTextColor,
                    secondaryTextColor: secondaryTextColor,
                    dividerColor: dividerColor,
                  ),

                  const SizedBox(height: 20),

                  if (_controller.showDetailedReceipts)
                    ..._buildDetailedReceiptsSections(
                      isDark: isDark,
                      cardSurface: cardSurface,
                      primaryTextColor: primaryTextColor,
                      secondaryTextColor: secondaryTextColor,
                      dividerColor: dividerColor,
                    ),

                  // End-to-End Encryption Badge
                  Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.lock_shield_fill,
                          size: 14,
                          color: secondaryTextColor,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          'End-to-end encrypted',
                          style: TextStyle(
                            fontSize: 12,
                            color: secondaryTextColor,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
