import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart';
import '../features/chat/presentation/providers/chat_provider.dart';
import '../features/chat/presentation/screens/photo_viewer_screen.dart';
import '../features/chat/presentation/screens/video_player_screen.dart';
import '../features/chat/presentation/widgets/audio_bubble.dart';
import '../features/chat/presentation/widgets/chat_download.dart';
import '../features/chat/presentation/widgets/rich_attachment_bubbles.dart';
import '../services/media/video_thumbnail_service.dart';
import '../services/storage/storage_service.dart';
import '../shared/widgets/empty_state_text.dart';
import '../shared/widgets/chat_prompts.dart';
import '../components/chat/chat_skeleton.dart';

// The profile count and gallery share one local read. No thumbnails are
// decoded or downloaded until a tile becomes visible.
class ContactMediaGrid extends StatelessWidget {
  const ContactMediaGrid({super.key, required this.media, required this.retry});
  final ValueNotifier<Future<List<ChatMessage>>> media;
  final VoidCallback retry;

  static List<ChatMessage> _visuals(List<ChatMessage> items) =>
      items.where((m) => m.isStackableMedia && !m.isDeleted).toList();

  static Widget preview(List<ChatMessage> items) {
    final media = _visuals(items);
    if (media.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width =
              (constraints.maxWidth - 12) / (media.length > 3 ? 3.2 : 3);
          return SizedBox(
            height: (width * .8).clamp(56.0, 132.0),
            child: ListView.separated(
              key: const ValueKey('profile_media_strip'),
              scrollDirection: Axis.horizontal,
              primary: false,
              itemCount: media.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (_, i) => SizedBox(
                width: width,
                child: _MediaTile(
                  key: ValueKey('profile_media_${media[i].id}'),
                  msg: media[i],
                  gallery: media,
                  radius: 15,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  static Future<List<ChatMessage>> load(
    String? peer, {
    bool group = false,
  }) async {
    final owner = StorageService.historyOwner;
    if (peer == null || peer.isEmpty || owner.isEmpty) return [];
    final items = <ChatMessage>[];
    await for (final page in StorageService.historyRepository.batches(
      owner,
      group ? 'group' : 'direct',
      peer,
    )) {
      if (owner != StorageService.historyOwner) return [];
      for (final row in page) {
        if (row['text'] == '[deleted]' || row['isDeleted'] == true) continue;
        final payload = group
            ? row['mediaJson'] ?? row['audioJson'] ?? row['text']
            : row['text'];
        if (payload is! String || !payload.startsWith('{')) continue;
        final msg = ChatMessage.fromMap(
          group
              ? {
                  ...row,
                  'text': payload,
                  'is_me': row['isMe'],
                  'sender_id': row['senderId'],
                }
              : row,
        );
        if (!msg.isDeleted &&
            (msg.isImage || msg.isVideo || msg.isFile || msg.isAudio)) {
          items.add(msg);
        }
      }
    }
    return items.reversed.toList();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: media,
      builder: (_, future, _) => FutureBuilder<List<ChatMessage>>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: retry,
                child: const Text('Couldn’t load media. Retry'),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const ChatSkeleton.media();
          }
          final items = snapshot.requireData;
          if (items.isEmpty) {
            return const EmptyStateText('No shared media yet');
          }
          final gallery = _visuals(items);
          return GridView.builder(
            padding: EdgeInsets.fromLTRB(
              12,
              8,
              12,
              MediaQuery.paddingOf(context).bottom + 16,
            ),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: (MediaQuery.sizeOf(context).width / 140)
                  .round()
                  .clamp(3, 8),
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
            ),
            itemCount: items.length,
            itemBuilder: (_, i) => _MediaTile(
              key: ValueKey('shared_media_tile_${items[i].id}'),
              msg: items[i],
              gallery: gallery,
            ),
          );
        },
      ),
    );
  }
}

class _MediaTile extends StatefulWidget {
  const _MediaTile({
    super.key,
    required this.msg,
    required this.gallery,
    this.radius = 9,
  });
  final List<ChatMessage> gallery;
  final ChatMessage msg;
  final double radius;
  @override
  State<_MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends State<_MediaTile> {
  ChatMessage get msg => widget.msg;
  late Future<File?> _preview = _localPreview();
  bool _opening = false;

  @override
  void didUpdateWidget(_MediaTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.msg.text != msg.text) _preview = _localPreview();
  }

  Future<File?> _localPreview() async {
    final file = await ChatDownload.local(msg);
    if (file == null || !msg.isVideo) return file;
    return (await VideoThumbnailService.getThumbnail(file.path))?.thumbFile;
  }

  Future<void> _open() async {
    if (_opening) return;
    if (!msg.isStackableMedia) {
      await showInfoSheet<void>(
        context: context,
        scrollControlled: false,
        builder: (_) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 32),
            child: Center(
              heightFactor: 1,
              child: msg.isAudio
                  ? AudioBubble(msg: msg, isMe: msg.isMe)
                  : FileBubble(msg: msg, isMe: msg.isMe),
            ),
          ),
        ),
      );
      return;
    }
    setState(() => _opening = true);
    try {
      final file = await ChatDownload.open(context, msg);
      if (file == null || !mounted) return;
      setState(() {
        _preview = _localPreview();
        _opening = false;
      });
      final gallery = widget.gallery;
      final selected = msg;
      await Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => gallery.length > 1
              ? PhotoStackViewerScreen(
                  messages: gallery,
                  initialIndex: gallery.indexOf(selected),
                )
              : selected.isVideo
              ? VideoPlayerScreen(filePath: file.path, title: selected.fileName)
              : PhotoViewerScreen(
                  imageFile: file,
                  caption: selected.mediaCaption,
                  heroTag: 'contact_info_gallery_${selected.id}',
                ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Could not open media')));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Widget _thumbnail() {
    final fallback = Center(
      child: Icon(
        msg.isVideo ? CupertinoIcons.videocam : CupertinoIcons.photo,
        size: 30,
        color: context.colors.textSecondary,
      ),
    );
    return FutureBuilder<File?>(
      future: _preview,
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file != null) {
          return Image.file(
            file,
            fit: BoxFit.cover,
            cacheWidth: 420,
            errorBuilder: (_, _, _) => fallback,
          );
        }
        final encoded = msg.mediaThumbnail?.split(',').last;
        if (encoded != null && encoded.isNotEmpty && encoded.length <= 16384) {
          try {
            return Image.memory(
              base64Decode(encoded),
              fit: BoxFit.cover,
              cacheWidth: 240,
              errorBuilder: (_, _, _) => fallback,
            );
          } on FormatException {
            return fallback;
          }
        }
        return fallback;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = msg.isAudio
        ? 'Voice message'
        : msg.fileName ??
              (msg.isVideo
                  ? 'Video'
                  : msg.isImage
                  ? 'Photo'
                  : 'Document');
    return Semantics(
      label: label,
      button: true,
      child: GestureDetector(
        onTap: _open,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius),
          child: ColoredBox(
            color: colors.inputBackground,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (msg.isStackableMedia)
                  _thumbnail()
                else
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          msg.isAudio
                              ? CupertinoIcons.waveform
                              : CupertinoIcons.doc_text,
                          size: 27,
                          color: colors.primary,
                        ),
                        const SizedBox(height: 7),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (msg.isVideo)
                  const Positioned(
                    left: 7,
                    bottom: 7,
                    child: CircleAvatar(
                      radius: 12,
                      backgroundColor: Colors.black54,
                      child: Icon(
                        CupertinoIcons.play_fill,
                        color: Colors.white,
                        size: 13,
                      ),
                    ),
                  ),
                if (_opening)
                  const ColoredBox(
                    color: Colors.black38,
                    child: Center(
                      child: CupertinoActivityIndicator(color: Colors.white),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
