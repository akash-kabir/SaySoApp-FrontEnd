import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sayso_app/features/chat/presentation/providers/groups_provider.dart';
import 'package:sayso_app/features/contacts/domain/contact_model.dart';
import 'package:sayso_app/services/crypto/crypto_service.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

import 'support/test_sodium.dart';

SaysoContact _member(String id, [String key = '']) =>
    SaysoContact.fromJson({'id': id, 'identity_public_key': key});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late GroupKeyPreparation preparation;
  late String key;
  late Box prefs;
  setUpAll(() async {
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await Hive.openBox('group_creation', bytes: Uint8List(0));
    StorageService.userPrefsBox = prefs;
    await StorageService.saveToken('user_id', 'me');
    await initializeTestSodium();
    key = await CryptoService.getMyPublicKey();
  });
  tearDownAll(() async {
    CryptoService.clearKeyCache();
    await prefs.close();
  });
  setUp(() async {
    preparation = GroupKeyPreparation('me');
    await prefs.deleteAll(['local_groups', 'grp_key_group_test']);
  });
  tearDown(() => preparation.dispose());

  Future<Map<String, dynamic>> create(List<SaysoContact> members) =>
      GroupsService.createServerGroup(
        name: ' Team ',
        chosen: members,
        preparation: preparation,
      );
  http.Response profile(String id) =>
      http.Response(jsonEncode({'id': id, 'identity_public_key': key}), 200);
  http.Response created() =>
      http.Response('{"group":{"id":"group_test"}}', 201);

  test(
    'selection and submit share four parallel lookups, skipping cached keys',
    () async {
      final gate = Completer<void>();
      final lookups = <String>[];
      final peers = [
        for (var i = 0; i < 9; i++) _member('p$i'),
        _member('known', key),
      ];
      await http.runWithClient(
        () async {
          for (final peer in peers) {
            preparation.prepare(peer);
            preparation.prepare(peer);
          }
          await Future<void>.delayed(Duration.zero);
          expect(lookups, ['p0', 'p1', 'p2', 'p3']);
          final result = preparation.resolve(peers);
          gate.complete();
          expect((await result).keys, peers.map((m) => m.id));
          await preparation.resolve(peers);
          expect(lookups, [for (var i = 0; i < 9; i++) 'p$i']);
        },
        () => MockClient((request) async {
          final id = request.url.pathSegments.last;
          lookups.add(id);
          await gate.future;
          return profile(id);
        }),
      );
    },
  );

  test(
    'failed prefetch retries on submit, mismatched profiles fail closed',
    () async {
      var calls = 0;
      final peer = _member('peer');
      await http.runWithClient(
        () async {
          preparation.prepare(peer);
          await expectLater(create([peer]), throwsStateError);
          expect(calls, 2);
          expect(prefs.get('local_groups'), isNull);
        },
        () => MockClient((request) async {
          expect(request.method, 'GET');
          if (++calls == 1) throw http.ClientException('offline');
          return profile('wrong-peer');
        }),
      );
    },
  );

  test(
    '409 refreshes a prefetched key once and saves a compact success',
    () async {
      var gets = 0;
      var posts = 0;
      final wrappedSecrets = <String>[];
      final peer = _member('peer');
      final stale = CryptoService.generateIdentityKeyPair();
      final old = base64Encode(stale.publicKey);
      stale.secretKey.dispose();
      await http.runWithClient(
        () async {
          preparation.prepare(peer);
          final group = await create([peer]);
          expect(group['id'], 'group_test');
          expect(group['name'], 'Team');
          expect(gets, 2);
          expect(posts, 2);
          expect(wrappedSecrets.first, isNot(wrappedSecrets.last));
          expect(prefs.get('grp_key_group_test'), wrappedSecrets.last);
          expect(prefs.get('local_groups'), hasLength(1));
        },
        () => MockClient((request) async {
          if (request.method == 'GET') {
            gets++;
            return http.Response(
              jsonEncode({
                'id': 'peer',
                'identity_public_key': gets == 1 ? old : key,
              }),
              200,
            );
          }
          posts++;
          expect(request.url.queryParameters['compact'], '1');
          final body = jsonDecode(request.body);
          wrappedSecrets.add(
            await CryptoService.decryptMessageFromStorage(
              body['encrypted_keys']['me'],
              key,
            ),
          );
          expect(body['recipient_keys']['peer'], posts == 1 ? old : key);
          expect(body['encrypted_keys'].keys, unorderedEquals(['peer', 'me']));
          return posts == 1 ? http.Response('{}', 409) : created();
        }),
      );
    },
  );

  test(
    'closing during member lookup releases queued work and never posts',
    () async {
      final gate = Completer<void>();
      var gets = 0;
      var posts = 0;
      await http.runWithClient(
        () async {
          final future = create([for (var i = 0; i < 12; i++) _member('p$i')]);
          await Future<void>.delayed(Duration.zero);
          expect(gets, 4);
          preparation.dispose();
          gate.complete();
          await expectLater(future, throwsStateError);
          expect(gets, 4);
          expect(posts, 0);
          expect(prefs.get('local_groups'), isNull);
        },
        () => MockClient((request) async {
          if (request.method == 'POST') {
            posts++;
            return created();
          }
          gets++;
          await gate.future;
          return profile(request.url.pathSegments.last);
        }),
      );
    },
  );

  test('closing the picker after POST still saves a committed group', () async {
    await http.runWithClient(
      () async {
        await create([_member('peer', key)]);
        expect(prefs.get('grp_key_group_test'), isNotEmpty);
        expect(prefs.get('local_groups'), hasLength(1));
      },
      () => MockClient((request) async {
        expect(request.method, 'POST');
        preparation.dispose();
        return created();
      }),
    );
  });

  test(
    'changing session after POST prevents saving into a new session',
    () async {
      await http.runWithClient(
        () async {
          await expectLater(create([_member('peer', key)]), throwsStateError);
          expect(prefs.get('local_groups'), isNull);
          expect(prefs.get('grp_key_group_test'), isNull);
        },
        () => MockClient((request) async {
          await StorageService.saveToken('user_id', 'me');
          return created();
        }),
      );
    },
  );

  test(
    'retries only once on a conflict, never on rejection or server errors',
    () async {
      for (final code in [403, 409, 500]) {
        var posts = 0;
        await http.runWithClient(
          () async {
            await expectLater(create([_member('peer', key)]), throwsStateError);
            expect(posts, code == 409 ? 2 : 1);
            expect(prefs.get('local_groups'), isNull);
          },
          () => MockClient((request) async {
            if (request.method == 'GET') return profile('peer');
            posts++;
            return http.Response('{}', code);
          }),
        );
      }
    },
  );
}
