import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sayso_app/components/chat/chat_composer.dart';
import 'package:sayso_app/components/chat/chat_header.dart';
import 'package:sayso_app/features/chat/presentation/providers/conversations_provider.dart';
import 'package:sayso_app/features/chat/presentation/widgets/new_chat_picker_sheet.dart';
import 'package:sayso_app/features/contacts/domain/contact_model.dart';
import 'package:sayso_app/screens/group_chat_screen.dart';
import 'package:sayso_app/services/crypto/crypto_service.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

import 'support/test_sodium.dart';

class _Inbox extends ConversationsNotifier {
  @override
  List<Conversation> build() => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late SaysoContact peer;

  setUpAll(() async {
    await initializeTestSodium();
    root = await Directory.systemTemp.createTemp('sayso-create-');
    Hive.init(root.path);
    FlutterSecureStorage.setMockInitialValues({});
    StorageService.userPrefsBox = await Hive.openBox(
      'prefs',
      bytes: Uint8List(0),
    );
    StorageService.contactsBox = await Hive.openBox(
      'contacts',
      bytes: Uint8List(0),
    );
    StorageService.historyIndexBox = await Hive.openBox('index');
    StorageService.historyPagesBox = await Hive.openLazyBox('history');
    await StorageService.saveToken('user_id', 'creator');
    await CryptoService.ensureIdentityKeyPair();
    peer = SaysoContact.fromJson({
      'id': 'peer',
      'name': 'Sam',
      'identity_public_key': await CryptoService.getMyPublicKey(),
    });
  });
  tearDownAll(() async {
    CryptoService.clearKeyCache();
    await Hive.close();
    await root.delete(recursive: true);
  });

  Future<void> openPicker(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [conversationsProvider.overrideWith(_Inbox.new)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => CreateGroupChatScreen(initialContact: peer),
                  ),
                ),
                child: const Text('Open picker'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open picker'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '  Team  ');
    await tester.pump();
  }

  testWidgets(
    'first frame shows pending group, failure keeps choices, retry enables chat only after confirmation',
    (tester) async {
      final replies = [Completer<http.Response>(), Completer<http.Response>()];
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        if (req.method == 'POST') {
          requests.add(req);
          return replies[requests.length - 1].future;
        }
        return http.Response('{"group":{"members":[]},"messages":[]}', 200);
      });
      await http.runWithClient(() async {
        await openPicker(tester);
        final create = find.widgetWithText(TextButton, 'Create');
        final handler = tester.widget<TextButton>(create).onPressed!;
        handler();
        handler();
        await tester.pump();
        expect(find.text('Creating group…'), findsOneWidget);
        expect(find.text('Team'), findsOneWidget);
        expect(
          tester.widget<ChatHeader>(find.byType(ChatHeader)).onProfile,
          isNull,
        );
        expect(find.byType(ChatComposer), findsNothing);
        expect(find.byType(GroupChatScreen), findsNothing);
        await tester.pump(const Duration(seconds: 2));
        expect(requests, hasLength(1));
        expect(requests.single.url.queryParameters['compact'], '1');
        expect(StorageService.userPrefsBox.get('local_groups'), isNull);

        replies.first.complete(http.Response('{}', 403));
        await tester.pumpAndSettle();
        expect(find.text('  Team  '), findsOneWidget);
        expect(
          find.byIcon(CupertinoIcons.check_mark_circled_solid),
          findsOneWidget,
        );
        expect(find.textContaining('Could not'), findsOneWidget);
        tester.widget<TextButton>(create).onPressed!();
        await tester.pump();
        expect(find.byType(ChatComposer), findsNothing);
        expect(requests, hasLength(2));
        final body = jsonDecode(requests.last.body);
        expect(body['member_ids'], ['peer']);
        expect(body['name'], 'Team');
        replies.last.complete(
          http.Response('{"group":{"id":"group_ok"}}', 201),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ChatComposer), findsOneWidget);
        expect(find.text('Creating group…'), findsNothing);
        expect(StorageService.userPrefsBox.get('grp_key_group_ok'), isNotEmpty);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Open picker'), findsOneWidget);
      }, () => client);
    },
  );

  testWidgets(
    'back during creation never reopens the chat on a late response',
    (tester) async {
      final response = Completer<http.Response>();
      final client = MockClient((_) => response.future);
      await http.runWithClient(() async {
        await openPicker(tester);
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Create'))
            .onPressed!();
        await tester.pump();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        response.complete(http.Response('{"group":{"id":"group_late"}}', 201));
        await tester.pumpAndSettle();
        expect(find.text('Open picker'), findsOneWidget);
        expect(find.byType(GroupChatScreen), findsNothing);
        expect(tester.takeException(), isNull);
      }, () => client);
    },
  );
}
