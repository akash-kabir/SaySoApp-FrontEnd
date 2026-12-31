import 'dart:convert';

import '../../services/api/api_service.dart';
import '../../services/storage/storage_service.dart';
import 'domain/contact_model.dart';

// Only share in-flight requests. Reopening a chat must fetch the current key.
final _pending = <(int, String, String), Future<SaysoContact?>>{};

Future<SaysoContact?> peerProfile(String owner, String id) {
  if (id.isEmpty || owner.isEmpty || owner != StorageService.historyOwner) {
    return Future.value(null);
  }
  final session = StorageService.sessionVersion;
  final key = (session, owner, id);
  return _pending.putIfAbsent(key, () async {
    try {
      final response = await ApiService.get('/users/${Uri.encodeComponent(id)}');
      if (response.statusCode != 200 ||
          session != StorageService.sessionVersion ||
          owner != StorageService.historyOwner) {
        return null;
      }
      final peer = SaysoContact.fromJson(jsonDecode(response.body));
      final publicKey = peer.identityPublicKey.trim();
      if (peer.id != id || publicKey.isEmpty) return null;
      return peer.copyWith(identityPublicKey: publicKey);
    } catch (_) {
      return null;
    } finally {
      _pending.remove(key);
    }
  });
}
