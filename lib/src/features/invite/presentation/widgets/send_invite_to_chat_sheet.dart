import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/ios_avatar.dart';
import '../../../chat/domain/entities/chat_conversation.dart';
import '../../../chat/domain/services/bot_assistant_service.dart';
import '../../../chat/domain/services/local_chat_storage.dart';

/// Bottom sheet allowing the user to pick one or more in-app chats
/// and send the rendered SecureCalc promo features image + invite link directly.
class SendInviteToChatSheet extends StatefulWidget {
  const SendInviteToChatSheet({super.key});

  @override
  State<SendInviteToChatSheet> createState() => _SendInviteToChatSheetState();
}

class _SendInviteToChatSheetState extends State<SendInviteToChatSheet> {
  final Set<String> _selectedIds = {};
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final isWide = media.size.width >= 600;
    final sheetBg = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);
    final cardBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final bottomInset = media.viewInsets.bottom;

    final bottomPadding = isWide
        ? (bottomInset > 0 ? bottomInset : media.padding.bottom) + 16
        : bottomInset;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isWide ? 16 : 0,
        0,
        isWide ? 16 : 0,
        bottomPadding,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.78),
        child: Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: isWide
                ? BorderRadius.circular(24)
                : const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            bottom: !isWide,
            child: ValueListenableBuilder<List<ChatConversation>>(
              valueListenable: LocalChatStorage.instance.conversationsNotifier,
              builder: (context, conversations, _) {
                final eligible = conversations.where((c) {
                  if (c.id == BotAssistantService.botId || c.isBlocked) {
                    return false;
                  }
                  if (int.tryParse(c.id) == null) return false;
                  if (_query.trim().isEmpty) return true;
                  return c.name
                      .toLowerCase()
                      .contains(_query.trim().toLowerCase());
                }).toList();

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 10),
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white24 : Colors.black12,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Send Invite in Chat',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.primaryText(isDark),
                                  ),
                                ),
                                Text(
                                  'Shares the features image & download link',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.secondaryText(isDark),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_selectedIds.isNotEmpty)
                            FilledButton(
                              onPressed: () {
                                HapticFeedback.mediumImpact();
                                final targets = conversations
                                    .where((c) => _selectedIds.contains(c.id))
                                    .toList();
                                Navigator.of(context).pop(targets);
                              },
                              style: FilledButton.styleFrom(
                                backgroundColor: AppTheme.primaryColor,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 8,
                                ),
                              ),
                              child: Text('Send (${_selectedIds.length})'),
                            )
                          else
                            IconButton(
                              onPressed: () => Navigator.of(context).pop(),
                              icon: Icon(
                                CupertinoIcons.xmark,
                                size: 19,
                                color: AppTheme.secondaryText(isDark),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                      child: TextField(
                        onChanged: (v) => setState(() => _query = v),
                        style: TextStyle(color: AppTheme.primaryText(isDark)),
                        decoration: InputDecoration(
                          hintText: 'Search chats...',
                          prefixIcon: Icon(
                            CupertinoIcons.search,
                            size: 18,
                            color: AppTheme.secondaryText(isDark),
                          ),
                          filled: true,
                          fillColor: cardBg,
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    Flexible(
                      child: eligible.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.all(32),
                              child: Text(
                                'No active chats available to share with',
                                style: TextStyle(
                                  color: AppTheme.secondaryText(isDark),
                                ),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              physics: const BouncingScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                              itemCount: eligible.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 6),
                              itemBuilder: (context, index) {
                                final conv = eligible[index];
                                final isSelected =
                                    _selectedIds.contains(conv.id);
                                return Material(
                                  color: cardBg,
                                  borderRadius: BorderRadius.circular(14),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      setState(() {
                                        if (isSelected) {
                                          _selectedIds.remove(conv.id);
                                        } else {
                                          _selectedIds.add(conv.id);
                                        }
                                      });
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                      child: Row(
                                        children: [
                                          IosAvatar(
                                            name: conv.name,
                                            imagePath: conv.avatarUrl,
                                            size: 42,
                                            isOnline: conv.isOnline,
                                            showOnline: !conv.isGroup,
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Text(
                                              conv.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 15.5,
                                                fontWeight: FontWeight.w600,
                                                color: AppTheme.primaryText(
                                                    isDark),
                                              ),
                                            ),
                                          ),
                                          Icon(
                                            isSelected
                                                ? CupertinoIcons
                                                    .check_mark_circled_solid
                                                : CupertinoIcons.circle,
                                            color: isSelected
                                                ? AppTheme.primaryColor
                                                : AppTheme.secondaryText(
                                                    isDark),
                                            size: 22,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
