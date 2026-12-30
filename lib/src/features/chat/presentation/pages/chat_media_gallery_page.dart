import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/network/network_exceptions.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../domain/entities/chat_message.dart';
import '../../domain/models/server_models.dart';
import '../../domain/services/attachment_cache_service.dart';
import '../../domain/services/chat_media_downloader.dart';
import '../../domain/services/server_api_service.dart';
import '../widgets/app_video_player.dart';
import '../widgets/photo_gallery_viewer.dart';

class ChatMediaGalleryPage extends StatefulWidget {
  final int chatId;
  final String title;
  final int initialTab;
  final MediaCountsModel? initialCounts;

  const ChatMediaGalleryPage({
    super.key,
    required this.chatId,
    required this.title,
    this.initialTab = 0,
    this.initialCounts,
  });

  @override
  State<ChatMediaGalleryPage> createState() => _ChatMediaGalleryPageState();
}

class _ChatMediaGalleryPageState extends State<ChatMediaGalleryPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  late MediaCountsModel _counts;

  // Media tab state
  List<ChatMediaTabItem> _mediaItems = [];
  bool _loadingMedia = true;
  bool _loadingMoreMedia = false;
  bool _hasMoreMedia = false;
  int _mediaPage = 1;
  String? _mediaError;

  // Documents tab state
  List<ChatMediaTabItem> _docItems = [];
  bool _loadingDocs = true;
  bool _loadingMoreDocs = false;
  bool _hasMoreDocs = false;
  int _docsPage = 1;
  String? _docsError;
  final Set<int> _openingDocIds = <int>{};

  // Links tab state
  List<ChatLinkTabItem> _linkItems = [];
  bool _loadingLinks = true;
  bool _loadingMoreLinks = false;
  bool _hasMoreLinks = false;
  int _linksPage = 1;
  String? _linksError;

  final ScrollController _mediaScroll = ScrollController();
  final ScrollController _docsScroll = ScrollController();
  final ScrollController _linksScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _counts = widget.initialCounts ?? const MediaCountsModel();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
    _mediaScroll.addListener(() => _onScroll('media', _mediaScroll));
    _docsScroll.addListener(() => _onScroll('documents', _docsScroll));
    _linksScroll.addListener(() => _onScroll('links', _linksScroll));

    unawaited(_loadTab('media', reset: true));
    unawaited(_loadTab('documents', reset: true));
    unawaited(_loadTab('links', reset: true));
  }

  @override
  void dispose() {
    _tabController.dispose();
    _mediaScroll.dispose();
    _docsScroll.dispose();
    _linksScroll.dispose();
    super.dispose();
  }

  void _onScroll(String tab, ScrollController controller) {
    if (!controller.hasClients) return;
    if (controller.position.pixels >=
        controller.position.maxScrollExtent - 200) {
      if (tab == 'media' &&
          !_loadingMedia &&
          !_loadingMoreMedia &&
          _hasMoreMedia) {
        _loadTab('media', reset: false);
      } else if (tab == 'documents' &&
          !_loadingDocs &&
          !_loadingMoreDocs &&
          _hasMoreDocs) {
        _loadTab('documents', reset: false);
      } else if (tab == 'links' &&
          !_loadingLinks &&
          !_loadingMoreLinks &&
          _hasMoreLinks) {
        _loadTab('links', reset: false);
      }
    }
  }

  Future<void> _loadTab(String tab, {required bool reset}) async {
    final nextPage = reset
        ? 1
        : switch (tab) {
            'media' => _mediaPage + 1,
            'documents' => _docsPage + 1,
            _ => _linksPage + 1,
          };

    if (mounted) {
      setState(() {
        if (tab == 'media') {
          if (reset) {
            _loadingMedia = true;
            _mediaError = null;
          } else {
            _loadingMoreMedia = true;
          }
        } else if (tab == 'documents') {
          if (reset) {
            _loadingDocs = true;
            _docsError = null;
          } else {
            _loadingMoreDocs = true;
          }
        } else {
          if (reset) {
            _loadingLinks = true;
            _linksError = null;
          } else {
            _loadingMoreLinks = true;
          }
        }
      });
    }

    try {
      final res = await ServerApiService.instance.getChatMediaTab(
        widget.chatId,
        tab: tab,
        page: nextPage,
        limit: 30,
      );
      if (!mounted) return;
      setState(() {
        _counts = res.counts;
        if (tab == 'media') {
          final filtered = res.mediaItems
              .where(
                (item) => !ChatMediaDownloader.isGif(
                  type: item.fileType,
                  name: item.fileName,
                  url: item.url,
                ),
              )
              .toList();
          if (reset) {
            _mediaItems = filtered;
          } else {
            final seen = _mediaItems.map((e) => e.messageId).toSet();
            _mediaItems = [
              ..._mediaItems,
              ...filtered.where((e) => !seen.contains(e.messageId)),
            ];
          }
          _mediaPage = res.pagination.page;
          _hasMoreMedia = res.pagination.hasMore;
          _loadingMedia = false;
          _loadingMoreMedia = false;
        } else if (tab == 'documents') {
          if (reset) {
            _docItems = res.mediaItems;
          } else {
            final seen = _docItems.map((e) => e.messageId).toSet();
            _docItems = [
              ..._docItems,
              ...res.mediaItems.where((e) => !seen.contains(e.messageId)),
            ];
          }
          _docsPage = res.pagination.page;
          _hasMoreDocs = res.pagination.hasMore;
          _loadingDocs = false;
          _loadingMoreDocs = false;
        } else {
          if (reset) {
            _linkItems = res.linkItems;
          } else {
            final seen = _linkItems
                .map((e) => '${e.messageId}|${e.url}')
                .toSet();
            _linkItems = [
              ..._linkItems,
              ...res.linkItems.where(
                (e) => !seen.contains('${e.messageId}|${e.url}'),
              ),
            ];
          }
          _linksPage = res.pagination.page;
          _hasMoreLinks = res.pagination.hasMore;
          _loadingLinks = false;
          _loadingMoreLinks = false;
        }
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (tab == 'media') {
          _loadingMedia = false;
          _loadingMoreMedia = false;
          if (reset) _mediaError = e.message;
        } else if (tab == 'documents') {
          _loadingDocs = false;
          _loadingMoreDocs = false;
          if (reset) _docsError = e.message;
        } else {
          _loadingLinks = false;
          _loadingMoreLinks = false;
          if (reset) _linksError = e.message;
        }
      });
    } catch (e) {
      if (!mounted) return;
      final msg = AppToast.userFriendlyMessage(e);
      setState(() {
        if (tab == 'media') {
          _loadingMedia = false;
          _loadingMoreMedia = false;
          if (reset) _mediaError = msg;
        } else if (tab == 'documents') {
          _loadingDocs = false;
          _loadingMoreDocs = false;
          if (reset) _docsError = msg;
        } else {
          _loadingLinks = false;
          _loadingMoreLinks = false;
          if (reset) _linksError = msg;
        }
      });
    }
  }

  void _jumpToMessage(int messageId) {
    if (messageId <= 0) return;
    HapticFeedback.selectionClick();
    Navigator.of(context).pop(messageId.toString());
  }

  Future<void> _previewMediaItem(ChatMediaTabItem selected) async {
    final isVideo = selected.kind == 'video' ||
        ChatMediaDownloader.kindOf(
              type: selected.fileType,
              name: selected.fileName,
              url: selected.url,
            ) ==
            MediaKind.video;
    if (isVideo) {
      if (_openingDocIds.contains(selected.messageId)) return;
      setState(() => _openingDocIds.add(selected.messageId));
      try {
        final localPath = await ChatMediaDownloader.instance.fetch(
          mediaUrl: selected.url,
          chatId: widget.chatId.toString(),
          fileName: selected.fileName,
          kind: MediaKind.video,
        );
        if (!mounted) return;
        AppVideoPlayerModal.open(
          context,
          mediaUrl: localPath,
          title: selected.fileName,
        );
      } catch (e) {
        AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
      } finally {
        if (mounted) {
          setState(() => _openingDocIds.remove(selected.messageId));
        }
      }
      return;
    }

    final imageItems = _mediaItems.where((x) {
      if (ChatMediaDownloader.isGif(
        type: x.fileType,
        name: x.fileName,
        url: x.url,
      )) {
        return false;
      }
      return x.kind == 'image' ||
          ChatMediaDownloader.kindOf(
                type: x.fileType,
                name: x.fileName,
                url: x.url,
              ) ==
              MediaKind.image;
    }).toList();
    final currentUserId = ServerApiService.instance.currentUserId;
    final photos = imageItems.map((item) {
      return ChatMessage(
        id: item.messageId.toString(),
        senderId: item.senderId == currentUserId
            ? 'user'
            : item.senderId.toString(),
        content: '',
        timestamp:
            DateTime.tryParse(item.createdAt)?.toLocal() ?? DateTime.now(),
        type: item.fileType ?? 'image/jpeg',
        mediaUrl: item.fullUrl,
        fileName: item.fileName,
      );
    }).toList();
    final idx = imageItems.indexWhere((x) => x.messageId == selected.messageId);
    if (photos.isNotEmpty) {
      PhotoGalleryViewer.open(
        context,
        photos: photos,
        initialIndex: idx >= 0 ? idx : 0,
      );
    }
  }

  Future<void> _openDocument(ChatMediaTabItem item) async {
    if (_openingDocIds.contains(item.messageId)) return;
    setState(() => _openingDocIds.add(item.messageId));
    try {
      final path = await ChatMediaDownloader.instance.fetch(
        mediaUrl: item.url,
        chatId: widget.chatId.toString(),
        fileName: item.fileName,
        kind: MediaKind.other,
      );
      await OpenFilex.open(path);
    } catch (e) {
      AppToast.show(AppToast.userFriendlyMessage(e), isError: true);
    } finally {
      if (mounted) {
        setState(() => _openingDocIds.remove(item.messageId));
      }
    }
  }

  Future<void> _launchUrl(String rawUrl) async {
    var clean = rawUrl.trim();
    if (clean.isEmpty) return;
    if (!clean.startsWith('http://') && !clean.startsWith('https://')) {
      clean = 'https://$clean';
    }
    try {
      await launchUrl(Uri.parse(clean), mode: LaunchMode.externalApplication);
    } catch (e) {
      AppToast.show('Could not open link.', isError: true);
    }
  }

  String _formatDate(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  String _formatBytes(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkBackground : AppTheme.lightBackground;
    final surface = isDark ? AppTheme.darkSurface : Colors.white;

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0.5,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back),
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          children: [
            Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTheme.primaryText(isDark),
              ),
            ),
            const SizedBox(height: 1),
            Text(
              '${_counts.media} Media • ${_counts.documents} Docs • ${_counts.links} Links',
              style: const TextStyle(
                fontSize: 11,
                color: AppTheme.subtitleGrey,
              ),
            ),
          ],
        ),
        centerTitle: true,
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppTheme.primaryColor,
          unselectedLabelColor: AppTheme.subtitleGrey,
          indicatorColor: AppTheme.primaryColor,
          indicatorWeight: 3,
          tabs: [
            Tab(text: 'Media (${_counts.media})'),
            Tab(text: 'Docs (${_counts.documents})'),
            Tab(text: 'Links (${_counts.links})'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildMediaTab(isDark),
          _buildDocsTab(isDark, surface),
          _buildLinksTab(isDark, surface),
        ],
      ),
    );
  }

  Widget _buildMediaTab(bool isDark) {
    if (_loadingMedia) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (_mediaError != null && _mediaItems.isEmpty) {
      return _buildErrorState(_mediaError!, () => _loadTab('media', reset: true));
    }
    if (_mediaItems.isEmpty) {
      return _buildEmptyState(
        'No photos or videos shared yet.',
        CupertinoIcons.photo_on_rectangle,
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadTab('media', reset: true),
      child: CustomScrollView(
        controller: _mediaScroll,
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.all(8),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 4,
                mainAxisSpacing: 4,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final item = _mediaItems[index];
                  final isVideo = item.kind == 'video' ||
                      ChatMediaDownloader.kindOf(
                            type: item.fileType,
                            name: item.fileName,
                            url: item.url,
                          ) ==
                          MediaKind.video;

                  return GestureDetector(
                    onTap: () => _jumpToMessage(item.messageId),
                    onLongPress: () => _previewMediaItem(item),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          EncryptedChatMediaThumbnail(
                            chatId: widget.chatId.toString(),
                            mediaUrl: item.url,
                            fileName: item.fileName,
                            fileType: item.fileType,
                            isVideo: isVideo,
                          ),
                          if (isVideo)
                            Container(
                              color: Colors.black26,
                              child: const Center(
                                child: CircleAvatar(
                                  radius: 18,
                                  backgroundColor: Colors.black54,
                                  child: Icon(
                                    Icons.play_arrow_rounded,
                                    color: Colors.white,
                                    size: 22,
                                  ),
                                ),
                              ),
                            ),
                          Positioned(
                            top: 5,
                            right: 5,
                            child: GestureDetector(
                              onTap: () => _previewMediaItem(item),
                              child: Container(
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  isVideo
                                      ? CupertinoIcons.play_fill
                                      : CupertinoIcons.fullscreen,
                                  size: 12,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
                childCount: _mediaItems.length,
              ),
            ),
          ),
          if (_loadingMoreMedia)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CupertinoActivityIndicator()),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDocsTab(bool isDark, Color surface) {
    if (_loadingDocs) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (_docsError != null && _docItems.isEmpty) {
      return _buildErrorState(
        _docsError!,
        () => _loadTab('documents', reset: true),
      );
    }
    if (_docItems.isEmpty) {
      return _buildEmptyState(
        'No documents or audio shared yet.',
        CupertinoIcons.doc_text,
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadTab('documents', reset: true),
      child: ListView.separated(
        controller: _docsScroll,
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.all(12),
        itemCount: _docItems.length + (_loadingMoreDocs ? 1 : 0),
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          if (index == _docItems.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CupertinoActivityIndicator()),
            );
          }
          final item = _docItems[index];
          final isAudio = item.kind == 'audio' ||
              (item.fileType ?? '').toLowerCase().startsWith('audio');
          final isOpening = _openingDocIds.contains(item.messageId);
          final metaParts = <String>[
            item.senderName,
            if (_formatBytes(item.fileSize).isNotEmpty)
              _formatBytes(item.fileSize),
            if (_formatDate(item.createdAt).isNotEmpty)
              _formatDate(item.createdAt),
          ];

          return Container(
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(14),
            ),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: AppTheme.primaryColor.withValues(alpha: 0.14),
                child: Icon(
                  isAudio ? CupertinoIcons.mic_fill : CupertinoIcons.doc_fill,
                  color: AppTheme.primaryColor,
                  size: 19,
                ),
              ),
              title: Text(
                item.fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14.5,
                  color: AppTheme.primaryText(isDark),
                ),
              ),
              subtitle: Text(
                metaParts.join(' • '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.secondaryText(isDark),
                ),
              ),
              trailing: isOpening
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CupertinoActivityIndicator(),
                    )
                  : IconButton(
                      tooltip: 'Open file',
                      icon: const Icon(
                        CupertinoIcons.arrow_down_circle,
                        color: AppTheme.primaryColor,
                      ),
                      onPressed: () => _openDocument(item),
                    ),
              onTap: () => _jumpToMessage(item.messageId),
            ),
          );
        },
      ),
    );
  }

  Widget _buildLinksTab(bool isDark, Color surface) {
    if (_loadingLinks) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (_linksError != null && _linkItems.isEmpty) {
      return _buildErrorState(
        _linksError!,
        () => _loadTab('links', reset: true),
      );
    }
    if (_linkItems.isEmpty) {
      return _buildEmptyState(
        'No web links shared in this chat.',
        CupertinoIcons.link,
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadTab('links', reset: true),
      child: ListView.separated(
        controller: _linksScroll,
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.all(12),
        itemCount: _linkItems.length + (_loadingMoreLinks ? 1 : 0),
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          if (index == _linkItems.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CupertinoActivityIndicator()),
            );
          }
          final item = _linkItems[index];
          final decryptedUrl = item.decryptedUrl(widget.chatId.toString());
          final uri = Uri.tryParse(
            decryptedUrl.startsWith('http')
                ? decryptedUrl
                : 'https://$decryptedUrl',
          );
          final host = (item.domain?.trim().isNotEmpty == true)
              ? item.domain!.trim()
              : (uri?.host.replaceFirst('www.', '') ?? 'Link');
          final subtitleText = decryptedUrl.isNotEmpty
              ? decryptedUrl
              : host;
          final meta = [
            item.senderName,
            if (_formatDate(item.createdAt).isNotEmpty)
              _formatDate(item.createdAt),
          ].join(' • ');

          return Container(
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(14),
            ),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: AppTheme.primaryColor.withValues(alpha: 0.12),
                child: const Icon(
                  CupertinoIcons.globe,
                  color: AppTheme.primaryColor,
                  size: 20,
                ),
              ),
              title: Text(
                (item.title?.trim().isNotEmpty == true)
                    ? item.title!.trim()
                    : host,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                  color: AppTheme.primaryText(isDark),
                ),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    subtitleText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.primaryColor,
                    ),
                  ),
                  if (meta.isNotEmpty)
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTheme.secondaryText(isDark),
                      ),
                    ),
                ],
              ),
              trailing: decryptedUrl.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Open link',
                      icon: const Icon(
                        Icons.open_in_new_rounded,
                        size: 19,
                        color: AppTheme.subtitleGrey,
                      ),
                      onPressed: () => _launchUrl(decryptedUrl),
                    ),
              onTap: () => _jumpToMessage(item.messageId),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmptyState(String msg, IconData icon) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 48, color: AppTheme.subtitleGrey),
            const SizedBox(height: 12),
            Text(
              msg,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.subtitleGrey, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState(String msg, VoidCallback onRetry) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              CupertinoIcons.exclamationmark_circle,
              size: 44,
              color: AppTheme.subtitleGrey,
            ),
            const SizedBox(height: 12),
            Text(
              msg,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.subtitleGrey, fontSize: 14),
            ),
            const SizedBox(height: 10),
            TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

/// Downloads, decrypts (via [ChatMediaDownloader]), and caches E2EE chat media
/// thumbnails, generating a client-side poster frame for encrypted videos.
class EncryptedChatMediaThumbnail extends StatefulWidget {
  final String chatId;
  final String mediaUrl;
  final String fileName;
  final String? fileType;
  final bool isVideo;

  const EncryptedChatMediaThumbnail({
    super.key,
    required this.chatId,
    required this.mediaUrl,
    required this.fileName,
    this.fileType,
    this.isVideo = false,
  });

  @override
  State<EncryptedChatMediaThumbnail> createState() =>
      _EncryptedChatMediaThumbnailState();
}

/// Single ref-counted ticker shared by all resolving media thumbnails so a
/// 3-column gallery never spins up dozens of concurrent AnimationControllers.
class _SharedShimmerAnimation extends ChangeNotifier {
  _SharedShimmerAnimation._();

  static final _SharedShimmerAnimation instance = _SharedShimmerAnimation._();
  static const int _periodMs = 1100;

  Ticker? _ticker;
  int _refs = 0;
  double value = 0.0;

  void retain() {
    _refs++;
    if (_ticker != null) return;
    _ticker = Ticker((elapsed) {
      value = (elapsed.inMilliseconds % _periodMs) / _periodMs;
      notifyListeners();
    })
      ..start();
  }

  void release() {
    if (_refs <= 0) return;
    _refs--;
    if (_refs == 0) {
      _ticker?.stop();
      _ticker?.dispose();
      _ticker = null;
      value = 0.0;
    }
  }
}

class _EncryptedChatMediaThumbnailState
    extends State<EncryptedChatMediaThumbnail> {
  bool _retainedShimmer = false;
  String? _localFilePath;
  bool _localFileExists = false;
  Uint8List? _videoPosterBytes;
  bool _isResolving = true;
  StreamSubscription<String>? _cacheSub;

  @override
  void initState() {
    super.initState();
    _cacheSub = AttachmentCacheService.instance.updates.listen(_onCacheUpdate);
    _tryPrimeSync();
    if (_isResolving) {
      _retainShimmer();
      unawaited(_resolveMedia());
    }
  }

  void _onCacheUpdate(String updatedUrl) {
    if (!mounted) return;
    if (!_isResolving && _localFileExists && (!widget.isVideo || _videoPosterBytes != null)) {
      return;
    }
    final myUrl = widget.mediaUrl.trim();
    if (myUrl.isEmpty || !AttachmentCacheService.matchesUrl(updatedUrl, myUrl)) {
      return;
    }
    unawaited(_resolveMedia());
  }

  void _retainShimmer() {
    if (_retainedShimmer) return;
    _retainedShimmer = true;
    _SharedShimmerAnimation.instance.retain();
  }

  void _releaseShimmer() {
    if (!_retainedShimmer) return;
    _retainedShimmer = false;
    _SharedShimmerAnimation.instance.release();
  }

  void _tryPrimeSync() {
    final raw = widget.mediaUrl.trim();
    if (raw.isEmpty) {
      _isResolving = false;
      return;
    }
    final cachedPath = AttachmentCacheService.instance.resolveLocalPathSync(raw);
    if (cachedPath != null) {
      if (widget.isVideo) {
        final poster = VideoPoster.getCached(cachedPath);
        if (poster != null && poster.isNotEmpty) {
          _localFilePath = cachedPath;
          _localFileExists = true;
          _videoPosterBytes = poster;
          _isResolving = false;
        }
      } else {
        _localFilePath = cachedPath;
        _localFileExists = true;
        _isResolving = false;
      }
    }
  }

  @override
  void didUpdateWidget(covariant EncryptedChatMediaThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaUrl != widget.mediaUrl ||
        oldWidget.chatId != widget.chatId) {
      _localFilePath = null;
      _localFileExists = false;
      _videoPosterBytes = null;
      _isResolving = true;
      _tryPrimeSync();
      if (_isResolving) {
        _retainShimmer();
        unawaited(_resolveMedia());
      } else {
        _releaseShimmer();
      }
    }
  }

  @override
  void dispose() {
    _cacheSub?.cancel();
    _releaseShimmer();
    super.dispose();
  }

  Future<void> _resolveMedia() async {
    final raw = widget.mediaUrl.trim();
    if (raw.isEmpty) {
      _releaseShimmer();
      if (mounted) setState(() => _isResolving = false);
      return;
    }

    try {
      String? localPath;
      if (await File(raw).exists()) {
        localPath = raw;
      } else {
        localPath = await AttachmentCacheService.instance.resolveLocalPath(raw);
        localPath ??= await ChatMediaDownloader.instance.fetch(
          mediaUrl: raw,
          chatId: widget.chatId,
          fileName: widget.fileName,
          kind: widget.isVideo ? MediaKind.video : MediaKind.image,
        );
      }

      final exists = localPath.isNotEmpty && await File(localPath).exists();
      Uint8List? posterBytes;
      if (widget.isVideo && exists) {
        posterBytes = await VideoPoster.get(localPath);
        if (posterBytes == null) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          if (!mounted || raw != widget.mediaUrl.trim()) return;
          posterBytes = await VideoPoster.get(localPath);
        }
      }

      if (!mounted || raw != widget.mediaUrl.trim()) return;
      _releaseShimmer();
      setState(() {
        _localFilePath = localPath;
        _localFileExists = exists;
        _videoPosterBytes = posterBytes;
        _isResolving = false;
      });
    } catch (_) {
      if (!mounted || raw != widget.mediaUrl.trim()) return;
      _releaseShimmer();
      setState(() => _isResolving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isResolving) {
      return const MediaThumbnailShimmer();
    }

    if (widget.isVideo) {
      if (_videoPosterBytes != null && _videoPosterBytes!.isNotEmpty) {
        return Image.memory(
          _videoPosterBytes!,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => const MediaThumbnailUnavailable(),
        );
      }
      final isDark = Theme.of(context).brightness == Brightness.dark;
      return Container(
        color: isDark ? const Color(0xFF1F2430) : const Color(0xFFE5E9F0),
        child: const Center(
          child: Icon(
            CupertinoIcons.video_camera_solid,
            color: AppTheme.subtitleGrey,
            size: 24,
          ),
        ),
      );
    }

    if (_localFilePath != null && _localFileExists) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final cacheW = (140 * dpr).round().clamp(240, 480);
      return Image.file(
        File(_localFilePath!),
        fit: BoxFit.cover,
        cacheWidth: cacheW,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => const MediaThumbnailUnavailable(),
      );
    }

    return const MediaThumbnailUnavailable();
  }
}

class MediaThumbnailShimmer extends StatelessWidget {
  final AnimationController? controller;

  const MediaThumbnailShimmer({super.key, this.controller});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseColor =
        isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA);
    final highlightColor =
        isDark ? const Color(0xFF3A3A3C) : const Color(0xFFF2F2F7);

    final Listenable listenable = controller ?? _SharedShimmerAnimation.instance;
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final v = controller?.value ?? _SharedShimmerAnimation.instance.value;
        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(-1.0 + (v * 3.0), -0.3),
              end: Alignment(1.0 + (v * 3.0), 0.3),
              colors: [baseColor, highlightColor, baseColor],
              stops: const [0.1, 0.5, 0.9],
            ),
          ),
        );
      },
    );
  }
}

class MediaThumbnailUnavailable extends StatelessWidget {
  const MediaThumbnailUnavailable({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      color: isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA),
      child: Center(
        child: Icon(
          Icons.image_not_supported_outlined,
          size: 22,
          color: AppTheme.subtitleGrey.withValues(alpha: 0.5),
        ),
      ),
    );
  }
}
