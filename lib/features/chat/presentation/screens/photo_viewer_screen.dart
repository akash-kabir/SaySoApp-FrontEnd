import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../services/media/media_service.dart';
import '../../../../services/media/pending_media.dart';
import '../../../../services/media/video_thumbnail_service.dart';
import '../providers/chat_provider.dart';
import '../widgets/chat_download.dart';
import '../widgets/photo_motion.dart';
import 'video_player_screen.dart';

extension PhotoTransfer on ChatMessage {
  bool get isUploadingPhoto => isMe && status == MessageStatus.sending;

  bool get canDownloadPhoto {
    final data = mediaPayload;
    return !isUploadingPhoto && data != null && PendingMedia.ready(data);
  }
}

class PhotoViewerScreen extends StatefulWidget {
  final File imageFile;
  final String? caption;
  final String heroTag;

  const PhotoViewerScreen({
    super.key,
    required this.imageFile,
    this.caption,
    required this.heroTag,
  });

  @override
  State<PhotoViewerScreen> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends State<PhotoViewerScreen> {
  bool _chromeVisible = true;

  void _toggleChrome() {
    setState(() => _chromeVisible = !_chromeVisible);
    SystemChrome.setEnabledSystemUIMode(
      _chromeVisible ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
    );
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (context.isDarkMode ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarColor: context.colors.scaffoldBackground,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness: context.isDarkMode ? Brightness.light : Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: context.colors.scaffoldBackground,
      body: Stack(
        children: [
          // Pinch-to-zoom interactive viewer (tap to toggle immersive preview mode)
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _toggleChrome,
            child: Center(
              child: ZoomablePhoto(
                child: Hero(
                  tag: widget.heroTag,
                  child: Image.file(
                    widget.imageFile,
                    fit: BoxFit.contain,
                    cacheWidth: 2048,
                    gaplessPlayback: true,
                  ),
                ),
              ),
            ),
          ),

          // Top Header Bar
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_chromeVisible,
              child: AnimatedOpacity(
                opacity: _chromeVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        context.colors.scaffoldBackground.withValues(alpha: 0.96),
                        context.colors.scaffoldBackground.withValues(alpha: 0.80),
                        context.colors.scaffoldBackground.withValues(alpha: 0),
                      ],
                      stops: [0.0, 0.6, 1.0],
                    ),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            icon: Icon(CupertinoIcons.back, color: context.colors.textPrimary, size: 28),
                            onPressed: () => Navigator.pop(context),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Bottom Caption
          if (widget.caption != null && widget.caption!.isNotEmpty)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_chromeVisible,
                child: AnimatedOpacity(
                  opacity: _chromeVisible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [context.colors.scaffoldBackground.withValues(alpha: 0.94), context.colors.scaffoldBackground.withValues(alpha: 0)],
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Text(
                        widget.caption!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: context.colors.textPrimary,
                          fontSize: 16,
                        ),
                      ),
                    ),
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

/// Full-screen swipeable gallery for stacked photo messages (opens directly at full size, uncropped).
class PhotoStackViewerScreen extends StatefulWidget {
  final List<ChatMessage> messages;
  final int initialIndex;

  const PhotoStackViewerScreen({
    super.key,
    required this.messages,
    this.initialIndex = 0,
  });

  @override
  State<PhotoStackViewerScreen> createState() => _PhotoStackViewerScreenState();
}

class _PhotoStackViewerScreenState extends State<PhotoStackViewerScreen> {
  late final PageController _pageController;
  late int _currentIndex;
  bool _chromeVisible = true;

  void _toggleChrome() {
    setState(() => _chromeVisible = !_chromeVisible);
    SystemChrome.setEnabledSystemUIMode(
      _chromeVisible ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
    );
  }

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, widget.messages.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentMsg = widget.messages[_currentIndex];
    final caption = currentMsg.mediaCaption;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (context.isDarkMode ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarColor: context.colors.scaffoldBackground,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness: context.isDarkMode ? Brightness.light : Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: context.colors.scaffoldBackground,
      body: Stack(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _toggleChrome,
            child: PageView.builder(
              controller: _pageController,
              itemCount: widget.messages.length,
              onPageChanged: (idx) => setState(() => _currentIndex = idx),
              itemBuilder: (_, idx) => _FullSizePhotoPage(
                key: ValueKey((
                  widget.messages[idx].id,
                  widget.messages[idx].mediaUrl,
                  widget.messages[idx].isUploadingPhoto,
                )),
                msg: widget.messages[idx],
              ),
            ),
          ),

          // Top Header Bar
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_chromeVisible,
              child: AnimatedOpacity(
                opacity: _chromeVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        context.colors.scaffoldBackground.withValues(alpha: 0.96),
                        context.colors.scaffoldBackground.withValues(alpha: 0.80),
                        context.colors.scaffoldBackground.withValues(alpha: 0),
                      ],
                      stops: [0.0, 0.6, 1.0],
                    ),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Row(
                        children: [
                          IconButton(
                            icon: Icon(
                              CupertinoIcons.back,
                              color: context.colors.textPrimary,
                              size: 28,
                            ),
                            onPressed: () => Navigator.pop(context),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${_currentIndex + 1} / ${widget.messages.length}',
                            style: TextStyle(
                              color: context.colors.textPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Bottom Caption
          if (caption != null && caption.isNotEmpty)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_chromeVisible,
                child: AnimatedOpacity(
                  opacity: _chromeVisible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [context.colors.scaffoldBackground.withValues(alpha: 0.94), context.colors.scaffoldBackground.withValues(alpha: 0)],
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Text(
                        caption,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: context.colors.textPrimary, fontSize: 16),
                      ),
                    ),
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

class _FullSizePhotoPage extends StatefulWidget {
  final ChatMessage msg;

  const _FullSizePhotoPage({super.key, required this.msg});

  @override
  State<_FullSizePhotoPage> createState() => _FullSizePhotoPageState();
}

class _FullSizePhotoPageState extends State<_FullSizePhotoPage> {
  File? _file;
  bool _loading = true;
  VideoThumbInfo? _videoThumb;

  @override
  void initState() {
    super.initState();
    _resolve(download: false);
  }

  Future<void> _initVideoPreview(File file) async {
    if (!widget.msg.isVideo) return;
    final info = await VideoThumbnailService.getThumbnail(
      file.path,
      maxDim: 1080,
    );
    if (mounted && info != null) {
      setState(() => _videoThumb = info);
    }
  }

  Future<void> _resolve({required bool download}) async {
    if (download && (_loading || !widget.msg.canDownloadPhoto)) return;
    if (mounted) setState(() => _loading = true);
    final f = download
        ? await ChatDownload.open(context, widget.msg)
        : await ChatDownload.local(widget.msg);
    if (mounted) {
      setState(() {
        _file = f;
        _loading = false;
      });
      if (f != null && widget.msg.isVideo) {
        _initVideoPreview(f);
      }
    }
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    if (_file != null) {
      if (widget.msg.isVideo) {
        return Center(
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (_videoThumb != null)
                Image.file(
                  _videoThumb!.thumbFile,
                  fit: BoxFit.contain,
                  width: double.infinity,
                  height: double.infinity,
                  gaplessPlayback: true,
                )
              else
                CupertinoActivityIndicator(
                  color: context.colors.textPrimary,
                  radius: 14,
                ),
              GestureDetector(
                onTap: () {
                  Navigator.of(context).push(
                    CupertinoPageRoute<void>(
                      builder: (_) => VideoPlayerScreen(
                        filePath: _file!.path,
                        title: widget.msg.fileName ?? 'Video',
                      ),
                    ),
                  );
                },
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    color: context.colors.scaffoldBackground.withValues(alpha: 0.86),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    CupertinoIcons.play_fill,
                    color: Colors.white,
                    size: 32,
                  ),
                ),
              ),
            ],
          ),
        );
      }

      return Center(
        child: ZoomablePhoto(
          child: Image.file(
            _file!,
            frameBuilder: revealPhoto,
            fit: BoxFit.contain,
            width: double.infinity,
            height: double.infinity,
            cacheWidth: 2048,
            gaplessPlayback: true,
          ),
        ),
      );
    }

    if (widget.msg.isUploadingPhoto && widget.msg.isImage) {
      final preview = MediaService.pendingPhoto(widget.msg.mediaNonce);
      if (preview != null) {
        return Center(
          child: ZoomablePhoto(
            child: Image.memory(preview, fit: BoxFit.contain, cacheWidth: 1440),
          ),
        );
      }
    }

    if (widget.msg.isUploadingPhoto) {
      return Center(child: UploadProgress([widget.msg]));
    }
    if (_loading) {
      return Center(
        child: DecoratedBox(
          decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black54),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: PhotoProgress(id: widget.msg.mediaNonce),
          ),
        ),
      );
    }

    if (!widget.msg.canDownloadPhoto) {
      return Center(
        child: Text(
          widget.msg.status == MessageStatus.failed ? 'Upload failed' : 'Media unavailable',
          style: TextStyle(color: context.colors.textSecondary),
        ),
      );
    }
    final sizeLabel = _formatBytes(widget.msg.fileSize);
    final mediaWord = widget.msg.isVideo ? 'video' : 'photo';
    return Center(
      child: GestureDetector(
        onTap: () => _resolve(download: true),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: context.colors.textPrimary.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.arrow_down_to_line,
                color: context.colors.textPrimary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                sizeLabel.isNotEmpty
                    ? 'Download ($sizeLabel)'
                    : 'Download $mediaWord',
                style: TextStyle(
                  color: context.colors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
