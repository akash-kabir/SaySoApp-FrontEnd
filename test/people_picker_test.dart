import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/core/theme/app_palette.dart';
import 'package:sayso_app/features/chat/presentation/providers/conversations_provider.dart';
import 'package:sayso_app/features/chat/presentation/providers/people_picker.dart';
import 'package:sayso_app/features/chat/presentation/widgets/new_chat_picker_sheet.dart';
import 'package:sayso_app/features/contacts/domain/contact_model.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

SaysoContact person(
  String id,
  String? username, [
  String name = 'Sam Kasper',
]) => SaysoContact(
  id: id,
  name: name,
  username: username,
  phoneHash: '',
  avatarUrl: '',
  identityPublicKey: 'key-$id',
);

class _Inbox extends ConversationsNotifier {
  @override
  List<Conversation> build() => [
    Conversation(
      peer: person('sam', 'kasper'),
      lastMessageTime: DateTime(2026),
      lastMessageText: 'Hi',
    ),
  ];
}

void main() {
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    StorageService.userPrefsBox = await Hive.openBox(
      'prefs',
      bytes: Uint8List(0),
    );
    StorageService.contactsBox = await Hive.openBox(
      'people',
      bytes: Uint8List(0),
    );
    await StorageService.saveToken('user_id', 'me');
  });
  tearDown(() async {
    await StorageService.contactsBox.close();
    await StorageService.userPrefsBox.close();
  });

  test(
    'use the actual handle, replace stale matches by id and exclude self and blocks',
    () {
      final results = matchingPeople(
        local: {'sam': person('sam', 'old')},
        query: peopleQuery(' @KAS '),
        remote: [
          person('sam', 'kasper'),
          person('other', 'kasper2'),
          person('me', 'kas'),
          person('blocked', 'kas3'),
        ],
        owner: 'me',
        blocked: {'blocked'},
      );
      expect(results.map(contactHandle), ['@kasper', '@kasper2']);
      expect(contactHandle(person('x', null)), isNull);
      expect(contactHandle(person('x', '  ')), isNull);
    },
  );

  testWidgets(
    'new message and group picker share live contacts and handle-only matches',
    (tester) async {
      final lateResponse = Completer<List<SaysoContact>>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            conversationsProvider.overrideWith(_Inbox.new),
            peopleSearchProvider(
              'ka',
            ).overrideWith((ref) => lateResponse.future),
            peopleSearchProvider(
              'ro',
            ).overrideWith((ref) async => [person('new', 'robin', 'Rob')]),
          ],
          child: const MaterialApp(home: NewChatPickerSheet()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('@kasper'), findsOneWidget);
      expect(find.text('@sam_kasper'), findsNothing);
      Color? backColor() =>
          tester.widget<Icon>(find.byIcon(CupertinoIcons.back)).color;
      expect(backColor(), AppPalette.primaryDark);
      final pill = find.ancestor(
        of: find.byType(TextField),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).borderRadius ==
                  BorderRadius.circular(32),
        ),
      );
      expect(pill, findsOneWidget);
      await StorageService.contactsBox.put(
        'p',
        person('p', 'river', 'Parker').toJson(),
      );
      await tester.pumpAndSettle();
      expect(find.text('@river'), findsOneWidget);
      await tester.tap(find.text('Create group chat'));
      await tester.pumpAndSettle();
      expect(find.text('@river'), findsOneWidget);
      expect(find.text('@kasper'), findsOneWidget);
      final fields = find.byType(TextField);
      expect(backColor(), AppPalette.primaryDark);
      for (final field in tester.widgetList<TextField>(fields)) {
        final border = field.decoration!.border! as OutlineInputBorder;
        expect(border.borderRadius, BorderRadius.circular(32));
        expect(border.borderSide, BorderSide.none);
      }
      final create = find.widgetWithText(TextButton, 'Create');
      bool enabled() => tester.widget<TextButton>(create).onPressed != null;
      await tester.enterText(fields.first, 'Team');
      await tester.pump();
      expect(enabled(), isFalse);
      await tester.tap(find.text('@kasper'));
      await tester.pump();
      expect(enabled(), isTrue);
      await tester.enterText(fields.first, '   ');
      await tester.pump();
      expect(enabled(), isFalse);
      await tester.enterText(fields.last, '@ka');
      await tester.pump();
      await tester.enterText(fields.last, 'ro');
      await tester.pumpAndSettle();
      lateResponse.complete([person('late', 'kay', 'Kay')]);
      await tester.pumpAndSettle();
      expect(find.text('@kay'), findsNothing);
      await tester.tap(find.text('@robin'));
      await tester.pump();
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('@robin'), findsOneWidget);
      expect(
        find.byIcon(CupertinoIcons.check_mark_circled_solid),
        findsNWidgets(2),
      );
      await tester.enterText(fields.first, 'Team');
      await tester.pump();
      expect(enabled(), isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('profile preselection survives without a cached conversation', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [conversationsProvider.overrideWith(_Inbox.new)],
        child: MaterialApp(
          home: CreateGroupChatScreen(
            initialContact: person('new', 'robin', 'Rob'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('@kasper'), findsOneWidget);
    expect(find.text('@robin'), findsOneWidget);
    expect(
      find.byIcon(CupertinoIcons.check_mark_circled_solid),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
