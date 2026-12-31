import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../api/api_service.dart';
import '../crypto/crypto_service.dart';

/// FCM can run concurrently with the UI. Hand off through encrypted, atomic
/// files instead of opening Hive twice. The socket remains the retry path.
class BackgroundDelivery {
  BackgroundDelivery({this.directory, this.read = _read});
  final Directory? directory;
  final Future<String?> Function(String) read;
  static Future<String?> _read(String key) =>
      const FlutterSecureStorage().read(key: key);
  static const portName = 'sayso.direct.delivery';
  // Two fetches, two receipts and one refresh at most per background wake.
  static const _timeout = Duration(seconds: 5);
  static final _uuid = RegExp(
    r'^[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12}$',
  );

  Future<Directory> _folder(String owner) async {
    final base = directory ?? await getApplicationSupportDirectory();
    return Directory(
      '${base.path}/pending-direct/${sha256.convert(utf8.encode(owner))}',
    );
  }

  Future<Uint8List> _key(String owner) async {
    final device = await read('hive_encryption_key');
    if (device == null) throw StateError('Missing local storage key');
    return Uint8List.fromList(
      Hmac(
        sha256,
        base64Url.decode(device),
      ).convert(utf8.encode('sayso.push.v1:$owner')).bytes,
    );
  }

  Future<void> receive(
    Map<String, dynamic> push,
    http.Client client, {
    Future<void> Function(String owner, String chat, String id, String text)?
    onPreview,
  }) async {
    final id = push['message_id'];
    final peer = push['sender_id'];
    final isGroup = push['type'] == 'group_message';
    final group = isGroup ? push['group_id'] : null;
    if (isGroup &&
        (group is! String ||
            !group.startsWith('group_') ||
            !_uuid.hasMatch(group.substring(6)))) {
      return;
    }
    if ((!isGroup && push['type'] != 'message') ||
        id is! String ||
        !_uuid.hasMatch(id) ||
        peer is! String ||
        !_uuid.hasMatch(peer)) {
      return;
    }
    final owner = await read('user_id');
    final initialToken = await read('access_token');
    if (owner == null ||
        owner.isEmpty ||
        initialToken == null ||
        initialToken.isEmpty ||
        (isGroup && (push['receiver_id'] != owner || peer == owner)) ||
        (push['receiver_id'] != null && push['receiver_id'] != owner)) {
      return;
    }
    final url = '${ApiService.baseUrl}/delivery/$id';
    final fetch = Uri.parse(
      url,
    ).replace(queryParameters: isGroup ? {'group_id': group} : null);
    final destination = isGroup ? group : peer;
    var token = initialToken;
    var refreshed = false;
    Future<bool> refreshToken() async {
      // Obtain a transient token without mutating a concurrent UI session.
      final refresh = await read('refresh_token');
      if (refresh == null || await read('user_id') != owner) return false;
      final result = await client
          .post(
            Uri.parse('${ApiService.baseUrl}/auth/refresh'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'refresh_token': refresh}),
          )
          .timeout(_timeout);
      if (result.statusCode != 200) return false;
      final session = jsonDecode(result.body);
      final access = session['access_token'];
      if (session['user_id'] != owner || access is! String || access.isEmpty) {
        return false;
      }
      token = access;
      return true;
    }

    Future<http.Response?> request({required bool confirm}) async {
      Future<http.Response?> send() async {
        if (await read('user_id') != owner ||
            await read('access_token') != initialToken) {
          return null;
        }
        final headers = {'Authorization': 'Bearer $token'};
        try {
          final pending = confirm
              ? client.post(Uri.parse('$url/$destination'), headers: headers)
              : client.get(fetch, headers: headers);
          return await pending.timeout(_timeout);
        } catch (error) {
          if (error is! TimeoutException &&
              error is! http.ClientException &&
              error is! SocketException) {
            rethrow;
          }
          return null;
        }
      }

      final response = await send();
      final status = response?.statusCode;
      if (status == 401 && !refreshed) {
        refreshed = true;
        if (!await refreshToken()) return null;
      } else if (status == null || status == 408 || status >= 500) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      } else {
        return response;
      }
      return send();
    }

    final response = await request(confirm: false);
    if (response == null || response.statusCode != 200) return;
    final event =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    if (event['id'] != id ||
        event['receiver_id'] != (isGroup ? group : owner) ||
        event['sender_id'] != peer ||
        DateTime.tryParse(event['created_at'] ?? '') == null) {
      return;
    }
    final identity = await read('e2ee_priv_$owner');
    if (identity == null) return;
    final text = isGroup
        ? await _openGroup(event, identity)
        : await CryptoService.openBackgroundMessage(
            event['encrypted_payload'],
            event['sender_key'],
            identity,
          );
    if (text.isEmpty || await read('user_id') != owner) return;
    if (isGroup) {
      event['delivery_owner'] = owner;
      event.remove('wrapped_key');
      event.remove('key_sender');
    }

    final (folder, key) = await (_folder(owner), _key(owner)).wait;
    await folder.create(recursive: true);
    final blob = CryptoService.encryptFileBytes(
      utf8.encode(jsonEncode({...event, 'text': text})),
      key,
    );
    final file = File('${folder.path}/$id.msg');
    final temp = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await temp.writeAsString(
      jsonEncode([base64Encode(blob.nonce), base64Encode(blob.cipherBytes)]),
      flush: true,
    );
    await temp.rename(file.path);
    if (await read('user_id') != owner || await read('access_token') == null) {
      return;
    }
    IsolateNameServer.lookupPortByName(portName)?.send(owner);
    // Confirm only durable handoffs. Direct receipt also purges server ciphertext.
    final receipt = request(confirm: true);
    if (onPreview != null) {
      try {
        await onPreview(owner, destination as String, id, text);
      } catch (_) {
        // A failed preview cannot undo a durable delivery.
      }
    }
    await receipt;
  }

  // Use only the authenticated member's wrap for this exact key version.
  // A rotation, reinstall or unreadable envelope defers to foreground sync.
  Future<String> _openGroup(Map<String, dynamic> event, String identity) async {
    final envelope = jsonDecode(event['encrypted_payload']);
    if (envelope is! Map ||
        envelope['sayso_type'] != 'grp_e2ee' ||
        (envelope['key_version'] ?? 1) != event['key_version']) {
      return '';
    }
    final wrapped = await CryptoService.openBackgroundMessage(
      event['wrapped_key'],
      event['key_sender'],
      identity,
    );
    final key = base64Decode(wrapped);
    if (key.length != 32) return '';
    return utf8.decode(
      CryptoService.decryptFileBytes(
        base64Decode(envelope['cipher']),
        base64Decode(envelope['nonce']),
        key,
      ),
    );
  }

  Future<void> drain(
    String owner,
    Future<bool> Function(Map<String, dynamic>) commit,
  ) async {
    final folder = await _folder(owner);
    if (!await folder.exists()) return;
    final key = await _key(owner);
    await CryptoService.init();
    await for (final file in folder.list(followLinks: false)) {
      if (file is! File || !file.path.endsWith('.msg')) continue;
      try {
        final parts = jsonDecode(await file.readAsString());
        final bytes = CryptoService.decryptFileBytes(
          base64Decode(parts[1]),
          base64Decode(parts[0]),
          key,
        );
        final event = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        final receiver = event['receiver_id'];
        final forGroup =
            receiver is String &&
            receiver.startsWith('group_') &&
            event['delivery_owner'] == owner;
        if ((receiver == owner || forGroup) && await commit(event)) {
          await file.delete();
        }
      } catch (_) {
        // Leave an interrupted import for the next resume.
      }
    }
  }

  Future<void> clear(String owner) async {
    final folder = await _folder(owner);
    if (await folder.exists()) await folder.delete(recursive: true);
  }
}
