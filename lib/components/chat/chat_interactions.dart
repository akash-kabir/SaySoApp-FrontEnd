import 'dart:math' show max;
import 'dart:ui' as ui show Image;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_colors.dart' show BuildContextColors;
import '../../models/chat_models.dart';
import '../../models/reply_index.dart';
import 'chat_time_formatter.dart';
import 'chat_header.dart';
import 'chat_skeleton.dart';
import '../../shared/widgets/empty_state_text.dart';
import 'day_header_label.dart';
import 'new_messages_divider.dart';
import 'timeline_bubble.dart' show timelineReaction;
import 'scroll_to_bottom_button.dart';

/// Shared interaction state. The screen owns pagination and read receipts.
mixin ChatInteractions<T extends StatefulWidget> on State<T>, TickerProvider {
  final scrollController = ScrollController();
  final unreadBoundary = UnreadBoundary();
  bool _initialHistory = true;

  void finishInitialHistory() {
    if (mounted && _initialHistory) setState(() => _initialHistory = false);
  }

  // Preserve the list and its controller even while there are no rows.
  Widget historyLayer(Widget timeline, {required bool empty, required double inset}) =>
      Stack(fit: StackFit.expand, children: [
        timeline,
        if (empty)
          Positioned.fill(
            top: ChatHeader.height(context),
            bottom: inset,
            child: _initialHistory
                ? const ChatSkeleton.messages()
                : const EmptyStateText('No messages yet'),
          ),
      ]);

  void noteIncoming(String id) {
    if (replyingToMessage != null) return;
    if (scrollController.hasClients &&
        (scrollController.offset > 48 ||
            menuMessageId != null ||
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed ||
            ModalRoute.of(context)?.isCurrent != true)) {
      unreadBoundary.capture(1, id);
    }
  }

  final _showJump = ValueNotifier(false);
  static const _popDuration = Duration(milliseconds: 220);
  final _entrances = <String, DateTime>{};

  void markNewMessage(String id) {
    if (scrollController.hasClients && scrollController.offset > 48) return;
    final now = DateTime.now();
    _entrances.removeWhere((_, expiry) => expiry.isBefore(now));
    _entrances[id] = now.add(_popDuration);
  }

  final selectedMessageIds = <String>{};
  bool get isSelectionMode => selectedMessageIds.isNotEmpty;
  ChatMessage? replyingToMessage;

  final _menuId = ValueNotifier<String?>(null);
  String? get menuMessageId => _menuId.value;

  // Opening a menu should not rebuild the composer, header or timeline.
  Widget menuLayer(Widget? Function() buildMenu) =>
      ValueListenableBuilder<String?>(
        valueListenable: _menuId,
        builder: (_, id, _) => id == null
            ? const SizedBox.shrink()
            : buildMenu() ?? const SizedBox.shrink(),
      );
  Rect? menuBubbleRect;
  ui.Image? menuPreview;
  Text? menuText;
  double? menuTop;
  Offset? tapDownPosition;

  static const _width = 64.0;
  late final AnimationController _reveal;
  Offset? _origin;
  int? _pointer;
  bool _dragging = false;
  bool get isDraggingTimestamps => _dragging;
  bool get timestampsVisible => _dragging || _reveal.value > 0;

  @override
  void initState() {
    super.initState();
    _reveal = AnimationController(vsync: this, upperBound: _width);
    scrollController.addListener(_checkJump);
  }

  @override
  void dispose() {
    menuPreview?.dispose();
    _menuId.dispose();
    scrollController.dispose();
    _showJump.dispose();
    _reveal.dispose();
    super.dispose();
  }

  void _checkJump() {
    if (scrollController.hasClients) {
      _showJump.value = scrollController.offset > 180;
    }
  }

  bool _jumpQueued = false;

  void scrollToBottom() {
    if (_jumpQueued || !mounted || !scrollController.hasClients) return;
    _jumpQueued = true;
    // Coalesce sends, then use the actual viewport after the draft shrinks.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _jumpQueued = false;
      if (!mounted || !scrollController.hasClients || replyingToMessage != null) return;
      final distance = scrollController.offset;
      if (distance <= 0) return;
      if (MediaQuery.disableAnimationsOf(context) || distance < 2) {
        scrollController.jumpTo(0);
        return;
      }
      final viewport = scrollController.position.viewportDimension;
      if (viewport <= 0) return;
      // Avoid building every intervening row when returning from deep history.
      if (distance > viewport * 2) scrollController.jumpTo(viewport * 1.25);
      scrollController.animateTo(
        0,
        duration: Duration(milliseconds: 150 + (100 * distance / viewport).clamp(0, 110).round()),
        curve: Curves.easeOutCubic,
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Widget jumpButton() => Positioned(
    bottom: 14,
    right: 14,
    child: ValueListenableBuilder<bool>(
      valueListenable: _showJump,
      builder: (context, show, _) => ScrollToBottomButton(
        visible: show && !isSelectionMode && replyingToMessage == null,
        onTap: scrollToBottom,
      ),
    ),
  );

  void showBubbleMenu(ChatMessage message, BuildContext bubble) {
    final box = bubble.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    // A row includes empty space, tails and sometimes a group avatar. Measure
    // the paragraph itself when the menu needs a scrollable text preview.
    if (rect.height > MediaQuery.sizeOf(context).height * .32) {
      Rect? body;
      void locate(Element element) {
        if (body != null) return;
        final widget = element.widget;
        if (widget is Text && widget.data == message.text) {
          final paragraph = element.findRenderObject() as RenderBox;
          body = const EdgeInsets.symmetric(
            horizontal: 13,
            vertical: 8,
          ).inflateRect(paragraph.localToGlobal(Offset.zero) & paragraph.size);
          menuText = widget;
          return;
        }
        element.visitChildren(locate);
      }

      bubble.visitChildElements(locate);
      if (body != null) {
        openContextMenu(message, tapDownPosition ?? rect.center, body);
        return;
      }
    }
    // Preserve the real waveform, line wrapping and group sender label.
    // Only snapshot the tapped row and cap large expanded messages.
    if (box is RenderRepaintBoundary &&
        box.attached &&
        !box.size.isEmpty &&
        box.size.height <= 1600) {
      menuPreview?.dispose();
      menuPreview = box.toImageSync(
        pixelRatio: MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.5),
      );
    }
    openContextMenu(message, tapDownPosition ?? rect.center, rect);
  }

  void openContextMenu(ChatMessage message, Offset tap, [Rect? rect]) {
    if (isSelectionMode) {
      toggleMessageSelection(message.id);
      return;
    }
    HapticFeedback.lightImpact();
    final height = MediaQuery.sizeOf(context).height;
    menuBubbleRect = rect;
    menuTop = tap.dy < 200
        ? tap.dy + 25
        : (tap.dy - 120).clamp(90.0, max(90.0, height - 220));
    _menuId.value = message.id;
  }

  void resetMenu() {
    menuPreview?.dispose();
    menuPreview = null;
    menuText = null;
    menuTop = null;
    menuBubbleRect = null;
    _menuId.value = null;
  }

  void dismissMenu() {
    if (menuMessageId != null) resetMenu();
  }

  void onMessageHold(ChatMessage message) {
    if (isSelectionMode) {
      toggleMessageSelection(message.id);
    } else {
      enterSelectionModeWith(message.id);
    }
  }

  void enterSelectionModeWith(String id) {
    HapticFeedback.mediumImpact();
    setState(() {
      selectedMessageIds
        ..clear()
        ..add(id);
      resetMenu();
      replyingToMessage = null;
    });
  }

  void toggleMessageSelection(String id) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!selectedMessageIds.remove(id)) selectedMessageIds.add(id);
    });
  }

  void clearSelection() {
    // The action that completed the selection already gave feedback.
    setState(selectedMessageIds.clear);
  }

  ChatMessage? replyTarget(
    ReplyIndex index,
    ChatMessage selected,
    VoidCallback close,
  ) {
    final target = index.find(selected.id);
    if (target != null && !target.isDeleted) return target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && replyingToMessage == selected) close();
    });
    return null;
  }

  void copyMessage(ChatMessage msg) {
    Clipboard.setData(ClipboardData(text: msg.text));
    HapticFeedback.lightImpact();
    dismissMenu();
    _showCopied('Copied to clipboard');
  }

  void copySelection(Iterable<String> previews) {
    if (!isSelectionMode) return;
    HapticFeedback.lightImpact();
    final text = previews.where((t) => t.isNotEmpty).join('\n');
    Clipboard.setData(ClipboardData(text: text));
    final count = selectedMessageIds.length;
    _showCopied('$count message${count > 1 ? 's' : ''} copied to clipboard');
    clearSelection();
  }

  void _showCopied(String label) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(label),
        duration: const Duration(seconds: 1),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget reactionBadge(ChatMessage msg, ValueChanged<String> remove) {
    return timelineReaction(context, msg, isSelectionMode: isSelectionMode, remove: remove);
  }

  Widget timestampGestures({required Widget child}) => Listener(
    onPointerDown: (event) {
      if (_pointer != null) return;
      _pointer = event.pointer;
      _origin = event.position;
      _reveal.stop();
    },
    onPointerMove: (event) {
      if (event.pointer != _pointer) return;
      if (!_dragging) {
        final delta = event.position - _origin!;
        if (delta.dx >= -8 || delta.dx.abs() <= delta.dy.abs() * 1.2) return;
        setState(() => _dragging = true);
      }
      _reveal.value = (_reveal.value - event.delta.dx).clamp(0.0, _width);
    },
    onPointerUp: _release,
    onPointerCancel: _release,
    child: child,
  );

  void _release(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _origin = null;
    if (_dragging) setState(() => _dragging = false);
    if (_reveal.value > 0) {
      _reveal.animateBack(
        0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Widget timestampRow({
    required ChatMessage message,
    required Widget child,
    DateTime? day,
    bool startsUnread = false,
    double? bottom,
    ValueChanged<BuildContext>? onLayout,
  }) => ValueListenableBuilder<double>(
    key: ValueKey('row_${message.timelineId}'),
    valueListenable: _reveal,
    builder: (context, reveal, child) {
      onLayout?.call(context);
      final row = Stack(
        clipBehavior: Clip.none,
        alignment: bottom == null
            ? Alignment.centerRight
            : AlignmentDirectional.topStart,
        children: [
          Transform.translate(offset: Offset(-reveal, 0), child: child),
          if (reveal > 0)
            Positioned(
              right: (bottom == null ? 12.0 : 18.0) - (_width - reveal),
              bottom: bottom,
              child: Opacity(
                opacity: (reveal / 42).clamp(0.0, 1.0),
                child: Text(
                  formatDeviceTime(context, message.timestamp),
                  style: TextStyle(
                    color: context.colors.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
        ],
      );
      return day == null && !startsUnread
          ? row
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (day != null) ChatDayHeading(day),
                if (startsUnread) const NewMessagesDivider(),
                row,
              ],
            );
    },
    child: _popIn(message, child),
  );

  Widget _popIn(ChatMessage message, Widget child) {
    final id = message.timelineId;
    final expiry = _entrances[id];
    if (expiry == null) return child;
    if (expiry.isBefore(DateTime.now()) ||
        MediaQuery.disableAnimationsOf(context)) {
      _entrances.remove(id);
      return child;
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: _popDuration,
      onEnd: () => _entrances.remove(id),
      builder: (_, t, bubble) => Transform.translate(
        offset: Offset(0, 12 * (1 - Curves.easeOutCubic.transform(t))),
        child: Transform.scale(
          alignment: message.isMe
              ? Alignment.bottomRight
              : Alignment.bottomLeft,
          scale: 0.88 + 0.12 * Curves.easeOutBack.transform(t),
          child: bubble,
        ),
      ),
      child: child,
    );
  }
}
