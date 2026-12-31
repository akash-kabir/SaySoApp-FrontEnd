import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/chat_media.dart';
import 'package:sayso_app/components/chat/stacked_media_cards.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart';
import 'package:sayso_app/features/chat/presentation/screens/photo_viewer_screen.dart';
import 'package:sayso_app/features/chat/presentation/widgets/image_bubble.dart';
import 'package:sayso_app/features/chat/presentation/widgets/chat_download.dart';
import 'package:sayso_app/features/chat/presentation/widgets/photo_motion.dart';
import 'package:sayso_app/services/media/media_service.dart';
import 'package:sayso_app/services/media/transfer_progress.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

ChatMessage photo(String id, MessageStatus status, {bool pending = true}) =>
    ChatMessage(
      id: id,
      senderId: 'sender',
      isMe: true,
      status: status,
      text: jsonEncode({
        'sayso_type': 'media',
        'media_type': 'image',
        'nonce': id,
        'media_key': 'key',
        'url': pending ? '' : 'https://example.invalid/media/$id.enc',
        if (pending) 'pending_upload': true,
      }),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('sayso_photo_ui_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => dir.path);
    FlutterSecureStorage.setMockInitialValues({});
    await StorageService.saveToken('user_id', 'sender');
    await MediaService.mediaCacheDir;
    await MediaService.downloadCache;
  });
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await dir.delete(recursive: true);
  });
  for (final group in [false, true]) {
    Future<void> showMedia(WidgetTester tester, ChatMessage msg) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: buildChatMedia(
                  msg,
                  isMe: true,
                  isGroup: group,
                  allMessages: [msg],
                ),
              ),
            ),
          ),
        );

    testWidgets('group=$group sender keeps the image through upload and ACK', (
      tester,
    ) async {
      final nonce = 'handoff-$group';
      final bytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
        '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      MediaService.rememberPhoto(nonce, bytes);
      addTearDown(() => MediaService.forgetPreview(nonce));
      await showMedia(tester, photo(nonce, MessageStatus.sending));
      final image = find.byType(Image);
      final original = tester.state(image);
      final ready = photo(nonce, MessageStatus.sending, pending: false);
      await tester.runAsync(
        () =>
            MediaService.cacheLocalMedia(ready.mediaUrl!, 'key', nonce, bytes),
      );
      MediaService.forgetPreview(nonce);
      await showMedia(tester, ready);
      expect(tester.state(image), same(original));
      await showMedia(
        tester,
        ready.copyWith(id: 'server', status: MessageStatus.sent),
      );
      expect(tester.state(image), same(original));
      for (var i = 0; i < 40; i++) {
        final src = tester.widget<Image>(image).image as ResizeImage;
        if (src.imageProvider is FileImage) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(tester.state(image), same(original));
      final saved = tester.widget<Image>(image);
      expect((saved.image as ResizeImage).imageProvider, isA<FileImage>());
      expect(saved.gaplessPlayback, isTrue);
      expect(saved.frameBuilder, isNull);
      expect(find.byType(UploadProgress), findsNothing);
    });

    testWidgets(
      'group=$group local video has a frame and play button before upload',
      (tester) async {
        final nonce = 'clip-$group';
        final video = photo(nonce, MessageStatus.sending).copyWith(
          text: jsonEncode({
            'sayso_type': 'media',
            'media_type': 'file',
            'file_name': 'clip.mp4',
            'nonce': nonce,
            'pending_upload': true,
            'url': '',
          }),
        );
        final source = File('${dir.path}/$nonce.mp4');
        final frame = File('${dir.path}/$nonce.png');
        const device = MethodChannel('com.kiazzen.sayso/device');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(device, (call) async {
          if (call.method != 'getVideoThumbnail') return null;
          expect(call.arguments['path'], source.path);
          return {'path': frame.path, 'durationMs': 42000};
        });
        addTearDown(() {
          MediaService.forgetPreview(nonce);
          messenger.setMockMethodCallHandler(device, null);
        });
        await tester.runAsync(() async {
          await source.writeAsBytes([1, 2, 3]);
          await frame.writeAsBytes(
            base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
              '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
            ),
          );
          MediaService.rememberVideo(nonce, source.path);
          expect((await ChatDownload.local(video))?.path, source.path);
          expect(video.text, isNot(contains(source.path)));
        });
        await showMedia(tester, video);
        for (var i = 0; i < 40 && find.byType(Image).evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump();
        }
        expect(find.byType(Image), findsOneWidget);
        expect(find.byIcon(CupertinoIcons.play_fill), findsOneWidget);
        expect(find.byType(UploadProgress), findsOneWidget);
        expect(find.byIcon(CupertinoIcons.arrow_down_to_line), findsNothing);
        final original = tester.state(find.byType(Image));
        MediaService.forgetPreview(nonce);
        expect(await ChatDownload.local(video), isNull);
        final data = {...video.mediaPayload!, 'url': source.path}
          ..remove('pending_upload');
        final ready = video.copyWith(text: jsonEncode(data));
        await showMedia(tester, ready);
        expect(tester.state(find.byType(Image)), same(original));
        await showMedia(
          tester,
          ready.copyWith(id: 'server', status: MessageStatus.sent),
        );
        expect(tester.state(find.byType(Image)), same(original));
        expect(find.byIcon(CupertinoIcons.play_fill), findsOneWidget);
        expect(find.byType(UploadProgress), findsNothing);
      },
    );

    testWidgets('group=$group video and mixed album use live byte progress', (
      tester,
    ) async {
      final video = photo('vid', MessageStatus.sending).copyWith(
        text: jsonEncode({
          'sayso_type': 'media',
          'media_type': 'file',
          'file_name': 'clip.mp4',
          'file_size': 3000,
          'pending_upload': true,
          'nonce': 'vid',
        }),
      );
      final image = photo('img', MessageStatus.sending);
      final picture = image.copyWith(
        text: jsonEncode({...image.mediaPayload!, 'size': 1000}),
      );
      Future<void> show(List<ChatMessage> items) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: buildChatMedia(
                items.first,
                isMe: true,
                isGroup: group,
                allMessages: items,
                stack: items.length > 1 ? items : null,
              ),
            ),
          ),
        ),
      );
      final progress = TransferProgress.active;
      addTearDown(() {
        progress.finish('vid');
        progress.finish('img');
      });
      await show([video]);
      expect(find.text('0%'), findsOneWidget);
      progress.update('vid', 40);
      await tester.pump();
      expect(find.text('40%'), findsOneWidget);
      progress.update('img', 60);
      await show([picture, video]);
      final albumPhoto = tester.state(find.byType(ImageBubble));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('45%'), findsOneWidget);
      progress.update('img', 100);
      await tester.pump();
      expect(find.text('55%'), findsOneWidget);
      final ready = picture.copyWith(
        text: jsonEncode({
          ...picture.mediaPayload!,
          'pending_upload': false,
          'url': '/api/media/files/image',
        }),
      );
      progress.finish('img');
      await show([ready, video]);
      await show([
        ready.copyWith(id: 'saved', status: MessageStatus.sent),
        video,
      ]);
      expect(tester.state(find.byType(ImageBubble)), same(albumPhoto));
      expect(find.text('55%'), findsOneWidget);
      progress.update('vid', 99);
      await tester.pump();
      expect(find.text('99%'), findsOneWidget);
      progress.update('vid', 100);
      await tester.pump();
      expect(find.text('100%'), findsOneWidget);
      await show([video.copyWith(status: MessageStatus.failed)]);
      expect(find.byType(UploadProgress), findsNothing);
      progress.finish('vid');
      await show([video]);
      expect(find.text('0%'), findsOneWidget);
    });

    testWidgets('group=$group, only a missing uploaded photo offers download', (
      tester,
    ) async {
      Future<void> show(ChatMessage msg) => showMedia(tester, msg);
      final download = find.byIcon(CupertinoIcons.arrow_down_to_line);
      final bubble = find.byType(ImageBubble);
      await show(photo('one', MessageStatus.sending));
      final bounds = tester.getRect(bubble);
      expect(find.byType(CupertinoActivityIndicator), findsNothing);
      expect(find.text('0%'), findsOneWidget);
      TransferProgress.active.update('one', 43);
      addTearDown(() => TransferProgress.active.finish('one'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(find.text('43%'), findsOneWidget);
      final ring = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );
      expect(ring.value, closeTo(0.43, .001));
      expect(ring.color, const Color(0xFF007AFF));
      expect(tester.getRect(bubble), bounds);
      expect(download, findsNothing);
      await tester.tap(bubble);
      await tester.pump();
      expect(find.byType(SnackBar), findsNothing);
      await show(photo('one', MessageStatus.failed));
      await tester.pump();
      expect(find.byType(UploadProgress), findsNothing);
      expect(download, findsNothing);
      expect(find.byType(CupertinoActivityIndicator), findsNothing);
      await tester.tap(bubble);
      await tester.pump();
      expect(find.byType(SnackBar), findsNothing);
      await show(photo('one', MessageStatus.sent, pending: false));
      expect(download, findsNothing);
      for (var i = 0; i < 40 && download.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      expect(download, findsOneWidget);
      expect(tester.getRect(bubble), bounds);
    });
  }

  testWidgets('an unsent album never invites a download in the viewer', (
    tester,
  ) async {
    final messages = [
      photo('a', MessageStatus.failed),
      photo('b', MessageStatus.sending),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: StackedMediaCards(messages: messages, isMe: true)),
      ),
    );
    await tester.pump();
    expect(find.byIcon(CupertinoIcons.arrow_down_to_line), findsNothing);
    expect(find.byType(UploadProgress), findsOneWidget);
    await tester.tap(find.byType(ImageBubble).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PhotoStackViewerScreen), findsOneWidget);
    expect(find.text('Upload failed'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.arrow_down_to_line), findsNothing);
  });

  testWidgets('an open album updates when a pending upload fails', (
    tester,
  ) async {
    Future<void> show(MessageStatus status) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StackedMediaCards(
            messages: [
              photo('one', status),
              photo('two', MessageStatus.sending),
            ],
            isMe: true,
          ),
        ),
      ),
    );
    await show(MessageStatus.sending);
    await tester.tap(find.byType(ImageBubble).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PhotoStackViewerScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(PhotoStackViewerScreen),
        matching: find.byType(UploadProgress),
      ),
      findsWidgets,
    );
    await show(MessageStatus.failed);
    await tester.pump();
    await tester.pump();
    expect(find.text('Upload failed'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.arrow_down_to_line), findsNothing);
    await tester.tap(find.byIcon(CupertinoIcons.back));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a staged photo immediately shows the sender preview', (
    tester,
  ) async {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
      '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    MediaService.rememberPhoto('preview', bytes);
    addTearDown(() => MediaService.forgetPreview('preview'));
    await tester.pumpWidget(
      MaterialApp(
        home: ImageBubble(
          msg: photo('preview', MessageStatus.sending),
          isMe: true,
        ),
      ),
    );
    final provider =
        tester.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect((provider.imageProvider as MemoryImage).bytes, same(bytes));
    expect(find.byType(UploadProgress), findsOneWidget);
  });
}
