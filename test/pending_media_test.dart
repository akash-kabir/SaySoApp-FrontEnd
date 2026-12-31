import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart';
import 'package:sayso_app/services/crypto/crypto_service.dart';
import 'package:sayso_app/services/media/pending_media.dart';

import 'support/test_sodium.dart';

void main() {
  setUpAll(initializeTestSodium);
  test('a reordered upload draft is still recognized and cannot be sent', () {
    final msg = ChatMessage(
      senderId: 'me',
      isMe: true,
      text:
          '{"media_type":"file","pending_upload":true,"sayso_type":"media","url":""}',
    );
    expect(msg.isFile, isTrue);
    expect(PendingMedia.ready(msg.mediaPayload!), isFalse);
  });
  late Directory root;
  late PendingMedia media;
  final clear = Uint8List.fromList(utf8.encode('synthetic attachment'));
  const url = '/api/media/files/test.enc';
  setUp(() async {
    root = await Directory.systemTemp.createTemp('sayso_staged_');
    media = PendingMedia('me', 'group_one', 'client', directory: root);
    addTearDown(() => root.delete(recursive: true));
  });
  for (final kind in ['image', 'audio', 'file', 'video']) {
    test(
      '$kind retries after restart with identical encrypted bytes',
      () async {
        final staged = await media.stage(clear, {
          'media_type': kind,
          'upload_version': 2,
        });
        late Uint8List first;
        await expectLater(
          media.upload(
            staged,
            current: () => true,
            send: (bytes) async {
              first = bytes;
              throw const SocketException('interrupted');
            },
          ),
          throwsA(isA<SocketException>()),
        );
        expect(first, isNot(equals(clear)));
        expect(PendingMedia.ready(staged), isFalse);
        final reopened = PendingMedia(
          'me',
          'group_one',
          'client',
          directory: root,
        );
        final sent = await reopened.upload(
          staged,
          current: () => true,
          send: (bytes) async {
            expect(bytes, first);
            return url;
          },
        );
        expect(sent.containsKey('pending_upload'), isFalse);
        expect(sent.containsKey('upload_version'), isFalse);
        expect(PendingMedia.ready(sent), isTrue);
        expect(
          CryptoService.decryptFileBytes(
            first,
            base64Decode(sent['nonce']),
            base64Decode(sent['media_key']),
          ),
          clear,
        );
        for (final path in [
          '',
          'file:///cache/local',
          '/storage/images/a.jpg',
        ]) {
          expect(PendingMedia.ready({...sent, 'url': path}), isFalse);
        }
      },
    );
  }
  test('cancel and repeated taps cannot publish a late upload', () async {
    final staged = await media.stage(clear, {'media_type': 'file'});
    final started = Completer<void>();
    final done = Completer<String>();
    final first = media.upload(
      staged,
      current: () => true,
      send: (_) async {
        started.complete();
        return done.future;
      },
    );
    await started.future;
    await expectLater(
      media.upload(staged, current: () => true, send: (_) async => url),
      throwsStateError,
    );
    await media.discard();
    done.complete(url);
    await expectLater(first, throwsStateError);
    expect(media.busy, isFalse);
  });
  test(
    'changed audience cancels upload and another peer cannot reuse the file',
    () async {
      final staged = await media.stage(clear, {'media_type': 'file'});
      var current = true;
      await expectLater(
        media.upload(
          staged,
          current: () => current,
          send: (_) async {
            current = false;
            return url;
          },
        ),
        throwsStateError,
      );
      final wrong = PendingMedia('me', 'other', 'client', directory: root);
      await expectLater(
        wrong.upload(staged, current: () => true, send: (_) async => url),
        throwsA(isA<FileSystemException>()),
      );
    },
  );
}
