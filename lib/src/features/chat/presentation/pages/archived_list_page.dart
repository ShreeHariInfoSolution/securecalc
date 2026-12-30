import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:securecalc/src/core/theme/app_theme.dart';
import 'package:securecalc/src/core/widgets/vault_edge_panel_wrapper.dart';

import '../../domain/entities/chat_conversation.dart';
import '../../domain/services/local_chat_storage.dart';
import '../widgets/chat_peek_preview_dialog.dart';
import '../widgets/conversation_tile.dart';
import '../widgets/swipe_to_archive_tile.dart';
import 'chat_detail_page.dart';

class ArchivedListPage extends StatefulWidget {
  final bool isDuressMode;

  const ArchivedListPage({super.key, this.isDuressMode = false});

  @override
  State<ArchivedListPage> createState() => _ArchivedListPageState();
}

class _ArchivedListPageState extends State<ArchivedListPage> {
  String? _activeSwipedChatId;

  void _showPeekPreview(
    BuildContext context,
    ChatConversation conv,
    Rect origin,
  ) {
    showGeneralDialog(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (dialogContext, _, _) {
        return ChatPeekPreviewDialog(
          conversation: conv,
          originRect: origin,
          hostContext: context,
          isDuressMode: widget.isDuressMode,
          onOpenChat: () {
            Navigator.of(dialogContext).pop();
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => VaultEdgePanelWrapper(
                  isDuressMode: widget.isDuressMode,
                  child: ChatDetailPage(conversation: conv),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _unarchiveWithUndo(ChatConversation conv) {
    unawaited(LocalChatStorage.instance.setConversationArchived(conv.id, false));
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          backgroundColor:
              isDark ? const Color(0xFF2C2C2E) : const Color(0xFF1C1C1E),
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          content: Text(
            '${conv.name} unarchived',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w500,
            ),
          ),
          action: SnackBarAction(
            label: 'Undo',
            textColor: const Color(0xFF38BDF8),
            onPressed: () {
              unawaited(
                LocalChatStorage.instance.setConversationArchived(conv.id, true),
              );
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canvasColor = AppTheme.chatCanvas(isDark);

    return Scaffold(
      backgroundColor: canvasColor,
      appBar: AppBar(
        backgroundColor: AppTheme.glassSurface(isDark),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            CupertinoIcons.chevron_left,
            color: AppTheme.primaryColor,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Archived Chats',
          style: TextStyle(
            color: AppTheme.primaryText(isDark),
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        centerTitle: true,
      ),
      body: ValueListenableBuilder<List<ChatConversation>>(
        valueListenable: LocalChatStorage.instance.conversationsNotifier,
        builder: (context, rawConversations, _) {
          final archived = widget.isDuressMode
              ? <ChatConversation>[]
              : rawConversations.where((c) => c.isArchived).toList();

          if (archived.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    CupertinoIcons.archivebox,
                    size: 54,
                    color: AppTheme.secondaryText(isDark),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'No Archived Chats',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.secondaryText(isDark),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Swipe left on any chat to archive or unarchive.',
                    style: TextStyle(
                      fontSize: 14,
                      color: AppTheme.secondaryText(isDark),
                    ),
                  ),
                ],
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: archived.length,
            itemBuilder: (context, index) {
              final conv = archived[index];
              return SwipeToArchiveTile.unarchive(
                key: ValueKey('swipe_unarchive_${conv.id}'),
                id: conv.id,
                activeSwipedId: _activeSwipedChatId,
                rowBackgroundColor: canvasColor,
                onSwipeStarted: () {
                  if (_activeSwipedChatId != conv.id) {
                    setState(() => _activeSwipedChatId = conv.id);
                  }
                },
                onClose: () {
                  if (_activeSwipedChatId == conv.id && mounted) {
                    setState(() => _activeSwipedChatId = null);
                  }
                },
                onUnarchive: () => _unarchiveWithUndo(conv),
                child: Builder(
                  builder: (tileCtx) => GestureDetector(
                    onLongPress: () {
                      final box = tileCtx.findRenderObject() as RenderBox?;
                      final rect = box != null
                          ? (box.localToGlobal(Offset.zero) & box.size)
                          : Rect.zero;
                      HapticFeedback.mediumImpact();
                      _showPeekPreview(context, conv, rect);
                    },
                    child: ConversationTile(
                      conversation: conv,
                      isTyping: conv.isTyping,
                      showDivider: index < archived.length - 1,
                      onTap: () {
                        if (_activeSwipedChatId != null) {
                          setState(() => _activeSwipedChatId = null);
                        }
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (context) => VaultEdgePanelWrapper(
                              isDuressMode: widget.isDuressMode,
                              child: ChatDetailPage(conversation: conv),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
