import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/api/api_service.dart';
import '../../../../services/storage/storage_service.dart';
import '../../../contacts/domain/contact_model.dart';
import 'conversations_provider.dart';

/// Both entry points use the active inbox, including peers without a cached profile.
final pickerContactsProvider = Provider.autoDispose((ref) {
  final owner = StorageService.historyOwner;
  final box = StorageService.contactsBox;
  final changes = box.watch().listen((_) => ref.invalidateSelf());
  ref.onDispose(changes.cancel);
  final people = <String, SaysoContact>{
    for (final chat in ref.watch(conversationsProvider))
      chat.peer.id: chat.peer,
  };
  for (final value in box.values.whereType<Map>()) {
    final peer = SaysoContact.fromJson(Map<String, dynamic>.from(value));
    final chat = people[peer.id];
    people[peer.id] = peer.copyWith(
      username: peer.username?.trim().isNotEmpty == true
          ? peer.username
          : chat?.username,
      identityPublicKey: peer.identityPublicKey.isEmpty
          ? chat?.identityPublicKey
          : null,
    );
  }
  people.remove(owner);
  people.remove('');
  return people;
});

/// Each query owns its response. A slow earlier lookup cannot replace newer results.
final peopleSearchProvider = FutureProvider.autoDispose
    .family<List<SaysoContact>, String>((ref, query) async {
      final session = StorageService.sessionVersion;
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!ref.mounted || session != StorageService.sessionVersion) return [];
      final res = await ApiService.get(
        '/users/search?q=${Uri.encodeComponent(query)}',
      );
      if (!ref.mounted || session != StorageService.sessionVersion) return [];
      if (res.statusCode != 200) throw StateError('Search unavailable');
      final rows = jsonDecode(res.body)['users'] as List;
      return rows.map((row) => SaysoContact.fromJson(row)).toList();
    });

String peopleQuery(String text) =>
    text.trim().toLowerCase().replaceFirst(RegExp(r'^@'), '');

String contactTitle(SaysoContact user) =>
    user.phonebookName?.isNotEmpty == true ? user.phonebookName! : user.name;

String? contactHandle(SaysoContact user) {
  final username = user.username?.trim() ?? '';
  return username.isEmpty ? null : '@$username';
}

List<SaysoContact> matchingPeople({
  required Map<String, SaysoContact> local,
  required String query,
  required Iterable<SaysoContact> remote,
  required Set<String> blocked,
  required String owner,
  Iterable<SaysoContact> selected = const [],
}) {
  final people = <String, SaysoContact>{};
  // A selected search result may be fresher than its cached profile.
  for (final user in local.values.followedBy(selected).followedBy(remote)) {
    if (user.id.isEmpty ||
        user.id == owner ||
        blocked.contains(user.id) ||
        blocked.contains(user.name)) {
      continue;
    }
    final cached = local[user.id];
    people[user.id] = cached == null || identical(cached, user)
        ? user
        : user.copyWith(
            username: user.username ?? cached.username,
            phonebookName: cached.phonebookName,
            phoneNumber: cached.phoneNumber,
          );
  }
  if (query.isEmpty) return people.values.toList();
  return people.values
      .where(
        (user) =>
            (user.username ?? '').toLowerCase().startsWith(query) ||
            user.name.toLowerCase().contains(query) ||
            (user.phonebookName ?? '').toLowerCase().contains(query) ||
            (user.phoneNumber ?? '').contains(query),
      )
      .toList();
}
