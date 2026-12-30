import 'package:flutter/foundation.dart';

import '../../../../core/network/network_exceptions.dart';
import '../../domain/entities/chat_conversation.dart';
import '../../domain/entities/chat_message.dart';
import '../../domain/models/message_info_model.dart';
import '../../domain/models/server_models.dart';
import '../../domain/services/server_api_service.dart';

enum MessageInfoStatus { initial, loading, loaded, error }

typedef MessageInfoFetcher = Future<MessageInfoModel> Function({
  required int chatId,
  required int messageId,
});

/// State controller for [MessageInfoPage].
/// Fetches live delivery/read receipt details from
/// `GET /api/chats/:chatId/messages/:messageId/info` while preserving instant
/// local message fallback while loading or when offline.
class MessageInfoController extends ChangeNotifier {
  MessageInfoController({
    required this.message,
    required this.conversation,
    MessageInfoFetcher? fetcher,
  }) : _fetcher = fetcher ??
            (({required int chatId, required int messageId}) =>
                ServerApiService.instance.getMessageInfo(
                  chatId: chatId,
                  messageId: messageId,
                ));

  final ChatMessage message;
  final ChatConversation conversation;
  final MessageInfoFetcher _fetcher;

  MessageInfoStatus _status = MessageInfoStatus.initial;
  MessageInfoModel? _info;
  String? _errorMessage;
  bool _disposed = false;

  MessageInfoStatus get status => _status;
  MessageInfoModel? get info => _info;
  String? get errorMessage => _errorMessage;
  bool get isLoading => _status == MessageInfoStatus.loading;
  bool get hasLoadedFromServer => _info != null;

  int? get chatId => int.tryParse(conversation.id);
  int? get messageId => int.tryParse(message.id);
  bool get canFetchFromServer => chatId != null && messageId != null;

  bool get isRead => _info?.isRead ?? message.isRead;

  bool get isDelivered =>
      _info?.isDelivered ?? (message.isDelivered || message.isRead);

  DateTime? get createdAt =>
      (_info?.createdAt ?? message.timestamp).toLocal();

  DateTime? get readAt {
    final serverRead = _info?.effectiveReadAt;
    if (serverRead != null) return serverRead.toLocal();
    if (_info != null && !_info!.isRead) return null;
    if (message.isRead) {
      return (message.updatedAt ?? message.timestamp).toLocal();
    }
    return null;
  }

  DateTime? get deliveredAt {
    final serverDelivered = _info?.effectiveDeliveredAt;
    if (serverDelivered != null) return serverDelivered.toLocal();
    if (_info != null && !_info!.isDelivered) return null;
    if (message.isDelivered || message.isRead) {
      return (message.deliveredAt ?? message.timestamp).toLocal();
    }
    return null;
  }

  List<MessageReceiptModel> get readBy => _info?.readBy ?? const [];
  List<MessageReceiptModel> get deliveredTo => _info?.deliveredTo ?? const [];
  List<UserModel> get remaining => _info?.remaining ?? const [];

  /// Detailed per-recipient sections (`Read by`, `Delivered to`, `Remaining`)
  /// are only relevant in group chats. In 1-on-1 chats, the summary `Read` and
  /// `Delivered` card already conveys receipt timestamps without redundantly
  /// listing the peer.
  bool get showDetailedReceipts => conversation.isGroup;

  static String _userKey(UserModel user) =>
      user.id > 0 ? 'id:${user.id}' : 'name:${user.name.trim().toLowerCase()}';

  /// Combined, deduplicated delivery receipts for group message info.
  /// Many backends move a recipient from `delivered_to` into `read_by` once
  /// they read the message; combining `deliveredTo` and `readBy` ensures
  /// `Delivered to` accurately lists everyone who received the message along
  /// with both delivery and read timestamps.
  List<MessageReceiptModel> get groupDeliveredReceipts {
    if (!conversation.isGroup) return const [];
    final byUser = <String, MessageReceiptModel>{};

    for (final receipt in deliveredTo) {
      final key = _userKey(receipt.user);
      byUser[key] = receipt;
    }

    for (final receipt in readBy) {
      final key = _userKey(receipt.user);
      final existing = byUser[key];
      if (existing == null) {
        byUser[key] = MessageReceiptModel(
          user: receipt.user,
          deliveredAt: receipt.deliveredAt ?? receipt.readAt,
          readAt: receipt.readAt,
        );
      } else {
        byUser[key] = MessageReceiptModel(
          user: existing.user.name.isNotEmpty ? existing.user : receipt.user,
          deliveredAt:
              existing.deliveredAt ?? receipt.deliveredAt ?? receipt.readAt,
          readAt: existing.readAt ?? receipt.readAt,
        );
      }
    }

    return byUser.values.toList(growable: false);
  }

  /// Total known group recipients across read, delivered, and remaining lists.
  int get groupTotalRecipients {
    if (!conversation.isGroup) return 0;
    final keys = <String>{
      for (final r in groupDeliveredReceipts) _userKey(r.user),
      for (final u in remaining) _userKey(u),
    };
    return keys.length;
  }

  String get displayContent {
    final local = message.content;
    if (local.trim().isNotEmpty) return local;
    final remote = _info?.decryptedMessage;
    if (remote != null && remote.trim().isNotEmpty) return remote;
    return local;
  }

  Future<void> load() async {
    final cid = chatId;
    final mid = messageId;
    if (cid == null || mid == null) {
      _status = MessageInfoStatus.loaded;
      _errorMessage = null;
      _safeNotify();
      return;
    }

    _status = MessageInfoStatus.loading;
    _errorMessage = null;
    _safeNotify();

    try {
      final result = await _fetcher(chatId: cid, messageId: mid);
      if (_disposed) return;
      _info = result;
      _status = MessageInfoStatus.loaded;
      _errorMessage = null;
      _safeNotify();
    } on ApiException catch (e) {
      if (_disposed) return;
      _status = MessageInfoStatus.error;
      _errorMessage = e.message;
      _safeNotify();
    } on NetworkException catch (e) {
      if (_disposed) return;
      _status = MessageInfoStatus.error;
      _errorMessage = e.message;
      _safeNotify();
    } catch (_) {
      if (_disposed) return;
      _status = MessageInfoStatus.error;
      _errorMessage = 'Unable to load message info.';
      _safeNotify();
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
