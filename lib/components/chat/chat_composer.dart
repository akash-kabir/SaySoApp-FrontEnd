import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_colors.dart' show BuildContextColors;
import '../../core/theme/app_palette.dart';
import '../../models/message_format.dart';
import '../../services/audio/audio_recording_service.dart';
import 'reply_thread.dart' show ReplyBackdrop;

/// In a reversed list, the keyboard moves the scroll origin. Keep history
/// anchored to the top while letting the newest messages follow the keyboard.
class ChatScrollPhysics extends AlwaysScrollableScrollPhysics {
  const ChatScrollPhysics({super.parent});

  @override
  ChatScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      ChatScrollPhysics(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final delta = oldPosition.viewportDimension - newPosition.viewportDimension;
    if (delta != 0 &&
        newPosition.axisDirection == AxisDirection.up &&
        newPosition.pixels > 48 &&
        !oldPosition.outOfRange) {
      return (newPosition.pixels + delta)
          .clamp(newPosition.minScrollExtent, newPosition.maxScrollExtent)
          .toDouble();
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}

/// The list paints behind the floating composer. Only its end padding needs to
/// grow with the draft. The jump button and reply wall stay above the input.
class ChatViewport extends StatelessWidget {
  const ChatViewport({
    super.key,
    required this.timeline,
    required this.header,
    required this.jump,
    required this.composer,
    this.thread,
  });

  final Widget Function(double bottomInset) timeline;
  final Widget header, jump, composer;
  final Widget? thread;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, full) => Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, available) {
              final inset = full.maxHeight - available.maxHeight;
              final background = context.colors.scaffoldBackground;
              return Stack(
                clipBehavior: Clip.none,
                fit: StackFit.expand,
                children: [
                  Positioned.fill(bottom: -inset, child: timeline(inset)),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: -inset,
                    height: 48,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              background.withValues(alpha: .85),
                              background.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(top: 0, left: 0, right: 0, child: header),
                  jump,
                  if (thread != null) ...[
                    Positioned.fill(
                      bottom: -inset,
                      child: const ReplyBackdrop(),
                    ),
                    BlockSemantics(child: thread!),
                  ],
                ],
              );
            },
          ),
        ),
        KeyedSubtree(key: const ValueKey('composer'), child: composer),
      ],
    ),
  );
}

typedef VoiceSender = Future<void> Function(AudioRecordingResult result);

class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.onAttach,
    required this.onSend,
    required this.prepareVoice,
    this.onChanged,
    this.selection,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final VoidCallback onAttach;
  final VoidCallback onSend;
  // Capture the intended recipient or group key version before requesting the mic.
  final VoiceSender Function() prepareVoice;
  final ValueChanged<String>? onChanged;
  final Widget? selection;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  late final AppLifecycleListener _lifecycle;
  Timer? _recordTimer;
  int _recordSeconds = 0;
  VoiceSender? _sender;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onPause: _cancelVoiceRecording);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _sender = null;
    if (_recordTimer != null) {
      _recordTimer!.cancel();
      unawaited(AudioRecordingService.cancelRecording());
    }
    super.dispose();
  }

  Future<void> _startVoiceRecording() async {
    if (_busy || _sender != null) return;
    _busy = true;
    _sender = widget.prepareVoice();
    try {
      final started = await AudioRecordingService.startRecording();
      if (!mounted ||
          _sender == null ||
          ModalRoute.of(context)?.isCurrent != true ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) {
        _sender = null;
        if (started) await AudioRecordingService.cancelRecording();
        return;
      }
      if (!started) {
        _sender = null;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not start recording. Check microphone access.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      HapticFeedback.mediumImpact();
      setState(() {
        _recordSeconds = 0;
        _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          setState(() => _recordSeconds++);
        });
      });
    } finally {
      _busy = false;
    }
  }

  Future<void> _cancelVoiceRecording() => _stopVoice(send: false);

  Future<void> _stopVoice({required bool send}) async {
    final sender = _sender;
    _sender = null;
    if (_recordTimer == null) return;
    _recordTimer!.cancel();
    setState(() => _recordTimer = null);
    _busy = true;
    final AudioRecordingResult? result;
    try {
      if (!send || sender == null) {
        await AudioRecordingService.cancelRecording();
        return;
      }
      result = await AudioRecordingService.stopRecording();
    } finally {
      _busy = false;
    }
    if (!mounted || result == null) return;
    HapticFeedback.lightImpact();
    await sender(result);
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
          child:
              widget.selection ??
              (_recordTimer == null
                  ? TextFieldTapRegion(child: _input())
                  : _recording()),
        ),
      ),
    );
  }

  Widget _recording() => Row(
    children: [
      Expanded(
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: context.colors.inputBackground,
            borderRadius: BorderRadius.circular(23),
          ),
          child: Row(
            children: [
              const Icon(
                CupertinoIcons.circle_fill,
                color: Color(0xFFFF453A),
                size: 11,
              ),
              const SizedBox(width: 8),
              Text(
                voiceTime(_recordSeconds),
                style: TextStyle(
                  color: context.colors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: _cancelVoiceRecording,
                child: const Text(
                  'Cancel',
                  style: TextStyle(
                    color: Color(0xFFFF453A),
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(width: 8),
      _ComposerAction(
        send: true,
        label: 'Send voice message',
        onTap: () => _stopVoice(send: true),
      ),
    ],
  );

  Widget _growDraft(Widget field) {
    if (MediaQuery.disableAnimationsOf(context)) return field;
    return AnimatedSize(
      alignment: Alignment.bottomCenter,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOutCubic,
      child: field,
    );
  }

  Widget _input() => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Expanded(
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          decoration: BoxDecoration(
            color: context.colors.inputBackground,
            borderRadius: BorderRadius.circular(23),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: GestureDetector(
                  onTap: widget.onAttach,
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: const BoxDecoration(
                      color: Colors.transparent,
                      shape: BoxShape.circle,
                    ),
                    child: const Center(
                      child: Icon(
                        CupertinoIcons.add,
                        color: AppPalette.primaryDark,
                        size: 22,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                // Grow the pill with the draft. Keep its curved edges and both
                // buttons outside the clip while the keyboard moves.
                child: _growDraft(
                  TextField(
                    controller: widget.controller,
                    focusNode: widget.focusNode,
                    onChanged: widget.onChanged,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    minLines: 1,
                    maxLines: 8,
                    scrollPadding: EdgeInsets.zero,
                    style: TextStyle(
                      color: context.colors.textPrimary,
                      fontSize: 16,
                      height: 1.25,
                    ),
                    decoration: InputDecoration(
                      hintText: widget.hint,
                      hintMaxLines: 1,
                      hintStyle: TextStyle(
                        color: context.colors.textSecondary,
                        fontSize: 16,
                      ),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
      const SizedBox(width: 8),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: widget.controller,
        builder: (context, value, _) {
          final hasText = value.text.trim().isNotEmpty;
          return _ComposerAction(
            send: hasText,
            label: hasText ? 'Send message' : 'Record voice message',
            onTap: hasText
                ? () {
                    if (widget.controller.text.trim().isEmpty) return;
                    HapticFeedback.lightImpact();
                    widget.onSend();
                  }
                : _startVoiceRecording,
          );
        },
      ),
    ],
  );
}

class _ComposerAction extends StatefulWidget {
  const _ComposerAction({
    required this.send,
    required this.label,
    required this.onTap,
  });

  final bool send;
  final String label;
  final VoidCallback onTap;

  @override
  State<_ComposerAction> createState() => _ComposerActionState();
}

class _ComposerActionState extends State<_ComposerAction> {
  bool _pressed = false;

  void _press(bool pressed) {
    if (_pressed != pressed) setState(() => _pressed = pressed);
  }

  static Widget _iconMotion(Widget icon, Animation<double> t) => FadeTransition(
    opacity: t,
    child: RotationTransition(
      turns: Tween<double>(begin: -.05, end: 0).animate(t),
      child: ScaleTransition(
        scale: Tween<double>(begin: .65, end: 1).animate(t),
        child: icon,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 170);
    return Semantics(
      button: true,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? .9 : 1,
          duration: _pressed && !reduced
              ? const Duration(milliseconds: 70)
              : duration,
          curve: _pressed ? Curves.easeOutCubic : Curves.easeOutBack,
          child: AnimatedContainer(
            width: 46,
            height: 46,
            duration: duration,
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: widget.send
                  ? AppPalette.primaryDark
                  : context.colors.inputBackground,
              shape: BoxShape.circle,
            ),
            child: AnimatedSwitcher(
              duration: duration,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: _iconMotion,
              child: Icon(
                widget.send ? CupertinoIcons.arrow_up : CupertinoIcons.mic_fill,
                key: ValueKey(widget.send),
                color: context.colors.bubbleText(widget.send),
                size: widget.send ? 20 : 21,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ChatSelectionBar extends StatelessWidget {
  const ChatSelectionBar({
    super.key,
    required this.onCopy,
    required this.onDelete,
    this.onStar,
    this.onForward,
  });

  final VoidCallback onCopy;
  final VoidCallback onDelete;
  final VoidCallback? onStar;
  final VoidCallback? onForward;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        if (onStar != null)
          _action(context, CupertinoIcons.star, 'Star', onStar!),
        if (onForward != null)
          _action(
            context,
            CupertinoIcons.arrowshape_turn_up_right,
            'Forward',
            onForward!,
          ),
        _action(context, CupertinoIcons.doc_on_doc, 'Copy', onCopy),
        _action(
          context,
          CupertinoIcons.trash,
          'Delete for you',
          onDelete,
          color: const Color(0xFFFF5252),
        ),
      ],
    );
  }

  Widget _action(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback onTap, {
    Color? color,
  }) {
    return Semantics(
      label: label,
      button: true,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: context.colors.inputBackground,
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            color: color ?? context.colors.textPrimary,
            size: 20,
          ),
        ),
      ),
    );
  }
}
