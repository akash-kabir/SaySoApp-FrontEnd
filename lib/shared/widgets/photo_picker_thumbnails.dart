import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;

/// Thumbnail icon for Album Dropdown rows
class PhotoPickerAlbumThumbnail extends StatefulWidget {
  final AssetPathEntity album;
  const PhotoPickerAlbumThumbnail({super.key, required this.album});

  @override
  State<PhotoPickerAlbumThumbnail> createState() => _AlbumThumbnailState();
}

class _AlbumThumbnailState extends State<PhotoPickerAlbumThumbnail> {
  Uint8List? _thumb;

  @override
  void initState() {
    super.initState();
    _loadFirstThumb();
  }

  Future<void> _loadFirstThumb() async {
    try {
      final assets = await widget.album.getAssetListPaged(page: 0, size: 1);
      if (assets.isNotEmpty) {
        final data = await assets.first.thumbnailDataWithSize(
          const ThumbnailSize(80, 80),
          quality: 60,
        );
        if (mounted) setState(() => _thumb = data);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 42,
        height: 42,
        color: context.colors.border,
        child: _thumb != null
            ? Image.memory(_thumb!, fit: BoxFit.cover)
            : Icon(
                LucideIcons.image,
                size: 20,
                color: context.colors.textSecondary,
              ),
      ),
    );
  }
}

/// Gallery thumbnail with selection number and video duration.
class PhotoPickerAssetTile extends StatefulWidget {
  final AssetEntity asset;
  final VoidCallback onTap;
  final int selectionNumber;
  final bool showSelection;

  const PhotoPickerAssetTile({
    super.key,
    required this.showSelection,
    required this.asset,
    required this.onTap,
    this.selectionNumber = 0,
  });

  @override
  State<PhotoPickerAssetTile> createState() => _AssetThumbnailTileState();
}

class _AssetThumbnailTileState extends State<PhotoPickerAssetTile> {
  Uint8List? _thumbBytes;
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _loadThumbnail();
  }

  Future<void> _loadThumbnail() async {
    try {
      final bytes = await widget.asset.thumbnailDataWithSize(
        const ThumbnailSize(260, 260),
        quality: 80,
      );
      if (mounted) {
        setState(() {
          _thumbBytes = bytes;
          _hasError = bytes == null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _hasError = true);
      }
    }
  }

  String _formatDuration(int seconds) {
    final m = seconds ~/ 60;
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = widget.asset.type == AssetType.video;
    return GestureDetector(
      onTap: widget.onTap,
      child: Container(
        color: context.colors.surface,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_thumbBytes != null)
              Image.memory(
                _thumbBytes!,
                fit: BoxFit.cover,
                gaplessPlayback: true,
              )
            else if (_hasError)
              Center(
                child: Icon(
                  LucideIcons.imageOff,
                  color: context.colors.border,
                  size: 22,
                ),
              ),

            if (widget.showSelection)
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.selectionNumber > 0
                        ? const Color(0xFF0A84FF)
                        : const Color(0x28000000),
                    border: Border.all(
                      color: widget.selectionNumber > 0
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.85),
                      width: 1.5,
                    ),
                  ),
                  child: widget.selectionNumber > 0
                      ? Center(
                          child: Text(
                            '${widget.selectionNumber}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        )
                      : null,
                ),
              ),

            // Video duration badge (bottom-left)
            if (isVideo)
              Positioned(
                left: 5,
                bottom: 5,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0x88000000),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 13,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        _formatDuration(widget.asset.duration),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
