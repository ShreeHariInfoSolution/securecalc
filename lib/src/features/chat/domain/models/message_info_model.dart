import '../services/e2e_crypto_service.dart';
import 'server_models.dart';

/// Represents a recipient's delivery and read receipt for a specific message.
class MessageReceiptModel {
  final UserModel user;
  final DateTime? readAt;
  final DateTime? deliveredAt;

  const MessageReceiptModel({
    required this.user,
    this.readAt,
    this.deliveredAt,
  });

  factory MessageReceiptModel.fromJson(Map<String, dynamic> json) {
    final userRaw = json['user'];
    final userMap = userRaw is Map<String, dynamic>
        ? userRaw
        : (userRaw is Map ? Map<String, dynamic>.from(userRaw) : json);

    return MessageReceiptModel(
      user: UserModel.fromJson(userMap),
      readAt: MessageInfoModel.parseDateTime(
        json['read_at'] ?? json['readAt'],
      ),
      deliveredAt: MessageInfoModel.parseDateTime(
        json['delivered_at'] ?? json['deliveredAt'],
      ),
    );
  }
}

/// Response model for `GET /api/chats/:chatId/messages/:messageId/info`.
class MessageInfoModel {
  final int messageId;
  final String? decryptedMessage;
  final String? filePath;
  final String? fileName;
  final String? fileType;
  final String? msgType;
  final DateTime? createdAt;
  final DateTime? readAt;
  final DateTime? deliveredAt;
  final List<MessageReceiptModel> readBy;
  final List<MessageReceiptModel> deliveredTo;
  final List<UserModel> remaining;

  const MessageInfoModel({
    required this.messageId,
    this.decryptedMessage,
    this.filePath,
    this.fileName,
    this.fileType,
    this.msgType,
    this.createdAt,
    this.readAt,
    this.deliveredAt,
    this.readBy = const [],
    this.deliveredTo = const [],
    this.remaining = const [],
  });

  bool get isRead =>
      readAt != null || readBy.any((receipt) => receipt.readAt != null) || readBy.isNotEmpty;

  bool get isDelivered =>
      isRead ||
      deliveredAt != null ||
      deliveredTo.isNotEmpty ||
      readBy.any((receipt) => receipt.deliveredAt != null);

  DateTime? get effectiveReadAt {
    if (readAt != null) return readAt;
    for (final receipt in readBy) {
      if (receipt.readAt != null) return receipt.readAt;
    }
    return null;
  }

  DateTime? get effectiveDeliveredAt {
    if (deliveredAt != null) return deliveredAt;
    for (final receipt in readBy) {
      if (receipt.deliveredAt != null) return receipt.deliveredAt;
    }
    for (final receipt in deliveredTo) {
      if (receipt.deliveredAt != null) return receipt.deliveredAt;
    }
    return effectiveReadAt;
  }

  static DateTime? parseDateTime(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString().trim();
    if (str.isEmpty || str == 'null' || str == '0' || str == 'false') {
      return null;
    }
    return DateTime.tryParse(str);
  }

  factory MessageInfoModel.fromJson(
    Map<String, dynamic> json, {
    int? chatId,
  }) {
    final dataRaw = json['data'];
    final data = dataRaw is Map<String, dynamic>
        ? dataRaw
        : (dataRaw is Map ? Map<String, dynamic>.from(dataRaw) : json);

    final msgRaw = data['message'];
    final msgMap = msgRaw is Map<String, dynamic>
        ? msgRaw
        : (msgRaw is Map ? Map<String, dynamic>.from(msgRaw) : const <String, dynamic>{});

    final rawId = msgMap['id'] ?? data['message_id'] ?? data['messageId'];
    final messageId = rawId is int
        ? rawId
        : (int.tryParse(rawId?.toString() ?? '') ?? 0);

    final rawCipher = msgMap['message']?.toString();
    String? decrypted;
    if (rawCipher != null && rawCipher.isNotEmpty && rawCipher != 'null') {
      if (chatId != null && chatId > 0) {
        final key = E2eCryptoService.instance.getChatKey(chatId);
        decrypted = E2eCryptoService.instance.decryptText(rawCipher, key);
      } else {
        decrypted = rawCipher;
      }
    }

    final readByList = _parseReceiptList(data['read_by'] ?? data['readBy']);
    final deliveredToList = _parseReceiptList(
      data['delivered_to'] ?? data['deliveredTo'],
    );
    final remainingList = _parseRemainingList(data['remaining']);

    return MessageInfoModel(
      messageId: messageId,
      decryptedMessage: decrypted,
      filePath: (msgMap['file_path'] ?? msgMap['filePath'])?.toString(),
      fileName: (msgMap['file_name'] ?? msgMap['fileName'])?.toString(),
      fileType: (msgMap['file_type'] ?? msgMap['fileType'])?.toString(),
      msgType: (msgMap['msg_type'] ?? msgMap['msgType'])?.toString(),
      createdAt: parseDateTime(msgMap['created_at'] ?? msgMap['createdAt']),
      readAt: parseDateTime(data['read_at'] ?? data['readAt']),
      deliveredAt: parseDateTime(data['delivered_at'] ?? data['deliveredAt']),
      readBy: readByList,
      deliveredTo: deliveredToList,
      remaining: remainingList,
    );
  }

  static List<MessageReceiptModel> _parseReceiptList(dynamic raw) {
    if (raw is! List) return const [];
    final results = <MessageReceiptModel>[];
    for (final item in raw) {
      if (item is Map) {
        results.add(
          MessageReceiptModel.fromJson(Map<String, dynamic>.from(item)),
        );
      }
    }
    return results;
  }

  static List<UserModel> _parseRemainingList(dynamic raw) {
    if (raw is! List) return const [];
    final results = <UserModel>[];
    for (final item in raw) {
      if (item is Map) {
        final map = Map<String, dynamic>.from(item);
        final nestedUser = map['user'];
        if (nestedUser is Map) {
          results.add(UserModel.fromJson(Map<String, dynamic>.from(nestedUser)));
        } else {
          results.add(UserModel.fromJson(map));
        }
      }
    }
    return results;
  }
}
