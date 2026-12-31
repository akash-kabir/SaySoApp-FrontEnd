import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

class VideoPlayerScreen extends StatefulWidget {
  final String filePath;
  final String? title;

  const VideoPlayerScreen({
    super.key,
    required this.filePath,
    this.title,
  });

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  late final VideoPlayerController _controller;
  bool _initialized = false;
  bool _hasError = false;
  bool _showControls = true;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(File(widget.filePath))
      ..initialize().then((_) {
        if (!mounted) return;
        setState(() => _initialized = true);
        _controller.play();
      }).catchError((_) {
        if (mounted) {
          setState(() => _hasError = true);
        }
      });
  }

  void _toggleControls() {
    final next = !_showControls;
    setState(() => _showControls = next);
    SystemChrome.setEnabledSystemUIMode(
      next ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
    );
  }

  void _exitPlayer() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _controller.dispose();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final totalSec = d.inSeconds;
    final hours = totalSec ~/ 3600;
    final mins = (totalSec % 3600) ~/ 60;
    final secs = totalSec % 60;
    final mm = mins.toString().padLeft(hours > 0 ? 2 : 1, '0');
    final ss = secs.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }

  void _togglePlayPause() {
    if (!_initialized) return;
    if (_controller.value.isPlaying) {
      _controller.pause();
    } else {
      if (_controller.value.position >= _controller.value.duration) {
        _controller.seekTo(Duration.zero);
      }
      _controller.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    final aspectRatio = _controller.value.aspectRatio > 0
        ? _controller.value.aspectRatio
        : 16 / 9;

    return PopScope(
      onPopInvokedWithResult: (_, _) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      },
      child: Scaffold(
        backgroundColor: context.colors.scaffoldBackground,
        body: GestureDetector(
          onTap: _toggleControls,
          behavior: HitTestBehavior.opaque,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: _hasError
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.exclamationmark_triangle,
                          color: context.colors.textSecondary,
                          size: 40,
                        ),
                        SizedBox(height: 10),
                        Text(
                          'Could not play video',
                          style: TextStyle(color: context.colors.textSecondary, fontSize: 15),
                        ),
                      ],
                    )
                  : !_initialized
                      ? CupertinoActivityIndicator(
                          radius: 14,
                          color: context.colors.textPrimary,
                        )
                      : RepaintBoundary(
                          child: AspectRatio(
                            aspectRatio: aspectRatio,
                            child: VideoPlayer(_controller),
                          ),
                        ),
            ),

            // Top bar
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AnimatedOpacity(
                opacity: _showControls ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                child: IgnorePointer(
                  ignoring: !_showControls,
                  child: SafeArea(
                    bottom: false,
                    child: Container(
                      color: context.colors.scaffoldBackground.withValues(alpha: 0.88),
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      child: Row(
                        children: [
                          GestureDetector(
                            onTap: _exitPlayer,
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: context.colors.scaffoldBackground.withValues(alpha: 0.86),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                CupertinoIcons.back,
                                color: context.colors.textPrimary,
                                size: 20,
                              ),
                            ),
                          ),
                          if (widget.title != null &&
                              widget.title!.isNotEmpty) ...[
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                widget.title!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: context.colors.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Center Play/Pause button (scoped rebuild via ValueListenableBuilder)
            if (_initialized && !_hasError)
              AnimatedOpacity(
                opacity: _showControls ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                child: IgnorePointer(
                  ignoring: !_showControls,
                  child: Center(
                    child: ValueListenableBuilder<VideoPlayerValue>(
                      valueListenable: _controller,
                      builder: (_, value, _) => GestureDetector(
                        onTap: _togglePlayPause,
                        child: Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: context.colors.scaffoldBackground.withValues(alpha: 0.86),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            value.isPlaying
                                ? CupertinoIcons.pause_fill
                                : CupertinoIcons.play_fill,
                            color: context.colors.textPrimary,
                            size: 30,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // Bottom scrubber (scoped rebuild via ValueListenableBuilder)
            if (_initialized && !_hasError)
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: AnimatedOpacity(
                  opacity: _showControls ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: IgnorePointer(
                    ignoring: !_showControls,
                    child: SafeArea(
                      top: false,
                      child: ValueListenableBuilder<VideoPlayerValue>(
                        valueListenable: _controller,
                        builder: (context, value, _) {
                          final durationMs = value.duration.inMilliseconds;
                          final positionMs = value.position.inMilliseconds
                              .clamp(0, durationMs > 0 ? durationMs : 0);
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: context.colors.scaffoldBackground.withValues(alpha: 0.86),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.max,
                              children: [
                                Text(
                                  _formatDuration(value.position),
                                  style: TextStyle(
                                    color: context.colors.textPrimary,
                                    fontSize: 12,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(
                                      trackHeight: 3,
                                      thumbShape: const RoundSliderThumbShape(
                                        enabledThumbRadius: 6,
                                      ),
                                      overlayShape:
                                          const RoundSliderOverlayShape(
                                            overlayRadius: 12,
                                          ),
                                    ),
                                    child: Slider(
                                      value: durationMs > 0
                                          ? positionMs / durationMs
                                          : 0.0,
                                      activeColor: context.colors.textPrimary,
                                      inactiveColor: context.colors.border,
                                      onChanged: (v) {
                                        if (durationMs > 0) {
                                          _controller.seekTo(
                                            Duration(
                                              milliseconds:
                                                  (v * durationMs).round(),
                                            ),
                                          );
                                        }
                                      },
                                    ),
                                  ),
                                ),
                                Text(
                                  _formatDuration(value.duration),
                                  style: TextStyle(
                                    color: context.colors.textSecondary,
                                    fontSize: 12,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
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
}
