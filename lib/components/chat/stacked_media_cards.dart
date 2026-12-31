import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import '../../features/chat/presentation/providers/chat_provider.dart'
    as domain;
import '../../features/chat/presentation/screens/photo_viewer_screen.dart';
import '../../features/chat/presentation/widgets/chat_download.dart';
import '../../features/chat/presentation/widgets/image_bubble.dart';
import '../../features/chat/presentation/widgets/photo_motion.dart';
import '../../features/chat/presentation/widgets/rich_attachment_bubbles.dart';
import '../../services/media/album_transfer.dart';
import '../../services/storage/storage_service.dart';

/// A single, fixed-footprint gallery bubble in either chat timeline.
class StackedMediaCards extends StatefulWidget {
  final List<domain.ChatMessage> messages;
  final bool isMe;

  const StackedMediaCards({
    super.key,
    required this.messages,
    required this.isMe,
  });

  @override
  State<StackedMediaCards> createState() => _StackedMediaCardsState();
}

class _StackedMediaCardsState extends State<StackedMediaCards> {
  List<domain.ChatMessage> _missing = const [];
  bool _downloading = false;
  int _downloaded = 0;
  int _generation = 0;
  int _check = 0;
  ValueNotifier<List<domain.ChatMessage>>? _viewer;

  @override
  void initState() {
    super.initState();
    _checkDownloads();
  }

  @override
  void didUpdateWidget(covariant StackedMediaCards oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.messages;
    final next = widget.messages;
    if (old.length != next.length ||
        old.indexed.any(
          (pair) =>
              pair.$2.id != next[pair.$1].id ||
              pair.$2.text != next[pair.$1].text ||
              pair.$2.isUploadingPhoto != next[pair.$1].isUploadingPhoto,
        )) {
      _checkDownloads();
      // Keep an open gallery on the same item as drafts become sent messages.
      final viewer = _viewer;
      if (viewer != null &&
          viewer.value.length == next.length &&
          next.indexed.every((pair) =>
              pair.$2.mediaNonce != null &&
              pair.$2.mediaNonce == viewer.value[pair.$1].mediaNonce)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _viewer == viewer) viewer.value = next;
        });
      }
    }
  }

  Future<void> _checkDownloads() async {
    if (_downloading) return; // Recheck the latest album when the batch finishes.
    final check = ++_check;
    _missing = const [];
    if (widget.messages.any((m) => m.isUploadingPhoto)) return;
    final missing = <domain.ChatMessage>[];
    for (final m in widget.messages) {
      if (!m.canDownloadPhoto) continue;
      final local = await ChatDownload.local(m);
      if (!mounted || check != _check) return;
      if (local == null) missing.add(m);
    }
    if (mounted && missing.isNotEmpty) {
      setState(() => _missing = missing);
    }
  }

  Future<void> _downloadAll() async {
    if (_downloading || _missing.isEmpty) return;
    final batch = _missing;
    final owner = StorageService.getCachedToken('user_id');
    setState(() {
      _downloading = true;
      _downloaded = 0;
    });
    try {
      await transferAlbum(
        batch,
        // Downloads hold ciphertext and plaintext together during decryption.
        // Keep unusually large originals and videos on the single-file path.
        isPhoto: (m) => m.isImage && m.fileSize > 0 && m.fileSize <= 8 * 1024 * 1024,
        transfer: (m, _) async {
          if (!mounted || owner != StorageService.getCachedToken('user_id')) {
            return;
          }
          final file = await ChatDownload.open(context, m);
          if (file != null && mounted) setState(() => _downloaded++);
        },
      );
    } finally {
      if (mounted) {
        setState(() {
          _downloading = false;
          _generation++;
        });
        await _checkDownloads();
      }
    }
  }

  Future<void> _open(BuildContext tile, int index) async {
    if (_viewer != null) return;
    final viewer = _viewer = ValueNotifier(widget.messages);
    await Navigator.of(context).push(
      photoRoute(tile, (_) => ValueListenableBuilder(
          valueListenable: viewer,
          builder: (_, messages, _) =>
              PhotoStackViewerScreen(messages: messages, initialIndex: index),
        )),
    );
    _viewer = null;
    viewer.dispose();
    if (mounted) {
      setState(() => _generation++);
      await _checkDownloads();
    }
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Widget _tile(int slot, int count) {
    final messages = widget.messages;
    final more = slot == 3 && count > 4;
    final index = count == messages.length
        ? slot
        : messages.indexWhere((m) {
            final position = m.album?.index;
            return position == slot ||
                (more && position != null && position > slot);
          });
    final m = index < 0 ? null : messages[index];
    return Expanded(
      child: Semantics(
        button: m != null,
        label: m == null
            ? 'Waiting for item ${slot + 1}'
            : '${m.isVideo ? "Video" : "Photo"} ${slot + 1} of $count',
        child: Builder(builder: (tile) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: m == null ? null : () => _open(tile, index),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: context.colors.inputBackground),
              if (m != null)
                IgnorePointer(
                  child: KeyedSubtree(
                    key: ValueKey((m.timelineId, _generation)),
                    child: m.isVideo
                        ? FileBubble(
                            msg: m,
                            isMe: widget.isMe,
                            showDownloadOverlay: false,
                          )
                        : ImageBubble(
                            msg: m,
                            isMe: widget.isMe,
                            showDownloadOverlay: false,
                          ),
                  ),
                ),
              if (more)
                ColoredBox(
                  color: const Color(0x75000000),
                  child: Center(
                    child: Text(
                      '+${count - 4}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 26,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        )),
      ),
    );
  }

  Widget _downloadButton() {
    final bytes = _missing.fold<int>(0, (sum, m) => sum + m.fileSize);
    final label = _downloading
        ? '$_downloaded/${_missing.length}'
        : _formatBytes(bytes);
    return Semantics(
      button: true,
      label: 'Download album',
      child: GestureDetector(
        onTap: _downloadAll,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xB3000000),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_downloading)
                PhotoProgress(completed: _downloaded, total: _missing.length)
              else
                const Icon(
                  CupertinoIcons.arrow_down_to_line,
                  color: Colors.white,
                  size: 18,
                ),
              if (label.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = albumDisplayCount(widget.messages);
    const gap = SizedBox(width: 2, height: 2);
    Widget pair(int first) =>
        Row(children: [_tile(first, count), gap, _tile(first + 1, count)]);
    return SizedBox(
      width: 248,
      child: AspectRatio(
        aspectRatio: switch (count) {
          2 => 1.5,
          3 => 1.2,
          _ => 1.0,
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(19),
          child: Stack(
            alignment: Alignment.center,
            fit: StackFit.expand,
            children: [
              if (count == 2)
                pair(0)
              else if (count == 3)
                Row(
                  children: [
                    _tile(0, count),
                    gap,
                    Expanded(
                      child: Column(
                        children: [_tile(1, count), gap, _tile(2, count)],
                      ),
                    ),
                  ],
                )
              else
                Column(
                  children: [
                    Expanded(child: pair(0)),
                    gap,
                    Expanded(child: pair(2)),
                  ],
                ),
              if (widget.messages.any((m) => m.isUploadingPhoto))
                Center(child: UploadProgress(widget.messages))
              else if (_missing.isNotEmpty)
                Center(child: _downloadButton()),
            ],
          ),
        ),
      ),
    );
  }
}

// Any slot may arrive first. When revisiting an old, incomplete album (e.g.
// after an unsend), show just the remaining items instead of permanent gaps.
int albumDisplayCount(List<domain.ChatMessage> messages) {
  if (messages.isEmpty || messages.first.isMe) return messages.length;
  final album = messages.first.album;
  if (album == null || messages.length >= album.count) return messages.length;
  final cutoff = DateTime.now().subtract(const Duration(minutes: 10));
  return messages.any((m) => m.timestamp.isAfter(cutoff))
      ? album.count
      : messages.length;
}
