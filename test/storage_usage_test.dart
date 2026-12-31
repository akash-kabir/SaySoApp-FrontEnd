import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/services/storage/history_repository.dart';
import 'package:sayso_app/services/storage/storage_usage.dart';

void main() {
  test('phone storage preserves byte totals and bar proportions', () {
    final usage = phoneStorageBreakdown(
      totalPhoneBytes: 1000,
      availablePhoneBytes: 350,
      saysoBytes: 100,
    );
    expect(usage.hasPhoneStats, isTrue);
    expect(usage.usedPhoneBytes, 650);
    expect(usage.otherBytes, 550);
    expect(usage.freeBytes, 350);
    expect((usage.saysoFlex, usage.otherFlex, usage.freeFlex), (100, 550, 350));

    final tiny = phoneStorageBreakdown(
      totalPhoneBytes: 1000,
      availablePhoneBytes: 0,
      saysoBytes: 1,
    );
    expect((tiny.saysoFlex, tiny.otherFlex, tiny.freeFlex), (16, 984, 0));
    final full = phoneStorageBreakdown(
      totalPhoneBytes: 1000,
      availablePhoneBytes: 0,
      saysoBytes: 1000,
    );
    expect((full.saysoFlex, full.otherFlex, full.freeFlex), (980, 0, 20));
  });

  test('missing phone stats preserve both fallback bar widths', () {
    for (final size in [0, 100]) {
      final usage = phoneStorageBreakdown(
        totalPhoneBytes: 0,
        availablePhoneBytes: 0,
        saysoBytes: size,
      );
      expect(usage.hasPhoneStats, isFalse);
      expect(usage.saysoFlex, size == 0 ? 20 : 150);
      expect(usage.otherFlex, 0);
      expect(usage.freeFlex, 1000 - usage.saysoFlex);
    }
  });

  test(
    'cache scan includes nested files and flags only sizes above 5 MB',
    () async {
      final root = await Directory.systemTemp.createTemp('sayso_scan_');
      addTearDown(() => root.delete(recursive: true));
      const limit = 5 * 1024 * 1024;
      final separator = Platform.pathSeparator;
      final nested = await Directory('${root.path}${separator}nested').create();
      final large = File('${nested.path}${separator}large');
      await File('${root.path}/exact').writeAsBytes(Uint8List(limit));
      await large.writeAsBytes(Uint8List(limit + 1));
      final scan = await measureDeviceStorage(
        cacheFolders: () async => [root],
        readStorageStats: () async => {'saysoBytes': 1},
      );
      expect(scan.mediaBytes, 2 * limit + 1);
      expect(scan.saysoTotal, scan.mediaBytes);
      expect(scan.largeCandidates, {large.path: limit + 1});
    },
  );

  test('platform and cache measurements can independently fail', () async {
    final native = await measureDeviceStorage(
      cacheFolders: () async => throw FileSystemException(),
      readStorageStats: () async => {
        'saysoBytes': 125,
        'totalBytes': 500,
        'availableBytes': 250,
      },
    );
    expect(
      (native.saysoTotal, native.totalPhone, native.availablePhone),
      (125, 500, 250),
    );
    final missing = await measureDeviceStorage(
      cacheFolders: () async => [],
      readStorageStats: () async => throw UnsupportedError('no stats'),
    );
    expect(
      (missing.saysoTotal, missing.totalPhone, missing.availablePhone),
      (0, 0, 0),
    );
  });

  group('storage history', () {
    late Directory root;
    late HistoryRepository repo;
    late StorageUsage usage;
    late File saved;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('sayso_usage_');
      Hive.init(root.path);
      repo = HistoryRepository(
        indexBox: await Hive.openBox('index'),
        pagesBox: await Hive.openLazyBox('pages'),
      );
      saved = await File('${root.path}/saved.media').writeAsString('saved');
      usage = StorageUsage(
        owner: 'me',
        repo: repo,
        mediaCacheDir: () async => root,
        cachedMedia: (url, key, nonce) async => url == 'saved' ? saved : null,
      );
    });

    tearDown(() async {
      await Hive.close();
      await root.delete(recursive: true);
    });

    Row media(String id, Map<String, String> fields) => {
      'id': id,
      'timestampMs': 1,
      'text': jsonEncode({'sayso_type': 'media', ...fields}),
    };

    test(
      'counts only owner history and resolves local, saved and legacy labels',
      () async {
        await repo.upsertBatch('me', 'direct', 'd', [
          media('1', {'local_path': 'photo', 'media_type': 'image'}),
          media('2', {
            'url': 'saved',
            'key': 'key',
            'nonce': 'nonce',
            'file_name': 'report.pdf',
          }),
        ]);
        await repo.upsertBatch('me', 'group', 'g', [
          {
            'id': '3',
            'timestampMs': 1,
            'audioJson': media('3', {
              'url': 'old/voice',
              'media_type': 'audio',
            })['text'],
          },
        ]);
        await repo.upsertBatch('another', 'direct', 'x', [media('4', {})]);
        expect(usage.countHistory(), (
          directThreads: 1,
          groupThreads: 1,
          totalMessages: 3,
        ));
        final files = await usage.largeFiles(
          {
            'misc.media': 1,
            'photo': 4,
            '${root.path}/voice.dec': 2,
            saved.path: 3,
          },
          {'d': (name: 'Friend', avatar: '')},
        );
        expect(files.map((f) => f.title), [
          'Photo',
          'report.pdf',
          'Voice message',
          'Media file',
        ]);
        expect(files.map((f) => f.subtitle), [
          'Friend',
          'Friend',
          'Group',
          'Cached media',
        ]);
        expect(largeFileBytes(files), 10);
      },
    );

    test(
      'counts downloaded paths once per chat and returns the largest five',
      () async {
        const fields = {'url': 'saved', 'media_key': 'key', 'nonce': 'nonce'};
        await repo.upsertBatch('me', 'direct', 'd', [
          media('1', fields),
          media('2', fields),
          {'id': '3', 'text': '{"sayso_type":', 'timestampMs': 1},
          media('4', {'local_path': saved.path}),
        ]);
        for (var i = 1; i <= 5; i++) {
          await File('${root.path}/$i.dec').writeAsString('x' * i);
          await repo.upsertBatch('me', 'group', 'g$i', [
            {
              'id': 'a',
              'timestampMs': 1,
              'mediaJson': media('a', fields)['text'],
            },
            media('b', {'url': 'old/$i'}),
          ]);
        }
        final chats = await usage.topChats({
          'g5': (name: 'Team', avatar: 'avatar'),
        });
        expect(chats.map((c) => c.mediaBytes), [10, 9, 8, 7, 6]);
        expect(chats.map((c) => c.mediaCount), everyElement(2));
        expect((chats.first.name, chats.first.avatarUrl), ('Team', 'avatar'));
      },
    );
  });
}
