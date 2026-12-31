import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart';
import 'package:sayso_app/features/chat/presentation/providers/conversations_provider.dart';
import 'package:sayso_app/features/contacts/domain/contact_model.dart';
import 'package:sayso_app/features/contacts/peer_profile.dart';
import 'package:sayso_app/models/group_confirmation.dart';
import 'package:sayso_app/services/api/websocket_service.dart';
import 'package:sayso_app/services/crypto/crypto_service.dart';
import 'package:sayso_app/services/media/transfer_progress.dart';
import 'package:sayso_app/services/storage/message_outbox.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

import 'support/test_sodium.dart';

class _Inbox extends ConversationsNotifier {
  @override
  List<Conversation> build() => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const owner = 'me';
  late Directory root;
  late String key;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('sayso-direct-history-');
    Hive.init(root.path);
    StorageService.userPrefsBox = await Hive.openBox('prefs');
    StorageService.contactsBox = await Hive.openBox('contacts');
    StorageService.messagesBox = await Hive.openBox('messages');
    StorageService.historyIndexBox = await Hive.openBox('index');
    StorageService.historyPagesBox = await Hive.openLazyBox('pages');
    StorageService.pendingReadsBox = await Hive.openBox('reads');
    StorageService.messageOutboxBox = await Hive.openBox('outbox');
    FlutterSecureStorage.setMockInitialValues({});
    await StorageService.saveToken('user_id', owner);
    await initializeTestSodium();
    key = await CryptoService.getMyPublicKey();
    await StorageService.messagesBox.put('deleted_msg_ids', ['hidden']);
  });

  tearDownAll(() async {
    WebSocketService.disconnect();
    CryptoService.clearKeyCache();
    await StorageService.historyRepository.flush();
    await Hive.close();
    await root.delete(recursive: true);
  });

  test('a burst shares one exact profile lookup and rejects a mismatched ID', () async {
    var calls = 0;
    await http.runWithClient(() async {
      final results = await Future.wait([
        for (var i = 0; i < 9; i++) peerProfile(owner, 'burst-peer'),
      ]);
      expect(calls, 1);
      expect(results.every((peer) => peer?.identityPublicKey == key), isTrue);
      expect(await peerProfile(owner, 'burst-peer'), isNull);
      expect(await peerProfile('wrong-owner', 'burst-peer'), isNull);
      expect(calls, 2);
    }, () => MockClient((request) async {
      expect(request.url.path, endsWith('/users/burst-peer'));
      calls++;
      return http.Response(jsonEncode({
        'id': calls == 1 ? 'burst-peer' : 'someone-else',
        'identity_public_key': key,
      }), 200);
    }));
  });

  test('the inbox coalesces a burst and flushes the latest preview', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final box = StorageService.userPrefsBox;
    addTearDown(() => box.delete('conversations'));
    final contact = SaysoContact(
      id: 'cache-peer', name: 'Test', avatarUrl: '', phoneHash: '',
      identityPublicKey: key,
    );
    await http.runWithClient(() async {
      final inbox = container.read(conversationsProvider.notifier);
      await inbox.refresh();
      await inbox.flushPreviews();
      final writes = <dynamic>[];
      final sub = box.watch(key: 'conversations').listen((e) => writes.add(e.value));
      addTearDown(sub.cancel);
      for (var i = 1; i <= 9; i++) {
        inbox.onMessageSent(contact, '$i', DateTime.now(), messageId: 'm$i');
      }
      expect(container.read(conversationsProvider).first.lastMessageId, 'm9');
      await inbox.flushPreviews();
      await box.flush();
      expect(writes.length, 2);
      expect(writes.last.first['last_message_id'], 'm9');
    }, () => MockClient((_) async => http.Response('{"conversations":[]}', 200)));
  });

  test('inbox retains group reads that arrive while the group is closed', () async {
    final container = ProviderContainer(
      overrides: [conversationsProvider.overrideWith(_Inbox.new)],
    );
    addTearDown(container.dispose);
    const group = 'group_closed';
    final inbox = container.read(conversationsProvider.notifier);
    await http.runWithClient(
      inbox.refresh,
      () => MockClient((_) async => http.Response('{"conversations":[]}', 200)),
    );
    await inbox.handleSocketEvent({
      'type': 'group_read',
      'group_id': group,
      'message_id': 'post',
      'reader_id': 'reader',
    });
    final receipts = GroupReceipts(group, owner, cache: StorageService.userPrefsBox);
    expect(receipts.readers('post'), {'reader'});
    expect(receipts.readers('unseen'), isEmpty);
    receipts.dispose();
  });

  test('nine burst confirmations followed immediately by delivery persist once', () async {
    const peer = 'burst-peer';
    final history = StorageService.historyRepository;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await history.upsertBatch(owner, 'direct', peer, [
      for (var i = 1; i <= 9; i++)
        {
          'id': 'local-$i',
          'is_me': true,
          'sender_id': owner,
          'text': '$i',
          'timestamp': DateTime.utc(2026, 12, 1, 0, 0, i).toIso8601String(),
          'status': 'sending',
        },
    ]);
    await http.runWithClient(
      () async {
        final inbox = container.read(conversationsProvider.notifier);
        await inbox.refresh();
        await Future.wait([
          for (var i = 1; i <= 9; i++)
            inbox.handleSocketEvent({
              'type': 'message_sent',
              'receiver_id': peer,
              'client_id': 'local-$i',
              'id': 'server-$i',
              'status': 'sent',
            }),
          inbox.handleSocketEvent({
            'type': 'status_update',
            'peer_id': peer,
            'message_ids': [for (var i = 1; i <= 9; i++) 'server-$i'],
            'status': 'delivered',
          }),
        ]);
        final rows = await history.loadLatest(owner, 'direct', peer);
        expect(rows, hasLength(9));
        expect(rows.map((row) => row['status']), everyElement('delivered'));
        expect(rows.singleWhere((row) => row['id'] == 'server-9')['text'], '9');
      },
      () => MockClient((_) async => http.Response('{"conversations":[]}', 200)),
    );
  });

  test('direct gallery publishes one encrypted batch before uploads', () async {
    const peer = 'gallery';
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    addTearDown(() => StorageService.userPrefsBox.delete('conversations'));
    final container = ProviderContainer(
      overrides: [conversationsProvider.overrideWith(_Inbox.new)],
    );
    addTearDown(container.dispose);
    final chat = container.read(chatProvider.notifier);
    final history = StorageService.historyRepository;
    final sizes = <int>[];
    final uploads = <int>[];
    container.listen(chatProvider, (_, value) {
      if (value.messages.isNotEmpty) sizes.add(value.messages.length);
    });
    await http.runWithClient(
      () async {
        await chat.initChat(
          SaysoContact(
            id: peer,
            name: peer,
            phoneHash: '',
            avatarUrl: '',
            identityPublicKey: key,
          ),
        );
        await StorageService.saveToken('access_token', 'test');
        addTearDown(() => StorageService.deleteToken('access_token'));
        final ok = await chat.sendAttachments(
          8,
          (i) async => (
            Uint8List.fromList([i, i + 1]),
            {'media_type': 'image', 'thumbnail': 'preview-$i'},
          ),
        );
        expect(ok, isFalse);
      },
      () => MockClient((request) async {
        if (request.url.path.endsWith('/media/presign')) {
          uploads.add(history.count(owner, 'direct', peer));
        }
        return http.Response('{}', 503);
      }),
    );
    expect(uploads, List.filled(8, 8));
    expect(sizes, isNotEmpty);
    expect(sizes, everyElement(8));
    expect(
      container.read(conversationsProvider).single.lastMessageText,
      'You sent 8 photos',
    );
    final rows = container.read(chatProvider).messages;
    expect(
      rows.map((m) => m.mediaThumbnail),
      List.generate(8, (i) => 'preview-$i'),
    );
    expect(rows.map((m) => m.id).toSet(), hasLength(8));
    expect(rows.map((m) => m.album?.index), List.generate(8, (i) => i));
    for (final row in rows) {
      expect(row.album?.id, rows.first.id);
      expect(row.album?.count, 8);
      expect(row.status, MessageStatus.failed);
      expect(row.mediaPayload?['pending_upload'], isTrue);
      expect(row.mediaKey, isNotEmpty);
      expect(row.mediaUrl, isEmpty);
      expect(TransferProgress.active[row.mediaNonce], isNull);
    }
    await history.flush();
  });

  for (final older in [false, true]) {
    final peer = older ? 'older' : 'initial';
    test(
      '$peer page keeps replies, reactions and deletion markers aligned',
      () async {
        final contact = SaysoContact(
          id: peer,
          name: peer,
          phoneHash: '',
          avatarUrl: '',
          identityPublicKey: key,
        );
        final history = StorageService.historyRepository;
        await history.markDeleted(owner, 'direct', peer, 'removed');
        var connected = true;
        final container = ProviderContainer(
          overrides: [
            conversationsProvider.overrideWith(_Inbox.new),
            chatProvider.overrideWith(() => ChatNotifier(
              sendReaction: (_, _, _) => connected,
            )),
          ],
        );
        addTearDown(container.dispose);
        final chat = container.read(chatProvider.notifier);
        final body = await CryptoService.encryptMessageFromStorage(
          'hello',
          key,
        );
        final reply = await CryptoService.encryptMessageFromStorage(
          jsonEncode({
            'sayso_type': 'reply',
            'text': 'answer',
            'reply_to': {'id': 'sent', 'text': 'hello', 'sender_id': owner},
          }),
          key,
        );
        Map<String, dynamic> row(String id, String payload, int day) => {
          'id': id,
          'sender_id': peer,
          'created_at': DateTime.utc(2026, 1, day).toIso8601String(),
          'encrypted_payload': payload,
        };
        final cursors = <String?>[];
        await http.runWithClient(
          () async {
            await chat.initChat(contact);
            if (older) await chat.loadMoreHistory();
          },
          () => MockClient((request) async {
            if (!request.url.path.endsWith('/messages/$peer')) {
              return http.Response('{}', 200);
            }
            final cursor = request.url.queryParameters['before_id'];
            cursors.add(cursor);
            if (older && cursor == null) {
              return http.Response(
                jsonEncode({
                  'messages': [row('latest', body, 4)],
                  'has_more': true,
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'messages': [
                  {
                    ...row('sent', body, 1),
                    'sender_id': owner,
                    'client_id': 'local',
                    'status': 'read',
                  },
                  row('removed', body, 1),
                  row('hidden', body, 1),
                  row('status-only', '', 1),
                  row('deleted', '[deleted]', 2),
                  row('bad', 'invalid!', 2),
                  row('reply', reply, 3),
                  row('reply', reply, 3),
                ],
                'reactions': [
                  {'message_id': 'reply', 'emoji': '👍'},
                  {'message_id': 'reply', 'emoji': '❤️'},
                  {'message_id': 'deleted', 'emoji': '👍'},
                ],
                'has_more': false,
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );
        expect(cursors, [null, if (older) 'latest']);
        final messages = container.read(chatProvider).messages;
        expect(messages.map((m) => m.id), [
          'sent',
          'deleted',
          'reply',
          if (older) 'latest',
        ]);
        expect(messages.first.clientId, 'local');
        expect(messages.first.status, MessageStatus.read);
        expect(messages[1].isDeleted, isTrue);
        expect(messages[1].reaction, isNull);
        expect(messages[2].text, 'answer');
        expect(messages[2].repliedMessage?.isMe, isTrue);
        expect(messages[2].status, MessageStatus.delivered);
        expect(messages[2].reaction, '❤️');
        final cached = await history.find(owner, 'direct', peer, 'reply');
        expect(cached?['reaction'], '❤️');
        expect(await history.find(owner, 'direct', peer, 'bad'), isNull);
        // Local feedback is synchronous, even before any server echo.
        expect(chat.toggleReaction('reply', '❤️'), isTrue);
        expect(container.read(chatProvider).messages[2].reaction, isNull);
        expect(chat.toggleReaction('reply', '❤️'), isTrue);
        expect(container.read(chatProvider).messages[2].reaction, '❤️');
        connected = false;
        expect(chat.toggleReaction('reply', '❤️'), isFalse);
        expect(container.read(chatProvider).messages[2].reaction, '❤️');
        await history.flush();
      },
    );
  }

  test('inbox commits live messages once and repairs the open chat', () async {
    const peer = 'live';
    final contact = SaysoContact(
      id: peer,
      name: peer,
      phoneHash: '',
      avatarUrl: '',
      identityPublicKey: key,
    );
    final history = StorageService.historyRepository;
    await history.upsertBatch(owner, 'direct', peer, [
      {
        'id': 'repair',
        'text': '[Encrypted message]',
        'sender_id': peer,
        'timestamp': DateTime.utc(2026).toIso8601String(),
        'encrypted_payload': 'bad',
        'is_me': false,
        'is_starred': true,
      },
    ]);
    await history.markDeleted(owner, 'direct', peer, 'removed');
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await http.runWithClient(
      () async {
        final chat = container.read(chatProvider.notifier);
        final inbox = container.read(conversationsProvider.notifier);
        await chat.initChat(contact);
        expect(
          container.read(chatProvider).messages.single.text,
          '[Encrypted message]',
        );
        final row = {
          'type': 'message',
          'sender_id': peer,
          'receiver_id': owner,
          'created_at': DateTime.utc(2026, 1, 2).toIso8601String(),
          'encrypted_payload': await CryptoService.encryptMessageFromStorage(
            jsonEncode({
              'sayso_type': 'reply',
              'text': 'live reply',
              'reply_to': {
                'id': 'original',
                'sender_id': owner,
                'text': 'hello',
              },
            }),
            key,
          ),
        };
        for (final id in ['repair', 'removed', 'new', 'new']) {
          await inbox.handleSocketEvent({...row, 'id': id});
        }
        final messages = container.read(chatProvider).messages;
        expect(messages.map((m) => m.id), ['new', 'repair']);
        expect(messages.last.isStarred, isTrue);
        expect(
          messages.every(
            (m) => m.text == 'live reply' && m.repliedMessage?.isMe == true,
          ),
          isTrue,
        );
        expect(history.count(owner, 'direct', peer), 2);
        expect(container.read(conversationsProvider).single.unreadCount, 0);
        final typing = {
          'type': 'typing',
          'sender_id': peer,
          'receiver_id': owner,
          'is_typing': true,
        };
        await inbox.handleSocketEvent({...typing, 'receiver_id': 'group_other'});
        expect(container.read(typingUsersProvider), isEmpty);
        await StorageService.userPrefsBox.put('local_groups', [
          {'id': 'group_here', 'memberIds': [owner, peer, 'another']},
        ]);
        final groupTyping = {...typing, 'receiver_id': 'group_here'};
        for (final sender in [owner, 'stranger']) {
          await inbox.handleSocketEvent({...groupTyping, 'sender_id': sender});
        }
        expect(container.read(typingUsersProvider), isEmpty);
        await inbox.handleSocketEvent(groupTyping);
        await inbox.handleSocketEvent({...groupTyping, 'sender_id': 'another'});
        expect(container.read(typingUsersProvider), {'group_here': true});
        await inbox.handleSocketEvent(typing);
        await inbox.handleSocketEvent({...row, 'receiver_id': 'group_here'});
        expect(container.read(typingUsersProvider)['group_here'], isTrue);
        await inbox.handleSocketEvent({
          ...groupTyping, 'sender_id': 'another', 'is_typing': false,
        });
        expect(container.read(typingUsersProvider)['group_here'], isNull);
        expect(container.read(typingUsersProvider)[peer], isTrue);
        for (final i in [1, 2, 4, 3, 4, 5]) {
          await inbox.handleSocketEvent({
            ...row,
            'id': 'burst-$i',
            'created_at': DateTime.utc(2026, 1, 2, 0, 0, i).toIso8601String(),
          });
        }
        expect(container.read(typingUsersProvider), isEmpty);
        expect(container.read(chatProvider).messages.map((m) => m.id), [
          'new', 'repair', 'burst-1', 'burst-2', 'burst-3', 'burst-4', 'burst-5',
        ]);
        chat.clearActiveChat();
        await inbox.handleSocketEvent({
          ...row,
          'id': 'closed',
          'created_at': DateTime.utc(2026, 1, 2, 0, 0, 6).toIso8601String(),
        });
        expect(container.read(chatProvider).messages, hasLength(7));
        expect(container.read(conversationsProvider).single.unreadCount, 1);
      },
      () => MockClient(
        (_) async => http.Response('{"messages":[],"conversations":[]}', 200),
      ),
    );
  });

  test(
    'group delivery immediately following send confirmation survives reopening',
    () async {
      const group = 'group_receipt';
      const local = 'tmp-1';
      const server = '458beb2f-1b55-432f-8abd-53e058fc4626';
      final history = StorageService.historyRepository;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await history.upsertBatch(owner, 'group', group, [
        {
          'id': local,
          'senderId': owner,
          'text': 'hi',
          'isMe': true,
          'pending': true,
          'timestampMs': 100,
        },
      ]);
      final updates = <String>[];
      final stream = history.groupConfirmations(owner, group).listen((row) {
        updates.add(row['status'] as String);
      });
      addTearDown(stream.cancel);
      await http.runWithClient(
        () async {
          final inbox = container.read(conversationsProvider.notifier);
          await inbox.refresh();
          final sent = {
            'type': 'message_sent',
            'client_id': local,
            'id': server,
            'receiver_id': group,
            'status': 'sent',
            'created_at': '2026-12-29T13:00:00Z',
          };
          // There is no wait between socket events on a fast connection.
          await Future.wait([
            inbox.handleSocketEvent(sent),
            inbox.handleSocketEvent({
              'type': 'status_update',
              'status': 'delivered',
              'message_ids': [server],
              'peer_id': group,
            }),
          ]);
          await inbox.handleSocketEvent(sent);
          final row = (await history.loadLatest(owner, 'group', group)).single;
          expect(row['id'], server);
          expect(row['clientId'], local);
          expect(row['pending'], isFalse);
          expect(row['status'], 'delivered');
          expect(updates, ['sent', 'delivered']);
        },
        () =>
            MockClient((_) async => http.Response('{"conversations":[]}', 200)),
      );
    },
  );

  test(
    'mutations use the original thread even with duplicate local IDs',
    () async {
      final history = StorageService.historyRepository;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      const group = 'group_test';
      const id = 'same-id';
      for (final (kind, thread) in [
        ('direct', 'a'),
        ('direct', 'b'),
        ('group', group),
      ]) {
        await history.upsertBatch(owner, kind, thread, [
          {'id': id, 'text': 'before', 'timestampMs': 100, 'sender_id': 'b'},
        ]);
      }
      await http.runWithClient(
        () async {
          final inbox = container.read(conversationsProvider.notifier);
          await inbox.refresh();
          Future<void> react(String sender, String receiver, String value) =>
              inbox.handleSocketEvent({
                'type': 'reaction',
                'sender_id': sender,
                'receiver_id': receiver,
                'user_id': 'other',
                'message_id': id,
                'reaction': value,
              });
          await react(owner, 'b', 'first');
          expect(
            (await history.find(owner, 'direct', 'b', id))?['reaction'],
            'first',
          );
          await react('b', owner, 'second');
          await react('a', 'b', 'invalid');
          await react('b', group, 'group');
          expect(
            (await history.find(owner, 'direct', 'a', id))?['reaction'],
            isNull,
          );
          expect(
            (await history.find(owner, 'direct', 'b', id))?['reaction'],
            'second',
          );
          expect(
            (await history.find(owner, 'group', group, id))?['singleReaction'],
            'group',
          );
          await inbox.handleSocketEvent({
            'type': 'delete_message',
            'sender_id': 'b',
            'receiver_id': group,
            'message_id': id,
          });
          expect(history.contains(owner, 'group', group, id), isFalse);
          expect(
            (await history.find(owner, 'direct', 'b', id))?['text'],
            'before',
          );
          await inbox.handleSocketEvent({
            'type': 'delete_message',
            'sender_id': 'b',
            'receiver_id': owner,
            'message_id': id,
          });
          expect(
            (await history.find(owner, 'direct', 'b', id))?['is_deleted'],
            true,
          );
          await history.upsertBatch(owner, 'direct', 'a', [
            {'id': 'legacy', 'text': 'test', 'timestampMs': 101},
          ]);
          await inbox.handleSocketEvent({
            'type': 'reaction',
            'message_id': 'legacy',
            'reaction': 'legacy',
          });
          expect(
            (await history.find(owner, 'direct', 'a', 'legacy'))?['reaction'],
            'legacy',
          );
        },
        () =>
            MockClient((_) async => http.Response('{"conversations":[]}', 200)),
      );
    },
  );

  test(
    'reconnect replays the recovered send unchanged until confirmed',
    () async {
      final phone = CryptoService.generateIdentityKeyPair();
      addTearDown(phone.secretKey.dispose);
      final replacement = base64Encode(phone.publicKey);
      final frames = <(String, String, String?)>[];
      final jobs = StorageService.messageOutboxBox;
      final history = StorageService.historyRepository;
      const peer = 'offline-peer';
      const id = 'offline-send';
      final outbox = MessageOutbox(
        jobs: jobs,
        history: history,
        owner: () => owner,
        connected: () => true,
        encrypt: CryptoService.encryptMessageFromStorage,
        send: (account, receiver, payload, client, recipientKey, mediaId) {
          expect((account, receiver), (owner, peer));
          expect(jobs.get(client)['payload'], payload);
          frames.add((client, payload, recipientKey));
          return true;
        },
      );
      addTearDown(outbox.dispose);
      await outbox.enqueue(
        account: owner,
        peer: peer,
        wireText: 'hello',
        publicKey: key,
        row: {
          'id': id,
          'is_me': true,
          'sender_id': owner,
          'text': 'hello',
          'timestamp': DateTime.now().toIso8601String(),
          'status': 'sending',
        },
      );
      Future<bool> recover(String account, String oldKey, String newKey) =>
          outbox.recoverRecipientKey(
            account: account,
            peer: peer,
            id: id,
            rejectedKey: oldKey,
            currentKey: newKey,
          );
      expect(await recover('another-user', key, replacement), isFalse);
      expect(await recover(owner, key, replacement), isTrue);
      expect(await recover(owner, key, replacement), isFalse);
      expect(frames.map((f) => f.$3), [key, replacement]);
      await outbox.flush();
      expect(frames.last, frames[1]);
      expect(frames.map((f) => f.$1), [id, id, id]);
      await history.applyReceipt(
        owner,
        'direct',
        peer,
        messageId: id,
        serverId: 'accepted',
        status: 'sent',
      );
      expect(await recover(owner, replacement, key), isFalse);
      await outbox.flush();
      expect(frames, hasLength(3));
      expect(jobs.containsKey(id), isFalse);
    },
  );

  test('a reinstall retries only the rejected direct envelope, once', () async {
    final oldPhone = CryptoService.generateIdentityKeyPair();
    final newPhone = CryptoService.generateIdentityKeyPair();
    addTearDown(oldPhone.secretKey.dispose);
    addTearDown(newPhone.secretKey.dispose);
    final oldKey = base64Encode(oldPhone.publicKey);
    final newKey = base64Encode(newPhone.publicKey);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final jobs = StorageService.messageOutboxBox;
    final outbox = MessageOutbox.instance;
    const id = 'pending-reply';
    const peer = 'reinstalled';
    const wire = '{"sayso_type":"reply","text":"hello","reply_to":{"id":"a"}}';
    await http.runWithClient(
      () async {
        final inbox = container.read(conversationsProvider.notifier);
        await inbox.refresh();
        final contact = SaysoContact(
          id: peer,
          name: peer,
          phoneHash: '',
          avatarUrl: '',
          identityPublicKey: oldKey,
        );
        String? activeKey;
        inbox.setActiveChat(() => contact, onKeyChanged: (k) => activeKey = k);
        await outbox.enqueue(
          account: owner,
          peer: peer,
          wireText: wire,
          publicKey: oldKey,
          row: {
            'id': id,
            'is_me': true,
            'sender_id': owner,
            'text': 'hello',
            'timestamp': DateTime.now().toIso8601String(),
            'status': 'sending',
          },
        );
        final original = jobs.get(id)['payload'];
        expect(jobs.get(id)['wire'], isNull);
        final event = {
          'type': 'recipient_key_changed',
          'client_id': id,
          'receiver_id': peer,
          'rejected_key': oldKey,
          'recipient_key': newKey,
        };
        for (final invalid in [
          {'client_id': 'other'},
          {'receiver_id': 'someone-else'},
          {'rejected_key': key},
          {'recipient_key': ''},
          {'recipient_key': 'invalid!'},
        ]) {
          await inbox.handleSocketEvent({...event, ...invalid});
          expect(jobs.get(id)['payload'], original);
          expect(activeKey, isNull);
        }
        await inbox.handleSocketEvent(event);
        final sealed = jobs.get(id)['payload'] as String;
        expect(sealed, isNot(original));
        expect(activeKey, newKey);
        expect(jobs.get(id)['key'], newKey);
        expect(
          CryptoService.decryptMessage(
            base64Decode(sealed),
            newPhone.secretKey,
            base64Decode(key),
          ),
          wire,
        );
        await inbox.handleSocketEvent(event);
        expect(jobs.get(id)['payload'], sealed);
        await inbox.handleSocketEvent({
          'type': 'message_sent',
          'receiver_id': peer,
          'client_id': id,
          'id': 'accepted-reply',
          'status': 'sent',
        });
        await inbox.handleSocketEvent({
          ...event,
          'rejected_key': newKey,
          'recipient_key': oldKey,
        });
        expect(jobs.containsKey(id), isFalse);
        expect(
          StorageService.historyRepository.count(owner, 'direct', peer),
          1,
        );
      },
      () => MockClient((_) async => http.Response('{"conversations":[]}', 200)),
    );
  });

  test(
    'socket receipt commits the group send and stops retries once',
    () async {
      const group = 'group_offline';
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final history = StorageService.historyRepository;
      final outbox = MessageOutbox.instance;
      final commits = <Map<String, dynamic>>[];
      final sub = history.groupConfirmations(owner, group).listen(commits.add);
      addTearDown(sub.cancel);
      await http.runWithClient(
        () async {
          final inbox = container.read(conversationsProvider.notifier);
          await inbox.refresh();
          await outbox.enqueueGroup(
            account: owner,
            peer: group,
            payload: 'sealed',
            row: {
              'id': 'temp',
              'isMe': true,
              'senderId': owner,
              'pending': true,
              'text': 'queued',
              'timestampMs': 1000,
            },
          );
          expect(outbox.contains(owner, group, 'temp'), isTrue);
          const receipt = {
            'type': 'message_sent',
            'status': 'sent',
            'receiver_id': group,
            'client_id': 'temp',
            'id': 'final',
            'created_at': '2026-12-01T14:00:00Z',
          };
          await inbox.handleSocketEvent(receipt);
          await inbox.handleSocketEvent(receipt);
          expect(outbox.contains(owner, group, 'temp'), isFalse);
          expect(commits.single['id'], 'final');
          expect(commits.single['pending'], false);
          expect(
            commits.single['timestampMs'],
            DateTime.utc(2026, 12, 1, 14).millisecondsSinceEpoch,
          );
          expect(
            (await history.find(owner, 'group', group, 'temp'))?['id'],
            'final',
          );
          expect(history.count(owner, 'group', group), 1);
        },
        () =>
            MockClient((_) async => http.Response('{"conversations":[]}', 200)),
      );
    },
  );
}
