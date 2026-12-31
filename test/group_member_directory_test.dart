import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/group_member_directory.dart';

void main() {
  test(
    'cached group members without saved contacts have a photo before sync',
    () {
      final directory = GroupMemberDirectory();
      final cache = {
        'a': {'name': 'Parker', 'avatar': 'sayso-avatar:cached'},
        'b': {'name': 'Parker', 'avatar': 'other'},
      };
      expect(directory.loadCache(cache), isTrue);
      expect(directory.names['a'], 'Parker');
      expect(directory.photo('a', 'old'), 'sayso-avatar:cached');
      expect(directory.photo('b', null), 'other');
      expect(
        directory.loadMembers([
          {'id': 'a', 'name': 'New name', 'avatar_url': 'updated'},
        ]),
        isTrue,
      );
      expect(directory.loadCache(cache), isFalse);
      expect(directory.photo('a', 'old'), 'updated');
      expect(directory.names['a'], 'New name');
    },
  );

  test('missing data can use snapshots but removed photos stay removed', () {
    final directory = GroupMemberDirectory();
    directory.loadMembers([
      {'id': 'a', 'name': '', 'username': 'al', 'avatar_url': ''},
    ], contacts: true);
    expect(directory.names['a'], 'al');
    expect(directory.photo('a', 'saved'), 'saved');
    directory.loadMembers([
      {'user_id': 'a', 'avatarUrl': 'fresh'},
    ]);
    directory.loadMembers([
      {'id': 'a', 'name': 'Al'},
    ]);
    expect(directory.photo('a', 'saved'), 'fresh');
    directory.loadMembers([
      {'id': 'a', 'avatar_url': ''},
    ]);
    expect(directory.photo('a', 'saved'), isEmpty);
  });
}
