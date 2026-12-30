enum MessageStatus { sending, sent, delivered, read, failed }

/// Domain entity representing a chat message.
class ChatMessage {
  final String id;
  final String senderId;
  final String content;
  final DateTime timestamp;
  final String type; // 'text', 'image', 'video', 'call'
  final String? mediaUrl;
  final String? fileName;
  final bool isRead;
  final bool isDelivered;
  final String status; // 'sending', 'queued', 'failed', 'sent', 'delivered', 'read'
  final DateTime? deliveredAt;
  final DateTime? readAt;
  final String? clientId;
  final bool allDelivered;
  final bool isEdited;
  final bool isDeleted;
  final bool isSaved;
  final bool isForwarded;
  final int disappearType;
  final DateTime? expiresAt;
  final DateTime? updatedAt;
  final String? reaction;
  final int? replyToId;
  final String? replySender;
  final String? replyPreview;
  final String? msgType;
  final int? callId;
  final String? callType;
  final String? callStatus;
  final int? callDuration;
  final String? bundleId;
  final double? mediaAspectRatio;

  MessageStatus get messageStatus {
    final s = status.toLowerCase().trim();
    if (s == 'failed') return MessageStatus.failed;
    if (s == 'read' || s == 'seen' || isRead) return MessageStatus.read;
    if ((s == 'delivered' || isDelivered) && allDelivered) {
      return MessageStatus.delivered;
    }
    if (s == 'sending' || s == 'queued' || id.startsWith('local_')) {
      return MessageStatus.sending;
    }
    return MessageStatus.sent;
  }

  bool get isSystemMessage => msgType == 'system' || type == 'system';

  bool get hasMedia {
    if (isSystemMessage) return false;
    final t = type.toLowerCase().trim();
    if (t == 'text' || t == 'call') return false;
    return mediaUrl != null && mediaUrl!.trim().isNotEmpty;
  }

  bool get isMedia => hasMedia;

  bool get isCallMessage =>
      !isSystemMessage &&
      (type == 'call' ||
          msgType == 'call' ||
          callStatus != null ||
          callId != null);

  bool get isMissedCall {
    final s = (callStatus ?? '').toLowerCase().trim();
    final text = content.toLowerCase().trim();
    return s == 'missed' ||
        s == 'rejected' ||
        s == 'declined' ||
        s == 'no answer' ||
        s == 'cancelled' ||
        text.contains('missed') ||
        text.contains('declined') ||
        text.contains('no answer') ||
        text.contains('rejected');
  }

  String get previewText {
    final cleanContent = content.trim();
    if (isSystemMessage) {
      return cleanContent.isNotEmpty ? cleanContent : 'Group update';
    }
    if ((cleanContent.startsWith('{') && (cleanContent.contains('"latitude"') || cleanContent.contains('"location_id"'))) ||
        type == 'location' ||
        type == 'live_location' ||
        msgType == 'location' ||
        msgType == 'live_location') {
      final isLive = cleanContent.contains('"is_live":true') ||
          cleanContent.contains('"isLive":true') ||
          type == 'live_location' ||
          msgType == 'live_location';
      return isLive ? '📍 Live location' : '📍 Location';
    }

    if (isCallMessage) {
      final isVideo = (callType ?? '').toLowerCase() == 'video' ||
          content.toLowerCase().contains('video');
      final callIcon = isVideo ? '📹' : '📞';
      if (isMissedCall) {
        return '$callIcon Missed ${isVideo ? 'video' : 'voice'} call';
      }
      return '$callIcon ${content.isNotEmpty ? content : (isVideo ? 'Video call' : 'Voice call')}';
    }

    final attachmentType = type.toLowerCase().trim();
    final url = (mediaUrl ?? '').toLowerCase().trim();
    final name = (fileName ?? '').toLowerCase().trim();
    final prefix = isForwarded ? 'Forwarded: ' : '';

    final isImage = attachmentType.contains('image') ||
        attachmentType == 'photo' ||
        ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic'].any((ext) =>
            url.contains('.$ext') || name.endsWith('.$ext'));

    final isVideo = attachmentType.contains('video') ||
        ['mp4', 'mov', 'avi', 'mkv', 'webm'].any((ext) =>
            url.contains('.$ext') || name.endsWith('.$ext'));

    final isAudio = attachmentType.contains('audio') ||
        attachmentType.contains('voice') ||
        ['m4a', 'mp3', 'wav', 'aac', 'ogg'].any((ext) =>
            url.contains('.$ext') || name.endsWith('.$ext'));

    final isDoc = attachmentType.contains('doc') ||
        attachmentType.contains('pdf') ||
        ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'txt', 'zip'].any((ext) =>
            url.contains('.$ext') || name.endsWith('.$ext'));

    final hasCustomText = content.trim().isNotEmpty &&
        content != '[Attachment]' &&
        !content.startsWith('http://') &&
        !content.startsWith('https://') &&
        !content.startsWith('uploads/') &&
        !content.startsWith('api/');

    final isDefaultCaption = cleanContent == 'Photo' ||
        cleanContent == 'Video' ||
        cleanContent == 'Sent a photo' ||
        cleanContent == 'Sent a video' ||
        cleanContent == 'Sent an attachment';

    if (isImage) {
      final caption = hasCustomText && !isDefaultCaption ? ': $content' : '';
      return '$prefix📷 Photo$caption';
    }

    if (isVideo) {
      final caption = hasCustomText && !isDefaultCaption ? ': $content' : '';
      return '$prefix🎥 Video$caption';
    }

    if (isAudio) {
      return '$prefix🎙️ Voice message';
    }

    if (isDoc || (url.isNotEmpty && !hasCustomText)) {
      final docName = fileName?.isNotEmpty == true
          ? fileName!
          : (url.isNotEmpty ? url.split('/').last.split('?').first : 'Document');
      return '$prefix📄 $docName';
    }

    if (attachmentType == 'sticker' || cleanContent.startsWith('stk_')) {
      return '$prefix🎭 Sticker';
    }

    if (attachmentType == 'gif' || attachmentType == 'image/gif') {
      return '${prefix}GIF';
    }

    if (hasCustomText) {
      return '$prefix$content';
    }

    return isForwarded ? 'Forwarded message' : 'Message';
  }

  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.content,
    required this.timestamp,
    this.type = 'text',
    this.mediaUrl,
    this.fileName,
    this.isRead = false,
    this.isDelivered = false,
    this.status = 'sent',
    this.deliveredAt,
    this.readAt,
    this.clientId,
    this.allDelivered = true,
    this.isEdited = false,
    this.isDeleted = false,
    this.isSaved = false,
    this.isForwarded = false,
    this.disappearType = 0,
    this.expiresAt,
    this.updatedAt,
    this.reaction,
    this.replyToId,
    this.replySender,
    this.replyPreview,
    this.msgType,
    this.callId,
    this.callType,
    this.callStatus,
    this.callDuration,
    this.bundleId,
    this.mediaAspectRatio,
  });

  ChatMessage copyWith({
    String? id,
    String? senderId,
    String? content,
    DateTime? timestamp,
    String? type,
    String? mediaUrl,
    String? fileName,
    bool? isRead,
    bool? isDelivered,
    String? status,
    DateTime? deliveredAt,
    DateTime? readAt,
    String? clientId,
    bool? allDelivered,
    bool? isEdited,
    bool? isDeleted,
    bool? isSaved,
    bool? isForwarded,
    int? disappearType,
    DateTime? expiresAt,
    DateTime? updatedAt,
    String? reaction,
    bool clearReaction = false,
    int? replyToId,
    String? replySender,
    String? replyPreview,
    String? msgType,
    int? callId,
    String? callType,
    String? callStatus,
    int? callDuration,
    String? bundleId,
    double? mediaAspectRatio,
  }) {
    // Status can only move forward: sending (0) -> sent (1) -> delivered (2) -> read (3)
    // Special case: 'failed' can supersede 'sending' when local upload/send fails.
    final nextId = id ?? this.id;
    final nextAllDelivered = allDelivered ?? this.allDelivered;

    final currentEffectiveStatus = (this.isRead || _statusRank(this.status) == 3)
        ? 'read'
        : ((this.isDelivered && this.allDelivered) || _statusRank(this.status) == 2
            ? 'delivered'
            : this.status);

    var requestedStatus = status ?? this.status;
    if (isRead == true) {
      requestedStatus = 'read';
    } else if (isDelivered == true && nextAllDelivered && _statusRank(requestedStatus) < 2) {
      requestedStatus = 'delivered';
    }

    // Group messages with allDelivered == false must not be promoted to delivered
    if (!nextAllDelivered && _statusRank(requestedStatus) == 2) {
      requestedStatus = 'sent';
    }

    final currentRank = _statusRank(currentEffectiveStatus);
    final newRank = _statusRank(requestedStatus);
    final bool allowFailedTransition =
        requestedStatus.toLowerCase().trim() == 'failed' && currentRank == 0;
    final finalStatus = allowFailedTransition
        ? 'failed'
        : (newRank >= currentRank ? requestedStatus : currentEffectiveStatus);

    final newIsRead = (isRead ?? this.isRead) || _statusRank(finalStatus) == 3;
    final newIsDelivered = newIsRead ||
        (nextAllDelivered && ((isDelivered ?? this.isDelivered) || _statusRank(finalStatus) >= 2));

    return ChatMessage(
      id: nextId,
      senderId: senderId ?? this.senderId,
      content: content ?? this.content,
      timestamp: timestamp ?? this.timestamp,
      type: type ?? this.type,
      mediaUrl: mediaUrl ?? this.mediaUrl,
      fileName: fileName ?? this.fileName,
      isRead: newIsRead,
      isDelivered: newIsDelivered,
      status: newIsRead
          ? 'read'
          : (newIsDelivered
              ? 'delivered'
              : (finalStatus == 'delivered' ? 'sent' : finalStatus)),
      deliveredAt: deliveredAt ?? this.deliveredAt,
      readAt: readAt ?? this.readAt,
      clientId: clientId ?? this.clientId,
      allDelivered: nextAllDelivered || newIsDelivered,
      isEdited: isEdited ?? this.isEdited,
      isDeleted: isDeleted ?? this.isDeleted,
      isSaved: isSaved ?? this.isSaved,
      isForwarded: isForwarded ?? this.isForwarded,
      disappearType: disappearType ?? this.disappearType,
      expiresAt: expiresAt ?? this.expiresAt,
      updatedAt: updatedAt ?? this.updatedAt,
      reaction: clearReaction ? null : (reaction ?? this.reaction),
      replyToId: replyToId ?? this.replyToId,
      replySender: replySender ?? this.replySender,
      replyPreview: replyPreview ?? this.replyPreview,
      msgType: msgType ?? this.msgType,
      callId: callId ?? this.callId,
      callType: callType ?? this.callType,
      callStatus: callStatus ?? this.callStatus,
      callDuration: callDuration ?? this.callDuration,
      bundleId: bundleId ?? this.bundleId,
      mediaAspectRatio: mediaAspectRatio ?? this.mediaAspectRatio,
    );
  }

  static bool _isPendingLocalId(String value) =>
      value.startsWith('local_') ||
      value.startsWith('fwd_') ||
      value.startsWith('temp_');

  /// Monotonic one-way merge with a newer or server snapshot [incoming],
  /// guaranteeing ticks never downgrade from `read` -> `delivered` -> `sent`.
  ChatMessage mergeOneWay(ChatMessage incoming) {
    final incomingRank = _effectiveRank(incoming);
    final currentRank = _effectiveRank(this);

    final mergedIsRead = isRead || incoming.isRead || incomingRank == 3 || currentRank == 3;
    final mergedAllDelivered = mergedIsRead ||
        (allDelivered && isDelivered) ||
        (incoming.allDelivered && incoming.isDelivered) ||
        incoming.allDelivered;
    final mergedIsDelivered = mergedIsRead ||
        (isDelivered && allDelivered) ||
        (incoming.isDelivered && incoming.allDelivered);

    final String mergedStatus;
    if (mergedIsRead) {
      mergedStatus = 'read';
    } else if (mergedIsDelivered) {
      mergedStatus = 'delivered';
    } else if (incomingRank >= currentRank) {
      mergedStatus = incoming.status == 'delivered' ? 'sent' : incoming.status;
    } else {
      mergedStatus = status == 'delivered' ? 'sent' : status;
    }

    final effectiveId =
        (!_isPendingLocalId(id) && _isPendingLocalId(incoming.id))
            ? id
            : incoming.id;
    final effectiveClientId =
        (incoming.clientId != null && incoming.clientId!.isNotEmpty)
            ? incoming.clientId
            : clientId;

    final effectiveBundleId =
        (incoming.bundleId != null && incoming.bundleId!.isNotEmpty)
            ? incoming.bundleId
            : bundleId;

    return incoming.copyWith(
      id: effectiveId,
      content: (incoming.content.trim().isEmpty || incoming.content == '[Attachment]') &&
              content.trim().isNotEmpty &&
              content != '[Attachment]'
          ? content
          : incoming.content,
      mediaUrl: (incoming.mediaUrl == null || incoming.mediaUrl!.isEmpty) &&
              mediaUrl != null &&
              mediaUrl!.isNotEmpty
          ? mediaUrl
          : incoming.mediaUrl,
      fileName: (incoming.fileName == null || incoming.fileName!.isEmpty)
          ? fileName
          : incoming.fileName,
      isRead: mergedIsRead,
      isDelivered: mergedIsDelivered,
      status: mergedStatus,
      deliveredAt: incoming.deliveredAt ?? deliveredAt,
      readAt: incoming.readAt ?? readAt,
      clientId: effectiveClientId,
      allDelivered: mergedAllDelivered,
      isSaved: incoming.isSaved || isSaved,
      isForwarded: incoming.isForwarded || isForwarded,
      replyToId: incoming.replyToId ?? replyToId,
      replySender: incoming.replySender ?? replySender,
      replyPreview: incoming.replyPreview ?? replyPreview,
      bundleId: effectiveBundleId,
      mediaAspectRatio: incoming.mediaAspectRatio ?? mediaAspectRatio,
    );
  }

  Map<String, dynamic> toStorageJson() => <String, dynamic>{
        'id': id,
        'senderId': senderId,
        'content': content,
        'timestamp': timestamp.millisecondsSinceEpoch,
        'type': type,
        'mediaUrl': mediaUrl,
        'fileName': fileName,
        'isRead': isRead,
        'isDelivered': isDelivered,
        'status': status,
        'deliveredAt': deliveredAt?.toIso8601String(),
        'readAt': readAt?.toIso8601String(),
        'clientId': clientId,
        'allDelivered': allDelivered,
        'isEdited': isEdited,
        'isDeleted': isDeleted,
        'isSaved': isSaved,
        'isForwarded': isForwarded,
        'disappearType': disappearType,
        'expiresAt': expiresAt?.toIso8601String(),
        'updatedAt': updatedAt?.toIso8601String(),
        'reaction': reaction,
        'replyToId': replyToId,
        if (replySender != null) 'replySender': replySender,
        if (replyPreview != null) 'replyPreview': replyPreview,
        'msgType': msgType,
        'callId': callId,
        'callType': callType,
        'callStatus': callStatus,
        'callDuration': callDuration,
        'bundleId': bundleId,
        if (mediaAspectRatio != null) 'mediaAspectRatio': mediaAspectRatio,
      };

  static int _effectiveRank(ChatMessage m) {
    if (m.isRead || _statusRank(m.status) == 3) return 3;
    if ((m.isDelivered || _statusRank(m.status) == 2) && m.allDelivered) return 2;
    return _statusRank(m.status);
  }

  static int _statusRank(String s) {
    switch (s.toLowerCase().trim()) {
      case 'read':
      case 'seen':
        return 3;
      case 'delivered':
        return 2;
      case 'sent':
        return 1;
      case 'sending':
      case 'queued':
      case 'failed':
      default:
        return 0;
    }
  }
}

/// Helper function to check if a message has expired / should disappear.
bool isMessageExpired(
  ChatMessage msg, {
  int chatDisappearType = 0,
  bool keepReadSessionMessages = false,
}) {
  if (msg.isSaved) return false;

  if (msg.expiresAt != null && DateTime.now().isAfter(msg.expiresAt!)) {
    return true;
  }

  final type = msg.disappearType > 0 ? msg.disappearType : chatDisappearType;
  final now = DateTime.now();

  if (type == 1) {
    if (msg.timestamp.add(const Duration(hours: 24)).isBefore(now)) {
      return true;
    }
  } else if (type == 2) {
    if (msg.timestamp.add(const Duration(days: 7)).isBefore(now)) {
      return true;
    }
  } else if (type == 3) {
    if (keepReadSessionMessages) return false;
    if (msg.isRead) {
      return true;
    }
  }

  return false;
}
