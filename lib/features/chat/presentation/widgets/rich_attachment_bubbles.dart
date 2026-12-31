import 'chat_download.dart';
import 'photo_motion.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import '../../../../components/chat/attachment_picker_sheet.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_filex/open_filex.dart';
import '../../../../services/media/video_thumbnail_service.dart';
import '../screens/photo_viewer_screen.dart';
import '../screens/video_player_screen.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../components/chat/chat_bubble_content.dart';
import '../../../../components/chat/imessage_bubble.dart';
import '../../../../services/media/media_service.dart';
import '../providers/chat_provider.dart';

sealed class PickedAttachment {
  const PickedAttachment();
}

class PickedGallery extends PickedAttachment {
  final List<File> files;
  const PickedGallery(this.files);
}

class PickedFileAttachment extends PickedAttachment {
  final String fileName;
  final String path;
  final Uint8List bytes;
  const PickedFileAttachment({
    required this.fileName,
    required this.path,
    required this.bytes,
  });
}

class AttachmentComposer {
  static const int maxFileBytes = ChatNotifier.maxFileBytes;
  static final _video = RegExp(
    r'\.(mp4|mov|mkv|webm|m4v|avi|3gp)$',
    caseSensitive: false,
  );

  static bool isVideoPath(String path) => _video.hasMatch(path);

  /// Read one item at a time. A null result means it exceeded the size limit.
  static Future<PickedFileAttachment?> readFile(File file, {String? name}) async {
    if (await file.length() > maxFileBytes) return null;
    return PickedFileAttachment(
      fileName: name ?? file.path.split(Platform.pathSeparator).last,
      path: file.path,
      bytes: await file.readAsBytes(),
    );
  }

  static Future<PickedAttachment?> pick(BuildContext context) async {
    final result = await AttachmentPickerSheet.show(context);
    if (!context.mounted || result == null) return null;
    if (result is File) return PickedGallery([result]);
    if (result is List<File>) return PickedGallery(result);
    if (result != AttachmentType.document) return null;
    HapticFeedback.lightImpact();
    return pickDocument(context);
  }

  static Future<PickedFileAttachment?> pickDocument([
    BuildContext? context,
  ]) async {
    final pf = await FilePicker.pickFile();
    if (pf == null || pf.path == null) return null;
    final file = await readFile(File(pf.path!), name: pf.name);
    if (file == null && context != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('File exceeds the 100 MB limit.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    return file;
  }
}

class FileBubble extends StatefulWidget {
  final ChatMessage msg;
  final bool isMe;
  final double width;
  final double height;
  final bool showDownloadOverlay;

  const FileBubble({
    super.key,
    required this.msg,
    required this.isMe,
    this.width = 216,
    this.height = 252,
    this.showDownloadOverlay = true,
  });

  @override
  State<FileBubble> createState() => _FileBubbleState();
}

class _FileBubbleState extends State<FileBubble> {
  static const int _maxDownloadBytes = 100 * 1024 * 1024; // 100 MB
  int _generation = 0;

  bool _isOpening = false;
  bool _isDownloaded = false;
  File? _localFile;
  VideoThumbInfo? _videoThumb;

 

  bool get _isImageFile {
    final name = (widget.msg.fileName ?? '').toLowerCase();
    final url = (widget.msg.mediaUrl ?? '').toLowerCase();
    for (final s in [name, url]) {
      if (s.endsWith('.heic') ||
          s.endsWith('.heif') ||
          s.endsWith('.jpg') ||
          s.endsWith('.jpeg') ||
          s.endsWith('.png') ||
          s.endsWith('.webp')) {
        return true;
      }
    }
    return false;
  }

  bool get _isVideoFile => widget.msg.isVideo;

  @override
  void initState() {
    super.initState();
    _checkLocalStatus();
  }

  @override
  void didUpdateWidget(covariant FileBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.msg;
    final msg = widget.msg;
    final sameRow = old.timelineId == msg.timelineId && old.isMe == msg.isMe;
    if (sameRow && old.text == msg.text) return;
    // Keep the sender's playable clip until the saved copy is available.
    if (!sameRow || !msg.isMe || !msg.isVideo ||
        msg.mediaNonce == null || old.mediaNonce != msg.mediaNonce) {
      _localFile = null;
      _isDownloaded = false;
      _videoThumb = null;
    }
    _checkLocalStatus();
  }

  Future<void> _initVideoPreview(File file) async {
    if (!_isVideoFile) return;
    final info = await VideoThumbnailService.getThumbnail(file.path);
    if (mounted && info != null && _localFile?.path == file.path) {
      setState(() => _videoThumb = info);
    }
  }

  Future<void> _checkLocalStatus() async {
    final generation = ++_generation;
    final msg = widget.msg;
    if (msg.isMe && msg.isVideo && msg.mediaPayload?['pending_upload'] == true) {
      final selected = MediaService.pendingVideo(msg.mediaNonce);
      if (selected != null) {
        _videoThumb ??= VideoThumbnailService.getCached(selected.path);
      }
    }
    final found = await ChatDownload.local(msg);
    if (!mounted ||
        generation != _generation ||
        found == null ||
        _localFile?.path == found.path) {
      return;
    }
    setState(() {
      _localFile = found;
      _isDownloaded = true;
    });
    if (_isVideoFile && _videoThumb == null) _initVideoPreview(found);
  }

  String _formatDuration(Duration d) {
    final totalSec = d.inSeconds;
    final mins = totalSec ~/ 60;
    final secs = totalSec % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return 'Document';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _downloadOrOpenFile() async {
    if (_isOpening) return;
    if (!_isDownloaded && widget.msg.fileSize > _maxDownloadBytes) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('File exceeds the 100 MB download limit.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    setState(() => _isOpening = true);
    try {
      final url = widget.msg.mediaUrl ?? '';
      final name = widget.msg.fileName ?? 'document';

      File? target = _localFile;
      if (target != null && !await target.exists()) {
        target = null;
      }
      if (target == null && url.isEmpty) return;
      if (target == null && !url.startsWith('http') && !url.startsWith('/api/')) {
        final local = File(url);
        if (await local.exists()) target = local;
      } else if (target == null) {
        final nonce = widget.msg.mediaNonce;
        final key = widget.msg.mediaKey;
        if (nonce != null && key != null) {
          if (!mounted) return;
          final dec = await ChatDownload.open(context, widget.msg);
          if (dec == null) return;
          target = dec;
          if (mounted) {
            setState(() {
              _localFile = dec;
              _isDownloaded = true;
            });
            if (_isVideoFile) {
              _initVideoPreview(dec);
            }
          }
        }
      }

      if (target != null) {
        if (_isVideoFile && mounted) {
          await Navigator.of(context).push(
            CupertinoPageRoute<void>(
              builder: (_) => VideoPlayerScreen(
                filePath: target!.path,
                title: name,
              ),
            ),
          );
        } else if (_isImageFile && mounted) {
          await Navigator.of(context).push(
            CupertinoPageRoute<void>(
              builder: (_) => PhotoViewerScreen(
                imageFile: target!,
                caption: name,
                heroTag: 'file_img_${widget.msg.id}',
              ),
            ),
          );
        } else if (mounted) {
          // External viewers need the document extension even after a restart.
          final file = target;
          if (file.path.endsWith('.media') || file.path.endsWith('.dec')) {
            final cacheDir = await MediaService.mediaCacheDir;
            final cleaned = name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
            final safeName = cleaned.length > 110
                ? cleaned.substring(cleaned.length - 110)
                : cleaned;
            final namedFile = File(
              '${cacheDir.path}/open_${file.uri.pathSegments.last}_$safeName',
            );
            if (!await namedFile.exists()) {
              await file.copy(namedFile.path);
            }
            await OpenFilex.open(namedFile.path);
          } else {
            await OpenFilex.open(file.path);
          }
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open document'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isOpening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.msg.fileName ?? 'Document';
    final sizeLabel = _formatBytes(widget.msg.fileSize);
    final isUploading =
        widget.isMe && widget.msg.status == MessageStatus.sending;
    final needsDownload = !isUploading && !_isDownloaded;

    if (_isImageFile) {
      return GestureDetector(
        onTap: isUploading ? null : _downloadOrOpenFile,
        child: ClipRRect(
          borderRadius: widget.showDownloadOverlay ? BorderRadius.circular(18) : BorderRadius.zero,
          child: SizedBox(
            width: widget.width,
            height: widget.height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_localFile != null)
                  Image.file(
                    _localFile!,
                    fit: BoxFit.cover,
                    cacheWidth: 520,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => Container(
                      color: context.colors.inputBackground,
                      child: Center(
                        child: Icon(
                          CupertinoIcons.photo,
                          color: context.colors.textSecondary,
                          size: 36,
                        ),
                      ),
                    ),
                  )
                else
                  Container(color: context.colors.inputBackground),
                if (isUploading && widget.showDownloadOverlay)
                  Center(child: UploadProgress([widget.msg]))
                else if (_isOpening)
                  Center(
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        shape: BoxShape.circle,
                      ),
                      child: const Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  )
                else if (needsDownload && widget.showDownloadOverlay)
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            CupertinoIcons.arrow_down_to_line,
                            color: Colors.white,
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            sizeLabel,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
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
        ),
      );
    }

    if (_isVideoFile) {
      final thumbInfo = _videoThumb;
      final canPreview = _localFile != null;
      final durationLabel =
          thumbInfo != null && thumbInfo.duration > Duration.zero
          ? _formatDuration(thumbInfo.duration)
          : null;

      return GestureDetector(
        onTap: isUploading && !canPreview ? null : _downloadOrOpenFile,
        // The chat bubble or album owns the outline, including the tail.
        child: SizedBox(
            width: widget.width,
            height: widget.height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (thumbInfo != null)
                  Image.file(
                    thumbInfo.thumbFile,
                    fit: BoxFit.cover,
                    cacheWidth: 520,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) =>
                        Container(color: context.colors.inputBackground),
                  )
                else
                  Container(color: context.colors.inputBackground),
                // Subtle dark vignette for play/download button contrast
                Container(color: Colors.black.withValues(alpha: 0.18)),
                if (isUploading && canPreview && widget.showDownloadOverlay)
                  Positioned(
                    right: 10,
                    top: 10,
                    child: UploadProgress([widget.msg]),
                  ),
                Center(
                  child: isUploading && !canPreview
                      ? widget.showDownloadOverlay
                          ? UploadProgress([widget.msg])
                          : const Icon(
                              CupertinoIcons.videocam_fill,
                              color: Colors.white70,
                            )
                      : _isOpening && !canPreview
                      ? Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.6),
                            shape: BoxShape.circle,
                          ),
                          child: const Center(
                            child: SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        )
                      : (needsDownload && widget.showDownloadOverlay)
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(22),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    CupertinoIcons.arrow_down_to_line,
                                    color: Colors.white,
                                    size: 16,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    sizeLabel,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : Container(
                              width: 54,
                              height: 54,
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.58),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                CupertinoIcons.play_fill,
                                color: Colors.white,
                                size: 26,
                              ),
                            ),
                ),
                // Bottom-left duration + size pill
                Positioned(
                  left: 10,
                  bottom: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.62),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          CupertinoIcons.videocam_fill,
                          color: Colors.white,
                          size: 13,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          durationLabel != null
                              ? '$durationLabel · $sizeLabel'
                              : sizeLabel,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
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

    final type = _fileType(name);
    final subtitle = widget.msg.fileSize > 0 ? '$type · $sizeLabel' : type;
    final busy = _isOpening || isUploading;
    final action = isUploading ? 'Uploading' : _isOpening ? 'Downloading' :
        needsDownload ? 'Download' : 'Open';

    return buildWithAppearanceFontSize(context, (context, appearanceFontSize) {
      return Semantics(
        button: true,
        label: '$action $name, $subtitle',
        excludeSemantics: true,
        onTap: busy ? null : _downloadOrOpenFile,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: busy ? null : _downloadOrOpenFile,
          child: IMessageBubble(
            isMe: widget.isMe,
            color: context.colors.bubble(widget.isMe),
            maxWidth: 236,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CustomPaint(
                  painter: const _PaperIcon(),
                  child: SizedBox(
                    width: 36,
                    height: 46,
                    child: Center(
                      child: busy
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2, color: Color(0xFF397ABA),
                              ),
                            )
                          : needsDownload
                              ? const Icon(CupertinoIcons.arrow_down, size: 18, color: Color(0xFF397ABA))
                              : null,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.colors.bubbleText(widget.isMe),
                          fontSize: appearanceFontSize ?? 15,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: widget.isMe ? context.colors.textOnPrimary : context.colors.textSecondary,
                          fontSize: 12,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  String _fileType(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return 'Document';
    final ext = name.substring(dot + 1).toLowerCase();
    return switch (ext) {
      'caf' || 'mp3' || 'm4a' || 'wav' || 'aac' || 'ogg' || 'opus' || 'flac' || 'aiff' => 'Audio Recording',
      'pdf' => 'PDF Document',
      'txt' || 'rtf' => 'Text Document',
      'doc' || 'docx' => 'Word Document',
      'xls' || 'xlsx' || 'csv' => 'Spreadsheet',
      'zip' || 'rar' || '7z' => 'Archive',
      _ => ext.length <= 6 ? '${ext.toUpperCase()} File' : 'Document',
    };
  }
}

class _PaperIcon extends CustomPainter {
  const _PaperIcon();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const fold = 11.0;
    final paper = Path()
      ..moveTo(2, 0)
      ..lineTo(w - fold, 0)
      ..lineTo(w, fold)
      ..lineTo(w, h - 2)
      ..quadraticBezierTo(w, h, w - 2, h)
      ..lineTo(2, h)
      ..quadraticBezierTo(0, h, 0, h - 2)
      ..lineTo(0, 2)
      ..quadraticBezierTo(0, 0, 2, 0)
      ..close();
    canvas.drawShadow(paper, const Color(0x55000000), 3, false);
    canvas.drawPath(paper, Paint()..color = const Color(0xFFFAFAFB));
    final corner = Path()
      ..moveTo(w - fold, 0)
      ..lineTo(w - fold, fold - 2)
      ..quadraticBezierTo(w - fold, fold, w - fold + 2, fold)
      ..lineTo(w, fold)
      ..close();
    canvas.drawShadow(corner, const Color(0x66000000), 1.5, false);
    canvas.drawPath(corner, Paint()..color = const Color(0xFFE1E1E6));
  }

  @override
  bool shouldRepaint(_PaperIcon oldDelegate) => false;
}

class LocationBubble extends StatelessWidget {
  final ChatMessage msg;
  final bool isMe;

  const LocationBubble({super.key, required this.msg, required this.isMe});

  Future<void> _openMap() async {
    final lat = msg.locationLat ?? 0;
    final lng = msg.locationLng ?? 0;
    final uri = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=$lat,$lng',
    );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final label = msg.locationLabel?.isNotEmpty == true
        ? msg.locationLabel!
        : 'Shared Location';
    return buildWithAppearanceFontSize(context, (context, appearanceFontSize) {
      final titleFontSize = appearanceFontSize ?? 14.5;
      return GestureDetector(
        onTap: _openMap,
        child: Container(
          width: 240,
          decoration: BoxDecoration(
            color: context.colors.bubble(isMe),
            borderRadius: BorderRadius.circular(18),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 92,
                width: double.infinity,
                color: const Color(0xFF1A2634),
                child: const Center(
                  child: CircleAvatar(
                    radius: 20,
                    backgroundColor: Color(0xFF22C55E),
                    child: Icon(
                      LucideIcons.mapPin,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pinned Location',
                      style: TextStyle(
                        color: context.colors.bubbleText(isMe),
                        fontSize: titleFontSize,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.colors.bubbleText(isMe).withValues(alpha: 0.7),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

/// Read-only results for previously received polls.
class PollBubble extends StatelessWidget {
  final ChatMessage msg;
  final List<ChatMessage> allMessages;
  final bool isMe;

  const PollBubble({
    super.key,
    required this.msg,
    required this.allMessages,
    required this.isMe,
  });

  @override
  Widget build(BuildContext context) {
    final pollId = msg.pollId ?? msg.id;
    final question = msg.pollQuestion ?? 'Poll';
    final options = msg.pollOptions;

    // Tally latest vote per voter across conversation timeline
    final latestVoteByVoter = <String, int>{};
    for (final m in allMessages) {
      if (m.isDeleted || !m.isPollVote || m.pollId != pollId) continue;
      final index = m.pollVoteOptionIndex;
      if (index != null && index >= 0 && index < options.length) {
        latestVoteByVoter[m.isMe ? 'me' : m.senderId] = index;
      }
    }
    final total = latestVoteByVoter.length;
    final counts = List<int>.filled(options.length, 0);
    for (final index in latestVoteByVoter.values) {
      counts[index]++;
    }

    return buildWithAppearanceFontSize(context, (context, size) {
      final ink = context.colors.bubbleText(isMe);
      return Container(
        width: 256,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: context.colors.bubble(isMe),
          borderRadius: BorderRadius.circular(18),
        ),
        child: DefaultTextStyle(
          style: TextStyle(color: ink, fontSize: size ?? 15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                question,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              for (var i = 0; i < options.length; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Expanded(child: Text(options[i])),
                      if (latestVoteByVoter['me'] == i)
                        Icon(
                          CupertinoIcons.checkmark,
                          color: ink,
                          size: 16,
                          semanticLabel: 'Your vote',
                        ),
                      if (total > 0) ...[
                        const SizedBox(width: 6),
                        Text('${(counts[i] * 100 / total).round()}%'),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                total == 1 ? '1 vote' : '$total votes',
                style: TextStyle(
                  color: ink.withValues(alpha: 0.7),
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}
