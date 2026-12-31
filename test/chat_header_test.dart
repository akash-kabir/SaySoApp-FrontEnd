import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sayso_app/features/contacts/domain/contact_model.dart';
import 'package:sayso_app/screens/chats_screen.dart';
import 'package:sayso_app/components/chat/chat_header.dart';
import 'package:sayso_app/components/user_avatar.dart';
import 'package:sayso_app/core/theme/app_theme.dart';

import 'package:hive/hive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sayso_app/features/chat/presentation/providers/conversations_provider.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

class _Chats extends ConversationsNotifier {
  @override
  List<Conversation> build() => [];
}

class _DirectChats extends ConversationsNotifier {
  @override
  List<Conversation> build() => [
    Conversation(
      peer: SaysoContact(
        id: 'peer',
        name: 'Alice',
        phoneHash: '',
        avatarUrl: '',
        identityPublicKey: '',
      ),
      lastMessageText: 'Hello',
      lastMessageTime: DateTime.now(),
    ),
  ];
}

void main() {
  setUp(() async {
    StorageService.userPrefsBox = await Hive.openBox(
      'header',
      bytes: Uint8List(0),
    );
  });
  tearDown(() => StorageService.userPrefsBox.close());
  testWidgets(
    'nickname updates inbox and direct header without rewriting the contact',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      await StorageService.saveToken('user_id', 'viewer');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [conversationsProvider.overrideWith(_DirectChats.new)],
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  ChatHeader(
                    chatId: 'peer',
                    name: 'Alice',
                    avatarUrl: '',
                    presence: 'Offline',
                    online: false,
                    onBack: () {},
                    onProfile: () {},
                  ),
                  Expanded(
                    child: ChatsScreen(onChatClick: (_) {}),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Alice'), findsNWidgets(2));
      await StorageService.setNickname('peer', 'Ally');
      await tester.pumpAndSettle();
      expect(find.text('Ally'), findsNWidgets(2));
      await StorageService.setNickname('peer', '');
      await tester.pumpAndSettle();
      expect(find.text('Alice'), findsNWidgets(2));
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'group header opens details and counts only other visible chats (dark=$dark)',
      (tester) async {
        final box = StorageService.userPrefsBox;
        await box.put('hidden_chat_ids', ['hidden']);
        await box.put('local_groups', [
          for (final id in ['current', 'hidden', 'other'])
            {'id': id, 'unreadCount': 5},
        ]);
        var profiles = 0;
        var backs = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [conversationsProvider.overrideWith(_Chats.new)],
            child: MaterialApp(
              theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
              home: Scaffold(
                body: ChatHeader(
                  chatId: 'current',
                  isGroup: true,
                  name: 'SSgroup218',
                  presence: 'Alex, Parker',
                  online: false,
                  avatarUrl: '',
                  onBack: () => backs++,
                  onProfile: () => profiles++,
                ),
              ),
            ),
          ),
        );
        final avatar = find.byType(UserAvatar);
        expect(
          tester.getCenter(avatar).dx,
          tester.getCenter(find.byType(ChatHeader)).dx,
        );
        expect(find.byIcon(CupertinoIcons.phone), findsNothing);
        expect(find.byIcon(CupertinoIcons.info), findsNothing);
        expect(find.byTooltip('Alex, Parker'), findsOneWidget);
        await tester.tap(avatar);
        await tester.tap(find.text('SSgroup218'));
        expect(profiles, 2);
        await tester.tap(find.text('1'));
        expect(backs, 1);
        await box.put('local_groups', [
          {'id': 'current', 'unreadCount': 1},
        ]);
        await tester.pumpAndSettle();
        expect(find.text('1'), findsNothing);
      },
    );

    testWidgets(
      'direct chat centers the profile with a changing badge (dark=$dark)',
      (tester) async {
        var backs = 0;
        var profiles = 0;
        const name = 'A very long contact name that should fit on one line';
        Future<void> show(
          int unread, {
          int selected = 0,
        }) async {
          await StorageService.userPrefsBox.put('local_groups', [
            for (var i = 0; i < unread; i++) {'id': 'g$i', 'unreadCount': 2},
          ]);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [conversationsProvider.overrideWith(_Chats.new)],
              child: MaterialApp(
                theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
                home: Scaffold(
                  body: MediaQuery(
                    data: const MediaQueryData(
                      padding: EdgeInsets.only(top: 32),
                      textScaler: TextScaler.linear(1.8),
                    ),
                    child: SizedBox(
                      width: 320,
                      child: ChatHeader(
                        name: name,
                        avatarUrl: '',
                        chatId: 'peer',
                        selectedCount: selected,
                        presence: 'Online',
                        online: true,
                        onBack: () => backs++,
                        onProfile: () => profiles++,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        await show(6);
        final avatar = find.byType(UserAvatar);
        final center = tester.getCenter(find.byType(ChatHeader)).dx;
        expect(tester.getCenter(avatar).dx, center);
        expect(tester.getTopLeft(avatar).dy, greaterThan(32));
        expect(
          tester.getTopLeft(find.text(name)).dy,
          greaterThan(tester.getBottomLeft(avatar).dy),
        );
        await tester.tap(find.text(name));
        await tester.tap(avatar);
        await tester.tap(find.text('6'));
        final phone = find.byIcon(CupertinoIcons.phone);
        expect(phone, findsNothing);
        expect(tester.getCenter(find.text('6')).dx, lessThan(center));
        expect(profiles, 2);
        expect(backs, 1);
        await show(150);
        expect(find.text('99+'), findsOneWidget);
        expect(tester.getCenter(avatar).dx, center);
        await show(0);
        expect(find.text('0'), findsNothing);
        expect(phone, findsNothing);
        expect(find.text('Call'), findsNothing);
        await show(6, selected: 2);
        expect(phone, findsNothing);
        expect(find.text('Call'), findsNothing);
        expect(find.text('6'), findsNothing);
        expect(find.text('2 messages selected'), findsOneWidget);
        await tester.tap(find.byIcon(CupertinoIcons.xmark));
        expect(backs, 2);
      },
    );
  }
}
