import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/features/chat/presentation/providers/groups_provider.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

import 'support/test_sodium.dart';

void main() {
  testWidgets('routine updates coalesce and urgent refresh cancels the timer', (
    tester,
  ) async {
    var calls = 0;
    final inbox = GroupInboxRefresh(() async {
      calls++;
    });
    for (var i = 0; i < 9; i++) {
      inbox.afterBurst();
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(calls, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(calls, 1);
    inbox.afterBurst();
    await inbox.request();
    expect(calls, 2);
    await tester.pump(const Duration(seconds: 2));
    expect(calls, 2);
  });

  test('a group burst shares one refresh and one catch-up request', () async {
    final first = Completer<void>();
    var calls = 0;
    final inbox = GroupInboxRefresh(() async {
      if (++calls == 1) await first.future;
    });
    final active = inbox.request();
    for (var i = 0; i < 51; i++) {
      expect(inbox.request(), same(active));
    }
    expect(calls, 1);
    first.complete();
    await active;
    expect(calls, 2);
    await inbox.request();
    expect(calls, 3);
  });

  test('a failed refresh never blocks a later reconnect', () async {
    var calls = 0;
    final inbox = GroupInboxRefresh(() async {
      if (++calls == 1) throw StateError('network unavailable');
    });
    await expectLater(inbox.request(), throwsStateError);
    await inbox.request();
    expect(calls, 2);
  });

  const group = 'group_one';
  final start = DateTime.utc(2026, 1, 1);
  String time(int index) =>
      start.add(Duration(microseconds: index)).toIso8601String();

  Map<String, dynamic> page(int first, int last, {int read = 0}) => {
    'messages': [
      for (int i = first; i <= last; i++)
        {
          'id': 'post_$i',
          'sender_id': 'peer',
          'receiver_id': group,
          'created_at': time(i),
          'encrypted_payload': '{"text":"message $i"}',
        },
    ],
    'last_read_at': time(read),
    'has_more': first > 1,
  };

  test('51 unread posts replay to the saved boundary before read', () async {
    final saved = <String>{};
    var calls = 0;
    final latest = await GroupsService.replayGroupHistory(
      group,
      'me',
      {},
      fetch: (path) async {
        final params = Uri.parse(path).queryParameters;
        calls++;
        if (calls == 1) return page(52, 101, read: 50);
        expect(calls, 2);
        expect(params['before_id'], 'post_52');
        expect(params['before'], time(52));
        return page(2, 51, read: 50);
      },
      save: (rows) async {
        for (final row in rows) {
          saved.add(row['id'] as String);
        }
      },
    );
    expect(latest, 'post_101');
    expect(calls, 2);
    expect(saved, containsAll([for (int i = 51; i <= 101; i++) 'post_$i']));
  });

  test('the last page must commit before a read target is returned', () {
    var pages = 0;
    return expectLater(
      GroupsService.replayGroupHistory(
        group,
        'me',
        {},
        fetch: (_) async => ++pages == 1 ? page(2, 51) : page(1, 1),
        save: (rows) async {
          if (rows.first['id'] == 'post_1') throw StateError('disk full');
        },
      ),
      throwsStateError,
    );
  });

  test('an ignored cursor cannot loop or clear unread posts', () async {
    int calls = 0;
    final target = await GroupsService.replayGroupHistory(
      group,
      'me',
      {},
      fetch: (_) async {
        expect(++calls, lessThanOrEqualTo(2));
        return page(2, 51);
      },
      save: (_) async {},
    );
    expect(target, isNull);
  });

  test('replay recovers when group keys arrive after history', () async {
    await initializeTestSodium();
    final dir = await Directory.systemTemp.createTemp('sayso_replay_');
    final box = await Hive.openBox('prefs', path: dir.path);
    StorageService.userPrefsBox = box;
    addTearDown(() async {
      await box.deleteFromDisk();
      await dir.delete(recursive: true);
    });
    final key = base64Encode(Hive.generateSecureKey());
    await box.put('grp_key_$group', key);
    final data = page(1, 1);
    data['messages'].first['encrypted_payload'] = GroupsService.encryptEnvelope(
      group,
      '{"text":"recovered"}',
    )!;
    await box.delete('grp_key_$group');
    final saved = <String>[];
    final target = await GroupsService.replayGroupHistory(
      group,
      'me',
      {},
      fetch: (_) async => data,
      refreshKeys: () => box.put('grp_key_$group', key),
      save: (rows) async => saved.add(rows.single['text'] as String),
    );
    expect(target, 'post_1');
    expect(saved, ['recovered']);
  });

  test('missing decryption key leaves unread posts pending', () async {
    final data = page(1, 3);
    for (final row in data['messages']) {
      row['encrypted_payload'] = '{"sayso_type":"grp_e2ee"}';
    }
    var refreshes = 0;
    final target = await GroupsService.replayGroupHistory(
      group,
      'me',
      {},
      fetch: (_) async => data,
      refreshKeys: () async {
        refreshes++;
      },
      save: (_) async => fail('must not save an unreadable placeholder'),
    );
    expect(refreshes, 1);
    expect(target, isNull);
  });
}
