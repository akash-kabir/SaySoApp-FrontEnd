import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sayso_app/components/chat/chat_background.dart';
import 'package:sayso_app/components/chat/chat_bubble_content.dart';
import 'package:sayso_app/components/user_avatar.dart';
import 'package:sayso_app/core/theme/app_theme.dart';
import 'package:sayso_app/features/auth/presentation/providers/auth_provider.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart'
    as domain;
import 'package:sayso_app/features/chat/presentation/providers/conversations_provider.dart';
import 'package:sayso_app/features/chat/presentation/screens/photo_viewer_screen.dart';
import 'package:sayso_app/features/chat/presentation/widgets/rich_attachment_bubbles.dart';
import 'package:sayso_app/features/contacts/domain/contact_model.dart';
import 'package:sayso_app/features/onboarding/presentation/screens/terms_privacy_screen.dart';
import 'package:sayso_app/features/pip/pip.dart' show Pip;
import 'package:sayso_app/providers/chat_providers.dart';
import 'package:sayso_app/screens/about_screen.dart';
import 'package:sayso_app/screens/account_screen.dart';
import 'package:sayso_app/screens/account_settings_screen.dart';
import 'package:sayso_app/screens/appearance_settings_screen.dart';
import 'package:sayso_app/screens/contact_info_screen.dart';
import 'package:sayso_app/screens/contact_media_grid.dart';
import 'package:sayso_app/screens/direct_chat_screen.dart';
import 'package:sayso_app/screens/group_info_screen.dart';
import 'package:sayso_app/screens/lists_screen.dart';
import 'package:sayso_app/screens/privacy_settings_screen.dart';
import 'package:sayso_app/screens/starred_messages_screen.dart';
import 'package:sayso_app/screens/storage_screen.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

import 'support/widget_pages.dart';

class _AccountSettingsAuth extends AuthNotifier {
  @override
  Future<Map<String, dynamic>?> fetchAndSaveUserProfile() async => {};

  @override
  Future<List<Map<String, dynamic>>> fetchPasskeys() async => [];
}

// 1x1 transparent PNG bytes for local image testing.
final _samplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _Chats extends ConversationsNotifier {
  @override
  List<Conversation> build() => [];
}

class _ReceiptChat extends _UnavailableChat {
  _ReceiptChat(this.rows);
  final List<domain.ChatMessage> rows;

  @override
  domain.ChatState build() => domain.ChatState(messages: rows);

  void confirmLast(domain.MessageStatus status) {
    state = domain.ChatState(
      messages: [
        ...state.messages.take(state.messages.length - 1),
        state.messages.last.copyWith(status: status),
      ],
    );
  }
}

// Simulate the screen opening before the chat has become active.
class _UnavailableChat extends domain.ChatNotifier {
  @override
  Future<void> initChat(SaysoContact contact) async {}

  @override
  void clearActiveChat() {}
}

void main() {
  late Directory tempDir;
  late Box prefsBox;
  late Box messagesBox;
  late Box contactsBox;
  setUpAll(() async {
    final folder = await Directory.systemTemp.createTemp('sayso_ui_history_');
    final cipher = HiveAesCipher(Hive.generateSecureKey());
    StorageService.historyIndexBox = await Hive.openBox(
      'ui_index',
      path: folder.path,
      encryptionCipher: cipher,
    );
    StorageService.historyPagesBox = WidgetPages(
      await Hive.openBox(
        'ui_pages',
        path: folder.path,
        encryptionCipher: cipher,
      ),
    );
    FlutterSecureStorage.setMockInitialValues({});
    await StorageService.saveToken('user_id', 'viewer');
    addTearDown(() async {
      await StorageService.historyPagesBox.close();
      await StorageService.historyIndexBox.close();
      await folder.delete(recursive: true);
    });
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sayso_ui_cleanup_');
    // Widget callbacks write preferences on the test clock. Keep those writes
    // in memory while the message history still exercises real disk storage.
    prefsBox = await Hive.openBox('user_prefs_test', bytes: Uint8List(0));
    messagesBox = await Hive.openBox('messages_test', path: tempDir.path);
    contactsBox = await Hive.openBox('contacts_test', path: tempDir.path);
    StorageService.userPrefsBox = prefsBox;
    StorageService.messagesBox = messagesBox;
    StorageService.contactsBox = contactsBox;
  });

  tearDown(() async {
    await prefsBox.close();
    await messagesBox.deleteFromDisk();
    await contactsBox.deleteFromDisk();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('account and contact profiles scroll away with the pills', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: AccountScreen(userName: 'Alice')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SliverPersistentHeader), findsNothing);
    expect(tester.getSize(find.byType(UserAvatar)).width, 224);
    final nameY = tester.getCenter(find.text('Alice')).dy;
    final account = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    account.jumpTo(174);
    await tester.pump();
    expect(tester.getCenter(find.text('Alice')).dy, closeTo(nameY - 174, .1));
    expect(tester.widget<Text>(find.text('Alice')).style?.fontSize, 22);
    account.jumpTo(0);
    await tester.pump();
    expect(tester.widget<Text>(find.text('Alice')).style?.fontSize, 22);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ContactInfoScreen(
            contactName: 'Alice',
            username: 'alice',
            onBack: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final avatar = find.byType(UserAvatar);
    expect(find.byType(AppBar), findsNothing);
    expect(tester.getTopLeft(find.byType(CustomScrollView)).dy, 0);
    expect(
      find.byWidgetPredicate((w) => w is Hero && w.tag == 'contact-back-Alice'),
      findsOneWidget,
    );
    final backOrigin = tester.getCenter(find.byTooltip('Back'));
    expect(tester.getSize(avatar).width, 224);
    expect(
      tester.getBottomLeft(avatar).dy,
      lessThan(tester.getTopLeft(find.text('Alice')).dy),
    );
    expect(
      tester.getBottomLeft(find.text('Alice')).dy,
      lessThan(tester.getTopLeft(find.text('@alice')).dy),
    );
    expect(find.text('Edit'), findsNothing);
    expect(find.bySemanticsLabel('View profile photo'), findsNothing);
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final original = tester.getCenter(avatar).dy;
    scroll.jumpTo(90);
    await tester.pump();
    expect(tester.getCenter(avatar).dy, closeTo(original - 90, .1));
    expect(tester.getCenter(find.byTooltip('Back')), backOrigin);
    expect(tester.getSize(avatar).width, 224);
    expect(find.byType(SliverPersistentHeader), findsNothing);
    expect(find.byTooltip('Back').hitTestable(), findsOneWidget);
    scroll.jumpTo(0);
    await tester.pump();
    expect(tester.getCenter(avatar).dy, original);
  });

  testWidgets(
    'contact photo expands, closes and the copy button copies the handle',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ContactInfoScreen(
            onBack: () {},
            contactName: 'Alice',
            username: '@alice',
            avatarUrl: 'data:image/png;base64,${base64Encode(_samplePngBytes)}',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(UserAvatar));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byTooltip('Close photo'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.tap(find.byIcon(CupertinoIcons.doc_on_doc));
      await tester.pump();
      expect(copied, '@alice');
    },
  );

  testWidgets('contact nickname stays local and can be removed', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ContactInfoScreen(
          contactName: 'Alice',
          peerId: 'peer_1',
          onBack: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Nickname'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nickname'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(
      tester.widget<BottomSheet>(find.byType(BottomSheet)).showDragHandle,
      isFalse,
    );
    expect(find.text('Only visible to you on this device.'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '  Ally  ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(StorageService.nickname('peer_1'), 'Ally');
    expect(StorageService.nickname('peer_2'), isNull);
    expect(contactsBox.isEmpty, isTrue);
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('Ally'), findsNWidgets(2));
    await tester.ensureVisible(find.text('Nickname'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nickname'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove nickname'));
    await tester.pumpAndSettle();
    expect(StorageService.nickname('peer_1'), isNull);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('Alice'), findsOneWidget);
  });

  testWidgets('contact mute persists and rolls back after a failed update', (
    tester,
  ) async {
    final changes = <Map>[];
    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            home: ContactInfoScreen(
              contactName: 'Alice',
              peerId: 'peer_1',
              onBack: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Message notifications'));
        await tester.pumpAndSettle();
        expect(find.text('Call'), findsNothing);
        expect(changes, [
          {'mute:peer_1': true},
        ]);
        expect(prefsBox.get('privacy_settings'), {'mute:peer_1': true});
        await tester.tap(find.text('Message notifications'));
        await tester.pumpAndSettle();
        expect(
          find.text('Could not save notifications. Try again.'),
          findsOneWidget,
        );
        expect(
          tester.widget<CupertinoSwitch>(find.byType(CupertinoSwitch)).value,
          isFalse,
        );
      },
      () => MockClient((req) async {
        if (req.method == 'GET') {
          return http.Response('{}', 200);
        }
        changes.add(jsonDecode(req.body)['privacy'] as Map);
        return http.Response('{}', changes.length > 1 ? 500 : 200);
      }),
    );
  });

  test(
    'group gallery reads only this group and excludes deleted attachments',
    () async {
      final item = {
        'id': 'audio1',
        'senderId': 'viewer',
        'isMe': true,
        'text': 'Voice message',
        'timestampMs': 1730030010000,
        'mediaJson': jsonEncode({
          'sayso_type': 'media',
          'media_type': 'audio',
          'url': 'local.aac',
        }),
      };
      final history = StorageService.historyRepository;
      await history.upsertBatch('viewer', 'group', 'group_files', [
        item,
        {...item, 'id': 'removed', 'isDeleted': true},
      ]);
      await history.upsertBatch('viewer', 'group', 'group_other', [
        {...item, 'id': 'other'},
      ]);
      final files = await ContactMediaGrid.load('group_files', group: true);
      expect(files.single.id, 'audio1');
      expect(files.single.isMe, isTrue);
      expect(files.single.isAudio, isTrue);
    },
  );

  testWidgets(
    'Group Info opens from saved members and checks access silently',
    (tester) async {
      await tester.runAsync(
        () => prefsBox.put('local_groups', [
          {
            'id': 'group_saved',
            'synced': true,
            'name': 'Saved group',
            'memberIds': ['viewer', 'other'],
            'createdBy': 'viewer',
            'memberMeta': {
              'viewer': {'name': 'Me', 'role': 'admin'},
              'other': {'name': 'Mira', 'role': 'member'},
            },
          },
        ]),
      );
      final response = Completer<http.Response>();
      await tester.pumpWidget(
        MaterialApp(
          home: GroupInfoScreen(
            groupId: 'group_saved',
            get: (_) => response.future,
          ),
        ),
      );
      expect(find.text('Saved group'), findsOneWidget);
      expect(find.text('Admin · Me'), findsOneWidget);
      expect(find.text('2 People'), findsOneWidget);
      expect(find.text('Shared Media'), findsOneWidget);
      expect(find.text('Add People'), findsOneWidget);
      expect(find.text('Leave Group'), findsOneWidget);
      await tester.ensureVisible(find.text('Leave Group'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leave Group'));
      await tester.pump();
      expect(find.byType(CupertinoAlertDialog), findsNothing);
      response.complete(http.Response('{}', 403));
      await tester.pumpAndSettle();
      expect(find.text('Leave Group'), findsNothing);
      expect(find.byType(CupertinoAlertDialog), findsNothing);
      expect(find.text('2 People'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
    },
  );

  testWidgets('a promoted admin can manage a member on the People page', (
    tester,
  ) async {
    var role = 'member';
    final requests = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: GroupInfoScreen(
          groupId: 'team',
          get: (_) async => http.Response(
            jsonEncode({
              'group': {
                'id': 'team',
                'created_by': 'owner',
                'rotation_supported': true,
                'key_version': 7,
                'members': [
                  {'id': 'owner', 'name': 'Mira', 'role': 'admin'},
                  {'id': 'viewer', 'name': 'Me', 'role': 'admin'},
                  {'id': 'peer', 'name': 'Ray', 'role': role},
                ],
              },
            }),
            200,
          ),
          put: (path, {body}) async {
            requests.add(path);
            expect(body?['expected_version'], 7);
            role = body!['role'] as String;
            return http.Response('{}', 200);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add People'), findsOneWidget);
    await tester.tap(find.text('3 People'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('People'), findsOneWidget);
    expect(find.byTooltip('Manage Me'), findsNothing);
    expect(find.byTooltip('Manage Mira'), findsNothing);
    for (final action in ['Make Admin', 'Dismiss as Admin']) {
      await tester.tap(find.byTooltip('Manage Ray'));
      await tester.pumpAndSettle();
      expect(find.text('Remove from Group'), findsOneWidget);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(CupertinoDialogAction, action);
      expect(
        tester.widget<CupertinoDialogAction>(confirm).isDestructiveAction,
        action == 'Dismiss as Admin',
      );
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(role, action == 'Make Admin' ? 'admin' : 'member');
      expect(find.text('People'), findsOneWidget);
    }
    expect(requests, List.filled(2, '/groups/team/members/peer/role'));
    expect(find.text('Member'), findsOneWidget);
    await tester.tap(find.byTooltip('Manage Ray'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from Group'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Remove Ray?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('3 People'), findsOneWidget);
  });

  for (final admin in [false, true]) {
    testWidgets(
      'group actions respect membership and show only message alerts (admin=$admin)',
      (tester) async {
        await tester.runAsync(() async {
          await contactsBox.put('other', {'id': 'other', 'name': 'Invitee'});
          await contactsBox.put('member', {'id': 'member', 'name': 'Existing'});
        });
        final owner = admin ? 'viewer' : 'member';
        await tester.pumpWidget(
          MaterialApp(
            home: GroupInfoScreen(
              groupId: 'group_roles',
              get: (_) async => http.Response(
                jsonEncode({
                  'group': {
                    'id': 'group_roles',
                    'name': 'Studio',
                    'created_by': owner,
                    'key_version': 1,
                    'rotation_supported': true,
                    'members': [
                      {
                        'id': 'viewer',
                        'name': 'Me',
                        'role': admin ? 'admin' : 'member',
                      },
                      {
                        'id': 'member',
                        'name': 'Existing',
                        'role': admin ? 'member' : 'admin',
                      },
                    ],
                  },
                }),
                200,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('2 People'), findsOneWidget);
        await tester.tap(find.text('2 People'));
        await tester.pumpAndSettle();
        expect(
          find.byTooltip('Manage Existing'),
          admin ? findsOneWidget : findsNothing,
        );
        expect(find.byTooltip('Manage Me'), findsNothing);
        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();
        expect(find.text('Shared Media'), findsOneWidget);
        expect(find.text('Lock Chat'), findsNothing);
        expect(find.text('Message notifications'), findsOneWidget);
        expect(find.text('Call'), findsNothing);
        expect(find.text('Background'), findsOneWidget);
        expect(find.text('Add People'), admin ? findsOneWidget : findsNothing);
        expect(find.text('Leave Group'), findsOneWidget);
        await tester.ensureVisible(find.text('Leave Group'));
        await tester.pumpAndSettle();
        if (admin) {
          await tester.tap(find.text('Add People'));
          await tester.pumpAndSettle();
          expect(find.text('Invitee'), findsOneWidget);
          expect(find.text('Existing'), findsNothing);
          await tester.tap(find.text('Invitee'));
          await tester.pumpAndSettle();
          expect(find.text('Add Invitee to Studio?'), findsOneWidget);
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Leave Group'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('will become admin'),
          admin ? findsOneWidget : findsNothing,
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('Profile shows scoped media count, actions and shared groups', (
    tester,
  ) async {
    String? selectedGroup;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => tempDir.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final imgFile = File('${tempDir.path}/sample.png');
    await tester.runAsync(() => imgFile.writeAsBytes(_samplePngBytes));

    final imgMsg = domain.ChatMessage(
      id: 'img_1',
      senderId: 'peer_1',
      text: jsonEncode({
        'sayso_type': 'media',
        'media_type': 'image',
        'url': imgFile.path,
      }),
      isMe: false,
      timestamp: DateTime(2026, 1, 1, 12, 0),
    );
    await tester.runAsync(() async {
      await prefsBox.put('local_groups', [
        {
          'id': 'group_1',
          'name': 'SSgroup218',
          'memberIds': ['viewer', 'peer_1'],
        },
        {
          'id': 'group_2',
          'name': 'Other group',
          'memberIds': ['viewer', 'peer_2'],
        },
      ]);
      await messagesBox.put('chat_peer_1', [
        for (final i in [2, 1])
          {
            ...imgMsg.toMap(),
            'id': 'older_$i',
            'timestamp': imgMsg.timestamp
                .subtract(Duration(days: i))
                .toIso8601String(),
          },
        imgMsg.toMap(),
        {
          ...imgMsg.toMap(),
          'id': 'star1',
          'text': 'Saved here',
          'is_starred': true,
        },
        for (final kind in ['video', 'audio', 'file', 'poll'])
          {
            ...imgMsg.toMap(),
            'id': kind,
            'text': jsonEncode({
              'sayso_type': 'media',
              'media_type': kind,
              'url': imgFile.path,
            }),
          },
        {...imgMsg.toMap(), 'id': 'deleted', 'is_deleted': true},
      ]);
      await messagesBox.put('chat_peer_2', [
        {...imgMsg.toMap(), 'id': 'other'},
        {
          ...imgMsg.toMap(),
          'id': 'star2',
          'text': 'Other contact',
          'is_starred': true,
        },
      ]);
      await StorageService.historyRepository.migrateBox('viewer', messagesBox);
      expect(messagesBox.containsKey('chat_peer_1'), isFalse);
    });

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: ContactInfoScreen(
            peerId: 'peer_1',
            username: 'alice',
            onGroupClick: (id) => selectedGroup = id,
            contactName: 'Alice',
            phone: '+1234567890',
            onBack: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Starred'), findsNothing);
    expect(find.text('Call History'), findsNothing);
    expect(find.text('Edit'), findsNothing);
    expect(find.byType(TabBar), findsNothing);
    expect(find.byType(TabBarView), findsNothing);
    expect(find.text('Shared Media'), findsOneWidget);
    expect(find.text('6'), findsOneWidget);
    expect(find.text('@alice'), findsOneWidget);
    expect(find.byKey(const ValueKey('shared_media_tile_img_1')), findsNothing);
    expect(find.byKey(const ValueKey('profile_media_older_1')), findsOneWidget);
    final strip = find.byKey(const ValueKey('profile_media_strip'));
    final oldest = find.byKey(const ValueKey('profile_media_older_2'));
    await tester.ensureVisible(strip);
    await tester.pumpAndSettle();
    expect(oldest.hitTestable(), findsNothing);
    await tester.drag(strip, const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(oldest.hitTestable(), findsOneWidget);
    await tester.drag(strip, const Offset(400, 0));
    await tester.pumpAndSettle();
    tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('profile_media_img_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('profile_media_video')), findsOneWidget);
    for (final id in ['other', 'deleted', 'poll', 'file', 'audio']) {
      expect(find.byKey(ValueKey('profile_media_$id')), findsNothing);
    }
    expect(find.text('Lock Chat'), findsNothing);
    expect(find.text('Background'), findsOneWidget);
    expect(find.byTooltip('Call'), findsNothing);
    expect(find.byTooltip('Notifications'), findsNothing);
    for (final label in [
      'Shared Media',
      'Message notifications',
      'Background',
      'Clear Chat',
    ]) {
      final tile = find
          .ancestor(of: find.text(label), matching: find.byType(InkWell))
          .first;
      expect(tester.getSize(tile).height, 56, reason: label);
      expect(tester.getTopLeft(find.text(label)).dx, 70, reason: label);
      final card = tester.widget<Material>(
        find.ancestor(of: tile, matching: find.byType(Material)).first,
      );
      expect(card.borderRadius, BorderRadius.circular(28), reason: label);
    }
    final rows = [
      'Shared Media',
      'Message notifications',
      'Chat preferences',
      'Background',
      'Nickname',
      'Groups',
      'Create',
      'Common Groups',
      'Clear Chat',
      'Block Contact',
    ];
    var last = 0.0;
    for (final row in rows) {
      final top = tester.getTopLeft(find.text(row)).dy;
      expect(top, greaterThan(last), reason: row);
      last = top;
    }
    final create = tester.getCenter(find.text('Create'));
    final add = tester.getCenter(find.text('Add'));
    expect(create.dx, lessThan(add.dx));
    expect(create.dy, add.dy);
    expect(find.byType(VerticalDivider), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('SSgroup218'), findsNothing);
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    expect(find.text('@alice').hitTestable(), findsNothing);
    expect(find.text('Alice').hitTestable(), findsNothing);
    await tester.ensureVisible(find.text('Common Groups'));
    await tester.tap(find.text('Common Groups'));
    await tester.pumpAndSettle();
    expect(find.text('SSgroup218'), findsOneWidget);
    final commonCard = find
        .ancestor(
          of: find.text('Common Groups'),
          matching: find.byType(Material),
        )
        .first;
    expect(
      find.descendant(of: commonCard, matching: find.text('SSgroup218')),
      findsOneWidget,
    );
    expect(find.text('Other group'), findsNothing);
    await tester.ensureVisible(find.text('SSgroup218'));
    await tester.tap(find.text('SSgroup218'));
    expect(selectedGroup, 'group_1');
    await tester.runAsync(() async => prefsBox.put('local_groups', []));
    await tester.pumpAndSettle();
    expect(find.text('SSgroup218'), findsNothing);
    expect(find.text('0'), findsOneWidget);
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, 750),
    );
    await tester.pumpAndSettle();
    expect(find.text('@alice'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Alice')).style?.fontSize, 22);
    await tester.tap(find.text('Shared Media'));
    await tester.pumpAndSettle();
    expect(find.text('Shared Media'), findsOneWidget);
    expect(find.text('Starred'), findsNothing);
    for (final id in ['video', 'audio', 'file']) {
      expect(find.byKey(ValueKey('shared_media_tile_$id')), findsOneWidget);
    }
    for (final id in ['other', 'deleted', 'poll']) {
      expect(find.byKey(ValueKey('shared_media_tile_$id')), findsNothing);
    }

    // Swipe through the visual attachments only, starting at the tapped photo.
    await tester.ensureVisible(
      find.byKey(const ValueKey('shared_media_tile_img_1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shared_media_tile_img_1')));
    // The route and each new page resolve local files outside the fake clock.
    Future<void> finishPage() async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 400));
      }
    }

    await finishPage();
    final viewer = tester.widget<PhotoStackViewerScreen>(
      find.byType(PhotoStackViewerScreen),
    );
    expect(viewer.messages.length, 4);
    expect(viewer.messages[viewer.initialIndex].id, 'img_1');
    await tester.drag(find.byType(PageView), const Offset(-650, 0));
    await finishPage();
    expect(
      tester.widget<PageView>(find.byType(PageView)).controller?.page,
      closeTo(viewer.initialIndex + 1, .01),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
    'Shared Media opens an empty gallery and returns to the profile',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: ContactInfoScreen(
              peerId: 'peer_empty',
              username: 'jamie',
              contactName: 'Jamie',
              onBack: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Shared Media'));
      await tester.pumpAndSettle();
      expect(find.text('No shared media yet'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('@jamie'), findsOneWidget);
      // Shared Media and Common Groups each have an independent count.
      expect(find.text('0'), findsNWidgets(2));
      await tester.ensureVisible(find.text('Background'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Background'));
      await tester.pumpAndSettle();
      expect(find.text('Custom photo'), findsOneWidget);
      expect(
        tester.widget<BottomSheet>(find.byType(BottomSheet)).showDragHandle,
        isFalse,
      );
      for (final preset in ChatBackground.values) {
        expect(find.text(preset.label).hitTestable(), findsOneWidget);
      }
      await tester.tap(find.text('Mint'));
      await tester.pumpAndSettle();
      expect(prefsBox.get('background:viewer:peer_empty'), 'mint');
      expect(prefsBox.get('background:viewer:peer_1'), isNull);
      expect(find.text('No shared media yet'), findsNothing);
    },
  );

  testWidgets('photo backgrounds stay local to the chat and reset to default', (
    tester,
  ) async {
    for (final chat in ['peer_1', 'group_1']) {
      final key = ChatBackground.key(chat);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: ChatBackground.layer(chat))),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      await tester.runAsync(() => prefsBox.put(key, _samplePngBytes));
      await tester.pumpAndSettle();
      expect(ChatBackground.current(chat), ChatBackground.custom);
      expect(ChatBackground.current('other'), ChatBackground.system);
      expect(find.byType(Image), findsOneWidget);
      await tester.runAsync(() => prefsBox.put(key, 'system'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
    }
  });

  testWidgets(
    'Chat bubble widgets apply actual appearance font size reactively',
    (tester) async {
      await tester.runAsync(() => prefsBox.put('appearance_font_size', 17.5));
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final fileMsg = domain.ChatMessage(
        id: 'file_1',
        senderId: 'peer_1',
        text: jsonEncode({
          'sayso_type': 'media',
          'media_type': 'file',
          'url': '/tmp/doc.pdf',
          'file_name': 'report.pdf',
          'file_size': 2048,
        }),
        isMe: true,
        timestamp: DateTime(2026, 1, 1, 12, 0),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: Column(
                children: [
                  const ChatBubbleContent(
                    text: 'Hello appearance font',
                    textStyle: TextStyle(color: Colors.white, fontSize: 12),
                    metadata: SizedBox(width: 24, height: 12),
                  ),
                  FileBubble(msg: fileMsg, isMe: true),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      Text bubbleText = tester.widget<Text>(find.text('Hello appearance font'));
      expect(bubbleText.style?.fontSize, 17.5);
      Text fileTitle = tester.widget<Text>(find.text('report.pdf'));
      expect(fileTitle.style?.fontSize, 17.5);

      await tester.runAsync(() async {
        container.read(appearanceSettingsProvider.notifier).setFontSize(13.5);
        await prefsBox.flush();
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      bubbleText = tester.widget<Text>(find.text('Hello appearance font'));
      expect(bubbleText.style?.fontSize, 13.5);
      fileTitle = tester.widget<Text>(find.text('report.pdf'));
      expect(fileTitle.style?.fontSize, 13.5);
    },
  );

  testWidgets('linked bubbles show actions and the count still opens replies', (
    tester,
  ) async {
    final root = domain.ChatMessage(
      id: 'a',
      senderId: 'alice',
      text: 'Question',
      isMe: false,
    );
    final chat = _ReceiptChat([
      root,
      domain.ChatMessage(
        id: 'b',
        senderId: 'viewer',
        text: 'Answer',
        isMe: true,
        repliedMessage: root,
      ),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          domain.chatProvider.overrideWith(() => chat),
          conversationsProvider.overrideWith(_Chats.new),
        ],
        child: MaterialApp(
          home: DirectChatScreen(
            peer: SaysoContact.fromJson({'id': 'alice', 'name': 'Alice'}),
            onBack: () {},
            onProfileClick: () {},
            contactName: 'Alice',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tapBubble() async {
      await tester.tap(find.text('Answer').last);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsOneWidget);
    }

    await tapBubble();
    expect(find.byTooltip('Close replies'), findsNothing);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 Reply').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close replies'), findsOneWidget);
    await tapBubble();
    await tester.tap(find.text('Reply').last);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close replies'), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'tapping a long bubble reuses its visible preview and keeps the original text',
    (tester) async {
      final body = List.filled(14, 'A long message').join('\n');
      final chat = _ReceiptChat([
        domain.ChatMessage(
          id: 'long',
          senderId: 'viewer',
          text: body,
          isMe: true,
        ),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            domain.chatProvider.overrideWith(() => chat),
            conversationsProvider.overrideWith(_Chats.new),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: DirectChatScreen(
              peer: SaysoContact.fromJson({'id': 'alice', 'name': 'Alice'}),
              onBack: () {},
              onProfileClick: () {},
              contactName: 'Alice',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Read more'), findsNothing);
      await tester.tap(find.text(body));
      // Wait for the competing double-tap reaction gesture.
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('Reply'), findsOneWidget);
      expect(find.text(body), findsNWidgets(2));
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.byType(RawImage), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('last burst bubble reflects receipts on the next frame', (
    tester,
  ) async {
    final chat = _ReceiptChat([
      for (var i = 1; i <= 9; i++)
        domain.ChatMessage(
          id: 'burst-$i',
          senderId: 'viewer',
          isMe: true,
          text: '$i',
          status: i == 9
              ? domain.MessageStatus.sending
              : domain.MessageStatus.delivered,
        ),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          domain.chatProvider.overrideWith(() => chat),
          conversationsProvider.overrideWith(_Chats.new),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: DirectChatScreen(
            peer: SaysoContact.fromJson({'id': 'alice', 'name': 'Alice'}),
            onBack: () {},
            onProfileClick: () {},
            contactName: 'Alice',
          ),
        ),
      ),
    );
    final seen = find.text('Seen');
    expect(find.text('Sending…'), findsOneWidget);
    chat.confirmLast(domain.MessageStatus.sent);
    await tester.pump();
    expect(find.text('Sent'), findsOneWidget);
    chat.confirmLast(domain.MessageStatus.delivered);
    await tester.pump();
    expect(find.text('Delivered'), findsOneWidget);
    expect(seen, findsNothing);
    chat.confirmLast(domain.MessageStatus.read);
    await tester.pump();
    expect(seen, findsOneWidget);
    expect(find.text('Delivered'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a visible delivered message queues a read on a short thread', (
    tester,
  ) async {
    const id = '57000000-0000-4000-8000-000000000000';
    const peer = 'receipt-alice';
    final row = domain.ChatMessage(
      id: id,
      senderId: peer,
      isMe: false,
      text: 'Hi there',
      status: domain.MessageStatus.delivered,
    );
    await tester.runAsync(() async {
      StorageService.pendingReadsBox = await Hive.openBox(
        'test_reads',
        bytes: Uint8List(0),
      );
      await StorageService.historyRepository.upsertBatch(
        'viewer',
        'direct',
        peer,
        [row.toMap()],
      );
    });
    addTearDown(() => StorageService.pendingReadsBox.close());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          domain.chatProvider.overrideWith(() => _ReceiptChat([row])),
          conversationsProvider.overrideWith(_Chats.new),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: DirectChatScreen(
            peer: SaysoContact.fromJson({'id': peer, 'name': 'Alice'}),
            onBack: () {},
            onProfileClick: () {},
            contactName: 'Alice',
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Hi there'), findsOneWidget);
    expect(StorageService.pendingReadsBox.get('viewer:$peer'), [id]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'An unavailable direct chat keeps the draft without faking receipts',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            domain.chatProvider.overrideWith(_UnavailableChat.new),
            conversationsProvider.overrideWith(_Chats.new),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: DirectChatScreen(
              peer: SaysoContact.fromJson({'id': 'alice', 'name': 'Alice'}),
              onBack: () {},
              onProfileClick: () {},
              contactName: 'Alice',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Online'), findsNothing);

      await tester.enterText(find.byType(TextField), 'Hello there');
      await tester.pump();
      await tester.tap(find.byIcon(CupertinoIcons.arrow_up));
      await tester.pump();
      expect(
        find.text('Cannot send message: contact unavailable'),
        findsOneWidget,
      );

      // Advance well past old 600ms / 1400ms / 2400ms / 2600ms fake timers.
      await tester.pump(const Duration(seconds: 6));

      expect(find.text('Sounds great! Looking forward to it 🙌'), findsNothing);
      expect(find.text('Sent'), findsNothing);
      expect(find.text('Delivered'), findsNothing);
      expect(find.text('Hello there'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('TermsPrivacyScreen hides unavailable Apple sign-in', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: TermsPrivacyScreen())),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byIcon(Icons.apple), findsNothing);
    expect(find.text('Get started'), findsOneWidget);
    expect(find.text('Sign in with passkey'), findsOneWidget);
    expect(find.text('Create account'), findsNothing);
    expect(find.text('Recover account'), findsNothing);
  });

  testWidgets(
    'Storage and Android backup are separate and show restored counts',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: AccountScreen())),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Storage'));
      await tester.pumpAndSettle();
      // The disk scan can keep its progress indicator animating in fake time.
      Future<void> finishTransition() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
      }

      await tester.tap(find.text('Storage'));
      await finishTransition();
      expect(find.byType(StorageScreen), findsOneWidget);
      expect(find.text('Phone storage'), findsOneWidget);
      expect(find.text('Large files'), findsOneWidget);
      expect(find.text('Show breakdown'), findsOneWidget);

      int count(String label) {
        final row = find.widgetWithText(Row, label).last;
        final value = find
            .descendant(of: row, matching: find.byType(Text))
            .last;
        return int.parse(tester.widget<Text>(value).data!);
      }

      final direct = count('Direct chats');
      final groups = count('Group chats');
      final messages = count('Messages stored');
      expect(find.text('Chat backup'), findsNothing);
      if (defaultTargetPlatform == TargetPlatform.android) {
        Navigator.of(tester.element(find.byType(StorageScreen))).pop();
        await finishTransition();
        await tester.ensureVisible(find.text('Backup'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Backup'));
        await finishTransition();
        expect(find.text('Check Google Drive'), findsNothing);
        expect(find.text('Import backup'), findsOneWidget);
        expect(find.text('Export backup'), findsOneWidget);

        // Simulate restoring history while the backup route is active.
        await tester.runAsync(() async {
          final history = StorageService.historyRepository;
          await history.upsertBatch('viewer', 'direct', 'backup_peer', [
            {'id': 'first', 'text': 'Hello', 'timestampMs': 1730030010000},
            {'id': 'reply', 'text': 'Hi', 'timestampMs': 1730030011000},
          ]);
          await history.upsertBatch('viewer', 'group', 'backup_group', [
            {'id': 'group', 'text': 'Hello all', 'timestampMs': 1730030012000},
          ]);
        });
        await tester.pageBack();
        await finishTransition();
        await tester.tap(find.text('Storage'));
        await finishTransition();
        expect(count('Direct chats'), direct + 1);
        expect(count('Group chats'), groups + 1);
        expect(count('Messages stored'), messages + 3);
      } else {
        expect(find.text('Chat backup'), findsNothing);
      }

      await tester.ensureVisible(find.text('Manage storage'));
      await finishTransition();
      await tester.tap(find.text('Manage storage'));
      await finishTransition();
      expect(find.text('Clear media cache'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await finishTransition();
      expect(find.text('Clear media cache'), findsNothing);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('account keeps settings without share, support or invites', (
    tester,
  ) async {
    await prefsBox.put('user_handle', '@alice');
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: AccountScreen())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Starred'), findsOneWidget);
    expect(find.text('@alice'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Change profile photo')),
      findsOneWidget,
    );
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(SliverPersistentHeader), findsNothing);
    expect(find.byIcon(CupertinoIcons.doc_on_doc), findsOneWidget);
    expect(find.text('Share account'), findsNothing);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byType(UserAvatar, skipOffstage: false)).dy,
      lessThan(0),
    );
    await tester.ensureVisible(find.text('About'));
    await tester.pumpAndSettle();
    expect(find.text('About').hitTestable(), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('Lists')).dy, greaterThan(84));
    expect(find.text('About').hitTestable(), findsOneWidget);
    final order = [
      'Lists',
      'Starred',
      'Account',
      'Security',
      'Privacy',
      'Appearance',
      'Accessibility',
      'Storage',
      'Backup',
      'About',
    ];
    for (var i = 1; i < order.length; i++) {
      expect(
        tester.getCenter(find.text(order[i])).dy,
        greaterThan(tester.getCenter(find.text(order[i - 1])).dy),
      );
    }
    expect(find.text('Support'), findsNothing);
    expect(find.text('Invite a friend'), findsNothing);
  });

  testWidgets(
    'About shows the installed build and opens both legal summaries',
    (tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'SaySo',
        packageName: 'com.kiazzen.sayso',
        version: '1.2.3',
        buildNumber: '45',
        buildSignature: '',
      );
      await tester.pumpWidget(const MaterialApp(home: AboutScreen()));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Version 1.2.3 (45)'), findsOneWidget);
      final pip = find.byType(Pip);
      expect(tester.widget<Pip>(pip).palette, 'white');
      final tile = find.ancestor(
        of: pip,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).gradient is LinearGradient,
        ),
      );
      expect(tester.getSize(tile).aspectRatio, 1);
      expect(find.text('by Kiazzen Studio'), findsOneWidget);
      for (final (label, title) in [
        ('Privacy', 'Privacy Policy'),
        ('Terms', 'Terms of Service'),
      ]) {
        await tester.tap(find.text(label));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text(title), findsOneWidget);
        await tester.tap(find.byTooltip('Cancel'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }
    },
  );

  testWidgets('Privacy opens blocked chats and follows the stored list', (
    tester,
  ) async {
    await prefsBox.put('blocked_contacts', ['peer_blocked']);
    await tester.runAsync(
      () => contactsBox.put('peer_blocked', {'name': 'Sky'}),
    );
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: PrivacySettingsScreen())),
    );
    await tester.tap(find.text('Blocked chats'));
    await tester.pumpAndSettle();
    expect(find.text('Sky'), findsOneWidget);
    expect(find.text('Unblock'), findsOneWidget);
    await prefsBox.put('blocked_contacts', <String>[]);
    await tester.pumpAndSettle();
    expect(find.text('No blocked chats'), findsOneWidget);
    expect(find.text('Sky'), findsNothing);
  });

  testWidgets(
    'Lists opens the rounded name sheet and advances to chat selection',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [conversationsProvider.overrideWith(_Chats.new)],
          child: const MaterialApp(home: ListsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Unread'), findsOneWidget);
      await tester.tap(find.text('New list'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Weekend');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add chats'));
      await tester.pumpAndSettle();
      expect(find.text('Weekend'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Weekend'), findsNothing);
    },
  );

  testWidgets('Starred shows only saved direct messages and can unstar them', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await StorageService.historyRepository.upsertBatch(
        'viewer',
        'direct',
        'star_peer',
        [
          {
            'id': 'starOne',
            'text': 'Keep this',
            'is_starred': true,
            'timestamp': '2026-12-12T08:00:00Z',
          },
          {
            'id': 'starTwo',
            'text': 'Skip this',
            'is_starred': false,
            'timestamp': '2026-12-12T08:01:00Z',
          },
        ],
      );
    });
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: StarredMessagesScreen(peerId: 'star_peer')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Keep this'), findsOneWidget);
    expect(find.text('Skip this'), findsNothing);
    final unstar = tester
        .widget<IconButton>(
          find.ancestor(
            of: find.byTooltip('Unstar'),
            matching: find.byType(IconButton),
          ),
        )
        .onPressed!;
    await tester.runAsync(() async {
      unstar();
      final saved = await StorageService.historyRepository.find(
        'viewer',
        'direct',
        'star_peer',
        'starOne',
      );
      expect(saved?['is_starred'], isFalse);
    });
    await tester.pumpAndSettle();
    expect(find.text('No starred messages'), findsOneWidget);
  });

  testWidgets('default background respects direct and group overrides', (
    tester,
  ) async {
    await prefsBox.put(ChatBackground.key(null), 'sky');
    expect(ChatBackground.current('peer'), ChatBackground.sky);
    expect(ChatBackground.current('group_a'), ChatBackground.sky);
    await prefsBox.put(ChatBackground.key('peer'), 'rose');
    await prefsBox.put(ChatBackground.key('group_a'), 'system');
    await prefsBox.put(ChatBackground.key(null), 'mint');
    expect(ChatBackground.current('peer'), ChatBackground.rose);
    expect(ChatBackground.current('group_a'), ChatBackground.system);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = ChatBackground.choose(
      tester.element(find.byType(Scaffold)),
      'peer',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Use app background'));
    await tester.tap(find.text('Use app background'));
    await tester.pumpAndSettle();
    await result;
    expect(ChatBackground.current('peer'), ChatBackground.mint);
  });

  testWidgets('account security only offers supported controls', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authProvider.overrideWith(_AccountSettingsAuth.new)],
        child: const MaterialApp(home: AccountSettingsScreen.security()),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Security notifications'), findsNothing);
    expect(
      find.textContaining('Get notified when encryption keys'),
      findsNothing,
    );
    expect(find.text('Passkeys'), findsOneWidget);
    expect(find.text('Two-step verification'), findsOneWidget);
    expect(find.text('Account protection'), findsOneWidget);
    expect(find.text('Actions'), findsNothing);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authProvider.overrideWith(_AccountSettingsAuth.new)],
        child: const MaterialApp(home: AccountSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Account details'), findsOneWidget);
    expect(find.text('Actions'), findsOneWidget);
    expect(find.text('Passkeys'), findsNothing);
  });

  testWidgets('Standalone settings screens hide mock and no-op features', (
    tester,
  ) async {
    // 1. AccountScreen hides App language & Notification
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: AccountScreen())),
    );
    await tester.pumpAndSettle();
    expect(find.text('App language'), findsNothing);
    expect(find.text('Notification'), findsNothing);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Storage & backup'), findsNothing);
    expect(find.text('Storage'), findsOneWidget);
    expect(find.text('Data'), findsNothing);

    // 2. AppearanceSettingsScreen hides no-op CHAT ACCENT
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: AppearanceSettingsScreen())),
    );
    await tester.pumpAndSettle();
    expect(find.text('CHAT ACCENT'), findsNothing);
    expect(find.text('Classic Dark'), findsNothing);
    expect(find.text('Chat background'), findsOneWidget);
    expect(find.text('Chat text size'), findsNothing);
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: AccessibilitySettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Chat text size'), findsOneWidget);
    expect(find.text('Pinned chats'), findsOneWidget);

    // 3. StorageScreen hides mock Network (3.8 GB / 8.6 GB) and auto-download
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: StorageScreen())),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Manage storage'), findsOneWidget);
    expect(find.text('Network usage'), findsNothing);
    expect(find.text('3.8 GB'), findsNothing);
    expect(find.text('8.6 GB'), findsNothing);
    expect(find.text('Media auto-download'), findsNothing);

    // 4. Only active controls appear in privacy settings.
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: PrivacySettingsScreen())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Moments'), findsNothing);
    expect(find.text('Bio'), findsNothing);
    expect(find.text('Blocked chats'), findsOneWidget);
    expect(find.text('Online and last seen'), findsNothing);
    expect(find.text('Profile photo'), findsNothing);
    expect(find.text('Groups'), findsNothing);
    expect(find.text('Read receipts'), findsOneWidget);
    expect(find.text('App lock'), findsOneWidget);
  });
}
