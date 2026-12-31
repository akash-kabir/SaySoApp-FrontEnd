import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/features/chat/presentation/widgets/rich_attachment_bubbles.dart';
import 'package:sayso_app/services/media/attachment_payload.dart';

class _File extends Fake implements File {
  _File(this.size);
  final int size;
  int reads = 0;
  @override
  String get path => 'gallery${Platform.pathSeparator}video.Mp4';
  @override
  Future<int> length() async => size;
  @override
  Future<Uint8List> readAsBytes() async {
    reads++;
    return Uint8List.fromList([1, 2, 3]);
  }
}

void main() {
  test(
    'attachments check the size before reading, including exactly 100 MB',
    () async {
      final large = _File(100 * 1024 * 1024 + 1);
      expect(await AttachmentComposer.readFile(large), isNull);
      expect(large.reads, 0);
      final exact = _File(100 * 1024 * 1024);
      final video = await AttachmentComposer.readFile(exact);
      expect(exact.reads, 1);
      expect(video!.bytes, [1, 2, 3]);
      expect(video.fileName, 'video.Mp4');
      expect(AttachmentComposer.isVideoPath(video.path), isTrue);
      expect(AttachmentComposer.isVideoPath('photo.jpg'), isFalse);
      final document = await AttachmentComposer.readFile(
        exact,
        name: 'Selected.pdf',
      );
      expect(document!.fileName, 'Selected.pdf');
      expect(document.path, exact.path);
    },
  );
  test('staged file and voice metadata preserve the upload contract', () {
    expect(fileFields('clip.mov', 42), {
      'media_type': 'file',
      'file_name': 'clip.mov',
      'file_size': 42,
    });
    expect(voiceFields(2300, [0.1, 0.8]), {
      'media_type': 'audio',
      'duration_ms': 2300,
      'waveforms': [0.1, 0.8],
    });
  });
}
