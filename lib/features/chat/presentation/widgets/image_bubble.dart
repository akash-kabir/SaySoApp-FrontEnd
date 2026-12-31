import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;

import '../../../../components/chat/chat_bubble_content.dart';
import '../../../../services/media/media_service.dart';
import 'chat_download.dart';
import 'photo_motion.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart';
import '../screens/photo_viewer_screen.dart';

class ImageBubble extends StatefulWidget {
  final ChatMessage msg;
  final bool isMe;
  final int? overrideFileSize;
  final bool showDownloadOverlay;

  const ImageBubble({
    super.key,
    required this.msg,
    required this.isMe,
    this.overrideFileSize,
    this.showDownloadOverlay = true,
  });

  @override
  State<ImageBubble> createState() => _ImageBubbleState();
}

class _ImageBubbleState extends State<ImageBubble> {
  static final _previews = <String, Uint8List>{};
  static bool _clearHookRegistered = false;
  static final _dataUriPrefix = RegExp(r'data:image\/[a-z]+;base64,');
  static const double _bubbleWidth = 216;
  static const double _bubbleHeight = 252;

  File? _localImageFile;
  Uint8List? _senderPreview;
  Uint8List? _thumbBytes;
  bool _isLoading = false;
  bool _checkingLocal = true;

  Uint8List? _preview() {
    final encoded = widget.msg.mediaThumbnail;
    if (encoded == null || encoded.isEmpty || encoded.length > 16384) {
      return null;
    }
    try {
      final existing = _previews[encoded];
      if (existing != null) return existing;
      final bytes = base64Decode(encoded.replaceFirst(_dataUriPrefix, ''));
      if (_previews.length >= 96) _previews.remove(_previews.keys.first);
      return _previews[encoded] = bytes;
    } on FormatException {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    if (!_clearHookRegistered) {
      _clearHookRegistered = true;
      MediaService.registerClearListener(_previews.clear);
    }
    _thumbBytes = _preview();
    if (widget.isMe) {
      _senderPreview = MediaService.pendingPhoto(widget.msg.mediaNonce);
    }
    _loadImage();
  }

  int _generation = 0;
  @override
  void didUpdateWidget(covariant ImageBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.msg;
    final msg = widget.msg;
    final sameRow = old.timelineId == msg.timelineId && old.isMe == msg.isMe;
    if (sameRow && old.text == msg.text) {
      if (!msg.isUploadingPhoto && !_checkingLocal) _senderPreview = null;
      return;
    }
    if (!sameRow || old.mediaNonce != msg.mediaNonce) {
      _senderPreview = null;
    }
    if (widget.isMe) {
      _senderPreview ??= MediaService.pendingPhoto(msg.mediaNonce);
    }
    _isLoading = false;
    _checkingLocal = true;
    _localImageFile = null;
    _thumbBytes = _preview();
    _loadImage();
  }

  Future<void> _loadImage({bool download = false}) async {
    final generation = ++_generation;
    if (download) setState(() => _isLoading = true);
    final file = download
        ? await ChatDownload.open(context, widget.msg)
        : await ChatDownload.local(widget.msg);
    if (!mounted || generation != _generation) return;
    setState(() {
      _checkingLocal = false;
      _localImageFile = file;
      if (file != null || !widget.msg.isUploadingPhoto) _senderPreview = null;
      _isLoading = false;
    });
  }

  void _openViewer() {
    if (_isLoading || _checkingLocal) return;
    if (_localImageFile == null) {
      if (!widget.msg.canDownloadPhoto) return;
      _loadImage(download: true);
      return;
    }

    final file = _localImageFile!;
    final message = widget.msg;
    Navigator.push(
      context,
      photoRoute(context, (_) => PhotoViewerScreen(
          imageFile: file,
          caption: message.mediaCaption,
          heroTag: 'media_${message.id}',
        ), useHero: true),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final caption = widget.msg.mediaCaption;
    final preview = _senderPreview;
    final cacheWidth = widget.showDownloadOverlay
        ? 520
        : (124 * MediaQuery.devicePixelRatioOf(context))
              .ceil()
              .clamp(248, 520)
              .toInt();
    final photo = Stack(
      fit: widget.showDownloadOverlay ? StackFit.loose : StackFit.expand,
      alignment: Alignment.center,
      children: [
        if (preview == null && _thumbBytes != null)
          SizedBox(
            width: _bubbleWidth,
            height: _bubbleHeight,
            child: ClipRect(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: 12,
                  sigmaY: 12,
                  tileMode: TileMode.clamp,
                ),
                child: Image.memory(
                  _thumbBytes!,
                  cacheWidth: 12,
                  cacheHeight: 12,
                  fit: BoxFit.cover,
                  color: Colors.black.withValues(alpha: 0.1),
                  colorBlendMode: BlendMode.srcOver,
                  filterQuality: FilterQuality.none,
                  errorBuilder: (_, _, _) =>
                      const ColoredBox(color: Colors.black12),
                ),
              ),
            ),
          )
        else if (_localImageFile == null && preview == null)
          Container(
            width: _bubbleWidth,
            height: _bubbleHeight,
            color: isDark ? const Color(0xFF2C2C2C) : Colors.black12,
          ),

        // Keep one Image mounted as the preview gives way to the saved file.
        if (_localImageFile != null || preview != null)
          SizedBox(
            key: ValueKey((widget.msg.timelineId, widget.msg.mediaNonce)),
            width: _bubbleWidth,
            height: _bubbleHeight,
            child: Hero(
              tag: 'media_${widget.msg.id}',
              child: Image(
                image: ResizeImage.resizeIfNeeded(
                  cacheWidth,
                  null,
                  preview != null
                      ? MemoryImage(preview)
                      : FileImage(_localImageFile!),
                ),
                frameBuilder: widget.isMe ? null : revealPhoto,
                width: _bubbleWidth,
                height: _bubbleHeight,
                gaplessPlayback: true,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black12),
              ),
            ),
          ),

        // 3. Subtle corner uploading indicator for optimistic outgoing photos
        if (widget.showDownloadOverlay && widget.msg.isUploadingPhoto)
          Positioned(
            right: 10,
            bottom: 10,
            child: UploadProgress([widget.msg]),
          ),

        // 4. Download / Loading Spinner Overlay with file size
        if (_localImageFile == null &&
            widget.showDownloadOverlay &&
            !_checkingLocal &&
            widget.msg.canDownloadPhoto)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.58),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _isLoading
                    ? PhotoProgress(id: widget.msg.mediaNonce)
                    : const Icon(
                        CupertinoIcons.arrow_down_to_line,
                        color: Colors.white,
                        size: 20,
                        semanticLabel: 'Download photo',
                      ),
                if ((widget.overrideFileSize ?? widget.msg.fileSize) > 0) ...[
                  const SizedBox(width: 6),
                  Text(
                    _formatBytes(
                      widget.overrideFileSize ?? widget.msg.fileSize,
                    ),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
    // Gallery cells share their outer clip, download control and tap target.
    if (!widget.showDownloadOverlay) return photo;
    return GestureDetector(
      onTap: _openViewer,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _bubbleWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            photo,
            // Optional Caption Text below image
            if (caption != null && caption.isNotEmpty)
              buildWithAppearanceFontSize(
                context,
                (context, appearanceFontSize) => Padding(
                  padding: const EdgeInsets.only(
                    left: 10,
                    right: 10,
                    top: 8,
                    bottom: 4,
                  ),
                  child: Text(
                    caption,
                    style: TextStyle(
                      fontSize: appearanceFontSize ?? 15,
                      color: context.colors.textPrimary,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
