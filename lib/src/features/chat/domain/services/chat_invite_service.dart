import '../entities/chat_conversation.dart';
import '../models/server_models.dart';
import 'local_chat_storage.dart';
import 'server_api_service.dart';
import 'server_chat_manager.dart';

/// The QR/link/text formats accepted when starting a direct chat or joining a group.
class ChatInvite {
  static String forUser(int userId) =>
      'securecalc://chat?target_id=$userId&v=1';

  static String forGroupCode(String code) =>
      'securecalc://join?code=${Uri.encodeQueryComponent(code)}&v=1';

  static bool _isSupportedUri(Uri uri) {
    if (uri.scheme == 'securecalc') {
      return uri.host == 'chat' || uri.host == 'join';
    }
    if (uri.scheme == 'https' && uri.host == 'realragnardev-dotcom.github.io') {
      return true;
    }
    return false;
  }

  /// Accepts the app link, its HTTPS fallback, or a plain numeric user ID.
  static int? targetUserIdFrom(String value) {
    final input = value.trim();
    if (input.isEmpty) return null;
    final bareId = int.tryParse(input);
    if (bareId != null && bareId > 0) return bareId;

    final uri = Uri.tryParse(input);
    if (uri == null || !_isSupportedUri(uri)) return null;
    final targetId = int.tryParse(uri.queryParameters['target_id'] ?? '');
    return targetId != null && targetId > 0 ? targetId : null;
  }

  /// Extracts a group invite `code` from `securecalc://join?code=...` or
  /// `https://realragnardev-dotcom.github.io/join?code=...` (or `/deep/?code=...`).
  static String? groupInviteCodeFrom(String value) {
    final input = value.trim();
    if (input.isEmpty) return null;
    final uri = Uri.tryParse(input);
    if (uri == null || !_isSupportedUri(uri)) return null;
    if (uri.scheme == 'securecalc' && uri.host != 'join') return null;
    final code = uri.queryParameters['code']?.trim();
    return (code != null && code.isNotEmpty) ? code : null;
  }

  /// Detects legacy `group_id=` links that lack an invite `code=`.
  static bool isOutdatedGroupInvite(String value) {
    final input = value.trim();
    if (input.isEmpty) return false;
    final uri = Uri.tryParse(input);
    if (uri == null || !_isSupportedUri(uri)) return false;
    final hasCode = (uri.queryParameters['code']?.trim() ?? '').isNotEmpty;
    final hasGroupId =
        (uri.queryParameters['group_id']?.trim() ?? '').isNotEmpty;
    return !hasCode && hasGroupId;
  }
}

/// Creates a direct server chat and returns the canonical local conversation.
/// All entry points (search, QR scan, pasted code, and app link) should use it.
class DirectChatStarter {
  DirectChatStarter._();
  static final instance = DirectChatStarter._();

  Future<ChatConversation> start(int targetUserId) async {
    final currentUserId = ServerApiService.instance.currentUserId;
    if (currentUserId == null || ServerApiService.instance.authToken == null) {
      throw StateError('Please unlock the vault before starting a chat.');
    }
    if (targetUserId == currentUserId) {
      throw ArgumentError('You cannot start a chat with your own profile.');
    }

    final UserModel? targetUser = await ServerApiService.instance.getUser(
      targetUserId,
    );
    final serverChat = await ServerApiService.instance.createDirectChat(
      targetUserId,
    );
    if (serverChat.id <= 0) {
      throw StateError('The server did not return a valid chat ID.');
    }

    final chats = await ServerChatManager.instance.syncChats();
    for (final chat in chats) {
      if (chat.id == serverChat.id.toString()) return chat;
    }

    // The list endpoint can lag just after creation. Keep the new thread usable.
    final displayName = targetUser?.name ?? serverChat.groupName ?? 'Contact';
    final avatar = targetUser?.avatar ?? serverChat.groupAvatar ?? '';
    await LocalChatStorage.instance.createOrGetConversation(
      deviceId: serverChat.id.toString(),
      displayName: displayName,
      avatarUrl: avatar,
      peerUserId: targetUserId,
    );
    final cached = await LocalChatStorage.instance.loadConversations();
    return cached.firstWhere(
      (chat) => chat.id == serverChat.id.toString(),
      orElse: () => ChatConversation(
        id: serverChat.id.toString(),
        name: displayName,
        avatarUrl: avatar,
        lastMessage: 'Tap to start thread',
        lastMessageTime: 'Just now',
        peerUserId: targetUserId,
        messages: const [],
      ),
    );
  }
}
