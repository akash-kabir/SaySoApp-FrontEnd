import 'dart:async';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/cupertino.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';

import '../../../../components/chat/imessage_bubble.dart';
import 'chat_download.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart';

class AudioBubble extends StatefulWidget {
  final ChatMessage msg;
  final bool isMe;

  const AudioBubble({super.key, required this.msg, required this.isMe});

  @override
  State<AudioBubble> createState() => _AudioBubbleState();
}

class _AudioBubbleState extends State<AudioBubble> {
  AudioPlayer? _player;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<void>? _completeSub;
  bool _isPlaying = false;
  bool _isLoading = false;
  Duration _position = Duration.zero;
  final _progress = ValueNotifier<double>(0);
  late Duration _totalDuration;
  File? _localAudioFile;
  late List<double> _waveforms = _samples();

  List<double> _samples() {
    final samples = widget.msg.mediaWaveforms;
    return samples == null || samples.isEmpty ? const [0.12] : samples;
  }

  // AudioPlayer reports the real playback position on every frame. Repaint
  // only the waveform, and rebuild the clock once per second.
  void _updatePosition(Duration position) {
    final secondsChanged = _position.inSeconds != position.inSeconds;
    _position = position;
    final total = _totalDuration.inMilliseconds;
    _progress.value = total > 0
        ? (position.inMilliseconds / total).clamp(0.0, 1.0)
        : 0;
    if (secondsChanged && _isPlaying) setState(() {});
  }

  AudioPlayer _ensurePlayer() {
    if (_player != null) return _player!;
    final player = AudioPlayer();
    _player = player;

    _durationSub = player.onDurationChanged.listen((d) {
      if (mounted && d.inMilliseconds > 0) {
        setState(() => _totalDuration = d);
        _updatePosition(_position);
      }
    });

    _stateSub = player.onPlayerStateChanged.listen((state) {
      if (mounted) {
        setState(() {
          _isPlaying = state == PlayerState.playing;
        });
      }
    });

    _positionSub = player.onPositionChanged.listen((pos) {
      if (mounted) _updatePosition(pos);
    });

    _completeSub = player.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() => _isPlaying = false);
        _updatePosition(Duration.zero);
      }
    });

    return player;
  }

  @override
  void initState() {
    super.initState();
    final ms = widget.msg.mediaDurationMs ?? 0;
    _totalDuration = Duration(milliseconds: ms);
    if (ms <= 0) {
      _preloadLocalDuration();
    }
  }

  @override
  void didUpdateWidget(covariant AudioBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.msg.id != widget.msg.id ||
        oldWidget.msg.text != widget.msg.text) {
      _waveforms = _samples();
      _localAudioFile = null;
      _isLoading = false;
      final ms = widget.msg.mediaDurationMs ?? 0;
      _totalDuration = Duration(milliseconds: ms);
      if (ms <= 0) {
        _preloadLocalDuration();
      }
    }
  }

  Future<void> _preloadLocalDuration() async {
    final fileUrl = widget.msg.mediaUrl;
    if (fileUrl == null ||
        fileUrl.startsWith('http') ||
        fileUrl.startsWith('/api/')) {
      return;
    }
    final local = File(fileUrl);
    if (await local.exists()) {
      _localAudioFile = local;
      try {
        await _ensurePlayer().setSourceDeviceFile(local.path);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _durationSub?.cancel();
    _stateSub?.cancel();
    _positionSub?.cancel();
    _completeSub?.cancel();
    _player?.dispose();
    _progress.dispose();
    super.dispose();
  }

  Future<void> _togglePlay() async {
    if (_isLoading) return;
    if (_isPlaying) {
      await _player?.pause();
      return;
    }

    if (_localAudioFile == null) {
      final fileUrl = widget.msg.mediaUrl;
      if (fileUrl != null &&
          !fileUrl.startsWith('http') &&
          !fileUrl.startsWith('/api/')) {
        final local = File(fileUrl);
        if (await local.exists()) {
          _localAudioFile = local;
        }
      }
    }

    if (_localAudioFile == null) {
      final fileUrl = widget.msg.mediaUrl;
      final nonce = widget.msg.mediaNonce;
      final key = widget.msg.mediaKey;

      if (!mounted || fileUrl == null || nonce == null || key == null) return;

      setState(() => _isLoading = true);
      final current = widget.msg;
      final file = await ChatDownload.open(context, current);
      if (!mounted ||
          widget.msg.id != current.id ||
          widget.msg.text != current.text) {
        return;
      }
      setState(() {
        _localAudioFile = file;
        _isLoading = false;
      });

      if (file == null) return;
    }

    await _ensurePlayer().play(DeviceFileSource(_localAudioFile!.path));
  }

  String _formatDuration(Duration d, {bool roundUpPositive = false}) {
    final totalSec = roundUpPositive && d.inMilliseconds > 0
        ? (d.inMilliseconds / 1000).round().clamp(1, 35999)
        : d.inSeconds;
    final minutes = totalSec ~/ 60;
    final seconds = (totalSec % 60).toString().padLeft(2, '0');
    return '${minutes.toString().padLeft(2, '0')}:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final outgoing = widget.isMe;
    final fill = context.colors.bubble(outgoing);
    final ink = context.colors.bubbleText(outgoing);
    final duration = _totalDuration.inMilliseconds;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final time = _isPlaying
        ? _formatDuration(_position)
        : _formatDuration(_totalDuration, roundUpPositive: true);

    return IMessageBubble(
      isMe: outgoing,
      color: fill,
      maxWidth: 246,
      padding: const EdgeInsets.fromLTRB(4, 8, 13, 8),
      child: Row(
        children: [
          Semantics(
            button: true,
            label: _isLoading
                ? 'Loading voice message'
                : _isPlaying
                ? 'Pause voice message'
                : 'Play voice message',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _isLoading ? null : _togglePlay,
              child: SizedBox.square(
                dimension: 48,
                child: Center(
                  child: CircleAvatar(
                    radius: 13,
                    backgroundColor: ink,
                    child: VoicePlaybackIcon(
                      loading: _isLoading,
                      playing: _isPlaying,
                      color: fill,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (details) {
                    if (width <= 0 || duration <= 0) return;
                    final fraction = (details.localPosition.dx / width).clamp(
                      0.0,
                      1.0,
                    );
                    _player?.seek(
                      Duration(milliseconds: (fraction * duration).round()),
                    );
                  },
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: Size(width, 44),
                      painter: WaveformPainter(
                        waveforms: _waveforms,
                        progress: _progress,
                        accent: _isPlaying && !reduced,
                        activeColor: ink,
                        inactiveColor: ink.withValues(
                          alpha: outgoing ? 0.68 : 0.50,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 14),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 72),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                time,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: ink,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class VoicePlaybackIcon extends StatelessWidget {
  const VoicePlaybackIcon({
    super.key,
    required this.loading,
    required this.playing,
    required this.color,
  });

  final bool loading;
  final bool playing;
  final Color color;

  static Widget _transition(Widget child, Animation<double> animation) =>
      FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: .72, end: 1).animate(animation),
          child: child,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final icon = loading
        ? CupertinoActivityIndicator(
            radius: 7,
            color: color,
            animating: !reduced,
          )
        : Padding(
            key: ValueKey(playing),
            padding: EdgeInsets.only(left: playing ? 0 : 2),
            child: Icon(
              playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
              size: 13,
              color: color,
            ),
          );
    if (reduced) return icon;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 150),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: _transition,
      child: icon,
    );
  }
}

class WaveformPainter extends CustomPainter {
  final List<double> waveforms;
  final ValueNotifier<double> progress;
  final bool accent;
  final Color activeColor;
  final Color inactiveColor;

  WaveformPainter({
    required this.waveforms,
    required this.progress,
    required this.accent,
    required this.activeColor,
    required this.inactiveColor,
  }) : super(repaint: progress);

  @override
  void paint(Canvas canvas, Size size) {
    if (waveforms.isEmpty || size.isEmpty) return;
    // Center each sample in its time slot, including very short recordings.
    final count = (size.width / 2.4).round().clamp(2, 96);
    final step = size.width / count;
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = step * 0.56;
    final center = size.height / 2;
    final head = progress.value * count;
    final peak = waveforms.fold<double>(0.5, (p, v) => v > p ? v : p);
    for (int i = 0; i < count; i++) {
      final sample = (i + 0.5) * waveforms.length / count;
      final index = sample.floor();
      final distance = (sample - index - 0.5).abs();
      final amplitude = (waveforms[index] / peak).clamp(0.0, 1.0);
      // Sparse clips have room to taper each measured peak to the baseline.
      final taper = waveforms.length * 5 < count ? 1 - 1.9 * distance : 1.0;
      final played = (head - i).clamp(0.0, 1.0);
      final lift = accent && head > 0 && head < count
          ? (1 - (head - i - .5).abs() / 2.5).clamp(0.0, 1.0)
          : 0.0;
      final half = 0.65 + amplitude * taper * 15 + lift * 2.5;
      final x = (i + 0.5) * step;
      paint.color = played == 0
          ? inactiveColor
          : played == 1
          ? activeColor
          : Color.lerp(inactiveColor, activeColor, played)!;
      canvas.drawLine(
        Offset(x, center - half),
        Offset(x, center + half),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant WaveformPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.accent != accent ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor ||
        oldDelegate.waveforms != waveforms;
  }
}
