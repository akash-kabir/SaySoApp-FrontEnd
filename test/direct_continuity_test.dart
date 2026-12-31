import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sayso_app/features/chat/presentation/providers/conversations_provider.dart';
import 'package:sayso_app/features/chat/presentation/providers/groups_provider.dart';
import 'package:sayso_app/features/contacts/domain/contact_model.dart';
import 'package:sayso_app/services/api/settings_sync_service.dart';
import 'package:sayso_app/services/api/websocket_service.dart';
import 'package:sayso_app/services/crypto/crypto_service.dart';
import 'package:sayso_app/services/notification/background_delivery.dart';
import 'package:sayso_app/services/notification/notification_reply.dart';
import 'package:sayso_app/services/storage/message_outbox.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

import 'support/test_sodium.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const owner = '11111111-1111-4111-8111-111111111111';
  const peer = '22222222-2222-4222-8222-222222222222';
  const id = '33333333-3333-4333-8333-333333333333';
  const push = {
    'type': 'message',
    'message_id': id,
    'sender_id': peer,
    'receiver_id': owner,
  };
  late Directory root;
  late Map<String, dynamic> groupEvent;
  const group = 'group_44444444-4444-4444-8444-444444444444';
  late Map<String, String> keys;
  late Map<String, dynamic> event;
  late BackgroundDelivery inbox;
  late SaysoContact contact;
  late String testRecipientIdentity;
  setUpAll(() async {
    final sodium = await initializeTestSodium();
    final from = sodium.crypto.box.keyPair(), to = sodium.crypto.box.keyPair();
    keys = {
      'user_id': owner,
      'access_token': 'access',
      'refresh_token': 'refresh',
      'hive_encryption_key': base64UrlEncode(Hive.generateSecureKey()),
      'e2ee_priv_$owner': base64Encode(to.secretKey.extractBytes()),
      'e2ee_pub_$owner': base64Encode(to.publicKey),
    };
    contact = SaysoContact(
      id: peer,
      phoneHash: '',
      name: 'Tester',
      avatarUrl: '',
      identityPublicKey: base64Encode(from.publicKey),
    );
    event = {
      'id': id,
      'receiver_id': owner,
      'sender_id': peer,
      'sender_key': contact.identityPublicKey,
      'sender_name': 'Tester',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'encrypted_payload': base64Encode(
        CryptoService.encryptMessage(
          'saved message',
          from.secretKey,
          to.publicKey,
        ),
      ),
    };
    final groupKey = CryptoService.generateMediaKey();
    final blob = CryptoService.encryptFileBytes(
      utf8.encode('group hello'),
      groupKey,
    );
    groupEvent = {
      ...event,
      'receiver_id': group,
      'key_version': 2,
      'key_sender': contact.identityPublicKey,
      'wrapped_key': base64Encode(
        CryptoService.encryptMessage(
          base64Encode(groupKey),
          from.secretKey,
          to.publicKey,
        ),
      ),
      'encrypted_payload': jsonEncode({
        'sayso_type': 'grp_e2ee',
        'key_version': 2,
        'cipher': base64Encode(blob.cipherBytes),
        'nonce': base64Encode(blob.nonce),
      }),
    };
    testRecipientIdentity = base64Encode(from.secretKey.extractBytes());
    from.secretKey.dispose();
    to.secretKey.dispose();
    root = await Directory.systemTemp.createTemp('sayso-incoming-');
    inbox = BackgroundDelivery(
      directory: root,
      read: (name) async => keys[name],
    );
    Hive.init(root.path);
    StorageService.userPrefsBox = await Hive.openBox('prefs');
    StorageService.historyIndexBox = await Hive.openBox('index');
    StorageService.historyPagesBox = await Hive.openLazyBox('pages');
    StorageService.contactsBox = await Hive.openBox('contacts');
    StorageService.messagesBox = await Hive.openBox('messages');
    StorageService.pendingReadsBox = await Hive.openBox('reads');
    FlutterSecureStorage.setMockInitialValues(
      {...keys}..remove('access_token'),
    );
    await StorageService.saveToken('user_id', owner);
  });
  tearDownAll(() async {
    WebSocketService.disconnect();
    await Hive.close();
    await root.delete(recursive: true);
  });
  test(
    'panel replies enter only the intended encrypted outbox and history',
    () async {
      final history = StorageService.historyRepository;
      final jobs = await Hive.openBox('panel_jobs');
      final outbox = MessageOutbox(
        jobs: jobs,
        history: history,
        owner: () => owner,
        connected: () => false,
        encrypt: CryptoService.encryptInIsolate,
        send: (_, _, _, _, _, _) => throw StateError('offline'),
      );
      const room = 'group_inline';
      const directText = 'direct reply ✨';
      const groupText = 'group answer 🐦';
      final time = DateTime.now();
      final id1 = MessageOutbox.newId();
      final id2 = MessageOutbox.newId();
      final key = 'grp_key_$room';
      try {
        await NotificationReply.queueDirect(
          outbox,
          owner,
          contact,
          id1,
          directText,
          time,
        );
        final direct = jobs.get(id1);
        expect(direct['peer'], peer);
        expect(direct['wire'], isNull);
        expect(direct['payload'], isNot(contains(directText)));
        expect(
          await CryptoService.openBackgroundMessage(
            direct['payload'],
            keys['e2ee_pub_$owner']!,
            testRecipientIdentity,
          ),
          directText,
        );
        expect(
          (await history.find(owner, 'direct', peer, id1))?['text'],
          directText,
        );
        expect(
          await NotificationReply.queueGroup(
            outbox,
            owner,
            room,
            id2,
            groupText,
            time,
          ),
          isNull,
        );
        expect(jobs.containsKey(id2), isFalse);
        await StorageService.userPrefsBox.put(
          key,
          base64Encode(CryptoService.generateMediaKey()),
        );
        await NotificationReply.queueGroup(
          outbox,
          owner,
          room,
          id2,
          groupText,
          time,
        );
        final post = jobs.get(id2);
        expect(post['peer'], room);
        expect(post['payload'], isNot(contains(groupText)));
        expect(
          jsonDecode(
            GroupsService.decryptEnvelope(room, post['payload']),
          )['text'],
          groupText,
        );
        expect(
          (await history.find(owner, 'group', room, id2))?['text'],
          groupText,
        );
        expect(history.contains(owner, 'direct', peer, id2), isFalse);
        expect(jobs.length, 2);
      } finally {
        outbox.dispose();
        await StorageService.userPrefsBox.delete(key);
        await history.wipe(owner);
      }
    },
  );
  test(
    'push verifies and persists before ack, survives restart and rejects other accounts',
    () async {
      var posts = 0;
      final client = MockClient((req) async {
        if (req.method == 'GET') return http.Response(jsonEncode(event), 200);
        expect(req.url.path, '/api/delivery/$id/$peer');
        final file = await root
            .list(recursive: true)
            .where((f) => f.path.endsWith('.msg'))
            .single;
        expect(
          await (file as File).readAsString(),
          isNot(contains('saved message')),
        );
        posts++;
        return http.Response('', 204);
      });
      final previews = <(String, String, String, String)>[];
      Future<void> preview(
        String user,
        String chat,
        String key,
        String text,
      ) async {
        previews.add((user, chat, key, text));
        throw StateError('Notification service unavailable');
      }

      await inbox.receive(
        {...push, 'receiver_id': peer},
        client,
        onPreview: preview,
      );
      expect(previews, isEmpty);
      await inbox.receive(push, client, onPreview: preview);
      expect(previews, [(owner, peer, id, 'saved message')]);
      expect(posts, 1);
      final restarted = BackgroundDelivery(
        directory: root,
        read: (name) async => keys[name],
      );
      var imports = 0;
      await restarted.drain(peer, (row) async {
        imports++;
        return true;
      });
      await restarted.drain(owner, (row) async {
        imports++;
        return false;
      });
      await restarted.drain(owner, (row) async {
        imports++;
        expect(row['text'], 'saved message');
        return true;
      });
      await restarted.drain(owner, (row) async {
        imports++;
        return true;
      });
      expect(imports, 2);
    },
  );
  test(
    'notification alone, wrong sender, failed decryption or failed disk write never acknowledge',
    () async {
      var posts = 0;
      var row = event;
      final client = MockClient((req) async {
        if (req.method == 'POST') posts++;
        return http.Response(jsonEncode(row), 200);
      });
      await inbox.receive({'type': 'message'}, client);
      row = {...event, 'sender_id': owner};
      await inbox.receive(push, client);
      row = {...event, 'encrypted_payload': 'invalid!'};
      await expectLater(inbox.receive(push, client), throwsA(anything));
      row = event;
      final file = File('${root.path}/unwritable');
      await file.create();
      final broken = BackgroundDelivery(
        directory: Directory(file.path),
        read: (k) async => keys[k],
      );
      await expectLater(
        broken.receive(push, client),
        throwsA(isA<FileSystemException>()),
      );
      expect(posts, 0);
    },
  );
  test(
    'transient fetch and receipt failures retry without duplicate import',
    () async {
      var gets = 0, posts = 0;
      await inbox.receive(
        push,
        MockClient((req) async {
          if (req.method == 'GET') {
            if (++gets == 1) return http.Response('', 503);
            return http.Response(jsonEncode(event), 200);
          }
          expect(req.url.path, '/api/delivery/$id/$peer');
          if (++posts == 1) throw TimeoutException('lost receipt response');
          return http.Response('', 204);
        }),
      );
      expect(gets, 2);
      expect(posts, 2);
      final imports = <String>[];
      await inbox.drain(owner, (row) async {
        imports.add(row['id']);
        return true;
      });
      expect(imports, [id]);
    },
  );
  test(
    'receipt retries stop on account change and retain the handoff',
    () async {
      var posts = 0;
      final session = {...keys};
      final delivery = BackgroundDelivery(
        directory: root,
        read: (name) async => session[name],
      );
      await delivery.receive(
        push,
        MockClient((req) async {
          if (req.method == 'GET') return http.Response(jsonEncode(event), 200);
          posts++;
          session['user_id'] = peer;
          return http.Response('', 503);
        }),
      );
      expect(posts, 1);
      var imports = 0;
      await inbox.drain(owner, (row) async {
        imports++;
        return true;
      });
      expect(imports, 1);
    },
  );
  test('access token expiring after fetch only retries the receipt', () async {
    final requests = <String>[];
    await inbox.receive(
      push,
      MockClient((req) async {
        requests.add(req.url.path);
        if (req.method == 'GET') return http.Response(jsonEncode(event), 200);
        if (req.url.path.endsWith('/refresh')) {
          return http.Response(
            jsonEncode({'user_id': owner, 'access_token': 'fresh'}),
            200,
          );
        }
        if (req.headers['Authorization'] == 'Bearer access') {
          return http.Response('', 401);
        }
        expect(req.headers['Authorization'], 'Bearer fresh');
        return http.Response('', 204);
      }),
    );
    expect(requests, [
      '/api/delivery/$id',
      '/api/delivery/$id/$peer',
      '/api/auth/refresh',
      '/api/delivery/$id/$peer',
    ]);
    await inbox.clear(owner);
  });
  test(
    'group push requires a verified durable handoff and imports once',
    () async {
      final hint = {...push, 'type': 'group_message', 'group_id': group};
      final previews = <(String, String, String, String)>[];
      Future<void> preview(
        String user,
        String chat,
        String key,
        String text,
      ) async {
        previews.add((user, chat, key, text));
      }

      var row = {...groupEvent, 'key_version': 1};
      var posts = 0;
      final client = MockClient((req) async {
        if (req.method == 'GET') {
          expect(req.url.queryParameters['group_id'], group);
          return http.Response(jsonEncode(row), 200);
        }
        expect(req.url.path, '/api/delivery/$id/$group');
        final saved = await root
            .list(recursive: true)
            .where((f) => f.path.endsWith('.msg'))
            .single;
        expect(
          await (saved as File).readAsString(),
          isNot(contains('group hello')),
        );
        posts++;
        return http.Response('', 204);
      });
      await inbox.receive(hint, client, onPreview: preview);
      row = {...groupEvent, 'receiver_id': 'group_other'};
      await inbox.receive(hint, client, onPreview: preview);
      row = groupEvent;
      await inbox.receive(
        {...hint, 'receiver_id': peer},
        client,
        onPreview: preview,
      );
      expect(previews, isEmpty);
      expect(posts, 0);
      await inbox.receive(hint, client, onPreview: preview);
      expect(previews, [(owner, group, id, 'group hello')]);
      expect(posts, 1);
      await http.runWithClient(
        () async {
          final scope = ProviderContainer(
            overrides: [
              conversationsProvider.overrideWith(
                () => ConversationsNotifier(delivery: inbox),
              ),
            ],
          );
          addTearDown(scope.dispose);
          final notifier = scope.read(conversationsProvider.notifier);
          await notifier.refresh();
          await notifier.refresh();
          final history = StorageService.historyRepository;
          expect(
            (await history.find(owner, 'group', group, id))?['text'],
            'group hello',
          );
          expect(history.count(owner, 'group', group), 1);
          expect(
            await root
                .list(recursive: true)
                .where((f) => f.path.endsWith('.msg'))
                .isEmpty,
            isTrue,
          );
        },
        () => MockClient(
          (req) async => http.Response('{"conversations":[],"groups":[]}', 200),
        ),
      );
    },
  );

  test('expired access token uses a temporary same-account session', () async {
    final requests = <String>[];
    await inbox.receive(
      push,
      MockClient((req) async {
        requests.add(req.method);
        if (req.url.path.endsWith('/refresh')) {
          return http.Response(
            jsonEncode({'user_id': owner, 'access_token': 'fresh'}),
            200,
          );
        }
        if (req.headers['Authorization'] == 'Bearer access') {
          return http.Response('', 401);
        }
        expect(req.headers['Authorization'], 'Bearer fresh');
        return http.Response(jsonEncode(event), 200);
      }),
    );
    expect(requests, ['GET', 'POST', 'GET', 'POST']);
    await inbox.clear(owner);
  });
  test(
    'private reads survive resume and restart without hiding the next message',
    () async {
      final prefs = StorageService.userPrefsBox;
      final history = StorageService.historyRepository;
      const first = '77777777-7777-4777-8777-777777777777';
      const next = '88888888-8888-4888-8888-888888888888';
      final received = DateTime.now().toUtc();
      var latest = first;
      var serverUnread = 1;
      final previous = prefs.get('conversations');
      await prefs.put('privacy_read_receipts', false);
      await history.upsertBatch(owner, 'direct', peer, [
        {
          'id': first,
          'sender_id': peer,
          'is_me': false,
          'timestamp': received.toIso8601String(),
          'text': 'First',
          'status': 'delivered',
        },
      ]);
      await prefs.delete('conversations');
      ProviderContainer start() => ProviderContainer(
        overrides: [
          conversationsProvider.overrideWith(
            () => ConversationsNotifier(delivery: inbox),
          ),
        ],
      );
      var app = start();
      addTearDown(() async {
        app.dispose();
        await history.wipe(owner);
        await prefs.delete('privacy_read_receipts');
        await prefs.delete('conversations');
        if (previous != null) await prefs.put('conversations', previous);
        await StorageService.contactsBox.delete(peer);
      });
      int badge() => app.read(conversationsProvider).single.unreadCount;
      await http.runWithClient(
        () async {
          var chats = app.read(conversationsProvider.notifier);
          await chats.refresh();
          expect(badge(), 1);
          chats.markAsRead(peer);
          await chats.flushPreviews();
          await chats.refresh();
          expect(badge(), 0, reason: 'resume must keep the local read');
          await chats.flushPreviews();
          app.dispose();
          app = start();
          chats = app.read(conversationsProvider.notifier);
          await chats.refresh();
          expect(badge(), 0, reason: 'reopening must keep the local read');
          latest = next;
          serverUnread = 2;
          await chats.refresh();
          expect(
            badge(),
            0,
            reason: 'a summary alone is not a new local message',
          );
          await chats.handleSocketEvent({
            ...event,
            'type': 'message',
            'id': next,
            'created_at': received
                .add(const Duration(seconds: 1))
                .toIso8601String(),
          });
          expect(app.read(conversationsProvider).single.lastMessageId, next);
          await chats.refresh();
          expect(badge(), 1, reason: 'only the new message should count');
          chats.markAsRead(peer);
          await prefs.put('privacy_read_receipts', true);
          await chats.refresh();
          expect(badge(), 0);
          expect(StorageService.pendingReadsBox.get('$owner:$peer'), isNull);
        },
        () => MockClient(
          (req) async => http.Response(
            jsonEncode({
              'conversations': [
                {
                  'peer': contact.toJson(),
                  'last_message': {
                    'id': latest,
                    'sender_id': peer,
                    'receiver_id': owner,
                    'status': 'delivered',
                  },
                  'unread_count': serverUnread,
                },
              ],
            }),
            200,
          ),
        ),
      );
    },
  );
  test(
    'fresh install hides old server contacts, receives real messages and reopens deleted chats',
    () async {
      var last = {...event, 'status': 'delivered', 'encrypted_payload': ''};
      var queries = 0;
      await http.runWithClient(
        () async {
          final c = ProviderContainer(
            overrides: [
              conversationsProvider.overrideWith(
                () => ConversationsNotifier(delivery: inbox),
              ),
            ],
          );
          addTearDown(c.dispose);
          final notifier = c.read(conversationsProvider.notifier);
          await notifier.refresh();
          expect(queries, greaterThan(0));
          expect(c.read(conversationsProvider), isEmpty);
          expect(StorageService.contactsBox.isEmpty, isTrue);
          last = {
            ...event,
            'sender_id': owner,
            'receiver_id': peer,
            'status': 'sent',
          };
          await notifier.refresh();
          expect(c.read(conversationsProvider), isEmpty);
          last = {
            ...event,
            'status': 'sent',
            'encrypted_payload': 'unreadable',
          };
          await notifier.refresh();
          expect(c.read(conversationsProvider), isEmpty);
          expect(StorageService.contactsBox.isEmpty, isTrue);
          last = {...event, 'status': 'sent'};
          await StorageService.userPrefsBox.put('hidden_chat_ids', [
            peer,
            'other',
          ]);
          await notifier.refresh();
          expect(
            c.read(conversationsProvider).single.lastMessageText,
            'saved message',
          );
          expect(SettingsSyncService.hiddenChats, {'other'});
          SettingsSyncService.setChatHidden(peer, true);
          await notifier.refresh();
          expect(SettingsSyncService.hiddenChats, contains(peer));
          notifier.onMessageSent(
            contact,
            'restarted',
            DateTime.now(),
            messageId: 'new',
          );
          expect(SettingsSyncService.hiddenChats, {'other'});
          expect(
            c.read(conversationsProvider).single.lastMessageText,
            'restarted',
          );
          expect(
            StorageService.historyRepository.count(owner, 'direct', peer),
            1,
          );

          // Acknowledged in the background: the server now has no body.
          const next = '44444444-4444-4444-8444-444444444444';
          final pending = {
            ...event,
            'id': next,
            'created_at': DateTime.now()
                .add(const Duration(seconds: 2))
                .toIso8601String(),
          };
          last = {...pending, 'status': 'delivered', 'encrypted_payload': ''};
          await inbox.receive(
            {...push, 'message_id': next},
            MockClient((req) async => http.Response(jsonEncode(pending), 200)),
          );
          await notifier.refresh();
          expect(c.read(conversationsProvider).single.lastMessageId, next);
          expect(
            (await StorageService.historyRepository.find(
              owner,
              'direct',
              peer,
              next,
            ))?['text'],
            'saved message',
          );
          await notifier.refresh();
          expect(
            StorageService.historyRepository.count(owner, 'direct', peer),
            2,
          );
        },
        () => MockClient((req) async {
          if (req.method == 'GET') queries++;
          return http.Response(
            jsonEncode({
              'conversations': [
                {
                  'peer': contact.toJson(),
                  'last_message': last,
                  'unread_count': 1,
                },
              ],
            }),
            200,
          );
        }),
      );
    },
  );
}
