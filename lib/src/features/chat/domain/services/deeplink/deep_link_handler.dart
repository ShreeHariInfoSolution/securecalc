import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';

import '../../../../../core/ui/vault_page_route.dart';
import '../../../../../core/utils/app_toast.dart';
import '../../../presentation/pages/chat_detail_page.dart';
import '../../../presentation/widgets/group_invite_preview_sheet.dart';
import '../call_service.dart';
import '../chat_invite_service.dart';

class DeepLinkHandler {
  DeepLinkHandler._();
  static final instance = DeepLinkHandler._();

  final _appLinks = AppLinks();
  StreamSubscription<Uri>? _linkSubscription;

  Uri? _pendingUri;
  bool _isVaultReady = false;
  BuildContext? _vaultContext;

  /// Call this early in main.dart to ensure we don't miss warm-start intents
  void startListening() {
    _handleInitialLink();

    _linkSubscription?.cancel();
    _linkSubscription = _appLinks.uriLinkStream.listen((uri) {
      if (_isVaultReady && _vaultContext != null && _vaultContext!.mounted) {
        _processLink(_vaultContext!, uri);
      } else {
        _pendingUri = uri; // queue it until vault is ready
      }
    });
  }

  Future<void> _handleInitialLink() async {
    try {
      final initialLink = await _appLinks.getInitialLink();
      if (initialLink != null) {
        if (_isVaultReady && _vaultContext != null && _vaultContext!.mounted) {
          _processLink(_vaultContext!, initialLink);
        } else {
          _pendingUri = initialLink;
        }
      }
    } catch (e) {
      debugPrint('[DeepLink] Failed to get initial link: $e');
    }
  }

  /// Call this when the vault is fully unlocked and authenticated.
  void init(BuildContext context) {
    _isVaultReady = true;
    _vaultContext = context;

    if (_pendingUri != null) {
      _processLink(context, _pendingUri!);
      _pendingUri = null;
    }
  }

  void dispose() {
    _isVaultReady = false;
    _vaultContext = null;
  }

  Future<void> _processLink(BuildContext context, Uri uri) async {
    if (uri.scheme == 'securecalc' && uri.host == 'hangup') {
      await CallService.instance.hangUp();
      return;
    }

    final raw = uri.toString();

    if (ChatInvite.isOutdatedGroupInvite(raw)) {
      AppToast.show(
        'This link is outdated. Ask the admin for a new QR.',
        isError: true,
      );
      return;
    }

    final groupCode = ChatInvite.groupInviteCodeFrom(raw);
    if (groupCode != null) {
      if (context.mounted) {
        await _openGroupPreview(context, groupCode);
      }
      return;
    }

    final targetId = ChatInvite.targetUserIdFrom(raw);
    if (targetId != null && context.mounted) {
      await _joinDirectChat(context, targetId);
    }
  }

  Future<void> _joinDirectChat(BuildContext context, int targetId) async {
    try {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );

      final conversation = await DirectChatStarter.instance.start(targetId);

      if (!context.mounted) return;
      Navigator.pop(context); // close loader

      Navigator.of(context).push(
        VaultPageRoute(
          builder: (_) => ChatDetailPage(conversation: conversation),
        ),
      );
    } catch (e) {
      if (context.mounted) Navigator.pop(context); // close loader
      debugPrint('[DeepLink] Direct Chat Error: $e');
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    }
  }

  Future<void> _openGroupPreview(BuildContext context, String code) async {
    final conv = await GroupInvitePreviewSheet.show(context, code: code);
    if (conv != null && context.mounted) {
      Navigator.of(context).push(
        VaultPageRoute(
          builder: (_) => ChatDetailPage(conversation: conv),
        ),
      );
    }
  }
}
