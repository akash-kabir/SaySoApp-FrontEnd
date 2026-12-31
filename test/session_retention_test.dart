import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sayso_app/features/auth/presentation/providers/auth_provider.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sayso_app/services/storage/storage_service.dart';
import 'package:sayso_app/services/media/media_service.dart';
import 'package:sayso_app/services/api/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'upgrade, logout, account switch, forced logout and account deletion isolate local data',
    () async {
      final dir = await Directory.systemTemp.createTemp('sayso-session-');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      const device = MethodChannel('com.kiazzen.sayso/device');
      final owners = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'setNotificationOwner') {
          owners.add(call.arguments as String);
        }
        return null;
      });
      addTearDown(() async {
        ApiService.onForceLogout = null;
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(device, null);
        await Hive.close();
        await dir.delete(recursive: true);
      });
      final key = Hive.generateSecureKey();
      FlutterSecureStorage.setMockInitialValues({
        'user_id': 'a',
        'e2ee_priv_a': 'private-a',
        'e2ee_pub_a': 'public-a',
        'e2ee_priv_b': 'private-b',
        'e2ee_pub_b': 'public-b',
        'access_token': 'old',
        'hive_encryption_key': base64UrlEncode(key),
      });
      Hive.init(dir.path);
      final old = await Hive.openBox(
        'user_prefs',
        encryptionCipher: HiveAesCipher(key),
      );
      await old.putAll({
        'local_groups': ['private'],
        'user_avatar': 'a.png',
        'user_name': 'A',
      });
      await old.close();
      await StorageService.init();
      expect(StorageService.userPrefsBox.get('user_avatar'), 'a.png');
      await StorageService.contactsBox.put('abc', 'A contact');
      await StorageService.messageOutboxBox.put('job', {'owner': 'a'});
      await StorageService.pendingReadsBox.put('a:peer', ['first']);
      final history = StorageService.historyRepository;
      await history.upsertBatch('a', 'direct', 'peer', [
        {'id': 'one', 'text': 'hello', 'timestamp': 1234},
      ]);
      final media = await MediaService.mediaCacheDir;
      final file = await File('${media.path}/abc.dec').writeAsString('A photo');
      final container = ProviderContainer();
      addTearDown(container.dispose);
      var signedOut = false;
      var attemptedLogout = false;
      await http.runWithClient(
        () => container
            .read(authProvider.notifier)
            .signOut(onSignedOut: () => signedOut = true),
        () => MockClient((request) async {
          attemptedLogout = request.url.path.endsWith('/auth/logout');
          throw const SocketException('offline');
        }),
      );
      expect(attemptedLogout, isTrue);
      expect(signedOut, isTrue);
      expect(owners, ['a', '']);
      expect(StorageService.historyOwner, isEmpty);
      expect(await StorageService.getToken('access_token'), isNull);
      expect(StorageService.userPrefsBox.get('user_avatar'), isNull);
      expect(await file.exists(), isTrue);
      Future<void> login(String user) async {
        await StorageService.saveToken('user_id', user);
        await StorageService.saveToken('refresh_token', 'refresh-$user');
        await StorageService.saveToken('access_token', 'access-$user');
      }

      await login('b');
      expect(owners.last, 'b');
      expect(StorageService.contactsBox.isEmpty, isTrue);
      expect(StorageService.userPrefsBox.get('local_groups'), isNull);
      expect(StorageService.userPrefsBox.get('user_name'), isNull);
      expect(history.threads('b', 'direct'), isEmpty);
      expect(await MediaService.cachedMedia('abc', 'k', 'n'), isNull);
      await StorageService.userPrefsBox.put('local_groups', ['other']);
      var forced = 0;
      ApiService.onForceLogout = () {
        forced++;
      };
      await http.runWithClient(() async {
        expect(await ApiService.refreshTokens(), isFalse);
      }, () => MockClient((_) async => http.Response('', 401)));
      expect(forced, 1);
      expect(owners.last, isEmpty);
      expect(StorageService.historyOwner, isEmpty);
      expect(StorageService.userPrefsBox.get('local_groups'), isNull);
      await login('a');
      expect(StorageService.userPrefsBox.get('local_groups'), ['private']);
      expect(StorageService.contactsBox.get('abc'), 'A contact');
      expect(
        (await history.find('a', 'direct', 'peer', 'one'))?['text'],
        'hello',
      );
      expect(await file.exists(), isTrue);
      await StorageService.endSession();
      await login('b');
      expect(StorageService.userPrefsBox.get('local_groups'), ['other']);
      await history.upsertBatch('b', 'direct', 'peer', [
        {'id': 'draft', 'timestampMs': 1},
      ]);
      final drafts = await Directory('${dir.path}/pending_media').create();
      Future<File> draft(String name) =>
          File('${drafts.path}/$name.enc').writeAsString('encrypted');
      String hash(String s) => sha256.convert(utf8.encode(s)).toString();
      final oldB = await draft(hash(jsonEncode(['b', 'peer', 'draft'])));
      final oldA = await draft(hash(jsonEncode(['a', 'peer', 'one'])));
      final newB = await draft('${hash('b')}-${hash('draft')}');
      final newA = await draft('${hash('a')}-${hash('draft')}');
      expect(await StorageService.getToken('e2ee_priv_b'), 'private-b');
      await MediaService.clearMediaCache();
      await StorageService.eraseCurrentAccount();
      await StorageService.endSession();
      await login('a');
      expect(await StorageService.getToken('e2ee_priv_b'), isNull);
      expect(await StorageService.getToken('e2ee_pub_b'), isNull);
      expect(await StorageService.getToken('e2ee_priv_a'), 'private-a');
      expect(await StorageService.getToken('e2ee_pub_a'), 'public-a');
      expect(await oldB.exists(), isFalse);
      expect(await newB.exists(), isFalse);
      expect(await oldA.exists(), isTrue);
      expect(await newA.exists(), isTrue);
      expect(StorageService.messageOutboxBox.containsKey('job'), isTrue);
      expect(StorageService.pendingReadsBox.get('a:peer'), ['first']);
      expect(history.count('a', 'direct', 'peer'), 1);
      expect(await file.exists(), isTrue);
    },
  );
}
