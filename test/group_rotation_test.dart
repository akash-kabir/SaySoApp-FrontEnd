import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/features/chat/presentation/providers/groups_provider.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

void main() {
  late Box box;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('sayso_rotation_');
    box = await Hive.openBox('rotation', path: dir.path);
    StorageService.userPrefsBox = box;
    addTearDown(() async {
      await box.deleteFromDisk();
      await dir.delete(recursive: true);
    });
  });

  String key(int n) => base64Encode(List.filled(32, n));
  Future<void> install(
    int version, {
    bool paused = false,
    bool broken = false,
  }) => GroupsService.installGroupKeys(
    {
      'id': 'group_a',
      'key_version': version,
      'created_by': 'owner',
      'rotation_required': paused,
      'members': [
        {'id': 'owner', 'identity_public_key': 'owner-public'},
      ],
      'my_encrypted_group_key': 'wrapped-$version',
      if (version == 3) 'previous_keys': {'2': 'wrapped-2'},
    },
    (wrapped, pub) async {
      expect(pub, 'owner-public');
      if (broken) throw const FormatException();
      return key(int.parse(wrapped.split('-').last));
    },
  );

  test(
    'a promoted admin can distribute keys without changing the creator',
    () async {
      await GroupsService.installGroupKeys(
        {
          'id': 'group_a',
          'key_version': 2,
          'created_by': 'owner',
          'members': [
            {'id': 'owner', 'identity_public_key': 'owner-public'},
          ],
          'key_sender': 'admin-public',
          'my_encrypted_group_key': 'current',
          'previous_keys': {'1': 'earlier'},
        },
        (wrapped, sender) async {
          expect(
            sender,
            wrapped == 'current' ? 'admin-public' : 'owner-public',
          );
          return key(wrapped == 'current' ? 2 : 1);
        },
      );
      expect(box.get('grp_key_group_a'), key(1));
      expect(box.get('grp_key_v2:group_a'), key(2));
    },
  );

  test('offline member recovers missed keys without rolling back', () async {
    await install(1);
    await install(3);
    await install(2);
    expect(GroupsService.keyVersion('group_a'), 3);
    expect(box.get('grp_key_group_a'), key(1));
    expect(box.get('grp_key_v2:group_a'), key(2));
    expect(box.get('grp_key_v3:group_a'), key(3));
  });

  test(
    'an offline member opens earlier messages after the admin leaves',
    () async {
      await GroupsService.installGroupKeys(
        {
          'id': 'group_a',
          'key_version': 3,
          'created_by': 'next',
          'members': [
            {'id': 'next', 'identity_public_key': 'new-public'},
          ],
          'my_encrypted_group_key': 'current',
          'previous_keys': {'1': 'earlier'},
          'previous_key_senders': {'1': 'former-public'},
        },
        (wrapped, sender) async {
          expect(sender, wrapped == 'current' ? 'new-public' : 'former-public');
          return key(wrapped == 'current' ? 3 : 1);
        },
      );
      expect(box.get('grp_key_group_a'), key(1));
      expect(box.get('grp_key_v3:group_a'), key(3));
    },
  );

  test(
    'an attachment can only retry for its original active membership',
    () async {
      const id = 'group_a';
      expect(GroupsService.canSendAttachment(id, 1), isFalse);
      await install(1);
      expect(GroupsService.canSendAttachment(id, 1), isTrue);
      expect(GroupsService.canSendAttachment(id, null), isFalse);
      await install(2, paused: true);
      expect(GroupsService.canSendAttachment(id, 2), isFalse);
      await install(3);
      expect(GroupsService.canSendAttachment(id, 1), isFalse);
      expect(GroupsService.canSendAttachment(id, 3), isTrue);
    },
  );

  test('members renew only when the server confirms a pending leave', () {
    const group = {
      'created_by': 'owner',
      'rotation_required': true,
      'rotation_supported': true,
    };
    expect(GroupsService.needsRenewal(group, 'owner'), isTrue);
    expect(GroupsService.needsRenewal(group, 'peer'), isFalse);
    const paused = {
      ...group,
      'member_renewal': true,
      'members': [
        {'id': 'owner', 'role': 'admin'},
        {'id': 'peer', 'role': 'member'},
      ],
    };
    expect(GroupsService.needsRenewal(paused, 'peer'), isTrue);
    expect(GroupsService.needsRenewal(paused, 'leaver'), isFalse);
    expect(GroupsService.needsRenewal(paused, ''), isFalse);
    expect(
      GroupsService.needsRenewal({
        ...paused,
        'rotation_required': false,
      }, 'peer'),
      isFalse,
    );
    expect(
      GroupsService.needsRenewal({
        ...group,
        'rotation_required': false,
      }, 'owner'),
      isFalse,
    );
    expect(
      GroupsService.needsRenewal({
        ...group,
        'rotation_supported': false,
      }, 'owner'),
      isFalse,
    );
  });

  test('leave pauses sends until a remaining member renews', () async {
    await install(1);
    await install(2, paused: true);
    expect(box.get('grp_paused_group_a'), true);
    expect(GroupsService.encryptEnvelope('group_a', 'message'), isNull);
    await install(4);
    expect(box.get('grp_paused_group_a'), false);
    expect(box.get('grp_key_v4:group_a'), key(4));
  });

  test('a failed unwrap never falls back to the previous key', () async {
    await install(1);
    await install(2, broken: true);
    expect(GroupsService.keyVersion('group_a'), 2);
    expect(box.get('grp_key_v2:group_a'), isNull);
    expect(GroupsService.encryptEnvelope('group_a', 'message'), isNull);
    await install(2);
    expect(box.get('grp_key_v2:group_a'), key(2));
  });
}
