import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/services/api/websocket_service.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'disabling receipts drops queued reads and prevents new offline reads',
    () async {
      final dir = await Directory.systemTemp.createTemp('sayso-privacy-');
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await Hive.openBox('prefs', path: dir.path);
      final reads = await Hive.openBox('pending', path: dir.path);
      addTearDown(() async {
        WebSocketService.disconnect();
        await Hive.close();
        await dir.delete(recursive: true);
      });
      StorageService.userPrefsBox = prefs;
      StorageService.pendingReadsBox = reads;
      await StorageService.saveToken('user_id', 'alice');
      const id = '482d90dc-71c8-4625-9807-98b75bf02130';
      WebSocketService.sendReadAck('bob', [id]);
      await reads.flush();
      expect(reads.get('alice:bob'), [id]);
      await prefs.put('privacy_read_receipts', false);
      WebSocketService.discardPendingReads();
      WebSocketService.sendReadAck('bob', [id]);
      await reads.flush();
      expect(reads.isEmpty, isTrue);
    },
  );

  test(
    'only unconfirmed reads for the active account survive restart',
    () async {
      final dir = await Directory.systemTemp.createTemp('sayso-reads-');
      addTearDown(() async {
        await Hive.close();
        await dir.delete(recursive: true);
      });
      Hive.init(dir.path);
      final key = Hive.generateSecureKey();
      Future<Box> open() =>
          Hive.openBox('reads', encryptionCipher: HiveAesCipher(key));
      final disk = await open();
      final receipts = PendingReceipts()..bind(disk, 'a');
      receipts.add('read_ack', 'peer', ['first', 'second']);
      receipts.add('delivery_ack', 'peer', ['third']);
      receipts.flush((_) => true);
      receipts.confirm({
        'type': 'read_confirmed',
        'peer_id': 'peer',
        'message_ids': ['first'],
      });
      await disk.flush();
      await disk.close();
      final reopened = await open();
      final recovered = PendingReceipts()..bind(reopened, 'b');
      expect(recovered.isEmpty, isTrue);
      recovered.bind(reopened, 'a');
      final writes = <Map<String, dynamic>>[];
      recovered.flush((event) {
        writes.add(event);
        return true;
      });
      expect(writes.single['message_ids'], ['second']);
      recovered.discardReads();
      await reopened.flush();
      expect(reopened.isEmpty, isTrue);
      expect(recovered.isEmpty, isTrue);
    },
  );

  test(
    'legacy receipt writes stop after success and retain unsent batches',
    () {
      final pending = PendingReceipts();
      pending.add('read_ack', 'peer', List.generate(101, (i) => 'm$i'));
      var count = 0;
      pending.flush((_) => ++count == 1, confirmations: false);
      expect(pending.isEmpty, isFalse);
      pending.flush(
        (event) {
          expect(event['message_ids'], ['m100']);
          return true;
        },
        confirmations: false,
        retry: true,
      );
      expect(pending.isEmpty, isTrue);
    },
  );

  test(
    'group delivery survives restart and is independent of read privacy',
    () async {
      final dir = await Directory.systemTemp.createTemp('sayso-group-acks-');
      final box = await Hive.openBox('receipts', path: dir.path);
      addTearDown(() async {
        await box.close();
        await dir.delete(recursive: true);
      });
      final queue = PendingReceipts()..bind(box, 'a');
      queue.add('delivery_ack', 'group_chat', ['one', 'two', 'two']);
      queue.add('read_ack', 'peer', ['three']);
      queue.discardReads();
      queue.confirm({
        'type': 'delivery_confirmed',
        'peer_id': 'group_chat',
        'message_ids': ['one'],
      });
      await box.flush();
      final recovered = PendingReceipts()..bind(box, 'other');
      expect(recovered.isEmpty, isTrue);
      recovered.bind(box, 'a');
      final writes = <Map<String, dynamic>>[];
      recovered.flush((event) {
        writes.add(event);
        return true;
      });
      expect(writes.single, {
        'type': 'delivery_ack',
        'peer_id': 'group_chat',
        'message_ids': ['two'],
      });
      recovered.flush(
        (_) => fail('legacy server'),
        groupDelivery: false,
        retry: true,
      );
      expect(recovered.isEmpty, isTrue);
      expect(box.isEmpty, isTrue);
    },
  );

  test('receipt writes survive a partial flush and reconnect', () {
    final receipts = PendingReceipts();
    final ids = List.generate(101, (i) => 'msg-$i');
    receipts.add('delivery_ack', 'peer', [...ids, ids.first]);
    receipts.add('delivery_ack', 'other', ['last']);
    final sent = <Map<String, dynamic>>[];
    bool send(Map<String, dynamic> event) {
      sent.add(event);
      return true;
    }

    receipts.flush((event) => sent.isEmpty && send(event));
    expect(sent.single['message_ids'], ids.take(100).toList());
    sent.clear();
    receipts.flush(send);
    expect(sent.map((e) => e['peer_id']), ['peer', 'other']);
    expect(sent.first['message_ids'], [ids.last]);
    sent.clear();
    receipts.flush(send);
    expect(sent, isEmpty);
    receipts.confirm({
      'type': 'delivery_confirmed',
      'peer_id': 'peer',
      'message_ids': ids.take(100).toList(),
    });
    receipts.flush(send, retry: true);
    expect(sent.map((e) => e['message_ids']), [
      [ids.last],
      ['last'],
    ]);
    for (final event in sent) {
      receipts.confirm({...event, 'type': 'delivery_confirmed'});
    }
    expect(receipts.isEmpty, isTrue);
  });

  test('read and delivery confirmations are scoped to peer and type', () {
    final receipts = PendingReceipts();
    receipts.add('read_ack', 'peer', []);
    receipts.add('read_ack', '', ['id']);
    expect(receipts.isEmpty, isTrue);
    receipts.add('read_ack', 'peer', ['id']);
    receipts.add('delivery_ack', 'peer', ['id']);
    receipts.confirm({
      'type': 'read_confirmed',
      'peer_id': 'other',
      'message_ids': ['id'],
    });
    receipts.confirm({
      'type': 'delivery_confirmed',
      'peer_id': 'peer',
      'message_ids': ['id'],
    });
    final types = <String>[];
    receipts.flush((event) {
      types.add(event['type'] as String);
      return true;
    }, retry: true);
    expect(types, ['read_ack']);
    receipts.clear();
    expect(receipts.isEmpty, isTrue);
  });
}
