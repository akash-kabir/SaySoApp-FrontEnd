import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart';
import 'package:sayso_app/features/chat/presentation/providers/conversations_provider.dart';
import 'package:sayso_app/features/chat/presentation/providers/groups_provider.dart';
import 'package:sayso_app/features/contacts/domain/contact_model.dart';
import 'package:sayso_app/services/api/websocket_service.dart';
import 'package:sayso_app/services/crypto/crypto_service.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

import 'support/test_sodium.dart';

class _OfflineInbox extends ConversationsNotifier {
  @override
  List<Conversation> build() => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('fresh install recovers once and exchanges new group messages', () async {
    final sodium = await initializeTestSodium();
    final creator = sodium.crypto.box.keyPair();
    final lost = sodium.crypto.box.keyPair();
    final root = await Directory.systemTemp.createTemp('sayso-reinstall-');
    addTearDown(() async {
      WebSocketService.disconnect();
      creator.secretKey.dispose();
      lost.secretKey.dispose();
      CryptoService.clearKeyCache();
      await Hive.close();
      await root.delete(recursive: true);
    });
    Hive.init(root.path);
    StorageService.userPrefsBox = await Hive.openBox('prefs');
    StorageService.pendingReadsBox = await Hive.openBox('receipts');
    StorageService.historyIndexBox = await Hive.openBox('index');
    StorageService.historyPagesBox = await Hive.openLazyBox('pages');
    FlutterSecureStorage.setMockInitialValues({'access_token': 'test'});
    await StorageService.saveToken('user_id', 'member');
    await CryptoService.ensureIdentityKeyPair();
    final localKey = await CryptoService.getMyPublicKey();
    const id = 'group_reinstall';
    final creatorKey = base64Encode(creator.publicKey);
    // Forward from a group before any direct chat has initialized the notifier.
    StorageService.messageOutboxBox = await Hive.openBox('outbox');
    final container = ProviderContainer(
      overrides: [conversationsProvider.overrideWith(_OfflineInbox.new)],
    );
    addTearDown(container.dispose);
    final sender = container.read(chatProvider.notifier);
    final target = SaysoContact.fromJson({
      'id': 'owner',
      'name': 'Alex',
    }).copyWith(identityPublicKey: creatorKey);
    final forward = [
      ChatMessage(senderId: 'owner', text: 'group post', isMe: false),
    ];
    expect(
      await sender.forwardMessagesTo(target, forward, owner: 'previous'),
      isFalse,
    );
    expect(StorageService.messageOutboxBox.isEmpty, isTrue);
    expect(
      await sender.forwardMessagesTo(target, forward, owner: 'member'),
      isTrue,
    );
    expect(StorageService.messageOutboxBox.length, 1);
    expect(
      StorageService.historyRepository.count('member', 'direct', 'owner'),
      1,
    );
    var published = base64Encode(lost.publicKey);
    final oldKey = CryptoService.generateMediaKey();
    final oldWrap = base64Encode(
      CryptoService.encryptMessage(
        base64Encode(oldKey),
        creator.secretKey,
        lost.publicKey,
      ),
    );
    String incoming(String text, int version, Uint8List key) {
      final box = CryptoService.encryptFileBytes(
        Uint8List.fromList(utf8.encode(text)),
        key,
      );
      return jsonEncode({
        'sayso_type': 'grp_e2ee',
        'key_version': version,
        'nonce': base64Encode(box.nonce),
        'cipher': base64Encode(box.cipherBytes),
      });
    }

    final oldMessage = incoming('before reinstall', 1, oldKey);
    var preview = oldMessage;
    var renewals = 0;
    late Uint8List peerKey;
    String? newWrap;
    Map<String, dynamic> group() => {
      'id': id,
      'created_by': 'owner',
      'rotation_supported': true,
      'key_version': newWrap == null ? 1 : 2,
      if (published == localKey && newWrap == null) 'recover_device': true,
      if (newWrap != null) 'key_sender': localKey,
      'my_encrypted_group_key': newWrap ?? oldWrap,
      'last_message': {'encrypted_payload': preview},
      'members': [
        {'id': 'owner', 'role': 'admin', 'identity_public_key': creatorKey},
        {'id': 'member', 'role': 'member', 'identity_public_key': published},
      ],
    };
    var listRequests = 0;
    final client = MockClient((req) async {
      if (req.url.path == '/api/groups/') {
        listRequests++;
        return http.Response(
          jsonEncode({
            'groups': [group()],
          }),
          200,
        );
      }
      final body = jsonDecode(req.body);
      if (req.url.path == '/api/groups/$id/read') {
        return http.Response('{}', 200);
      }
      if (req.url.path == '/api/users/profile') {
        published = body['public_key'];
        return http.Response('{}', 200);
      }
      expect(req.url.path, '/api/groups/$id/members');
      expect(body['recover_device'], true);
      expect(body['expected_version'], 1);
      expect(body['recipient_keys'], {'owner': creatorKey, 'member': localKey});
      expect(body['member_ids'], isNull);
      final wraps = body['encrypted_keys'];
      peerKey = base64Decode(
        CryptoService.decryptMessage(
          base64Decode(wraps['owner']),
          creator.secretKey,
          base64Decode(localKey),
        ),
      );
      newWrap = wraps['member'];
      renewals++;
      return http.Response(jsonEncode({'group': group()}), 200);
    });
    await http.runWithClient(() async {
      expect(GroupsService.encryptEnvelope(id, 'early'), isNull);
      await GroupsService.syncGroups();
      expect(GroupsService.keyVersion(id), 2);
      final recovered = StorageService.userPrefsBox.get('local_groups').single;
      expect(recovered['membershipOnly'], isTrue);
      expect(recovered['lastMessageText'], isEmpty);
      expect(
        GroupsService.decryptEnvelope(id, oldMessage),
        '[Encrypted group message]',
      );
      expect(
        GroupsService.decryptEnvelope(id, incoming('reply', 2, peerKey)),
        'reply',
      );
      final sent = jsonDecode(GroupsService.encryptEnvelope(id, 'hello')!);
      expect(sent['key_version'], 2);
      expect(
        utf8.decode(
          CryptoService.decryptFileBytes(
            base64Decode(sent['cipher']),
            base64Decode(sent['nonce']),
            peerKey,
          ),
        ),
        'hello',
      );
      await GroupsService.syncGroups();
      expect(renewals, 1);
      // A live reply arrives before this device has installed the updated key.
      await StorageService.userPrefsBox.delete('grp_key_v2:$id');
      final event = {
        'id': '54c4afb2-37e6-49f4-a493-cc0f978aa292',
        'sender_id': 'owner',
        'receiver_id': id,
        'created_at': '2026-12-25T14:30:00Z',
        'sender_name': 'Alex',
        'encrypted_payload': incoming(
          jsonEncode({
            'sayso_type': 'media',
            'media_type': 'image',
            'url': 'photo',
            'replyToId': 'parent',
            'replyToText': 'hello',
          }),
          2,
          peerKey,
        ),
      };
      final inbox = GroupsService.storeIncoming(id, event);
      final screen = GroupsService.storeIncoming(id, Map.of(event));
      expect(identical(inbox, screen), isTrue);
      expect(
        GroupsService.pendingIncoming(
          id,
          '54c4afb2-37e6-49f4-a493-cc0f978aa292',
        ),
        same(screen),
      );
      final saved = await screen;
      expect(
        GroupsService.pendingIncoming(
          id,
          '54c4afb2-37e6-49f4-a493-cc0f978aa292',
        ),
        isNull,
      );
      expect(StorageService.pendingReadsBox.get('member:$id'), [event['id']]);
      expect(saved?['replyToId'], 'parent');
      expect(saved?['photoUrls'], ['photo']);
      final replay = GroupsService.decodeGroupRow(id, event, 'member', {
        'owner': {'name': 'Alex'},
      }, {});
      expect(saved, replay);
      final history = StorageService.historyRepository;
      expect(
        await history.find(
          'member',
          'group',
          id,
          '54c4afb2-37e6-49f4-a493-cc0f978aa292',
        ),
        saved,
      );
      expect(await GroupsService.storeIncoming(id, event), isNull);
      expect(history.count('member', 'group', id), 1);
      final afterKeyRefresh = listRequests;
      Map cachedGroup() =>
          StorageService.userPrefsBox.get('local_groups').single;
      expect(cachedGroup()['lastMessageText'], '📷 Photo');
      expect(cachedGroup()['unreadCount'], 1);
      expect(cachedGroup()['membershipOnly'], isNull);
      await GroupsService.markGroupRead(id, 'member', event['id'] as String);
      expect(cachedGroup()['unreadCount'], 0);
      for (var i = 1; i <= 9; i++) {
        final live = {
          ...event,
          'id': 'burst$i',
          'created_at': '2026-12-25T14:30:0${i}Z',
          'encrypted_payload': incoming('$i', 2, peerKey),
        };
        await GroupsService.storeIncoming(id, live);
        await GroupsService.storeIncoming(id, live);
        await GroupsService.storeIncoming(id, {...live, 'sender_id': 'member'});
      }
      await GroupsService.markGroupRead(id, 'member', 'burst8');
      expect(cachedGroup()['lastMessageText'], '9');
      expect(cachedGroup()['unreadCount'], 9);
      await GroupsService.markGroupRead(id, 'member', 'burst9');
      expect(cachedGroup()['unreadCount'], 0);
      expect(listRequests, afterKeyRefresh);
      // Race the socket delivery against a history page containing the same ID.
      final post = {
        ...event,
        'id': 'next-text',
        'created_at': '2026-12-25T14:31:00Z',
        'encrypted_payload': incoming('first reply', 2, peerKey),
      };
      final page = GroupsService.replayGroupHistory(
        id,
        'member',
        {
          'owner': {'name': 'Alex'},
        },
        fetch: (_) async => {
          'messages': [post],
          'last_read_at': event['created_at'],
          'has_more': false,
        },
        save: (rows) async {
          await history.upsertBatch(
            'member',
            'group',
            id,
            rows,
            insertOnly: true,
          );
        },
      );
      await GroupsService.storeIncoming(id, post);
      expect(await page, 'next-text');
      expect(history.count('member', 'group', id), 11);
      final text = await history.find('member', 'group', id, 'next-text');
      expect(text?['text'], 'first reply');
      await history.markDeleted('member', 'group', id, 'next-text');
      expect(await GroupsService.storeIncoming(id, post), isNull);
      expect(history.count('member', 'group', id), 10);
      preview = incoming('Group ready', 2, peerKey);
      await GroupsService.syncGroups();
      expect(renewals, 1);
      expect(
        StorageService.userPrefsBox
            .get('local_groups')
            .single['membershipOnly'],
        isNull,
      );
      expect(
        StorageService.userPrefsBox
            .get('local_groups')
            .single['lastMessageText'],
        'Group ready',
      );
    }, () => client);

    // A leave pauses the group. This non-admin tries to resume it, but
    // another device wins and no socket event arrives to trigger a refresh.
    final winnerKey = CryptoService.generateMediaKey();
    final winnerWrap = CryptoService.encryptMessage(
      base64Encode(winnerKey),
      creator.secretKey,
      base64Decode(localKey),
    );
    var proposals = 0;
    final leave = MockClient((req) async {
      if (req.url.path == '/api/groups/') {
        final paused = group()
          ..remove('my_encrypted_group_key')
          ..remove('key_sender')
          ..addAll({
            'key_version': 3,
            'rotation_required': true,
            'member_renewal': true,
          });
        return http.Response(
          jsonEncode({
            'groups': [paused],
          }),
          200,
        );
      }
      if (req.url.path == '/api/groups/$id/members') {
        final body = jsonDecode(req.body);
        expect(body['expected_version'], 3);
        expect(body['renew'], true);
        expect(body['recover_device'], isNull);
        expect(body['member_ids'], isNull);
        expect(body['recipient_keys'], {
          'owner': creatorKey,
          'member': localKey,
        });
        expect(GroupsService.encryptEnvelope(id, 'paused'), isNull);
        proposals++;
        return http.Response('{}', 409);
      }
      expect(req.url.path, '/api/groups/$id');
      final winner = {
        ...group(),
        'key_version': 4,
        'key_sender': creatorKey,
        'my_encrypted_group_key': base64Encode(winnerWrap),
      };
      return http.Response(jsonEncode({'group': winner}), 200);
    });
    await http.runWithClient(GroupsService.syncGroups, () => leave);
    expect(proposals, 1);
    expect(GroupsService.keyVersion(id), 4);
    expect(
      GroupsService.decryptEnvelope(id, incoming('resumed', 4, winnerKey)),
      'resumed',
    );
    expect(GroupsService.encryptEnvelope(id, 'reply'), isNotNull);

    // The opposite case: the other member reinstalled after we saved them.
    var attempts = 0;
    final create = MockClient((req) async {
      if (req.url.path == '/api/users/owner') {
        return http.Response(
          jsonEncode({'id': 'owner', 'identity_public_key': creatorKey}),
          200,
        );
      }
      expect(req.url.path, '/api/groups/');
      final body = jsonDecode(req.body);
      attempts++;
      if (attempts == 1) {
        expect(body['recipient_keys']['owner'], base64Encode(lost.publicKey));
        return http.Response('{}', 409);
      }
      expect(body['recipient_keys']['owner'], creatorKey);
      final raw = CryptoService.decryptMessage(
        base64Decode(body['encrypted_keys']['owner']),
        creator.secretKey,
        base64Decode(localKey),
      );
      expect(base64Decode(raw).length, 32);
      return http.Response('{"group":{"id":"group_new"}}', 201);
    });
    await http.runWithClient(() async {
      await GroupsService.createServerGroup(
        name: 'Test',
        chosen: [
          SaysoContact(
            id: 'owner',
            name: 'Owner',
            phoneHash: '',
            avatarUrl: '',
            identityPublicKey: base64Encode(lost.publicKey),
          ),
        ],
      );
      expect(attempts, 2);
    }, () => create);
  });
}
