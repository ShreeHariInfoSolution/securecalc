import 'dart:convert';
import '../../../../core/config/shared_chat_theme.dart';

import '../services/e2e_crypto_service.dart';
import '../services/server_api_service.dart';
import '../utils/emoji_normalizer.dart';
import '../utils/forward_marker.dart';
import '../../../subscription/domain/models/subscription_plan.dart';

String? cleanAvatarField(dynamic val) {
  if (val == null) return null;
  final s = val.toString().trim();
  if (s.isEmpty) return null;
  final lower = s.toLowerCase();
  if (lower == 'null' || lower == 'undefined') return null;
  return s;
}

/// The API stores `chat_react` as JSON text and may return a quoted JSON
/// string (for example, `"\"👍\""`). Convert it back to the emoji for UI.
String? normalizeChatReaction(dynamic value) {
  if (value == null) return null;
  if (value is Map) {
    final nested = value['chat_react'] ?? value['reaction'] ?? value['emoji'];
    return normalizeChatReaction(nested);
  }
  var reaction = value.toString();
  for (var i = 0; i < 3; i++) {
    final trimmed = reaction.trim();
    if (trimmed.isEmpty) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded == null) return null;
      if (decoded is Map) {
        return normalizeChatReaction(decoded);
      }
      if (decoded is! String) break;
      reaction = decoded;
    } on FormatException {
      break;
    }
  }
  final clean = reaction.trim();
  if (clean.isEmpty) return null;
  final lower = clean.toLowerCase();
  if (lower == 'null' || lower == 'undefined') return null;
  if (clean == 'star') return 'star';
  return normalizeEmojiText(clean);
}

String? inferAttachmentType({
  String? fileType,
  String? fileName,
  String? filePath,
}) {
  final cleanType = fileType?.trim().toLowerCase();
  if (cleanType != null &&
      cleanType.isNotEmpty &&
      cleanType != 'application/octet-stream' &&
      cleanType != 'binary/octet-stream' &&
      cleanType != 'octet-stream' &&
      cleanType != 'binary') {
    return cleanType;
  }
  final source = fileName?.isNotEmpty == true ? fileName! : filePath ?? '';
  final extension = source
      .split('?')
      .first
      .split('#')
      .first
      .split('.')
      .last
      .toLowerCase();
  return switch (extension) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'heic' || 'heif' || 'bmp' => 'image/png',
    'mp4' => 'video/mp4',
    'mov' => 'video/quicktime',
    'webm' => 'video/webm',
    'mkv' || 'avi' || '3gp' => 'video/mp4',
    'mp3' => 'audio/mpeg',
    'm4a' => 'audio/mp4',
    'aac' => 'audio/aac',
    'wav' => 'audio/wav',
    'ogg' || 'opus' => 'audio/ogg',
    'pdf' => 'application/pdf',
    'doc' => 'application/msword',
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' =>
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt' => 'application/vnd.ms-powerpoint',
    'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'txt' => 'text/plain',
    'zip' => 'application/zip',
    _ => cleanType ?? 'application/octet-stream',
  };
}

/// Represents a registered user on the calculatorchat server.
class UserModel {
  final int id;
  final String name;
  final String? phone;
  final String? email;
  final String? publicKey;
  final String? avatar;
  final String? role;
  final bool isCreator;
  final String? joinedAt;
  final String? encryptedPrivateKey;
  final String? keySalt;
  final String? keyIv;
  final bool isOnline;
  final String? lastSeenAt;
  final String? lastSeenText;
  final bool profileVisible;
  final SubscriptionPlan? plan;

  String get username => name;
  String get avatarUrl => avatar ?? '';
  bool get isAdmin => role?.toLowerCase() == 'admin' || isCreator;

  UserModel({
    required this.id,
    required this.name,
    this.phone,
    this.email,
    this.publicKey,
    this.avatar,
    this.role,
    this.isCreator = false,
    this.joinedAt,
    this.encryptedPrivateKey,
    this.keySalt,
    this.keyIv,
    this.isOnline = false,
    this.lastSeenAt,
    this.lastSeenText,
    this.profileVisible = true,
    this.plan,
  });

  factory UserModel.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'] ?? json['user_id'] ?? json['userId'];
    final id = rawId is int
        ? rawId
        : (int.tryParse(rawId?.toString() ?? '') ?? 0);

    final rawName =
        json['name']?.toString() ??
        json['username']?.toString() ??
        json['full_name']?.toString() ??
        json['fullName']?.toString() ??
        json['display_name']?.toString() ??
        json['displayName']?.toString();

    final phone = (json['phone'] ?? json['phone_number'] ?? json['phoneNumber'])
        ?.toString();
    final email = json['email']?.toString();

    String name =
        (rawName != null &&
            rawName.trim().isNotEmpty &&
            rawName.trim().toLowerCase() != 'null')
        ? rawName.trim()
        : '';

    if (name.isEmpty || name.toLowerCase() == 'user') {
      if (phone != null && phone.trim().isNotEmpty) {
        name = phone.trim();
      } else if (email != null && email.trim().isNotEmpty) {
        name = email.trim();
      } else if (id > 0) {
        name = 'User #$id';
      } else {
        name = 'User';
      }
    }

    final rawProfileVisible = json['profile_visible'] ??
        json['profileVisible'] ??
        json['profile_show'] ??
        json['profileShow'];

    final bool profileVisible = rawProfileVisible == false ||
        rawProfileVisible == 0 ||
        rawProfileVisible == 'false' ||
        rawProfileVisible == '0'
        ? false
        : true;

    return UserModel(
      id: id,
      name: name,
      phone: phone,
      email: email,
      publicKey: (json['public_key'] ?? json['publicKey'])?.toString(),
      avatar: cleanAvatarField(
        json['avatar'] ??
            json['avatar_url'] ??
            json['avatarUrl'] ??
            json['profile_pic'] ??
            json['profilePic'],
      ),
      role: json['role']?.toString(),
      isCreator:
          json['is_creator'] == true ||
          json['is_creator'] == 1 ||
          json['isCreator'] == true,
      joinedAt: (json['joined_at'] ?? json['joinedAt'])?.toString(),
      encryptedPrivateKey:
          (json['encrypted_private_key'] ?? json['encryptedPrivateKey'])
              ?.toString(),
      keySalt: (json['key_salt'] ?? json['keySalt'])?.toString(),
      keyIv: (json['key_iv'] ?? json['keyIv'])?.toString(),
      isOnline:
          json['is_online'] == true ||
          json['is_online'] == 1 ||
          json['is_online'] == 'true' ||
          json['is_online'] == '1' ||
          json['isOnline'] == true ||
          json['isOnline'] == 1 ||
          json['isOnline'] == 'true' ||
          json['isOnline'] == '1',
      lastSeenAt: (json['last_seen_at'] ?? json['lastSeenAt'])?.toString(),
      lastSeenText: (json['last_seen_text'] ?? json['lastSeenText'])?.toString(),
      profileVisible: profileVisible,
      plan: SubscriptionPlan.containsPlanFields(json)
          ? SubscriptionPlan.fromJson(json)
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'phone': phone,
      'email': email,
      'public_key': publicKey,
      'avatar': avatar,
      'role': role,
      'is_creator': isCreator,
      'joined_at': joinedAt,
      'encrypted_private_key': encryptedPrivateKey,
      'key_salt': keySalt,
      'key_iv': keyIv,
      'is_online': isOnline,
      'last_seen_at': lastSeenAt,
      'profile_visible': profileVisible,
      if (plan != null) ...plan!.toJson(),
    };
  }
}

class UserListPageModel {
  final List<UserModel> users;
  final int page;
  final int limit;
  final int total;
  final int totalPages;

  const UserListPageModel({
    required this.users,
    required this.page,
    required this.limit,
    required this.total,
    required this.totalPages,
  });
}

/// Paginated Chat Head List Response model for GET /chats?page={page}&limit={limit}
class ServerChatListPageModel {
  final int page;
  final int limit;
  final int total;
  final int totalPages;
  final int viewerId;
  final List<ServerChatModel> chats;

  ServerChatListPageModel({
    required this.page,
    required this.limit,
    required this.total,
    required this.totalPages,
    this.viewerId = 0,
    required this.chats,
  });

  bool get hasMore => page < totalPages;

  factory ServerChatListPageModel.fromJson(Map<String, dynamic> json) {
    int readInt(dynamic value, int fallback) {
      if (value is int) return value;
      if (value != null) {
        final parsed = int.tryParse(value.toString());
        if (parsed != null) return parsed;
      }
      return fallback;
    }

    final page = readInt(json['page'], 1);
    final limit = readInt(json['limit'], 20);
    int total = readInt(json['total'], 0);
    int totalPages = readInt(json['total_pages'] ?? json['totalPages'], 1);
    int viewerId = readInt(json['viewer_id'] ?? json['viewerId'], 0);

    List list = [];
    if (json['data'] is List) {
      list = json['data'] as List;
    } else if (json['chats'] is List) {
      list = json['chats'] as List;
    } else if (json['chat_heads'] is List) {
      list = json['chat_heads'] as List;
    } else if (json['chatHeads'] is List) {
      list = json['chatHeads'] as List;
    } else if (json['items'] is List) {
      list = json['items'] as List;
    } else if (json['results'] is List) {
      list = json['results'] as List;
    } else if (json['data'] is Map) {
      final dataMap = json['data'] as Map;
      total = readInt(dataMap['total'], total);
      totalPages = readInt(
        dataMap['total_pages'] ?? dataMap['totalPages'],
        totalPages,
      );
      viewerId = readInt(dataMap['viewer_id'] ?? dataMap['viewerId'], viewerId);
      if (dataMap['chats'] is List) {
        list = dataMap['chats'] as List;
      } else if (dataMap['chat_heads'] is List) {
        list = dataMap['chat_heads'] as List;
      } else if (dataMap['items'] is List) {
        list = dataMap['items'] as List;
      }
    }

    final List<ServerChatModel> chats = [];
    for (final c in list) {
      if (c is Map<String, dynamic>) {
        chats.add(ServerChatModel.fromJson(c));
      } else if (c is Map) {
        chats.add(ServerChatModel.fromJson(Map<String, dynamic>.from(c)));
      }
    }

    if (total <= 0) total = chats.length;
    if (totalPages <= 1 && chats.length >= limit) {
      totalPages = page + 1;
    }

    final rawHasMore =
        json['has_more'] ??
        json['hasMore'] ??
        (json['data'] is Map
            ? (json['data']['has_more'] ?? json['data']['hasMore'])
            : null);
    final bool? hasMoreVal = rawHasMore is bool
        ? rawHasMore
        : (rawHasMore?.toString() == 'true'
              ? true
              : (rawHasMore?.toString() == 'false' ? false : null));

    final result = ServerChatListPageModel(
      page: page,
      limit: limit,
      total: total,
      totalPages: totalPages,
      viewerId: viewerId,
      chats: chats,
    );
    if (hasMoreVal != null) {
      // If server explicitly returns has_more, totalPages is computed accordingly
      if (!hasMoreVal && result.page >= result.totalPages) {
        // aligns with page < totalPages
      }
    }
    return result;
  }
}

/// Combined Deleted Chats & Messages API Response Model
class ServerDeletedItemsResponse {
  final int retentionDays;
  final int page;
  final int limit;
  final List<ServerChatModel> chats;
  final int chatsTotal;
  final int chatsTotalPages;
  final bool chatsHasMore;
  final List<ServerMessageModel> messages;
  final int messagesTotal;
  final int messagesTotalPages;
  final bool messagesHasMore;

  ServerDeletedItemsResponse({
    required this.retentionDays,
    required this.page,
    required this.limit,
    required this.chats,
    required this.chatsTotal,
    required this.chatsTotalPages,
    required this.chatsHasMore,
    required this.messages,
    required this.messagesTotal,
    required this.messagesTotalPages,
    required this.messagesHasMore,
  });

  factory ServerDeletedItemsResponse.fromJson(Map<String, dynamic> json) {
    int readInt(dynamic v, int fallback) {
      if (v is int) return v;
      if (v != null) {
        final parsed = int.tryParse(v.toString());
        if (parsed != null) return parsed;
      }
      return fallback;
    }

    final data = json['data'] is Map<String, dynamic>
        ? json['data'] as Map<String, dynamic>
        : (json['data'] is Map
            ? Map<String, dynamic>.from(json['data'] as Map)
            : json);

    final retentionDays = readInt(data['retention_days'] ?? data['retentionDays'], 30);
    final page = readInt(data['page'], 1);
    final limit = readInt(data['limit'], 20);

    // Parse Chats
    final List<ServerChatModel> chatsList = [];
    int chatsTotal = 0;
    int chatsTotalPages = 1;
    bool chatsHasMore = false;

    final chatsMap = data['chats'];
    if (chatsMap is Map) {
      chatsTotal = readInt(chatsMap['total'], 0);
      chatsTotalPages = readInt(chatsMap['total_pages'] ?? chatsMap['totalPages'], 1);
      final rawHasMore = chatsMap['has_more'] ?? chatsMap['hasMore'];
      chatsHasMore = rawHasMore is bool
          ? rawHasMore
          : (chatsTotalPages > page);
      final items = chatsMap['items'] ?? chatsMap['data'];
      if (items is List) {
        for (final c in items) {
          if (c is Map<String, dynamic>) {
            chatsList.add(ServerChatModel.fromJson(c));
          } else if (c is Map) {
            chatsList.add(ServerChatModel.fromJson(Map<String, dynamic>.from(c)));
          }
        }
      }
    } else if (chatsMap is List) {
      for (final c in chatsMap) {
        if (c is Map<String, dynamic>) {
          chatsList.add(ServerChatModel.fromJson(c));
        } else if (c is Map) {
          chatsList.add(ServerChatModel.fromJson(Map<String, dynamic>.from(c)));
        }
      }
      chatsTotal = chatsList.length;
    }

    // Parse Messages
    final List<ServerMessageModel> messagesList = [];
    int messagesTotal = 0;
    int messagesTotalPages = 1;
    bool messagesHasMore = false;

    final messagesMap = data['messages'];
    if (messagesMap is Map) {
      messagesTotal = readInt(messagesMap['total'], 0);
      messagesTotalPages = readInt(messagesMap['total_pages'] ?? messagesMap['totalPages'], 1);
      final rawHasMore = messagesMap['has_more'] ?? messagesMap['hasMore'];
      messagesHasMore = rawHasMore is bool
          ? rawHasMore
          : (messagesTotalPages > page);
      final items = messagesMap['items'] ?? messagesMap['data'];
      if (items is List) {
        for (final m in items) {
          if (m is Map<String, dynamic>) {
            messagesList.add(ServerMessageModel.fromJson(m));
          } else if (m is Map) {
            messagesList.add(ServerMessageModel.fromJson(Map<String, dynamic>.from(m)));
          }
        }
      }
    } else if (messagesMap is List) {
      for (final m in messagesMap) {
        if (m is Map<String, dynamic>) {
          messagesList.add(ServerMessageModel.fromJson(m));
        } else if (m is Map) {
          messagesList.add(ServerMessageModel.fromJson(Map<String, dynamic>.from(m)));
        }
      }
      messagesTotal = messagesList.length;
    }

    return ServerDeletedItemsResponse(
      retentionDays: retentionDays,
      page: page,
      limit: limit,
      chats: chatsList,
      chatsTotal: chatsTotal,
      chatsTotalPages: chatsTotalPages,
      chatsHasMore: chatsHasMore,
      messages: messagesList,
      messagesTotal: messagesTotal,
      messagesTotalPages: messagesTotalPages,
      messagesHasMore: messagesHasMore,
    );
  }
}

/// Represents a media attachment item returned in Chat Details API (GET /chats/:chatId)
class ServerChatMediaItemModel {
  final int id;
  final int senderId;
  final String filePath;
  final String url;
  final String fileName;
  final String fileType;
  final String kind;
  final bool isSaved;
  final String createdAt;

  ServerChatMediaItemModel({
    required this.id,
    required this.senderId,
    required this.filePath,
    required this.url,
    required this.fileName,
    required this.fileType,
    required this.kind,
    required this.isSaved,
    required this.createdAt,
  });

  factory ServerChatMediaItemModel.fromJson(Map<String, dynamic> json) {
    return ServerChatMediaItemModel(
      id: (json['id'] is int)
          ? json['id'] as int
          : int.tryParse(json['id']?.toString() ?? '') ?? 0,
      senderId: (json['sender_id'] is int)
          ? json['sender_id'] as int
          : int.tryParse(
                  (json['sender_id'] ?? json['senderId'])?.toString() ?? '',
                ) ??
                0,
      filePath: (json['file_path'] ?? json['filePath'])?.toString() ?? '',
      url: json['url']?.toString() ?? '',
      fileName: (json['file_name'] ?? json['fileName'])?.toString() ?? '',
      fileType: (json['file_type'] ?? json['fileType'])?.toString() ?? '',
      kind: json['kind']?.toString() ?? '',
      isSaved: json['is_saved'] == true || json['isSaved'] == true,
      createdAt: (json['created_at'] ?? json['createdAt'])?.toString() ?? '',
    );
  }
}

/// Media tab counts returned by GET /chats/:id and GET /chats/:id/media
class MediaCountsModel {
  final int media;
  final int documents;
  final int links;
  final int total;

  const MediaCountsModel({
    this.media = 0,
    this.documents = 0,
    this.links = 0,
    this.total = 0,
  });

  factory MediaCountsModel.fromJson(Map<String, dynamic> json) {
    int readInt(dynamic v) =>
        v is int ? v : int.tryParse(v?.toString() ?? '') ?? 0;
    final media = readInt(json['media']);
    final documents = readInt(json['documents'] ?? json['docs']);
    final links = readInt(json['links']);
    final total = json['total'] != null
        ? readInt(json['total'])
        : (media + documents + links);
    return MediaCountsModel(
      media: media,
      documents: documents,
      links: links,
      total: total,
    );
  }
}

class PaginationMeta {
  final int page;
  final int limit;
  final int total;
  final bool hasMore;

  const PaginationMeta({
    this.page = 1,
    this.limit = 30,
    this.total = 0,
    this.hasMore = false,
  });

  factory PaginationMeta.fromJson(Map<String, dynamic> json) {
    int readInt(dynamic v, int fallback) =>
        v is int ? v : int.tryParse(v?.toString() ?? '') ?? fallback;
    final page = readInt(json['page'], 1);
    final limit = readInt(json['limit'], 30);
    final total = readInt(json['total'], 0);
    final rawHasMore = json['has_more'] ?? json['hasMore'];
    final hasMore = rawHasMore is bool
        ? rawHasMore
        : (rawHasMore?.toString() == 'true'
            ? true
            : (rawHasMore?.toString() == 'false'
                ? false
                : (page * limit < total)));
    return PaginationMeta(
      page: page,
      limit: limit,
      total: total,
      hasMore: hasMore,
    );
  }
}

class PaginatedMembersResponse {
  final List<UserModel> members;
  final PaginationMeta pagination;

  const PaginatedMembersResponse({
    required this.members,
    required this.pagination,
  });
}

class GroupJoinPreviewModel {
  final int chatHeadId;
  final String groupName;
  final String? groupAvatar;
  final String? description;
  final int totalMembers;
  final String joinMode; // 'anyone' | 'approval'
  final bool isMember;
  final String myRequestStatus; // 'none' | 'pending' | 'rejected'

  const GroupJoinPreviewModel({
    required this.chatHeadId,
    required this.groupName,
    this.groupAvatar,
    this.description,
    this.totalMembers = 0,
    this.joinMode = 'anyone',
    this.isMember = false,
    this.myRequestStatus = 'none',
  });

  factory GroupJoinPreviewModel.fromJson(Map<String, dynamic> json) {
    final rawId = json['chat_head_id'] ?? json['chatHeadId'] ?? json['id'];
    final rawMembers = json['total_members'] ?? json['totalMembers'];
    return GroupJoinPreviewModel(
      chatHeadId: rawId is int
          ? rawId
          : int.tryParse(rawId?.toString() ?? '') ?? 0,
      groupName:
          (json['group_name'] ?? json['groupName'] ?? json['name'])
              ?.toString() ??
          'Group',
      groupAvatar: () {
        const groupKeys = [
          'group_avatar',
          'groupAvatar',
          'group_image',
          'groupImage',
        ];
        if (groupKeys.any(json.containsKey)) {
          for (final k in groupKeys) {
            if (json.containsKey(k)) {
              final cleaned = cleanAvatarField(json[k]);
              if (cleaned != null) return cleaned;
            }
          }
          return null;
        }
        return cleanAvatarField(json['avatar'] ?? json['icon']);
      }(),
      description: json['description']?.toString(),
      totalMembers: rawMembers is int
          ? rawMembers
          : int.tryParse(rawMembers?.toString() ?? '') ?? 0,
      joinMode:
          (json['join_mode'] ?? json['joinMode'])?.toString() ?? 'anyone',
      isMember:
          json['is_member'] == true ||
          json['is_member'] == 1 ||
          json['isMember'] == true,
      myRequestStatus:
          (json['my_request_status'] ?? json['myRequestStatus'])?.toString() ??
          'none',
    );
  }
}

class GroupJoinResultModel {
  final String status; // 'joined' | 'already_member' | 'pending_approval'
  final ServerChatModel? chat;
  final int? requestId;

  const GroupJoinResultModel({
    required this.status,
    this.chat,
    this.requestId,
  });

  factory GroupJoinResultModel.fromJson(Map<String, dynamic> json) {
    final rawReqId = json['request_id'] ?? json['requestId'];
    final chatJson = json['chat'];
    return GroupJoinResultModel(
      status: json['status']?.toString() ?? '',
      chat: chatJson is Map
          ? ServerChatModel.fromJson(Map<String, dynamic>.from(chatJson))
          : null,
      requestId: rawReqId is int
          ? rawReqId
          : int.tryParse(rawReqId?.toString() ?? ''),
    );
  }
}

class GroupJoinRequestModel {
  final int id;
  final String createdAt;
  final UserModel user;

  const GroupJoinRequestModel({
    required this.id,
    required this.createdAt,
    required this.user,
  });

  factory GroupJoinRequestModel.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'] ?? json['request_id'] ?? json['requestId'];
    final rawUser = json['user'];
    return GroupJoinRequestModel(
      id: rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '') ?? 0,
      createdAt:
          (json['created_at'] ?? json['createdAt'])?.toString() ?? '',
      user: rawUser is Map
          ? UserModel.fromJson(Map<String, dynamic>.from(rawUser))
          : UserModel.fromJson(json),
    );
  }
}

class GroupJoinRequestsPageModel {
  final List<GroupJoinRequestModel> items;
  final PaginationMeta pagination;

  const GroupJoinRequestsPageModel({
    required this.items,
    required this.pagination,
  });
}

class ChatMediaTabItem {
  final int messageId;
  final int senderId;
  final String senderName;
  final String? senderAvatar;
  final String kind; // 'image' | 'video' | 'audio' | 'doc'
  final String url;
  final String fileName;
  final String? fileType;
  final int? fileSize;
  final String createdAt;

  const ChatMediaTabItem({
    required this.messageId,
    required this.senderId,
    required this.senderName,
    this.senderAvatar,
    required this.kind,
    required this.url,
    required this.fileName,
    this.fileType,
    this.fileSize,
    required this.createdAt,
  });

  factory ChatMediaTabItem.fromJson(Map<String, dynamic> json) {
    int readInt(dynamic v, [int fallback = 0]) =>
        v is int ? v : int.tryParse(v?.toString() ?? '') ?? fallback;
    final rawSize = json['file_size'] ?? json['fileSize'];
    return ChatMediaTabItem(
      messageId: readInt(json['message_id'] ?? json['messageId'] ?? json['id']),
      senderId: readInt(json['sender_id'] ?? json['senderId']),
      senderName:
          (json['sender_name'] ?? json['senderName'])?.toString() ?? 'Member',
      senderAvatar:
          (json['sender_avatar'] ?? json['senderAvatar'])?.toString(),
      kind: json['kind']?.toString() ?? 'doc',
      url: (json['url'] ?? json['file_path'] ?? json['filePath'])?.toString() ??
          '',
      fileName:
          (json['file_name'] ?? json['fileName'])?.toString() ?? 'File',
      fileType: (json['file_type'] ?? json['fileType'])?.toString(),
      fileSize: rawSize == null
          ? null
          : (rawSize is int ? rawSize : int.tryParse(rawSize.toString())),
      createdAt:
          (json['created_at'] ?? json['createdAt'])?.toString() ?? '',
    );
  }

  String get fullUrl {
    if (url.startsWith('http://') || url.startsWith('https://')) {
      return url;
    }
    final apiBase = ServerApiService.baseUrl.replaceFirst(RegExp(r'/+$'), '');
    final origin = apiBase.replaceFirst(RegExp(r'/api$'), '');
    final clean = url.replaceFirst(RegExp(r'^/+'), '');
    if (clean.isEmpty) return '';
    if (clean.startsWith('api/')) return '$origin/$clean';
    if (clean.startsWith('files/')) return '$apiBase/$clean';
    return '$apiBase/files/$clean';
  }
}

class ChatLinkTabItem {
  final int messageId;
  final int senderId;
  final String senderName;
  final String url;
  final String? domain;
  final String? title;
  final String createdAt;

  const ChatLinkTabItem({
    required this.messageId,
    required this.senderId,
    required this.senderName,
    required this.url,
    this.domain,
    this.title,
    required this.createdAt,
  });

  factory ChatLinkTabItem.fromJson(Map<String, dynamic> json) {
    int readInt(dynamic v, [int fallback = 0]) =>
        v is int ? v : int.tryParse(v?.toString() ?? '') ?? fallback;
    return ChatLinkTabItem(
      messageId: readInt(json['message_id'] ?? json['messageId'] ?? json['id']),
      senderId: readInt(json['sender_id'] ?? json['senderId']),
      senderName:
          (json['sender_name'] ?? json['senderName'])?.toString() ?? 'Member',
      url: json['url']?.toString() ?? '',
      domain: json['domain']?.toString(),
      title: json['title']?.toString(),
      createdAt:
          (json['created_at'] ?? json['createdAt'])?.toString() ?? '',
    );
  }

  String decryptedUrl(String chatId) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('ENC:v1:')) {
      final dec = stripFwdMarker(
        E2eCryptoService.instance.decryptText(trimmed, 'chat_key_$chatId'),
      ).trim();
      return dec == trimmed ? '' : dec;
    }
    return trimmed;
  }
}

class ChatMediaTabPageModel {
  final String tab; // 'media' | 'documents' | 'links'
  final MediaCountsModel counts;
  final List<ChatMediaTabItem> mediaItems;
  final List<ChatLinkTabItem> linkItems;
  final PaginationMeta pagination;

  const ChatMediaTabPageModel({
    required this.tab,
    required this.counts,
    this.mediaItems = const [],
    this.linkItems = const [],
    required this.pagination,
  });

  factory ChatMediaTabPageModel.fromJson(Map<String, dynamic> json) {
    final tab = json['tab']?.toString() ?? 'media';
    final counts = json['counts'] is Map
        ? MediaCountsModel.fromJson(
            Map<String, dynamic>.from(json['counts'] as Map),
          )
        : const MediaCountsModel();
    final pagination = json['pagination'] is Map
        ? PaginationMeta.fromJson(
            Map<String, dynamic>.from(json['pagination'] as Map),
          )
        : const PaginationMeta();

    final rawItems = json['items'] is List ? json['items'] as List : const [];
    final mediaItems = <ChatMediaTabItem>[];
    final linkItems = <ChatLinkTabItem>[];

    if (tab == 'links') {
      for (final item in rawItems) {
        if (item is Map) {
          linkItems.add(
            ChatLinkTabItem.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    } else {
      for (final item in rawItems) {
        if (item is Map) {
          mediaItems.add(
            ChatMediaTabItem.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    return ChatMediaTabPageModel(
      tab: tab,
      counts: counts,
      mediaItems: mediaItems,
      linkItems: linkItems,
      pagination: pagination,
    );
  }
}

/// Represents a 1-to-1 or group Chat Head on the server.
class ServerChatModel {
  final int id;
  final String? groupName;
  final String? groupAvatar;
  final String? description;
  final bool isGroup;
  final String joinMode;
  final String? myRole;
  final bool isCreator;
  final String? inviteCode;
  final String? inviteUrl;
  final String? inviteWebUrl;
  final int pendingRequestsCount;
  final int adminCount;
  final MediaCountsModel? mediaCounts;
  final List<int> skippedUserIds;
  final String? lastMessageCiphertext;
  final String? lastMessage;
  final String? lastMessageFilePath;
  final String? lastMessageFileName;
  final String? lastMessageFileType;
  final int? lastMessageId;
  final int? lastMessageSenderId;
  final String? lastMessageCreatedAt;
  final String? lastMessageMsgType;
  final bool lastMessageIsDeleted;
  final String? lastMessageCallType;
  final String? lastMessageCallStatus;
  final bool? lastMessageIsRead;
  final bool? lastMessageIsDelivered;
  final String? lastMessageStatus;
  final String? lastOutgoingDeliveredAt;
  final String? lastOutgoingReadAt;
  final bool hasUndeliveredIncoming;
  final int unreadCount;
  final int disappearType;
  final List<UserModel> members;
  final String? updatedAt;
  final String? createdAt;
  final String? deletedAt;
  final int? createdBy;
  final int? totalMembers;
  final int mediaTotal;
  final List<ServerChatMediaItemModel> media;
  final String? backgroundUrl;
  final SharedChatTheme sharedTheme;
  final bool isBlocked;
  final bool isLocked;

  ServerChatModel({
    required this.id,
    this.groupName,
    this.groupAvatar,
    this.description,
    this.isGroup = false,
    this.joinMode = 'anyone',
    this.myRole,
    this.isCreator = false,
    this.inviteCode,
    this.inviteUrl,
    this.inviteWebUrl,
    this.pendingRequestsCount = 0,
    this.adminCount = 0,
    this.mediaCounts,
    this.skippedUserIds = const [],
    this.lastMessageCiphertext,
    this.lastMessage,
    this.lastMessageFilePath,
    this.lastMessageFileName,
    this.lastMessageFileType,
    this.lastMessageId,
    this.lastMessageSenderId,
    this.lastMessageCreatedAt,
    this.lastMessageMsgType,
    this.lastMessageIsDeleted = false,
    this.lastMessageCallType,
    this.lastMessageCallStatus,
    this.lastMessageIsRead,
    this.lastMessageIsDelivered,
    this.lastMessageStatus,
    this.lastOutgoingDeliveredAt,
    this.lastOutgoingReadAt,
    this.hasUndeliveredIncoming = false,
    this.unreadCount = 0,
    this.disappearType = 0,
    required this.members,
    this.updatedAt,
    this.createdAt,
    this.deletedAt,
    this.createdBy,
    this.totalMembers,
    this.mediaTotal = 0,
    this.media = const [],
    this.backgroundUrl,
    this.sharedTheme = SharedChatTheme.empty,
    this.isBlocked = false,
    this.isLocked = false,
  });

  static String? parseBackground(Map<String, dynamic> json) {
    for (final key in const ['background_image', 'backgroundImage', 'background_url', 'backgroundUrl']) {
      final value = json[key];
      final path = value is Map ? value['url'] ?? value['path'] : value;
      if (path is String && path.trim().isNotEmpty && path.trim() != 'null') {
        return path.trim();
      }
    }
    return null;
  }

  factory ServerChatModel.fromJson(Map<String, dynamic> json) {
    List<UserModel> membersList = [];
    final rawMembers =
        json['members'] ??
        json['participants'] ??
        json['users'] ??
        json['members_list'] ??
        json['membersList'];

    if (rawMembers != null && rawMembers is List) {
      membersList = rawMembers
          .map(
            (m) => UserModel.fromJson(
              m is Map<String, dynamic>
                  ? m
                  : (m is Map ? Map<String, dynamic>.from(m) : {}),
            ),
          )
          .toList();
    }

    Map<String, dynamic>? extraUserMap;
    if (json['other_user'] is Map) {
      extraUserMap = Map<String, dynamic>.from(json['other_user'] as Map);
    } else if (json['otherUser'] is Map) {
      extraUserMap = Map<String, dynamic>.from(json['otherUser'] as Map);
    } else if (json['user'] is Map) {
      extraUserMap = Map<String, dynamic>.from(json['user'] as Map);
    } else if (json['peer'] is Map) {
      extraUserMap = Map<String, dynamic>.from(json['peer'] as Map);
    } else if (json['peer_user'] is Map) {
      extraUserMap = Map<String, dynamic>.from(json['peer_user'] as Map);
    } else if (json['partner'] is Map) {
      extraUserMap = Map<String, dynamic>.from(json['partner'] as Map);
    } else if (json['target_user'] is Map) {
      extraUserMap = Map<String, dynamic>.from(json['target_user'] as Map);
    } else if (json['recipient'] is Map) {
      extraUserMap = Map<String, dynamic>.from(json['recipient'] as Map);
    } else if (json['chat_user'] is Map) {
      extraUserMap = Map<String, dynamic>.from(json['chat_user'] as Map);
    }

    if (extraUserMap != null) {
      final extraUser = UserModel.fromJson(extraUserMap);
      if (extraUser.id > 0) {
        final existingIdx = membersList.indexWhere((m) => m.id == extraUser.id);
        if (existingIdx >= 0) {
          final existing = membersList[existingIdx];
          final updatedAvatar =
              (existing.avatar != null && existing.avatar!.isNotEmpty)
              ? existing.avatar
              : extraUser.avatar;
          final updatedName =
              (existing.name.isNotEmpty &&
                  !existing.name.startsWith('User #') &&
                  existing.name != 'User')
              ? existing.name
              : extraUser.name;
          membersList[existingIdx] = UserModel(
            id: existing.id,
            name: updatedName,
            phone: existing.phone ?? extraUser.phone,
            email: existing.email ?? extraUser.email,
            publicKey: existing.publicKey ?? extraUser.publicKey,
            avatar: updatedAvatar,
            role: existing.role ?? extraUser.role,
            isCreator: existing.isCreator || extraUser.isCreator,
            joinedAt: existing.joinedAt ?? extraUser.joinedAt,
            encryptedPrivateKey:
                existing.encryptedPrivateKey ?? extraUser.encryptedPrivateKey,
            keySalt: existing.keySalt ?? extraUser.keySalt,
            keyIv: existing.keyIv ?? extraUser.keyIv,
            isOnline: existing.isOnline || extraUser.isOnline,
            lastSeenAt: existing.lastSeenAt ?? extraUser.lastSeenAt,
          );
        } else {
          membersList.add(extraUser);
        }
      }
    }

    final rawLastMessage =
        json['last_message'] ??
        json['lastMessage'] ??
        json['latest_message'] ??
        json['latestMessage'] ??
        json['last_msg'] ??
        json['lastMsg'];

    Map<String, dynamic> lastMessageJson = {};
    String? rawLastMessageString;
    if (rawLastMessage is Map) {
      lastMessageJson = Map<String, dynamic>.from(rawLastMessage);
    } else if (rawLastMessage is String) {
      final trimmed = rawLastMessage.trim();
      if (trimmed.isNotEmpty && trimmed.toLowerCase() != 'null') {
        if (trimmed.startsWith('{')) {
          try {
            final decoded = jsonDecode(trimmed);
            if (decoded is Map) {
              final map = Map<String, dynamic>.from(decoded);
              final isPureLocation = map.containsKey('latitude') ||
                  map.containsKey('longitude') ||
                  map.containsKey('location_id');
              if (!isPureLocation &&
                  (map.containsKey('message') ||
                      map.containsKey('ciphertext') ||
                      map.containsKey('encrypted_message') ||
                      map.containsKey('text') ||
                      map.containsKey('content') ||
                      map.containsKey('msg_type') ||
                      map.containsKey('file_path') ||
                      map.containsKey('sender_id') ||
                      map.containsKey('chat_head_id'))) {
                lastMessageJson = map;
              } else {
                rawLastMessageString = trimmed;
              }
            } else {
              rawLastMessageString = trimmed;
            }
          } catch (_) {
            rawLastMessageString = trimmed;
          }
        } else {
          rawLastMessageString = trimmed;
        }
      }
    }

    String? cleanOptionalField(dynamic val) {
      if (val == null) return null;
      if (val is Map) {
        final cleaned = cleanMessageContentString(val);
        return cleaned.isEmpty ? null : cleaned;
      }
      final s = val.toString().trim();
      if (s.isEmpty || s.toLowerCase() == 'null') return null;
      final cleaned = cleanMessageContentString(s);
      return cleaned.isEmpty ? null : cleaned;
    }

    String? cleanSimpleField(dynamic val) {
      return cleanAvatarField(val);
    }

    final rawId =
        json['id'] ??
        json['chat_head_id'] ??
        json['chatHeadId'] ??
        json['chat_id'] ??
        json['chatId'];

    final rawUnread =
        json['unread'] ??
        json['unread_count'] ??
        json['unreadCount'] ??
        json['unread_messages_count'] ??
        json['unreadMessagesCount'];

    final unreadVal = rawUnread is int
        ? rawUnread
        : int.tryParse(rawUnread?.toString() ?? '0') ?? 0;

    final rawGroup =
        json['is_group'] ??
        json['isGroup'] ??
        json['is_group_chat'] ??
        json['isGroupChat'];

    final isGroupVal =
        rawGroup == true ||
        rawGroup == 1 ||
        rawGroup == 'true' ||
        rawGroup == '1' ||
        json['type'] == 'group';

    final rawDisappear = json['disappear_type'] ?? json['disappearType'];
    final disappearVal = rawDisappear is int
        ? rawDisappear
        : (int.tryParse(rawDisappear?.toString() ?? '0') ?? 0);

    final rawMedia = json['media'];
    List<ServerChatMediaItemModel> mediaList = [];
    if (rawMedia is List) {
      mediaList = rawMedia
          .map(
            (item) => ServerChatMediaItemModel.fromJson(
              item is Map<String, dynamic>
                  ? item
                  : (item is Map ? Map<String, dynamic>.from(item) : {}),
            ),
          )
          .toList();
    }

    final rawMediaTotal = json['media_total'] ?? json['mediaTotal'];
    final mediaTotalVal = rawMediaTotal is int
        ? rawMediaTotal
        : int.tryParse(rawMediaTotal?.toString() ?? '') ?? mediaList.length;

    final rawBlocked = json['is_blocked'] ?? json['isBlocked'] ?? json['blocked'];
    final isBlockedVal = rawBlocked == true ||
        rawBlocked == 1 ||
        rawBlocked == 'true' ||
        rawBlocked == '1';

    final rawLocked = json['is_locked'] ?? json['isLocked'] ?? json['locked'];
    final isLockedVal = rawLocked == true ||
        rawLocked == 1 ||
        rawLocked == 'true' ||
        rawLocked == '1';

    final rawMediaCounts = json['media_counts'] ?? json['mediaCounts'];
    final MediaCountsModel? parsedMediaCounts = rawMediaCounts is Map
        ? MediaCountsModel.fromJson(Map<String, dynamic>.from(rawMediaCounts))
        : null;

    final rawSkipped = json['skipped_user_ids'] ?? json['skippedUserIds'];
    final skippedIds = <int>[];
    if (rawSkipped is List) {
      for (final item in rawSkipped) {
        final parsed = item is int ? item : int.tryParse(item?.toString() ?? '');
        if (parsed != null && parsed > 0) skippedIds.add(parsed);
      }
    }

    int parseIntField(dynamic val, [int fallback = 0]) =>
        val is int ? val : int.tryParse(val?.toString() ?? '') ?? fallback;

    return ServerChatModel(
      id: rawId is int ? rawId : (int.tryParse(rawId?.toString() ?? '') ?? 0),
      groupName:
          (json['group_name'] ??
                  json['groupName'] ??
                  json['name'] ??
                  json['title'])
              ?.toString(),
      groupAvatar: () {
        const groupKeys = [
          'group_avatar',
          'groupAvatar',
          'group_image',
          'groupImage',
        ];
        if (isGroupVal) {
          if (groupKeys.any(json.containsKey)) {
            for (final k in groupKeys) {
              if (json.containsKey(k)) {
                final cleaned = cleanAvatarField(json[k]);
                if (cleaned != null) return cleaned;
              }
            }
            return null;
          }
          return cleanAvatarField(json['avatar'] ?? json['icon']);
        }
        return cleanAvatarField(
          json['group_avatar'] ??
              json['groupAvatar'] ??
              json['avatar'] ??
              json['icon'],
        );
      }(),
      description: json['description']?.toString(),
      isGroup: isGroupVal,
      joinMode:
          (json['join_mode'] ?? json['joinMode'])?.toString() ?? 'anyone',
      myRole: (json['my_role'] ?? json['myRole'])?.toString(),
      isCreator:
          json['is_creator'] == true ||
          json['is_creator'] == 1 ||
          json['isCreator'] == true,
      inviteCode: (json['invite_code'] ?? json['inviteCode'])?.toString(),
      inviteUrl: (json['invite_url'] ?? json['inviteUrl'])?.toString(),
      inviteWebUrl:
          (json['invite_web_url'] ?? json['inviteWebUrl'])?.toString(),
      pendingRequestsCount: parseIntField(
        json['pending_requests_count'] ?? json['pendingRequestsCount'],
      ),
      adminCount: parseIntField(json['admin_count'] ?? json['adminCount']),
      mediaCounts: parsedMediaCounts,
      skippedUserIds: skippedIds,
      lastMessageCiphertext:
          cleanOptionalField(lastMessageJson['ciphertext']) ??
          cleanOptionalField(lastMessageJson['encrypted_message']) ??
          cleanOptionalField(json['last_message_ciphertext']) ??
          cleanOptionalField(json['lastMessageCiphertext']) ??
          cleanOptionalField(json['ciphertext']),
      lastMessage: () {
        final rawMsgType =
            (lastMessageJson['msg_type'] ??
                    lastMessageJson['msgType'] ??
                    lastMessageJson['type'] ??
                    json['last_message_type'])
                ?.toString();
        if (rawMsgType == 'location' || rawMsgType == 'live_location') {
          final ll =
              lastMessageJson['live_location'] ?? lastMessageJson['location'];
          if (ll is Map) {
            return jsonEncode(Map<String, dynamic>.from(ll));
          }
        }
        return cleanOptionalField(lastMessageJson['message']) ??
            cleanOptionalField(lastMessageJson['text']) ??
            cleanOptionalField(lastMessageJson['content']) ??
            cleanOptionalField(rawLastMessageString);
      }(),
      lastMessageFilePath:
          cleanSimpleField(lastMessageJson['file_path']) ??
          cleanSimpleField(lastMessageJson['filePath']) ??
          cleanSimpleField(lastMessageJson['file_url']) ??
          cleanSimpleField(lastMessageJson['fileUrl']) ??
          cleanSimpleField(json['last_message_file_path']) ??
          cleanSimpleField(json['lastMessageFilePath']),
      lastMessageFileName:
          cleanSimpleField(lastMessageJson['file_name']) ??
          cleanSimpleField(lastMessageJson['fileName']) ??
          cleanSimpleField(lastMessageJson['name']) ??
          cleanSimpleField(json['last_message_file_name']) ??
          cleanSimpleField(json['lastMessageFileName']),
      lastMessageFileType:
          cleanSimpleField(lastMessageJson['file_type']) ??
          cleanSimpleField(lastMessageJson['fileType']) ??
          cleanSimpleField(json['last_message_file_type']) ??
          cleanSimpleField(json['lastMessageFileType']),
      lastMessageId: int.tryParse(lastMessageJson['id']?.toString() ?? ''),
      lastMessageSenderId: int.tryParse(
        (lastMessageJson['sender_id'] ??
                    lastMessageJson['senderId'] ??
                    lastMessageJson['user_id'])
                ?.toString() ??
            '',
      ),
      lastMessageCreatedAt:
          (lastMessageJson['created_at'] ??
                  lastMessageJson['createdAt'] ??
                  json['last_message_created_at'] ??
                  json['lastMessageCreatedAt'])
              ?.toString(),
      lastMessageMsgType:
          (lastMessageJson['msg_type'] ??
                  lastMessageJson['msgType'] ??
                  lastMessageJson['type'] ??
                  json['last_message_type'])
              ?.toString(),
      lastMessageIsDeleted:
          lastMessageJson['is_deleted'] == true ||
          lastMessageJson['is_deleted'] == 1 ||
          lastMessageJson['isDeleted'] == true,
      lastMessageCallType:
          cleanSimpleField(lastMessageJson['call_type'] ?? lastMessageJson['callType']),
      lastMessageCallStatus:
          cleanSimpleField(lastMessageJson['call_status'] ?? lastMessageJson['callStatus']),
      lastMessageIsRead: _parseOptionalBool(
        lastMessageJson['is_read'] ??
            lastMessageJson['isRead'] ??
            lastMessageJson['read'] ??
            json['last_message_is_read'] ??
            json['lastMessageIsRead'],
      ) ??
          ((lastMessageJson['read_at'] ?? lastMessageJson['readAt']) != null &&
                  (lastMessageJson['read_at'] ?? lastMessageJson['readAt'])
                      .toString()
                      .trim()
                      .isNotEmpty &&
                  (lastMessageJson['read_at'] ?? lastMessageJson['readAt'])
                          .toString()
                          .trim() !=
                      'null'
              ? true
              : ((lastMessageJson['status'] ?? json['last_message_status'])
                          ?.toString()
                          .toLowerCase()
                          .trim() ==
                      'read' ||
                  (lastMessageJson['status'] ?? json['last_message_status'])
                          ?.toString()
                          .toLowerCase()
                          .trim() ==
                      'seen'
                  ? true
                  : null)),
      lastMessageIsDelivered: (_parseOptionalBool(
                lastMessageJson['all_delivered'] ??
                    lastMessageJson['allDelivered'] ??
                    json['all_delivered'] ??
                    json['allDelivered'],
              ) ==
              false)
          ? false
          : (_parseOptionalBool(
                lastMessageJson['is_delivered'] ??
                    lastMessageJson['isDelivered'] ??
                    lastMessageJson['delivered'] ??
                    json['last_message_is_delivered'] ??
                    json['lastMessageIsDelivered'],
              ) ??
              ((lastMessageJson['delivered_at'] ??
                          lastMessageJson['deliveredAt']) !=
                      null &&
                      (lastMessageJson['delivered_at'] ??
                              lastMessageJson['deliveredAt'])
                          .toString()
                          .trim()
                          .isNotEmpty &&
                      (lastMessageJson['delivered_at'] ??
                              lastMessageJson['deliveredAt'])
                              .toString()
                              .trim() !=
                          'null'
                  ? true
                  : ((lastMessageJson['status'] ?? json['last_message_status'])
                              ?.toString()
                              .toLowerCase()
                              .trim() ==
                          'delivered'
                      ? true
                      : null))),
      lastMessageStatus:
          (lastMessageJson['status'] ?? json['last_message_status'])
              ?.toString(),
      lastOutgoingDeliveredAt:
          (json['last_outgoing_delivered_at'] ?? json['lastOutgoingDeliveredAt'])
              ?.toString(),
      lastOutgoingReadAt:
          (json['last_outgoing_read_at'] ?? json['lastOutgoingReadAt'])
              ?.toString(),
      hasUndeliveredIncoming: _parseOptionalBool(
            json['has_undelivered_incoming'] ?? json['hasUndeliveredIncoming'],
          ) ??
          false,
      unreadCount: unreadVal,
      disappearType: disappearVal,
      members: membersList,
      updatedAt: (json['updated_at'] ?? json['updatedAt'])?.toString(),
      createdAt: (json['created_at'] ?? json['createdAt'])?.toString(),
      deletedAt: (json['deleted_at'] ?? json['deletedAt'])?.toString(),
      createdBy: json['created_by'] is int
          ? json['created_by'] as int
          : int.tryParse(
              (json['created_by'] ?? json['createdBy'])?.toString() ?? '',
            ),
      totalMembers: json['total_members'] is int
          ? json['total_members'] as int
          : int.tryParse(
              (json['total_members'] ?? json['totalMembers'])?.toString() ?? '',
            ),
      mediaTotal: mediaTotalVal,
      media: mediaList,
      backgroundUrl: parseBackground(json),
      sharedTheme: SharedChatTheme.fromJson(json),
      isBlocked: isBlockedVal,
      isLocked: isLockedVal,
    );
  }

  static bool? _parseOptionalBool(dynamic val) {
    if (val == null) return null;
    if (val is bool) return val;
    if (val is num) return val != 0;
    final s = val.toString().toLowerCase().trim();
    if (s == 'true' || s == '1') return true;
    if (s == 'false' || s == '0') return false;
    return null;
  }
}

/// Represents an encrypted message on the server.
/// Cleans raw message content if it contains an envelope or stringified Map/JSON payload.
String cleanMessageContentString(dynamic val) {
  if (val == null) return '';
  if (val is Map) {
    final inner =
        val['ciphertext'] ??
        val['encrypted_message'] ??
        val['message'] ??
        val['text'] ??
        val['content'];
    if (inner != null && inner.toString().trim().toLowerCase() != 'null') {
      return cleanMessageContentString(inner);
    }
    return '';
  }

  final str = val.toString().trim();
  if (str.isEmpty || str.toLowerCase() == 'null') return '';

  // Try proper JSON decode first if it looks like a JSON object
  if (str.startsWith('{') && str.endsWith('}')) {
    try {
      final decoded = jsonDecode(str);
      if (decoded is Map) {
        final isLocation = decoded.containsKey('latitude') ||
            decoded.containsKey('longitude') ||
            decoded.containsKey('location_id');
        if (!isLocation) {
          final inner =
              decoded['ciphertext'] ??
              decoded['encrypted_message'] ??
              decoded['message'] ??
              decoded['text'] ??
              decoded['content'];
          if (inner != null && inner.toString().trim().toLowerCase() != 'null') {
            return cleanMessageContentString(inner);
          }
        }
      }
    } catch (_) {
      // Fall through to stringified Map regex extraction
    }
  }

  // Check if stringified Map or JSON payload object like "{id: 8431, ..., message: ENC:v1:..."
  if (str.startsWith('{') &&
      (str.contains('message:') ||
       str.contains('"message":') ||
       str.contains('ciphertext:') ||
       str.contains('"ciphertext":') ||
       str.contains('encrypted_message:') ||
       str.contains('"encrypted_message":') ||
       str.contains('chat_head_id:') ||
       str.contains('"chat_head_id":'))) {
    String? stripSurroundingQuotes(String? raw) {
      if (raw == null) return null;
      var s = raw.trim();
      if (s.length >= 2 &&
          ((s.startsWith('"') && s.endsWith('"')) ||
              (s.startsWith("'") && s.endsWith("'")))) {
        s = s.substring(1, s.length - 1).trim();
      }
      return s;
    }

    final regCipher = RegExp(
      r'(?:ciphertext|"ciphertext"|encrypted_message|"encrypted_message")\s*:\s*([^,}]+)',
    );
    final regMsg = RegExp(
      r'(?:message|"message"|text|"text"|content|"content")\s*:\s*([^,}]+)',
    );

    final matchCipher = regCipher.firstMatch(str);
    final matchMsg = regMsg.firstMatch(str);

    final extractedCipher = stripSurroundingQuotes(matchCipher?.group(1));
    final extractedMsg = stripSurroundingQuotes(matchMsg?.group(1));

    if (extractedCipher != null &&
        extractedCipher.isNotEmpty &&
        extractedCipher.toLowerCase() != 'null') {
      return cleanMessageContentString(extractedCipher);
    }
    if (extractedMsg != null &&
        extractedMsg.isNotEmpty &&
        extractedMsg.toLowerCase() != 'null') {
      return cleanMessageContentString(extractedMsg);
    }
  }

  var result = str;
  if (result.contains('\u00A0') || result.contains('\u200B')) {
    result = result
        .replaceAll(RegExp(r'[\u00A0\u2000-\u200A\u3000]'), ' ')
        .replaceAll('\u200B', '');
  }

  return result;
}

class ServerMessageModel {
  final int id;
  final int chatHeadId;
  final int senderId;
  final String ciphertext;
  final String? message;
  final int keyVersion;
  final String? filePath;
  final String? fileType;
  final String? fileName;
  final int? replyToId;
  final String? chatReact;
  final bool isRead;
  final bool isDelivered;
  final String status;
  final String? deliveredAt;
  final String? readAt;
  final String? clientId;
  final bool? allDelivered;
  final bool? allRead;
  final bool isEdited;
  final bool isDeleted;
  final bool isSaved;
  final int disappearType;
  final String? expiresAt;
  final String createdAt;
  final String? updatedAt;
  final String? msgType;
  final int? callId;
  final String? callType;
  final String? callStatus;
  final int? callDuration;
  final String? deletedAt;
  final String? recoverUntil;
  final int? daysLeft;

  ServerMessageModel({
    required this.id,
    required this.chatHeadId,
    required this.senderId,
    required this.ciphertext,
    this.message,
    this.keyVersion = 1,
    this.filePath,
    this.fileType,
    this.fileName,
    this.replyToId,
    this.chatReact,
    this.isRead = false,
    this.isDelivered = false,
    this.status = 'sent',
    this.deliveredAt,
    this.readAt,
    this.clientId,
    this.allDelivered,
    this.allRead,
    this.isEdited = false,
    this.isDeleted = false,
    this.isSaved = false,
    this.disappearType = 0,
    this.expiresAt,
    required this.createdAt,
    this.updatedAt,
    this.msgType,
    this.callId,
    this.callType,
    this.callStatus,
    this.callDuration,
    this.deletedAt,
    this.recoverUntil,
    this.daysLeft,
  });

  static int? _parseReplyToId(Map<String, dynamic> json) {
    final direct = json['reply_to_id'] ?? json['replyToId'];
    if (direct is int) return direct > 0 ? direct : null;
    if (direct != null) {
      final parsed = int.tryParse(direct.toString().trim());
      if (parsed != null && parsed > 0) return parsed;
    }
    final nested = json['reply_to'] ?? json['replyTo'];
    if (nested is int) return nested > 0 ? nested : null;
    if (nested is Map) {
      final idVal = nested['id'] ?? nested['message_id'] ?? nested['messageId'];
      if (idVal is int) return idVal > 0 ? idVal : null;
      if (idVal != null) {
        final parsed = int.tryParse(idVal.toString().trim());
        if (parsed != null && parsed > 0) return parsed;
      }
    } else if (nested != null) {
      final parsed = int.tryParse(nested.toString().trim());
      if (parsed != null && parsed > 0) return parsed;
    }
    return null;
  }

  factory ServerMessageModel.fromJson(Map<String, dynamic> json) {
    // 1. Unwrap API/Socket response envelopes (e.g. { "status": 200, "message": { "id": 8431, ... } })
    Map<String, dynamic> targetJson = json;
    for (int depth = 0; depth < 3; depth++) {
      if (targetJson['id'] != null ||
          targetJson['message_id'] != null ||
          targetJson['messageId'] != null) {
        break;
      }
      if (targetJson['data'] is Map) {
        targetJson = Map<String, dynamic>.from(targetJson['data'] as Map);
      } else if (targetJson['message'] is Map) {
        targetJson = Map<String, dynamic>.from(targetJson['message'] as Map);
      } else {
        break;
      }
    }

    final rawMessage = targetJson['message'] ?? targetJson['text'] ?? targetJson['content'];
    final rawCipher = targetJson['ciphertext'];

    String messageStr = cleanMessageContentString(rawMessage);
    String cipherStr = cleanMessageContentString(rawCipher);

    final rawId = targetJson['id'] ?? targetJson['message_id'] ?? targetJson['messageId'];
    final rawSenderId = targetJson['sender_id'] ?? targetJson['senderId'];
    final rawDisappear = targetJson['disappear_type'] ?? targetJson['disappearType'];
    final disappearVal = rawDisappear is int
        ? rawDisappear
        : (int.tryParse(rawDisappear?.toString() ?? '0') ?? 0);

    final rawStatus = targetJson['status']?.toString().toLowerCase().trim() ??
        targetJson['read_status']?.toString().toLowerCase().trim();

    final explicitRead = targetJson['is_read'] ??
        targetJson['isRead'] ??
        targetJson['read'] ??
        targetJson['is_seen'] ??
        targetJson['isSeen'] ??
        targetJson['seen'];

    final readAtStr = (targetJson['read_at'] ??
            targetJson['readAt'] ??
            targetJson['seen_at'] ??
            targetJson['seenAt'])
        ?.toString()
        .trim();

    bool isReadVal = false;
    if (explicitRead == true ||
        explicitRead == 1 ||
        explicitRead == '1' ||
        explicitRead == 'true') {
      isReadVal = true;
    } else if (explicitRead == false ||
        explicitRead == 0 ||
        explicitRead == '0' ||
        explicitRead == 'false') {
      isReadVal = false;
    } else if (readAtStr != null &&
        readAtStr.isNotEmpty &&
        readAtStr != 'null' &&
        readAtStr != '0' &&
        readAtStr != 'false') {
      isReadVal = DateTime.tryParse(readAtStr) != null;
    } else if (rawStatus == 'read' || rawStatus == 'seen') {
      isReadVal = true;
    }

    final explicitDelivered = targetJson['is_delivered'] ??
        targetJson['isDelivered'] ??
        targetJson['delivered'];

    final deliveredAtStr = (targetJson['delivered_at'] ?? targetJson['deliveredAt'])
        ?.toString()
        .trim();

    final rawAllDelivered =
        targetJson['all_delivered'] ?? targetJson['allDelivered'];
    final bool? allDeliveredVal = ServerChatModel._parseOptionalBool(rawAllDelivered);

    final rawAllRead = targetJson['all_read'] ?? targetJson['allRead'];
    final bool? allReadVal = ServerChatModel._parseOptionalBool(rawAllRead);

    if (allReadVal == false && rawStatus != 'read' && rawStatus != 'seen') {
      isReadVal = false;
    }

    bool isDeliveredVal = isReadVal;
    if (!isDeliveredVal) {
      if (allDeliveredVal == false) {
        // Group chat backend marks chats.delivered_at on first recipient;
        // ignore status: 'delivered' until all_delivered == true.
        isDeliveredVal = false;
      } else if (explicitDelivered == true ||
          explicitDelivered == 1 ||
          explicitDelivered == '1' ||
          explicitDelivered == 'true') {
        isDeliveredVal = true;
      } else if (explicitDelivered == false ||
          explicitDelivered == 0 ||
          explicitDelivered == '0' ||
          explicitDelivered == 'false') {
        isDeliveredVal = false;
      } else if (deliveredAtStr != null &&
          deliveredAtStr.isNotEmpty &&
          deliveredAtStr != 'null' &&
          deliveredAtStr != '0' &&
          deliveredAtStr != 'false') {
        isDeliveredVal = DateTime.tryParse(deliveredAtStr) != null;
      } else if (rawStatus == 'delivered') {
        isDeliveredVal = true;
      }
    }

    final String statusVal = isReadVal
        ? 'read'
        : (isDeliveredVal
            ? 'delivered'
            : (rawStatus != null &&
                    rawStatus.isNotEmpty &&
                    rawStatus != 'null' &&
                    !(allDeliveredVal == false && rawStatus == 'delivered')
                ? rawStatus
                : 'sent'));

    final clientIdStr = (targetJson['client_id'] ?? targetJson['clientId'])
        ?.toString()
        .trim();

    final rawMsgType = (targetJson['msg_type'] ?? targetJson['msgType'])?.toString();
    final rawCallId = targetJson['call_id'] ?? targetJson['callId'];
    final rawCallType = (targetJson['call_type'] ?? targetJson['callType'])?.toString();
    final rawCallStatus = (targetJson['call_status'] ?? targetJson['callStatus'])?.toString();
    final rawCallDuration = targetJson['call_duration'] ?? targetJson['callDuration'];

    final parsedCallId = rawCallId is int
        ? rawCallId
        : int.tryParse(rawCallId?.toString() ?? '');
    final parsedCallDuration = rawCallDuration is int
        ? rawCallDuration
        : int.tryParse(rawCallDuration?.toString() ?? '');

    final String? finalMsgType = rawMsgType ??
        ((parsedCallId != null || rawCallStatus != null) ? 'call' : null);

    final isLoc = finalMsgType == 'location' || finalMsgType == 'live_location';
    final ll = targetJson['live_location'] ?? targetJson['location'];
    final llId = targetJson['live_location_id'] ?? targetJson['location_id'] ?? targetJson['locationId'];

    if (isLoc) {
      if (ll is Map) {
        messageStr = jsonEncode(Map<String, dynamic>.from(ll));
      } else if (llId != null) {
        messageStr = jsonEncode({'location_id': llId});
      }
      if (messageStr.isNotEmpty) {
        cipherStr = messageStr;
      }
    }

    return ServerMessageModel(
      id: rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '') ?? 0,
      chatHeadId: targetJson['chat_head_id'] is int
          ? targetJson['chat_head_id']
          : int.tryParse(
                  (targetJson['chat_head_id'] ??
                              targetJson['chat_id'] ??
                              targetJson['chatHeadId'] ??
                              targetJson['chatId'])
                          ?.toString() ??
                      '0',
                ) ??
                0,
      senderId: rawSenderId is int
          ? rawSenderId
          : int.tryParse(rawSenderId?.toString() ?? '0') ?? 0,
      ciphertext: cipherStr.isNotEmpty ? cipherStr : messageStr,
      message: messageStr,
      keyVersion: targetJson['key_version'] is int
          ? targetJson['key_version']
          : int.tryParse(targetJson['key_version']?.toString() ?? '1') ?? 1,
      filePath: (targetJson['file_path'] ?? targetJson['filePath'])?.toString(),
      fileType: (targetJson['file_type'] ?? targetJson['fileType'])?.toString(),
      fileName: (targetJson['file_name'] ?? targetJson['fileName'])?.toString(),
      replyToId: _parseReplyToId(targetJson),
      chatReact: normalizeChatReaction(targetJson['chat_react']),
      isRead: isReadVal,
      isDelivered: isDeliveredVal,
      status: statusVal,
      deliveredAt: (deliveredAtStr != null &&
              deliveredAtStr.isNotEmpty &&
              deliveredAtStr != 'null')
          ? deliveredAtStr
          : null,
      readAt: (readAtStr != null &&
              readAtStr.isNotEmpty &&
              readAtStr != 'null')
          ? readAtStr
          : null,
      clientId: (clientIdStr != null &&
              clientIdStr.isNotEmpty &&
              clientIdStr != 'null')
          ? clientIdStr
          : null,
      allDelivered: allDeliveredVal,
      allRead: allReadVal,
      isEdited: targetJson['is_edited'] == true || targetJson['is_edited'] == 1,
      isDeleted: targetJson['is_deleted'] == true || targetJson['is_deleted'] == 1,
      isSaved: targetJson['is_saved'] == true || targetJson['is_saved'] == 1,
      disappearType: disappearVal,
      expiresAt: (targetJson['expires_at'] ?? targetJson['expiresAt'])?.toString(),
      createdAt:
          (targetJson['created_at'] ?? targetJson['createdAt'])?.toString() ??
          DateTime.now().toIso8601String(),
      updatedAt: (targetJson['updated_at'] ?? targetJson['updatedAt'])?.toString(),
      msgType: finalMsgType,
      callId: parsedCallId,
      callType: rawCallType,
      callStatus: rawCallStatus,
      callDuration: parsedCallDuration,
      deletedAt: (targetJson['deleted_at'] ?? targetJson['deletedAt'])?.toString(),
      recoverUntil: (targetJson['recover_until'] ?? targetJson['recoverUntil'])?.toString(),
      daysLeft: targetJson['days_left'] is int
          ? targetJson['days_left'] as int
          : int.tryParse(targetJson['days_left']?.toString() ?? ''),
    );
  }

  String _decryptRaw(String secretKey) {
    if (msgType == 'system' ||
        msgType == 'location' ||
        msgType == 'live_location') {
      return message?.isNotEmpty == true ? message! : ciphertext;
    }
    final raw = cleanMessageContentString(
        message?.isNotEmpty == true ? message! : ciphertext);
    final decrypted = E2eCryptoService.instance.decryptText(raw, secretKey);
    return raw.startsWith('ENC:v1:') && decrypted == raw ? '' : decrypted;
  }

  /// True when the sender forwarded this message (marker inside the ciphertext).
  bool forwardedFlag(String secretKey) =>
      msgType == 'system' ? false : hasFwdMarker(_decryptRaw(secretKey));

  /// Persisted media bundle ID encoded inside the ciphertext (zero-backend).
  String? bundleId(String secretKey) =>
      msgType == 'system' ? null : extractBundleMarker(_decryptRaw(secretKey));

  /// Optional encoded media aspect ratio (`width / height`) inside ciphertext.
  double? mediaAspect(String secretKey) =>
      msgType == 'system' ? null : extractMediaAspect(_decryptRaw(secretKey));

  String decryptedContent(String secretKey) => msgType == 'system'
      ? _decryptRaw(secretKey)
      : stripMessageMarkers(_decryptRaw(secretKey));
}

/// Response returned by Auth Login/Register endpoints.
class AuthResponseModel {
  final String token;
  final UserModel user;

  AuthResponseModel({required this.token, required this.user});

  factory AuthResponseModel.fromJson(Map<String, dynamic> json) {
    final data = json['data'] is Map<String, dynamic> ? json['data'] : json;
    return AuthResponseModel(
      token: data['token']?.toString() ?? '',
      user: UserModel.fromJson(
        data['user'] is Map<String, dynamic>
            ? data['user']
            : (data['user'] != null
                  ? Map<String, dynamic>.from(data['user'])
                  : <String, dynamic>{}),
      ),
    );
  }
}

/// Represents an uploaded file or folder item in the Private Vault Storage.
class UploadItemModel {
  final int id;
  final String filePath;
  final String folder;
  final String fileName;
  final String fileType;
  final int fileSize;
  final String createdAt;
  final String url;
  final bool isFolder;
  final int? parentId;

  UploadItemModel({
    required this.id,
    required this.filePath,
    required this.folder,
    required this.fileName,
    required this.fileType,
    required this.fileSize,
    required this.createdAt,
    required this.url,
    this.isFolder = false,
    this.parentId,
  });

  factory UploadItemModel.fromJson(Map<String, dynamic> json) {
    final rawIsFolder = json['is_folder'] ?? json['isFolder'];
    final isFolder = rawIsFolder is bool
        ? rawIsFolder
        : (rawIsFolder?.toString() == 'true' ||
            (json['type'] == 0 &&
                (json['file_name'] != null || json['name'] != null)));
    final rawParentId = json['parent_id'] ?? json['parentId'];
    final parentId = rawParentId is int
        ? rawParentId
        : int.tryParse(rawParentId?.toString() ?? '');

    return UploadItemModel(
      id: json['id'] is int
          ? json['id'] as int
          : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      filePath:
          (json['file_path'] ?? json['filePath'] ?? json['path'])?.toString() ??
          '',
      folder: json['folder']?.toString() ?? '',
      fileName:
          (json['file_name'] ?? json['fileName'] ?? json['name'])?.toString() ??
          'File',
      fileType:
          (json['file_type'] ?? json['fileType'] ?? json['type'])?.toString() ??
          (isFolder ? 'folder' : 'application/octet-stream'),
      fileSize: json['file_size'] is int
          ? json['file_size'] as int
          : json['fileSize'] is int
          ? json['fileSize'] as int
          : json['size'] is int
          ? json['size'] as int
          : int.tryParse(
                  (json['file_size'] ?? json['fileSize'] ?? json['size'])
                          ?.toString() ??
                      '0',
                ) ??
                0,
      createdAt: (json['created_at'] ?? json['createdAt'])?.toString() ?? '',
      url: (json['url'] ?? json['path'] ?? json['file_path'])?.toString() ?? '',
      isFolder: isFolder,
      parentId: parentId,
    );
  }

  /// Construct full absolute media URL
  String get fullUrl {
    if (url.startsWith('http://') || url.startsWith('https://')) {
      return url;
    }
    final apiBase = ServerApiService.baseUrl.replaceFirst(RegExp(r'/+$'), '');
    final origin = apiBase.replaceFirst(RegExp(r'/api$'), '');

    if (url.isNotEmpty && url.contains('/')) {
      if (url.startsWith('/')) {
        return '$origin$url';
      }
      return '$origin/$url';
    }

    final targetPath = filePath.isNotEmpty ? filePath : url;
    if (targetPath.isNotEmpty) {
      final clean = targetPath.replaceFirst(RegExp(r'^/+'), '');
      if (clean.startsWith('api/files/')) {
        return '$origin/$clean';
      }
      if (clean.startsWith('files/')) {
        return '$apiBase/$clean';
      }
      return '$apiBase/files/$clean';
    }

    return '';
  }

  String get formattedSize {
    if (isFolder) return 'Folder';
    if (fileSize <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    var i = (fileSize.toString().length - 1) ~/ 3;
    if (i >= suffixes.length) i = suffixes.length - 1;
    final value = fileSize / (1 << (i * 10));
    return '${value.toStringAsFixed(value < 10 && i > 0 ? 1 : 0)} ${suffixes[i]}';
  }

  String get formattedDate {
    if (createdAt.isEmpty) return '';
    try {
      final dt = DateTime.parse(createdAt).toLocal();
      final months = [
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
      return '${months[dt.month - 1]} ${dt.day}, ${dt.year} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return createdAt;
    }
  }

  bool get isImage {
    if (isFolder) {
      return false;
    }
    final f = folder.toLowerCase();
    if (f == 'image' || f == 'images') {
      return true;
    }
    final lowerType = fileType.toLowerCase();
    if (lowerType.startsWith('image/')) {
      return true;
    }
    final ext = fileName.split('.').last.toLowerCase();
    return [
      'jpg',
      'jpeg',
      'png',
      'gif',
      'webp',
      'heic',
      'bmp',
      'svg',
    ].contains(ext);
  }

  bool get isVideo {
    if (isFolder) {
      return false;
    }
    final f = folder.toLowerCase();
    if (f == 'video' || f == 'videos') {
      return true;
    }
    final lowerType = fileType.toLowerCase();
    if (lowerType.startsWith('video/')) {
      return true;
    }
    final ext = fileName.split('.').last.toLowerCase();
    return [
      'mp4',
      'mov',
      'm4v',
      'avi',
      'mkv',
      'webm',
      '3gp',
      'flv',
    ].contains(ext);
  }

  bool get isAudio {
    if (isFolder) return false;
    final f = folder.toLowerCase();
    if (f == 'audio' ||
        f == 'audios' ||
        f == 'music' ||
        f == 'sound' ||
        f == 'voice') {
      return true;
    }
    final lowerType = fileType.toLowerCase();
    if (lowerType.startsWith('audio/')) return true;
    final ext = fileName.split('.').last.toLowerCase();
    return [
      'mp3',
      'm4a',
      'aac',
      'wav',
      'ogg',
      'flac',
      'opus',
      'amr',
      'wma',
    ].contains(ext);
  }

  bool get isDoc {
    if (isFolder) return false;
    final f = folder.toLowerCase();
    if (f == 'doc' ||
        f == 'document' ||
        f == 'documents' ||
        f == 'file' ||
        f == 'files') {
      return true;
    }
    return !isImage && !isVideo && !isAudio;
  }
}

/// Represents a breadcrumb item in folder hierarchy.
class BreadcrumbItem {
  final int? id;
  final String name;

  const BreadcrumbItem({
    this.id,
    required this.name,
  });

  factory BreadcrumbItem.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    final id = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
    return BreadcrumbItem(
      id: id,
      name: (json['name'] ?? json['file_name'])?.toString() ?? 'Folder',
    );
  }
}

/// Paginated Uploads Response from GET /uploads?folder={folder}&parent_id={parentId}&page={page}&limit={limit}
class UploadsResponseModel {
  final int page;
  final int limit;
  final int total;
  final int? parentId;
  final bool hasMore;
  final List<BreadcrumbItem> breadcrumbs;
  final List<UploadItemModel> items;

  UploadsResponseModel({
    required this.page,
    required this.limit,
    required this.total,
    this.parentId,
    this.hasMore = false,
    this.breadcrumbs = const [],
    required this.items,
  });

  factory UploadsResponseModel.fromJson(
    Map<String, dynamic> json, {
    String? requestedFolder,
  }) {
    final page = json['page'] is int
        ? json['page'] as int
        : int.tryParse(json['page']?.toString() ?? '1') ?? 1;
    final limit = json['limit'] is int
        ? json['limit'] as int
        : int.tryParse(json['limit']?.toString() ?? '20') ?? 20;
    int total = json['total'] is int
        ? json['total'] as int
        : int.tryParse(json['total']?.toString() ?? '0') ?? 0;
    final rawParentId = json['parent_id'] ?? json['parentId'];
    final parentId = rawParentId is int
        ? rawParentId
        : int.tryParse(rawParentId?.toString() ?? '');
    final hasMore = json['has_more'] == true || json['hasMore'] == true;

    List<BreadcrumbItem> breadcrumbs = [];
    if (json['breadcrumb'] is List) {
      breadcrumbs = (json['breadcrumb'] as List)
          .whereType<Map>()
          .map((e) => BreadcrumbItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    List<UploadItemModel> items = [];

    final folders = json['folders'];
    if (folders is Map) {
      final foldersMap = Map<String, dynamic>.from(folders);

      if (requestedFolder != null && requestedFolder.isNotEmpty) {
        final req = requestedFolder.toLowerCase();
        Map<String, dynamic>? targetFolderMap;

        for (final entry in foldersMap.entries) {
          final kLower = entry.key.toString().toLowerCase();
          if (kLower == req ||
              (req == 'doc' &&
                  (kLower == 'document' ||
                      kLower == 'documents' ||
                      kLower == 'files')) ||
              (req == 'image' && kLower == 'images') ||
              (req == 'video' && kLower == 'videos') ||
              (req == 'audio' && (kLower == 'audios' || kLower == 'music'))) {
            if (entry.value is Map) {
              targetFolderMap = Map<String, dynamic>.from(entry.value as Map);
              break;
            }
          }
        }

        if (targetFolderMap != null) {
          if (targetFolderMap['total'] != null) {
            total = targetFolderMap['total'] is int
                ? targetFolderMap['total'] as int
                : int.tryParse(targetFolderMap['total'].toString()) ?? total;
          }
          final rawItems = targetFolderMap['items'];
          if (rawItems is List) {
            items = rawItems
                .whereType<Map>()
                .map(
                  (e) => UploadItemModel.fromJson(Map<String, dynamic>.from(e)),
                )
                .toList();
          }
        }
      } else {
        for (final entry in foldersMap.entries) {
          if (entry.value is Map) {
            final fMap = Map<String, dynamic>.from(entry.value as Map);
            final rawItems = fMap['items'];
            if (rawItems is List) {
              items.addAll(
                rawItems.whereType<Map>().map(
                  (e) => UploadItemModel.fromJson(Map<String, dynamic>.from(e)),
                ),
              );
            }
          }
        }
      }
    } else if (json['items'] is List) {
      final rawItems = json['items'] as List;
      items = rawItems
          .whereType<Map>()
          .map((e) => UploadItemModel.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    if (requestedFolder != null && requestedFolder.isNotEmpty) {
      final req = requestedFolder.toLowerCase();
      items = items.where((item) {
        if (item.isFolder) {
          return true;
        }
        if (req == 'image') {
          return item.isImage;
        }
        if (req == 'video') {
          return item.isVideo;
        }
        if (req == 'audio') {
          return item.isAudio;
        }
        if (req == 'doc' || req == 'document' || req == 'documents') {
          return item.isDoc;
        }
        return true;
      }).toList();
      total = items.length > total ? items.length : total;
    }

    return UploadsResponseModel(
      page: page,
      limit: limit,
      total: total,
      parentId: parentId,
      hasMore: hasMore,
      breadcrumbs: breadcrumbs,
      items: items,
    );
  }
}

/// Paginated Server Messages Response from GET /chats/:chatId/messages?page={page}&limit={limit}
class ServerMessagesPageModel {
  final int page;
  final int limit;
  final int total;
  final int totalPages;
  final List<ServerMessageModel> messages;

  ServerMessagesPageModel({
    required this.page,
    required this.limit,
    required this.total,
    required this.totalPages,
    required this.messages,
  });

  bool get hasMore => page < totalPages;

  factory ServerMessagesPageModel.fromJson(Map<String, dynamic> json) {
    final page = json['page'] is int
        ? json['page'] as int
        : int.tryParse(json['page']?.toString() ?? '1') ?? 1;
    final limit = json['limit'] is int
        ? json['limit'] as int
        : int.tryParse(json['limit']?.toString() ?? '20') ?? 20;
    final total = json['total'] is int
        ? json['total'] as int
        : int.tryParse(json['total']?.toString() ?? '0') ?? 0;
    final totalPages = json['total_pages'] is int
        ? json['total_pages'] as int
        : (json['totalPages'] is int
              ? json['totalPages'] as int
              : int.tryParse(
                      (json['total_pages'] ?? json['totalPages'])?.toString() ??
                          '1',
                    ) ??
                    1);

    List<ServerMessageModel> msgs = [];
    dynamic rawList;
    if (json['data'] is List) {
      rawList = json['data'];
    } else if (json['data'] is Map) {
      final dataMap = json['data'] as Map;
      rawList =
          dataMap['messages'] ??
          dataMap['items'] ??
          dataMap['rows'] ??
          dataMap['results'] ??
          dataMap['data'];
    }
    rawList ??=
        json['messages'] ??
        json['items'] ??
        json['rows'] ??
        json['results'] ??
        json['data'];

    if (rawList is List) {
      msgs = rawList
          .whereType<Map>()
          .map((m) => ServerMessageModel.fromJson(Map<String, dynamic>.from(m)))
          .toList();
    }

    return ServerMessagesPageModel(
      page: page,
      limit: limit,
      total: total,
      totalPages: totalPages,
      messages: msgs,
    );
  }
}

/// Represents a call history record from GET /calls/history
class CallHistoryModel {
  final int id;
  final int callerId;
  final int calleeId;
  final String callType; // 'video' | 'voice'
  final String status; // 'ended' | 'rejected' | 'missed' | 'declined' | 'cancelled' | 'active' | 'busy'
  final String createdAt;
  final String? answeredAt;
  final String? endedAt;
  final int? chatHeadId;
  final String? callerName;
  final String? calleeName;
  final String? callerAvatar;
  final String? calleeAvatar;
  final bool? isOutgoingRaw;
  final int? otherUserIdRaw;

  CallHistoryModel({
    required this.id,
    required this.callerId,
    required this.calleeId,
    required this.callType,
    required this.status,
    required this.createdAt,
    this.answeredAt,
    this.endedAt,
    this.chatHeadId,
    this.callerName,
    this.calleeName,
    this.callerAvatar,
    this.calleeAvatar,
    this.isOutgoingRaw,
    this.otherUserIdRaw,
  });

  factory CallHistoryModel.fromJson(Map<String, dynamic> json) {
    final callerMap = json['caller'] is Map ? json['caller'] as Map : null;
    final calleeMap = json['callee'] is Map ? json['callee'] as Map : null;

    final rawChatHeadId = json['chat_head_id'] ?? json['chatHeadId'];
    final parsedChatHeadId = rawChatHeadId is int
        ? rawChatHeadId
        : int.tryParse(rawChatHeadId?.toString() ?? '');

    final isOutgoingJson = json['is_outgoing'] is bool ? json['is_outgoing'] as bool : null;
    final otherUserIdJson = json['other_user_id'] is int
        ? json['other_user_id'] as int
        : int.tryParse(json['other_user_id']?.toString() ?? '');

    return CallHistoryModel(
      id: json['id'] is int
          ? json['id'] as int
          : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      callerId: json['caller_id'] is int
          ? json['caller_id'] as int
          : int.tryParse(json['caller_id']?.toString() ?? '0') ?? 0,
      calleeId: json['callee_id'] is int
          ? json['callee_id'] as int
          : int.tryParse(json['callee_id']?.toString() ?? '0') ?? 0,
      callType: (json['call_type'] ?? json['callType'] ?? 'voice').toString(),
      status: (json['status'] ?? 'ended').toString(),
      createdAt: (json['created_at'] ?? json['createdAt'] ?? DateTime.now().toIso8601String()).toString(),
      answeredAt: json['answered_at']?.toString() ?? json['answeredAt']?.toString(),
      endedAt: json['ended_at']?.toString() ?? json['endedAt']?.toString(),
      chatHeadId: parsedChatHeadId,
      callerName: callerMap != null
          ? (callerMap['name'] ?? callerMap['username'])?.toString()
          : (json['caller_name'] ?? json['callerName'])?.toString(),
      calleeName: calleeMap != null
          ? (calleeMap['name'] ?? calleeMap['username'])?.toString()
          : (json['callee_name'] ?? json['calleeName'])?.toString(),
      callerAvatar: callerMap != null
          ? callerMap['avatar']?.toString()
          : (json['caller_avatar'] ?? json['callerAvatar'])?.toString(),
      calleeAvatar: calleeMap != null
          ? calleeMap['avatar']?.toString()
          : (json['callee_avatar'] ?? json['calleeAvatar'])?.toString(),
      isOutgoingRaw: isOutgoingJson,
      otherUserIdRaw: otherUserIdJson,
    );
  }

  bool isOutgoing(int? currentUserId) {
    if (isOutgoingRaw != null) return isOutgoingRaw!;
    return callerId == currentUserId;
  }

  int getPeerUserId(int? currentUserId) {
    if (otherUserIdRaw != null && otherUserIdRaw! > 0) return otherUserIdRaw!;
    return isOutgoing(currentUserId) ? calleeId : callerId;
  }

  bool get isMissed {
    final s = status.toLowerCase().trim();
    if (s == 'missed' ||
        s == 'rejected' ||
        s == 'declined' ||
        s == 'cancelled' ||
        s == 'busy' ||
        s == 'no answer') {
      return true;
    }
    if (s == 'ended' && answeredAt == null) {
      return true;
    }
    return false;
  }

  String get formattedDuration {
    if (answeredAt != null && endedAt != null) {
      try {
        final start = DateTime.parse(answeredAt!).toLocal();
        final end = DateTime.parse(endedAt!).toLocal();
        final diff = end.difference(start);
        if (diff.inSeconds <= 0) return '0s';
        if (diff.inSeconds < 60) return '${diff.inSeconds}s';
        final minutes = diff.inMinutes;
        final seconds = diff.inSeconds % 60;
        if (seconds == 0) return '${minutes}m';
        return '${minutes}m ${seconds}s';
      } catch (_) {}
    }
    final s = status.toLowerCase().trim();
    if (s == 'rejected') return 'Rejected';
    if (s == 'missed') return 'Missed';
    if (s == 'declined') return 'Declined';
    if (s == 'cancelled') return 'Cancelled';
    return s.isNotEmpty ? s[0].toUpperCase() + s.substring(1) : 'Ended';
  }

  DateTime get createdDateTime {
    try {
      return DateTime.parse(createdAt).toLocal();
    } catch (_) {
      return DateTime.now();
    }
  }
}

/// Paginated call history response wrapper
class CallHistoryPaginatedResponse {
  final List<CallHistoryModel> items;
  final int page;
  final int limit;
  final int total;
  final int totalPages;
  final bool hasMore;

  CallHistoryPaginatedResponse({
    required this.items,
    required this.page,
    required this.limit,
    required this.total,
    required this.totalPages,
    required this.hasMore,
  });

  factory CallHistoryPaginatedResponse.fromJson(Map<String, dynamic> json) {
    final data = json['data'] is Map<String, dynamic>
        ? json['data'] as Map<String, dynamic>
        : (json['data'] is Map ? Map<String, dynamic>.from(json['data'] as Map) : <String, dynamic>{});

    final itemsRaw = data['items'] is List
        ? data['items'] as List
        : (json['items'] is List ? json['items'] as List : []);

    final items = itemsRaw
        .whereType<Map>()
        .map((e) => CallHistoryModel.fromJson(Map<String, dynamic>.from(e)))
        .toList();

    final page = data['page'] is int
        ? data['page'] as int
        : int.tryParse(data['page']?.toString() ?? '1') ?? 1;

    final limit = data['limit'] is int
        ? data['limit'] as int
        : int.tryParse(data['limit']?.toString() ?? '20') ?? 20;

    final total = data['total'] is int
        ? data['total'] as int
        : int.tryParse(data['total']?.toString() ?? '0') ?? items.length;

    final totalPages = data['total_pages'] is int
        ? data['total_pages'] as int
        : int.tryParse(data['total_pages']?.toString() ?? '1') ?? 1;

    final hasMore = data['has_more'] is bool
        ? data['has_more'] as bool
        : (page < totalPages);

    return CallHistoryPaginatedResponse(
      items: items,
      page: page,
      limit: limit,
      total: total,
      totalPages: totalPages,
      hasMore: hasMore,
    );
  }
}

/// Response model for `GET /users/me/lock-pin/status`.
class LockPinStatusModel {
  final bool supportsTokenOnly;
  final bool needsOnlineVerify;
  bool get canVerifyLocally => !isDefault && !needsOnlineVerify &&
      RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash ?? '') &&
      RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(salt ?? '');

  final String? hash;
  final String? salt;
  final bool isDefault;
  final bool isLockedOut;
  final int failedAttempts;
  final String? lockedUntil;
  final int? retryAfterSeconds;

  const LockPinStatusModel({
    this.supportsTokenOnly = false,
    this.needsOnlineVerify = false,
    this.hash,
    this.salt,
    required this.isDefault,
    this.isLockedOut = false,
    this.failedAttempts = 0,
    this.lockedUntil,
    this.retryAfterSeconds,
  });

  bool get hasCustomPin => !isDefault;

  factory LockPinStatusModel.fromJson(Map<String, dynamic> json) {
    final outer = json['data'] is Map<String, dynamic>
        ? json['data'] as Map<String, dynamic>
        : (json['data'] is Map
            ? Map<String, dynamic>.from(json['data'] as Map)
            : json);

    bool parseBool(dynamic v, {bool fallback = false}) {
      if (v is bool) return v;
      if (v is num) return v != 0;
      if (v is String) {
        final low = v.toLowerCase().trim();
        if (low == 'true' || low == '1') return true;
        if (low == 'false' || low == '0') return false;
      }
      return fallback;
    }

    int parseInt(dynamic v, {int fallback = 0}) {
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '') ?? fallback;
    }

    final data = outer['lock_pin'] is Map
        ? Map<String, dynamic>.from(outer['lock_pin'])
        : outer;
    final rawIsDefault = data['is_default'] ?? data['isDefault'];
    final rawHasCustom = data['is_lock_pin_set'] ?? data['has_custom_pin'] ??
        data['hasCustomPin'] ??
        data['is_set'] ??
        data['isSet'];
    final isDefault = rawIsDefault != null
        ? parseBool(rawIsDefault, fallback: true)
        : (rawHasCustom != null
            ? !parseBool(rawHasCustom, fallback: false)
            : true);

    return LockPinStatusModel(
      supportsTokenOnly: data.containsKey('is_lock_pin_set') || data.containsKey('needs_online_verify') || data.containsKey('lock_pin_salt'),
      needsOnlineVerify: parseBool(data['needs_online_verify']),
      hash: data['lock_pin_hash']?.toString(),
      salt: data['lock_pin_salt']?.toString(),
      isDefault: isDefault,
      isLockedOut: parseBool(data['is_locked_out'] ?? data['isLockedOut']),
      failedAttempts:
          parseInt(data['failed_attempts'] ?? data['failedAttempts']),
      lockedUntil: (data['locked_until'] ?? data['lockedUntil'])?.toString(),
      retryAfterSeconds: data['retry_after_seconds'] != null ||
              data['retryAfterSeconds'] != null
          ? parseInt(data['retry_after_seconds'] ?? data['retryAfterSeconds'])
          : null,
    );
  }
}

