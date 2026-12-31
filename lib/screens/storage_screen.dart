import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_filex/open_filex.dart';

import '../components/user_avatar.dart';
import '../core/theme/app_colors.dart' show BuildContextColors;
import '../core/theme/app_palette.dart';
import '../features/chat/presentation/providers/conversations_provider.dart';
import '../features/chat/presentation/screens/photo_viewer_screen.dart';
import '../features/chat/presentation/screens/video_player_screen.dart';
import '../features/contacts/presentation/providers/contacts_provider.dart';
import '../services/media/media_service.dart';
import '../services/media/video_thumbnail_service.dart';
import '../services/storage/storage_service.dart';
import '../services/storage/storage_usage.dart';

class StorageScreen extends ConsumerStatefulWidget {
  const StorageScreen({super.key});

  @override
  ConsumerState<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends ConsumerState<StorageScreen> {
  static const _deviceChannel = MethodChannel('com.kiazzen.sayso/device');

  int _mediaBytes = 0;
  int _directThreads = 0;
  int _groupThreads = 0;
  int _totalMessages = 0;
  int get _cachedThreads => _directThreads + _groupThreads;
  int _totalPhoneBytes = 0;
  int _availablePhoneBytes = 0;
  int _saysoBytes = 0;

  bool _loadingLargeFiles = true;
  List<LargeMediaFile> _largeFiles = const [];

  bool _showBreakdown = false;
  bool _loadingBreakdown = false;
  bool _breakdownLoaded = false;
  List<ChatMediaUsage> _topChats = const [];

  @override
  void initState() {
    super.initState();
    _measureStorage();
  }

  StorageThreadDirectory _buildThreadDirectory() {
    final map = <String, ({String name, String avatar})>{};
    for (final c in ref.read(contactsProvider).contacts) {
      if (c.id.isNotEmpty) {
        map[c.id] = (
          name: c.name.isNotEmpty ? c.name : (c.phoneNumber ?? 'Sayso User'),
          avatar: c.avatarUrl,
        );
      }
    }
    for (final conv in ref.read(conversationsProvider)) {
      if (conv.peer.id.isNotEmpty) {
        final existing = map[conv.peer.id];
        map[conv.peer.id] = (
          name: conv.peer.name.isNotEmpty
              ? conv.peer.name
              : (conv.peer.phoneNumber ?? existing?.name ?? 'Sayso User'),
          avatar: conv.peer.avatarUrl.isNotEmpty
              ? conv.peer.avatarUrl
              : (existing?.avatar ?? ''),
        );
      }
    }
    final rawGroups = StorageService.userPrefsBox.get('local_groups');
    if (rawGroups is List) {
      for (final item in rawGroups) {
        if (item is Map) {
          final gid = item['id']?.toString() ?? '';
          if (gid.isNotEmpty) {
            map[gid] = (
              name: item['name']?.toString() ?? 'Group',
              avatar: item['avatarUrl']?.toString() ?? '',
            );
          }
        }
      }
    }
    return map;
  }

  Future<void> _refreshStorage() async {
    await _measureStorage();
    if (mounted && _breakdownLoaded) await _loadBreakdown();
  }

  StorageUsage _storageUsage() => StorageUsage(
    owner: StorageService.historyOwner,
    repo: StorageService.historyRepository,
    mediaCacheDir: () => MediaService.mediaCacheDir,
    cachedMedia: MediaService.cachedMedia,
  );

  Future<void> _measureStorage() async {
    final usage = _storageUsage();
    final counts = usage.countHistory();
    setState(() {
      _directThreads = counts.directThreads;
      _groupThreads = counts.groupThreads;
      _totalMessages = counts.totalMessages;
    });

    final storage = await measureDeviceStorage(
      cacheFolders: () => MediaService.cacheFolders,
      readStorageStats: () => _deviceChannel.invokeMethod<Map<dynamic, dynamic>>(
        'getStorageStats',
      ),
    );
    if (!mounted || StorageService.historyOwner != usage.owner) return;

    final largeList = await usage.largeFiles(
      storage.largeCandidates,
      storage.largeCandidates.isNotEmpty && usage.owner.isNotEmpty
          ? _buildThreadDirectory()
          : const {},
    );

    if (mounted) {
      setState(() {
        _mediaBytes = storage.mediaBytes;
        _totalPhoneBytes = storage.totalPhone;
        _availablePhoneBytes = storage.availablePhone;
        _saysoBytes = storage.saysoTotal;
        _largeFiles = largeList;
        _loadingLargeFiles = false;
      });
    }
  }

  Future<void> _loadBreakdown() async {
    if (_loadingBreakdown) return;
    setState(() => _loadingBreakdown = true);

    final usage = _storageUsage();
    if (usage.owner.isEmpty) {
      if (mounted) {
        setState(() {
          _loadingBreakdown = false;
          _breakdownLoaded = true;
          _topChats = const [];
        });
      }
      return;
    }

    final top5 = await usage.topChats(_buildThreadDirectory());

    if (mounted) {
      setState(() {
        _loadingBreakdown = false;
        _breakdownLoaded = true;
        _topChats = top5;
      });
    }
  }

  void _toggleBreakdown() {
    final next = !_showBreakdown;
    setState(() => _showBreakdown = next);
    if (next && !_breakdownLoaded) {
      _loadBreakdown();
    }
  }

  Future<void> _showManageStorageSheet() async {
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('Manage Local Storage'),
        message: Text(
          'Media cache: ${_formatStorageBytes(_mediaBytes)} across $_cachedThreads cached chat threads. Clearing this removes downloaded files. You may not be able to download them again.',
        ),
        actions: [
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await MediaService.clearMediaCache();
              } catch (_) {}
              await _refreshStorage();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Cleared media cache'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            },
            child: const Text('Clear media cache'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
      ),
    );
  }

  IconData _iconForMediaType(String mediaType) {
    return switch (mediaType) {
      'image' => LucideIcons.image,
      'video' => LucideIcons.video,
      'audio' => LucideIcons.mic,
      _ => LucideIcons.file,
    };
  }

  @override
  Widget build(BuildContext context) {
    final (
      :hasPhoneStats,
      :usedPhoneBytes,
      :otherBytes,
      :freeBytes,
      :saysoFlex,
      :otherFlex,
      :freeFlex,
    ) = phoneStorageBreakdown(
      totalPhoneBytes: _totalPhoneBytes,
      availablePhoneBytes: _availablePhoneBytes,
      saysoBytes: _saysoBytes,
    );

    final saysoText = _formatStorageBytes(_saysoBytes);
    final otherText = _formatStorageBytes(otherBytes);
    final freeText = _formatStorageBytes(freeBytes);
    final usedText = _formatStorageBytes(usedPhoneBytes);
    final totalText = _formatStorageBytes(_totalPhoneBytes);
    final cacheText = _formatStorageBytes(_mediaBytes);

    return Scaffold(
      backgroundColor: context.colors.scaffoldBackground,
      body: CustomScrollView(
        physics: const ClampingScrollPhysics(),
        slivers: [
          CupertinoSliverNavigationBar(
            backgroundColor: context.colors.scaffoldBackground,
            border: null,
            stretch: false,
            leading: CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () => Navigator.of(context).pop(),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.chevron_back,
                    color: CupertinoColors.activeBlue,
                    size: 24,
                  ),
                  Text(
                    'Back',
                    style: TextStyle(
                      color: CupertinoColors.activeBlue,
                      fontSize: 17,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            largeTitle: Text(
              'Storage',
              style: TextStyle(
                color: context.colors.textPrimary,
                fontWeight: FontWeight.bold,
                letterSpacing: -0.5,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionTitle('On this device'),
                  _StorageCard(
                    children: [
                      _countRow('Direct chats', _directThreads),
                      const _StorageCardDivider(),
                      _countRow('Group chats', _groupThreads),
                      const _StorageCardDivider(),
                      _countRow('Messages stored', _totalMessages),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _sectionTitle('Phone storage'),
                  _StorageCard(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  hasPhoneStats
                                      ? '$usedText of $totalText used'
                                      : '$saysoText used by Sayso',
                                  style: TextStyle(
                                    color: context.colors.textPrimary,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                if (hasPhoneStats)
                                  Text(
                                    '$freeText free',
                                    style: TextStyle(
                                      color: context.colors.textSecondary,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.normal,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(5),
                              child: SizedBox(
                                height: 10,
                                child: Row(
                                  children: [
                                    if (saysoFlex > 0)
                                      Expanded(
                                        flex: saysoFlex,
                                        child: Container(
                                          color: const Color(0xFF0A84FF),
                                        ),
                                      ),
                                    if (saysoFlex > 0 && otherFlex > 0)
                                      const SizedBox(width: 2),
                                    if (otherFlex > 0)
                                      Expanded(
                                        flex: otherFlex,
                                        child: Container(
                                          color: context.colors.textSecondary,
                                        ),
                                      ),
                                    if ((saysoFlex > 0 || otherFlex > 0) &&
                                        freeFlex > 0)
                                      const SizedBox(width: 2),
                                    if (freeFlex > 0)
                                      Expanded(
                                        flex: freeFlex,
                                        child: Container(
                                          color: context.colors.border,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Wrap(
                              spacing: 16,
                              runSpacing: 8,
                              children: [
                                _buildLegendItem(
                                  color: const Color(0xFF0A84FF),
                                  label: 'Sayso',
                                  value: saysoText,
                                ),
                                if (hasPhoneStats)
                                  _buildLegendItem(
                                    color: context.colors.textSecondary,
                                    label: 'Other',
                                    value: otherText,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // Large files (> 5 MB)
                  Padding(
                    padding: const EdgeInsets.only(left: 6, right: 6, bottom: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Large files',
                          style: TextStyle(
                            color: context.colors.textSecondary,
                            fontSize: 13.0,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (!_loadingLargeFiles && _largeFiles.isNotEmpty)
                          Text(
                            _formatStorageBytes(largeFileBytes(_largeFiles)),
                            style: TextStyle(
                              color: context.colors.textSecondary,
                              fontSize: 13.0,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                  ),
                  _StorageCard(
                    children: [
                      if (_loadingLargeFiles)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 18),
                          child: Center(
                            child: CupertinoActivityIndicator(radius: 10),
                          ),
                        )
                      else if (_largeFiles.isEmpty)
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              Text(
                                'No files larger than 5 MB',
                                style: TextStyle(
                                  color: context.colors.textSecondary,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            children: [
                              for (int i = 0; i < 3; i++) ...[
                                if (i > 0) const SizedBox(width: 8),
                                Expanded(
                                  child: i < _largeFiles.length
                                      ? _buildLargeGridTile(
                                          _largeFiles[i],
                                          isPlusSlot:
                                              i == 2 && _largeFiles.length >= 3,
                                          extraCount: _largeFiles.length - 2,
                                        )
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Show breakdown (separate card, expandable top 5 chats)
                  _StorageCard(
                    children: [
                      _StorageActionRow(
                        title: 'Show breakdown',
                        chevronTurns: _showBreakdown ? 0.25 : 0.0,
                        onTap: _toggleBreakdown,
                      ),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        child: !_showBreakdown
                            ? const SizedBox.shrink()
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const _StorageCardDivider(),
                                  if (_loadingBreakdown)
                                    const Padding(
                                      padding: EdgeInsets.symmetric(
                                        vertical: 20,
                                      ),
                                      child: Center(
                                        child: CupertinoActivityIndicator(
                                          radius: 10,
                                        ),
                                      ),
                                    )
                                  else if (_topChats.isEmpty)
                                    Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 16,
                                      ),
                                      child: Text(
                                        'No chats with stored media yet',
                                        style: TextStyle(
                                          color: context.colors.textSecondary,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                    )
                                  else
                                    for (int i = 0; i < _topChats.length; i++) ...[
                                      if (i > 0) const _StorageCardDivider(),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 10,
                                        ),
                                        child: Row(
                                          children: [
                                            UserAvatar(
                                              identity: _topChats[i].id,
                                              imageUrl: _topChats[i].avatarUrl,
                                              name: _topChats[i].name,
                                              size: 38,
                                              isOnline: false,
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    _topChats[i].name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      color: context.colors.textPrimary,
                                                      fontSize: 14.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 1.5),
                                                  Text(
                                                    _topChats[i].mediaCount == 0
                                                        ? 'No cached media'
                                                        : '${_topChats[i].mediaCount} media ${_topChats[i].mediaCount == 1 ? 'file' : 'files'}',
                                                    style: TextStyle(
                                                      color: context.colors.textSecondary,
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              _formatStorageBytes(
                                                _topChats[i].mediaBytes,
                                              ),
                                              style: TextStyle(
                                                color: context.colors.textSecondary,
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                ],
                              ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Manage storage
                  _StorageCard(
                    children: [
                      _StorageActionRow(
                        title: 'Manage storage',
                        trailing: cacheText,
                        onTap: _showManageStorageSheet,
                      ),
                    ],
                  ),
                  const SizedBox(height: 40),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String title) => Padding(
    padding: const EdgeInsets.only(left: 6, bottom: 6),
    child: Text(
      title,
      style: TextStyle(
        color: context.colors.textSecondary,
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
    ),
  );

  Widget _countRow(String title, int count) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: context.colors.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Text(
          '$count',
          style: TextStyle(color: context.colors.textSecondary, fontSize: 15),
        ),
      ],
    ),
  );

  Future<void> _openAllLargeFiles() async {
    await Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => _AllLargeFilesScreen(
          files: _largeFiles,
          iconForMediaType: _iconForMediaType,
          onDeleteFile: (file) async {
            try {
              final f = File(file.path);
              if (await f.exists()) {
                await f.delete();
              }
            } catch (_) {}
            await _refreshStorage();
          },
        ),
      ),
    );
  }

  Widget _buildLargeGridTile(
    LargeMediaFile file, {
    bool isPlusSlot = false,
    int extraCount = 0,
  }) {
    return GestureDetector(
      onTap: _openAllLargeFiles,
      child: AspectRatio(
        aspectRatio: 1,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _FileTypeTileContent(
                file: file,
                fallbackIcon: _iconForMediaType(file.mediaType),
              ),
              if (isPlusSlot)
                Container(
                  color: Colors.black.withValues(alpha: 0.62),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          CupertinoIcons.plus,
                          color: Colors.white,
                          size: 28,
                        ),
                        if (extraCount > 1) ...[
                          const SizedBox(height: 2),
                          Text(
                            '$extraCount more',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              else
                Positioned(
                  left: 6,
                  right: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.68),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _formatStorageBytes(file.sizeBytes),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLegendItem({
    required Color color,
    required String label,
    required String value,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            color: context.colors.textSecondary,
            fontSize: 13.0,
            fontWeight: FontWeight.normal,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          value,
          style: TextStyle(
            color: context.colors.textPrimary,
            fontSize: 13.0,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _AllLargeFilesScreen extends StatefulWidget {
  final List<LargeMediaFile> files;
  final IconData Function(String mediaType) iconForMediaType;
  final Future<void> Function(LargeMediaFile file) onDeleteFile;

  const _AllLargeFilesScreen({
    required this.files,
    required this.iconForMediaType,
    required this.onDeleteFile,
  });

  @override
  State<_AllLargeFilesScreen> createState() => _AllLargeFilesScreenState();
}

class _AllLargeFilesScreenState extends State<_AllLargeFilesScreen> {
  late List<LargeMediaFile> _items;
  final Set<String> _selectedPaths = {};

  bool get _isSelectionMode => _selectedPaths.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _items = List.of(widget.files);
  }

  void _toggleSelection(String path) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedPaths.contains(path)) {
        _selectedPaths.remove(path);
      } else {
        _selectedPaths.add(path);
      }
    });
  }

  Future<void> _openFile(LargeMediaFile file) async {
    final lower = file.title.toLowerCase();
    final isVideo = file.mediaType == 'video' ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.m4v') ||
        lower.endsWith('.3gp');
    if (isVideo) {
      await Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => VideoPlayerScreen(
            filePath: file.path,
            title: file.title,
          ),
        ),
      );
      return;
    }
    final isImage = file.mediaType == 'image' ||
        lower.endsWith('.heic') ||
        lower.endsWith('.heif') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp');
    if (isImage) {
      await Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => PhotoViewerScreen(
            imageFile: File(file.path),
            caption: file.title,
            heroTag: 'large_img_${file.path}',
          ),
        ),
      );
      return;
    }
    try {
      await OpenFilex.open(file.path);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open file'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _deleteSelected() async {
    final toDelete =
        _items.where((f) => _selectedPaths.contains(f.path)).toList();
    if (toDelete.isEmpty) return;

    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(
          'Delete ${toDelete.length} ${toDelete.length == 1 ? 'file' : 'files'}?',
        ),
        message: const Text(
          'This removes the files from this device. You may not be able to download them again.',
        ),
        actions: [
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () async {
              Navigator.pop(ctx);
              for (final file in toDelete) {
                await widget.onDeleteFile(file);
              }
              if (mounted) {
                setState(() {
                  final deleted = toDelete.map((f) => f.path).toSet();
                  _items.removeWhere((f) => deleted.contains(f.path));
                  _selectedPaths.clear();
                });
              }
            },
            child: Text(
              'Delete ${toDelete.length} ${toDelete.length == 1 ? 'file' : 'files'}',
            ),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalBytes = largeFileBytes(_items);
    return Scaffold(
      backgroundColor: context.colors.scaffoldBackground,
      appBar: CupertinoNavigationBar(
        backgroundColor: context.colors.scaffoldBackground,
        border: null,
        leading: _isSelectionMode
            ? CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => setState(() => _selectedPaths.clear()),
                child: const Text(
                  'Cancel',
                  style: TextStyle(
                    color: CupertinoColors.activeBlue,
                    fontSize: 17,
                  ),
                ),
              )
            : CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => Navigator.of(context).pop(),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.chevron_back,
                      color: CupertinoColors.activeBlue,
                      size: 24,
                    ),
                    Text(
                      'Storage',
                      style: TextStyle(
                        color: CupertinoColors.activeBlue,
                        fontSize: 17,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
        middle: Text(
          _isSelectionMode
              ? '${_selectedPaths.length} selected'
              : 'Large files',
          style: TextStyle(
            color: context.colors.textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        trailing: _isSelectionMode
            ? CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: _deleteSelected,
                child: const Text(
                  'Delete',
                  style: TextStyle(
                    color: Color(0xFFFF453A),
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            : null,
      ),
      body: _items.isEmpty
          ? Center(
              child: Text(
                'No files larger than 5 MB',
                style: TextStyle(
                  color: context.colors.textSecondary,
                  fontSize: 15,
                ),
              ),
            )
          : SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(
                      left: 6,
                      right: 6,
                      bottom: 10,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${_items.length} ${_items.length == 1 ? 'file' : 'files'}',
                          style: TextStyle(
                            color: context.colors.textSecondary,
                            fontSize: 13.0,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          _formatStorageBytes(totalBytes),
                          style: TextStyle(
                            color: context.colors.textSecondary,
                            fontSize: 13.0,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsets.zero,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      childAspectRatio: 1,
                    ),
                    itemCount: _items.length,
                    itemBuilder: (context, i) {
                      final item = _items[i];
                      final isSelected = _selectedPaths.contains(item.path);
                      return GestureDetector(
                        onTap: () {
                          if (_isSelectionMode) {
                            _toggleSelection(item.path);
                          } else {
                            _openFile(item);
                          }
                        },
                        onLongPress: () => _toggleSelection(item.path),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _FileTypeTileContent(
                                file: item,
                                fallbackIcon: widget.iconForMediaType(
                                  item.mediaType,
                                ),
                              ),
                              if (_isSelectionMode)
                                Positioned(
                                  top: 6,
                                  right: 6,
                                  child: Icon(
                                    isSelected
                                        ? CupertinoIcons.checkmark_circle_fill
                                        : CupertinoIcons.circle,
                                    color: isSelected
                                        ? AppPalette.primaryDark
                                        : context.colors.textSecondary,
                                    size: 22,
                                  ),
                                ),
                              Positioned(
                                left: 6,
                                right: 6,
                                bottom: 6,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.68),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    _formatStorageBytes(item.sizeBytes),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 40),
                ],
              ),
            ),
    );
  }
}

class _FileTypeTileContent extends StatelessWidget {
  final LargeMediaFile file;
  final IconData fallbackIcon;

  const _FileTypeTileContent({
    required this.file,
    required this.fallbackIcon,
  });

  String _extractExt() {
    for (final candidate in [file.title, file.path]) {
      final dot = candidate.lastIndexOf('.');
      if (dot != -1 && dot < candidate.length - 1) {
        final ext = candidate.substring(dot + 1).toLowerCase();
        if (ext != 'media' && ext != 'dec' && ext.length <= 5) {
          return ext;
        }
      }
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final ext = _extractExt();
    final isImage = file.mediaType == 'image' ||
        ext == 'heic' ||
        ext == 'heif' ||
        ext == 'jpg' ||
        ext == 'jpeg' ||
        ext == 'png' ||
        ext == 'webp';
    if (isImage) {
      return Image.file(
        File(file.path),
        fit: BoxFit.cover,
        cacheWidth: 260,
        errorBuilder: (_, _, _) => Container(
          color: context.colors.inputBackground,
          child: Icon(
            fallbackIcon,
            color: const Color(0xFF0A84FF),
            size: 28,
          ),
        ),
      );
    }

    final isVideo = file.mediaType == 'video' ||
        ext == 'mp4' ||
        ext == 'mov' ||
        ext == 'mkv' ||
        ext == 'webm' ||
        ext == 'm4v' ||
        ext == '3gp';
    if (isVideo) {
      return _VideoGridThumbnail(filePath: file.path);
    }
    final ({String label, Color color})? badge = switch (ext) {
      'pdf' => (label: 'PDF', color: const Color(0xFFFF3B30)),
      'doc' || 'docx' => (label: 'DOC', color: const Color(0xFF0A84FF)),
      'xls' || 'xlsx' => (label: 'XLS', color: const Color(0xFF30D158)),
      'ppt' || 'pptx' => (label: 'PPT', color: const Color(0xFFFF9F0A)),
      'zip' || 'rar' || '7z' => (label: 'ZIP', color: const Color(0xFFBF5AF2)),
      _ => ext.isNotEmpty
          ? (label: ext.toUpperCase(), color: const Color(0xFF636366))
          : null,
    };

    if (badge != null) {
      return Container(
        color: context.colors.surface,
        child: Center(
          child: SizedBox(
            width: 68,
            height: 76,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Icon(
                  Icons.insert_drive_file_rounded,
                  color: Color(0xFFE5E5EA),
                  size: 68,
                ),
                Positioned(
                  bottom: 18,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: badge.color,
                      borderRadius: BorderRadius.circular(5),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.28),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    child: Text(
                      badge.label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      color: context.colors.inputBackground,
      child: Center(
        child: Icon(
          fallbackIcon,
          color: const Color(0xFF0A84FF),
          size: 36,
        ),
      ),
    );
  }
}

class _VideoGridThumbnail extends StatefulWidget {
  final String filePath;

  const _VideoGridThumbnail({required this.filePath});

  @override
  State<_VideoGridThumbnail> createState() => _VideoGridThumbnailState();
}

class _VideoGridThumbnailState extends State<_VideoGridThumbnail> {
  VideoThumbInfo? _thumb;

  @override
  void initState() {
    super.initState();
    _thumb = VideoThumbnailService.getCached(widget.filePath);
    if (_thumb == null) {
      VideoThumbnailService.getThumbnail(widget.filePath, maxDim: 320).then((
        info,
      ) {
        if (mounted && info != null) {
          setState(() => _thumb = info);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_thumb != null)
          Image.file(
            _thumb!.thumbFile,
            fit: BoxFit.cover,
            cacheWidth: 260,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) =>
                Container(color: context.colors.inputBackground),
          )
        else
          Container(color: context.colors.inputBackground),
        Center(
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.55),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              CupertinoIcons.play_fill,
              color: Colors.white,
              size: 16,
            ),
          ),
        ),
      ],
    );
  }
}

String _formatStorageBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}

class _StorageCard extends StatelessWidget {
  final List<Widget> children;

  const _StorageCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

class _StorageActionRow extends StatelessWidget {
  final String title;
  final String? trailing;
  final double chevronTurns;
  final VoidCallback onTap;

  const _StorageActionRow({
    required this.title,
    this.trailing,
    this.chevronTurns = 0.0,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13.0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: context.colors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (trailing != null) ...[
                  Text(
                    trailing!,
                    style: TextStyle(
                      color: context.colors.textSecondary,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                AnimatedRotation(
                  turns: chevronTurns,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  child: Icon(
                    LucideIcons.chevronRight,
                    color: context.colors.textSecondary,
                    size: 16,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StorageCardDivider extends StatelessWidget {
  const _StorageCardDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 16),
      height: 0.6,
      color: context.colors.divider,
    );
  }
}
