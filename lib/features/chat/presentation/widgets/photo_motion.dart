import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import '../../../../core/theme/app_colors.dart' show BuildContextColors;
import '../../../../services/media/transfer_progress.dart';
import '../providers/chat_provider.dart' show ChatMessage, MessageStatus;

/// Fade only a newly decoded frame. Cached photos appear immediately.
Widget revealPhoto(BuildContext context, Widget image, int? frame, bool sync) {
  if (sync || MediaQuery.disableAnimationsOf(context)) return image;
  return AnimatedOpacity(
    duration: const Duration(milliseconds: 155),
    opacity: frame == null ? 0 : 1,
    child: image,
  );
}

/// One ring per outgoing bubble, including mixed photo and video albums.
class UploadProgress extends StatelessWidget {
  const UploadProgress(this.items, {super.key});
  final List<ChatMessage> items;

  int _percent() {
    var total = 0;
    var transferred = 0;
    for (final item in items) {
      final bytes = item.fileSize > 0 ? item.fileSize : 1;
      total += bytes;
      if (item.status == MessageStatus.failed) continue;
      final uploaded =
          item.mediaUrl?.isNotEmpty == true &&
          item.mediaPayload?['pending_upload'] != true;
      final percent = uploaded || item.status != MessageStatus.sending
          ? 100
          : TransferProgress.active[item.mediaNonce] ?? 0;
      transferred += bytes * percent;
    }
    return total == 0 ? 0 : transferred ~/ total;
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final blue = context.colors.primary;
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: Color(0xB3000000),
          shape: BoxShape.circle,
        ),
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: SizedBox.square(
            dimension: 38,
            child: ListenableBuilder(
              listenable: TransferProgress.active,
              builder: (context, _) {
                final percent = _percent();
                return Semantics(
                  label: 'Upload progress',
                  value: '$percent%',
                  excludeSemantics: true,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(end: percent / 100),
                          duration: reduced
                              ? Duration.zero
                              : const Duration(milliseconds: 140),
                          curve: Curves.easeOut,
                          builder: (_, value, _) => CircularProgressIndicator(
                            value: value,
                            strokeWidth: 3,
                            strokeCap: StrokeCap.round,
                            backgroundColor: Colors.white24,
                            color: blue,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(4),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '$percent%',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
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
    );
  }
}

class PhotoProgress extends StatelessWidget {
  const PhotoProgress({super.key, this.id, this.completed, this.total});
  final String? id;
  final int? completed;
  final int? total;

  @override
  Widget build(BuildContext context) {
    if (total != null && total! > 0 && completed != null) {
      return _indicator(
        context,
        completed! == 0 ? null : completed! * 100 ~/ total!,
      );
    }
    return ListenableBuilder(
      listenable: TransferProgress.active,
      builder: (context, _) => _indicator(context, TransferProgress.active[id]),
    );
  }

  Widget _indicator(BuildContext context, int? percent) {
    if (percent == null) {
      return CupertinoActivityIndicator(
        animating: !MediaQuery.disableAnimationsOf(context),
        color: Colors.white,
        radius: 9,
      );
    }
    return SizedBox.square(
      dimension: 36,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CircularProgressIndicator(
              value: percent / 100,
              strokeWidth: 2,
              backgroundColor: Colors.white24,
              color: Colors.white,
            ),
          ),
          ExcludeSemantics(
            child: FittedBox(
              child: Text(
                '$percent%',
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Start at the selected tile even when the full-size file is still loading.
Route<void> photoRoute(
  BuildContext source,
  WidgetBuilder builder, {
  bool useHero = false,
}) {
  final tile = source.findRenderObject()! as RenderBox;
  final center = tile.localToGlobal(tile.size.center(Offset.zero));
  final reduced = MediaQuery.disableAnimationsOf(source);
  return PageRouteBuilder<void>(
    opaque: false,
    barrierColor: Colors.black38,
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 240),
    reverseTransitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 180),
    pageBuilder: (context, _, _) => _PullToClose(child: builder(context)),
    transitionsBuilder: (context, animation, _, child) {
      final size = MediaQuery.sizeOf(context);
      final progress = Curves.easeOutCubic.transform(animation.value);
      return Opacity(
        opacity: progress,
        child: useHero
            ? child
            : Transform.translate(
                offset: (center - size.center(Offset.zero)) * (1 - progress),
                child: Transform.scale(
                  scale: 0.25 + 0.75 * progress,
                  child: child,
                ),
              ),
      );
    },
  );
}

class _PullToClose extends StatefulWidget {
  const _PullToClose({required this.child});
  final Widget child;

  @override
  State<_PullToClose> createState() => _PullToCloseState();
}

class _PullToCloseState extends State<_PullToClose> {
  int _pointers = 0;
  Offset? _start;
  double _offset = 0;
  bool zoomed = false;

  void _move(PointerMoveEvent event) {
    final start = _start;
    if (start == null) return;
    final delta = event.position - start;
    if (_offset == 0) {
      if (delta.distance < 12) return;
      if (delta.dy < delta.dx.abs() * 1.5) {
        _start = null;
        return;
      }
    }
    setState(() => _offset = (delta.dy - 12).clamp(0, double.infinity));
  }

  void _reset() {
    _start = null;
    if (_offset != 0) setState(() => _offset = 0);
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    // Observe only. PageView and InteractiveViewer own swipes and pinches.
    return Listener(
      onPointerDown: (event) {
        if (++_pointers == 1 && !zoomed) {
          _start = event.position;
        } else {
          _reset();
        }
        zoomed = false;
      },
      onPointerMove: _move,
      onPointerCancel: (_) {
        _pointers--;
        _reset();
      },
      onPointerUp: (_) {
        _pointers--;
        if (_offset > height * 0.18 &&
            ModalRoute.isCurrentOf(context) == true) {
          Navigator.pop(context);
        } else {
          _reset();
        }
      },
      child: AnimatedSlide(
        offset: Offset(0, _offset / height),
        duration: _start != null || MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 165),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

class ZoomablePhoto extends StatefulWidget {
  const ZoomablePhoto({super.key, required this.child});
  final Widget child;

  @override
  State<ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<ZoomablePhoto> {
  final _transform = TransformationController();

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    // Check the touched page only. A zoomed sibling may still be cached.
    onPointerDown: (_) {
      context.findAncestorStateOfType<_PullToCloseState>()?.zoomed =
          _transform.value.getMaxScaleOnAxis() > 1.01;
    },
    child: InteractiveViewer(
      transformationController: _transform,
      maxScale: 4.5,
      child: widget.child,
    ),
  );
}
