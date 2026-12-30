import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/config/app_preferences.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/ui/vault_page_route.dart';
import '../../../../core/utils/app_toast.dart';
import '../../domain/entities/chat_conversation.dart';
import '../../domain/services/server_api_service.dart';
import '../../../../core/config/shared_chat_theme.dart';
import '../../../../core/network/network_exceptions.dart';
import '../widgets/chat_theme/chat_theme_android_view.dart';
import '../widgets/chat_theme/chat_theme_ios_view.dart';
import '../widgets/chat_theme/chat_theme_models.dart';
import '../widgets/chat_theme/chat_theme_preview.dart';
import '../widgets/chat_wallpaper_widget.dart';

class ChatWallpaperPage extends StatefulWidget {
  final ChatConversation? conversation;
  final ChatThemeTab initialTab;
  final bool? isIosOverride;

  const ChatWallpaperPage({
    super.key,
    this.conversation,
    this.initialTab = ChatThemeTab.themes,
    this.isIosOverride,
  });

  static Future<void> open(
    BuildContext context, {
    ChatConversation? conversation,
    ChatThemeTab initialTab = ChatThemeTab.themes,
  }) {
    return Navigator.of(context).push(
      VaultPageRoute<void>(
        builder: (context) => ChatWallpaperPage(
          conversation: conversation,
          initialTab: initialTab,
        ),
      ),
    );
  }

  static Future<void> openDefault(
    BuildContext context, {
    ChatThemeTab initialTab = ChatThemeTab.themes,
  }) {
    return open(context, conversation: null, initialTab: initialTab);
  }

  @override
  State<ChatWallpaperPage> createState() => _ChatWallpaperPageState();
}

class _ChatWallpaperPageState extends State<ChatWallpaperPage> {
  final TransformationController _transformationController =
      TransformationController();

  String? get _chatId => widget.conversation?.id;

  late ChatThemeTab _activeTab;
  late String _selectedType;
  String? _customPath;
  String? _currentServerBg;
  late double _dimValue;
  late Color _selectedBubbleColor;
  bool _resetBubbleColorToDefault = false;
  bool _colorEdited = false;
  bool _removeSharedImage = false;
  bool _presetEdited = false;
  bool _dimEdited = false;
  bool _denied = false;
  int? get _serverId => int.tryParse(_chatId ?? '');
  late final SharedChatThemes _session;
  bool get _canEdit => !_denied && (widget.conversation?.canEditTheme ?? true);

  File? _newUploadFile;
  bool _isSaving = false;
  bool _showChatOverlay = true;
  bool _isPanelCollapsed = false;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _session = SharedChatThemes.active;
    _currentServerBg = AppPreferences.chatBackground(
      _chatId,
      widget.conversation?.backgroundUrl,
    );
    if (_serverId != null) _session.listen(_chatId!).addListener(_themeChanged);

    _selectedType = AppPreferences.getWallpaperType(chatId: _chatId);
    if (_currentServerBg != null && _currentServerBg!.isNotEmpty) {
      _selectedType = 'custom';
    }
    _customPath = AppPreferences.getWallpaperPath(chatId: _chatId);
    _dimValue = AppPreferences.getWallpaperDim(chatId: _chatId);
    _selectedBubbleColor = AppPreferences.getChatBubbleColor(chatId: _chatId);
  }

  void _themeChanged() {
    if (!mounted || _isSaving) return;
    setState(() {
      if (!_colorEdited) {
        _selectedBubbleColor = AppPreferences.getChatBubbleColor(
          chatId: _chatId,
        );
      }
      if (_newUploadFile == null && !_removeSharedImage && !_presetEdited) {
        _currentServerBg = AppPreferences.chatBackground(
          _chatId,
          widget.conversation?.backgroundUrl,
        );
        _selectedType = _currentServerBg == null
            ? AppPreferences.getWallpaperType(chatId: _chatId)
            : 'custom';
      }
    });
  }

  @override
  void dispose() {
    if (_serverId != null) {
      _session.listen(_chatId!).removeListener(_themeChanged);
    }
    _transformationController.dispose();
    super.dispose();
  }

  bool get _isIos =>
      widget.isIosOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> _pickImageFromGallery() async {
    AppPreferences.isPickerActive = true;
    try {
      String? path;
      if (_isIos) {
        final files = await FilePicker.pickFiles(type: FileType.image);
        if (files.isNotEmpty) {
          path = files.first.path;
        }
      } else {
        final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
        path = picked?.path;
      }
      if (path != null && path.isNotEmpty) {
        if (!mounted) return;
        setState(() {
          _newUploadFile = File(path!);
          _removeSharedImage = false;
          _presetEdited = false;
          _selectedType = 'custom';
        });
        HapticFeedback.lightImpact();
      }
    } catch (e) {
      debugPrint('[WALLPAPER PICK ERROR] $e');
    } finally {
      AppPreferences.isPickerActive = false;
    }
  }

  void _handlePresetSelected(ChatThemePreset preset) {
    setState(() {
      _selectedType = preset.id;
      _presetEdited = true;
      _removeSharedImage = _currentServerBg != null || _removeSharedImage;
      _newUploadFile = null;
      _dimValue = preset.recommendedDim;
    });
  }

  Future<void> _handleReset() async {
    if (_serverId != null) {
      final choice = await showModalBottomSheet<String>(
        context: context,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text('Reset for everyone in this chat'),
                subtitle: Text(
                  'Each person will see their personal defaults after you save.',
                ),
              ),
              for (final entry in const {
                'image': 'Reset wallpaper',
                'color': 'Reset bubble color',
                'both': 'Reset both',
              }.entries)
                ListTile(
                  title: Text(entry.value),
                  onTap: () => Navigator.pop(context, entry.key),
                ),
            ],
          ),
        ),
      );
      if (!mounted || choice == null) return;
      setState(() {
        if (choice != 'color') {
          _removeSharedImage = true;
          _newUploadFile = null;
          _presetEdited = false;
          _currentServerBg = null;
          _selectedType = AppPreferences.getWallpaperType(chatId: _chatId);
          _dimValue = AppPreferences.getWallpaperDim(chatId: _chatId);
          _dimEdited = false;
        }
        if (choice != 'image') {
          _colorEdited = true;
          _resetBubbleColorToDefault = true;
          _selectedBubbleColor = AppPreferences.personalBubbleColor(
            chatId: _chatId,
          );
        }
      });
      return;
    }
    HapticFeedback.lightImpact();
    final fallbackBubble = (_chatId != null && _chatId!.isNotEmpty)
        ? AppPreferences.getChatBubbleColor()
        : const Color(0xFF007AFF);
    setState(() {
      _selectedType = 'default';
      _newUploadFile = null;
      _customPath = null;
      _dimValue = 0.0;
      _selectedBubbleColor = fallbackBubble;
      _resetBubbleColorToDefault = true;
    });
  }

  Future<void> _saveTheme() async {
    if (_isSaving || !_canEdit) return;
    final cid = _serverId;
    final chatId = _chatId;
    final sharedChange =
        _newUploadFile != null || _removeSharedImage || _colorEdited;
    if (cid != null && !sharedChange && !_presetEdited && !_dimEdited) {
      AppToast.show('Choose a wallpaper or bubble color first.');
      return;
    }
    setState(() => _isSaving = true);
    HapticFeedback.mediumImpact();
    try {
      if (cid != null) {
        if (_session != SharedChatThemes.active) {
          throw ApiException(
            statusCode: 401,
            message: 'The active account changed.',
          );
        }
        if (_resetBubbleColorToDefault) {
          await AppPreferences.clearChatBubbleColor(chatId: chatId);
        } else if (_colorEdited) {
          await AppPreferences.setChatBubbleColor(
            _selectedBubbleColor,
            chatId: chatId,
          );
        }

        if (sharedChange) {
          final rgb = (_selectedBubbleColor.toARGB32() & 0xffffff)
              .toRadixString(16)
              .padLeft(6, '0')
              .toUpperCase();
          try {
            await ServerApiService.instance.updateChatTheme(
              cid,
              image: _newUploadFile,
              removeBackground: _removeSharedImage,
              bubbleColor: _colorEdited && !_resetBubbleColorToDefault
                  ? '#$rgb'
                  : null,
              resetBubbleColor: _resetBubbleColorToDefault,
            );
          } on ApiException catch (e) {
            debugPrint('[ChatWallpaperPage] Shared theme sync exception: ${e.statusCode} ${e.message}');
            // Show toast if permission denied or non-409 error
            if (e.statusCode != 409 && mounted) {
              AppToast.show(e.message, isError: true);
            }
          }
        }
        // Never overwrite personal fallbacks with the shared image or color.
        if (_presetEdited) {
          await AppPreferences.setChatWallpaper(
            type: _selectedType,
            dim: _dimValue,
            chatId: chatId,
          );
        } else if (_dimEdited) {
          await AppPreferences.setWallpaperDim(chatId!, _dimValue);
        }
      } else {
        await AppPreferences.setChatWallpaper(
          type: _selectedType,
          customPath: _newUploadFile?.path ?? _customPath,
          dim: _dimValue,
          chatId: chatId,
        );
        if (_resetBubbleColorToDefault) {
          await AppPreferences.clearChatBubbleColor(chatId: chatId);
        } else {
          await AppPreferences.setChatBubbleColor(
            _selectedBubbleColor,
            chatId: chatId,
          );
        }
      }
      if (mounted) {
        AppToast.show('Chat theme updated!');
        Navigator.of(context).pop();
      }
    } on ApiException catch (e) {
      debugPrint('[ChatWallpaperPage] ApiException: statusCode=${e.statusCode}, message=${e.message}');
      if (!mounted) return;
      if (e.statusCode == 403) setState(() => _denied = true);
      AppToast.show(e.message, isError: true);
    } catch (e, st) {
      debugPrint('[ChatWallpaperPage] Unexpected error: $e\n$st');
      if (mounted) {
        AppToast.show('Could not update the theme. Try again.', isError: true);
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Widget _buildWallpaperBackground(bool isDark) {
    Widget backgroundContent;

    if (_selectedType == 'custom') {
      if (_newUploadFile != null) {
        backgroundContent = Image.file(
          _newUploadFile!,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
        );
      } else if (_currentServerBg == null &&
          _customPath != null &&
          File(_customPath!).existsSync()) {
        backgroundContent = Image.file(
          File(_customPath!),
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
        );
      } else if (_currentServerBg != null && _currentServerBg!.isNotEmpty) {
        backgroundContent = ChatWallpaperWidget(
          chatId: _chatId,
          isDark: isDark,
          backgroundUrl: _currentServerBg,
          dimOverride: 0,
        );
      } else {
        backgroundContent = ChatWallpaperWidget.buildPresetWallpaper(
          'default',
          isDark,
        );
      }
    } else {
      backgroundContent = ChatWallpaperWidget.buildPresetWallpaper(
        _selectedType,
        isDark,
      );
    }

    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        setState(() => _isPanelCollapsed = !_isPanelCollapsed);
      },
      child: InteractiveViewer(
        transformationController: _transformationController,
        minScale: 1.0,
        maxScale: 4.0,
        clipBehavior: Clip.none,
        child: Stack(
          fit: StackFit.expand,
          children: [
            backgroundContent,
            if (_dimValue > 0.0)
              Container(color: Colors.black.withValues(alpha: _dimValue)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isIos = _isIos;
    if (!_canEdit) {
      return Scaffold(
        appBar: AppBar(title: const Text('Chat theme')),
        body: const Center(
          child: Text('Theme editing is unavailable for this chat.'),
        ),
      );
    }
    final subtitle = _serverId == null
        ? widget.conversation?.name ?? 'Default for all chats'
        : _presetEdited && _removeSharedImage
        ? 'Personal preset · Removes shared wallpaper'
        : _presetEdited
        ? 'Personal preset · Shared bubble color'
        : 'Photos and colors are shared in this chat';
    final mq = MediaQuery.of(context);
    final topClearance = mq.padding.top + 60.0;
    final bottomClearance = _isPanelCollapsed
        ? mq.padding.bottom + 68.0
        : (mq.size.height * 0.45).clamp(245.0, 325.0);

    return Scaffold(
      backgroundColor: AppTheme.chatCanvas(isDark),
      body: Stack(
        children: [
          // 1. Live Zoomable Wallpaper Canvas
          Positioned.fill(child: _buildWallpaperBackground(isDark)),

          // 2. Live Chat Preview with real BubbleSurface + Bubble Color
          if (_showChatOverlay)
            Positioned.fill(
              child: ChatThemeLivePreview(
                chatName: widget.conversation?.name ?? 'Vault Chat',
                avatarPath: widget.conversation?.avatarUrl,
                bubbleColor: _selectedBubbleColor,
                wallpaperType: _selectedType,
                isDark: isDark,
                isIos: isIos,
                topClearance: topClearance,
                bottomClearance: bottomClearance,
              ),
            ),

          // 3. Separated Platform Top Navigation Chrome
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: isIos
                ? ChatThemeIosTopBar(
                    subtitle: subtitle,
                    showChatOverlay: _showChatOverlay,
                    isDark: isDark,
                    onBack: () => Navigator.of(context).pop(),
                    onTogglePreview: () {
                      setState(() => _showChatOverlay = !_showChatOverlay);
                    },
                  )
                : ChatThemeAndroidTopBar(
                    subtitle: subtitle,
                    showChatOverlay: _showChatOverlay,
                    isDark: isDark,
                    onBack: () => Navigator.of(context).pop(),
                    onTogglePreview: () {
                      HapticFeedback.lightImpact();
                      setState(() => _showChatOverlay = !_showChatOverlay);
                    },
                  ),
          ),

          // 4. Separated Platform Bottom Control Dock
          AnimatedPositioned(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            left: 0,
            right: 0,
            bottom: _isPanelCollapsed ? -480 : 0,
            child: isIos
                ? ChatThemeIosBottomPanel(
                    activeTab: _activeTab,
                    selectedWallpaperType: _selectedType,
                    dimValue: _dimValue,
                    selectedBubbleColor: _selectedBubbleColor,
                    isDark: isDark,
                    isSaving: _isSaving,
                    onTabChanged: (tab) => setState(() => _activeTab = tab),
                    onPresetSelected: _handlePresetSelected,
                    onPickGallery: _pickImageFromGallery,
                    onDimChanged: (val) => setState(() {
                      _dimValue = val;
                      _dimEdited = true;
                    }),
                    onBubbleColorChanged: (color) {
                      setState(() {
                        _selectedBubbleColor = color;
                        _resetBubbleColorToDefault = false;
                        _colorEdited = true;
                      });
                    },
                    onMatchRecommendedColor: () {
                      final preset = ChatThemeCatalog.findPreset(_selectedType);
                      if (preset != null) {
                        setState(() {
                          _selectedBubbleColor = preset.recommendedBubbleColor;
                          _resetBubbleColorToDefault = false;
                          _colorEdited = true;
                        });
                      }
                    },
                    onReset: _handleReset,
                    onSave: _saveTheme,
                    onCollapse: () => setState(() => _isPanelCollapsed = true),
                  )
                : ChatThemeAndroidBottomPanel(
                    activeTab: _activeTab,
                    selectedWallpaperType: _selectedType,
                    dimValue: _dimValue,
                    selectedBubbleColor: _selectedBubbleColor,
                    isDark: isDark,
                    isSaving: _isSaving,
                    onTabChanged: (tab) => setState(() => _activeTab = tab),
                    onPresetSelected: _handlePresetSelected,
                    onPickGallery: _pickImageFromGallery,
                    onDimChanged: (val) => setState(() {
                      _dimValue = val;
                      _dimEdited = true;
                    }),
                    onBubbleColorChanged: (color) {
                      setState(() {
                        _selectedBubbleColor = color;
                        _resetBubbleColorToDefault = false;
                        _colorEdited = true;
                      });
                    },
                    onMatchRecommendedColor: () {
                      final preset = ChatThemeCatalog.findPreset(_selectedType);
                      if (preset != null) {
                        setState(() {
                          _selectedBubbleColor = preset.recommendedBubbleColor;
                          _resetBubbleColorToDefault = false;
                          _colorEdited = true;
                        });
                      }
                    },
                    onReset: _handleReset,
                    onSave: _saveTheme,
                    onCollapse: () => setState(() => _isPanelCollapsed = true),
                  ),
          ),

          // 5. Separated Floating Expand Pill
          if (_isPanelCollapsed)
            Positioned(
              bottom: mq.padding.bottom + 16,
              left: 0,
              right: 0,
              child: Center(
                child: isIos
                    ? ChatThemeIosCollapsedPill(
                        onExpand: () =>
                            setState(() => _isPanelCollapsed = false),
                      )
                    : ChatThemeAndroidCollapsedPill(
                        accentColor: _selectedBubbleColor,
                        onExpand: () =>
                            setState(() => _isPanelCollapsed = false),
                      ),
              ),
            ),
        ],
      ),
    );
  }
}
