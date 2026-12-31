import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sayso_app/components/chat/chat_header.dart';
import 'package:sayso_app/components/chat/chat_page_route.dart';
import 'package:sayso_app/components/chat/imessage_bubble.dart';
import 'package:sayso_app/components/chat/stacked_media_cards.dart';
import 'package:sayso_app/components/user_avatar.dart';
import 'package:sayso_app/core/theme/app_theme.dart';
import 'package:sayso_app/features/chat/presentation/providers/conversations_provider.dart';
import 'package:sayso_app/features/chat/presentation/widgets/image_bubble.dart';
import 'package:sayso_app/features/chat/presentation/widgets/inbox_preview.dart';
import 'package:sayso_app/features/chat/presentation/widgets/rich_attachment_bubbles.dart';
import 'package:sayso_app/features/contacts/domain/contact_model.dart';
import 'package:sayso_app/models/chat_models.dart' show ChatItem;
import 'package:sayso_app/providers/chat_providers.dart';
import 'package:sayso_app/screens/appearance_settings_screen.dart';
import 'package:sayso_app/screens/chats_screen.dart';
import 'package:sayso_app/services/api/settings_sync_service.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

import 'support/widget_pages.dart';

const names = ['Leah', 'Alex', 'Maya', 'Milo', 'Jade', 'Riya', 'Sam'];
const latest = '12345678-1234-4234-9234-123456789abc';

class _Inbox extends ConversationsNotifier {
  @override
  List<Conversation> build() => [
    for (var i = 0; i < names.length; i++)
      Conversation(
        peer: SaysoContact(
          id: 'p$i',
          name: names[i],
          phoneHash: '',
          avatarUrl: '',
          identityPublicKey: '',
        ),
        lastMessageText: 'Latest $i',
        lastMessageTime: DateTime(2026, 12, 20 - i),
        lastMessageId: latest,
        unreadCount: i == 0 ? 1 : 0,
      ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  final opened = <String>[], info = <String>[];
  Box<dynamic> prefs() => StorageService.userPrefsBox;
  setUpAll(() async {
    FlutterSecureStorage.setMockInitialValues({});
    StorageService.contactsBox = await Hive.openBox(
      'contacts',
      bytes: Uint8List(0),
    );
    StorageService.userPrefsBox = await Hive.openBox(
      'prefs',
      bytes: Uint8List(0),
    );
    StorageService.historyIndexBox = await Hive.openBox(
      'index',
      bytes: Uint8List(0),
    );
    StorageService.historyPagesBox = WidgetPages(
      await Hive.openBox('history', bytes: Uint8List(0)),
    );
    StorageService.pendingReadsBox = await Hive.openBox(
      'reads',
      bytes: Uint8List(0),
    );
    await StorageService.saveToken('user_id', 'me');
    const image = '{"sayso_type":"media","media_type":"image"}';
    const video =
        '{"sayso_type":"media","media_type":"file","file_name":"movie.mp4"}';
    await StorageService.historyRepository.upsertBatch('me', 'direct', 'p1', [
      {'id': 'pic', 'text': image, 'sender_id': 'p1', 'timestampMs': 10},
      {
        'id': 'separator',
        'text': 'Hello',
        'sender_id': 'p1',
        'timestampMs': 20,
      },
      {'id': 'clip', 'text': video, 'sender_id': 'p1', 'timestampMs': 30},
    ]);
    await StorageService.historyRepository.upsertBatch(
      'me',
      'group',
      'group_media',
      [
        for (final i in [1, 2])
          {
            'id': 'photo$i',
            'text': 'Photo',
            'senderId': 'p2',
            'senderName': 'Maya',
            'timestampMs': i,
            'mediaJson': image,
          },
        {
          'id': 'clip',
          'text': 'Video',
          'senderId': 'p3',
          'senderName': 'Milo',
          'timestampMs': 30,
          'mediaJson': video,
        },
      ],
    );
    await StorageService.historyRepository.upsertBatch('me', 'direct', 'p0', [
      {
        'id': 'old',
        'text': 'hidden text',
        'is_deleted': true,
        'sender_id': 'p0',
        'timestampMs': 10,
      },
      {
        'id': latest,
        'text': 'Meet at six?',
        'sender_id': 'p0',
        'timestampMs': 20,
      },
    ]);
    await StorageService.historyRepository.upsertBatch(
      'me',
      'group',
      'group_a',
      [
        {
          'id': latest,
          'text': 'See you there',
          'senderName': 'Leah',
          'senderId': 'p0',
          'timestampMs': 20,
        },
      ],
    );
  });
  tearDownAll(() async {
    await StorageService.historyRepository.flush();
    await Hive.close();
  });
  setUp(() async {
    await prefs().clear();
    await StorageService.pendingReadsBox.clear();
    container = ProviderContainer(
      overrides: [conversationsProvider.overrideWith(_Inbox.new)],
    );
    opened.clear();
    info.clear();
  });
  tearDown(() => container.dispose());

  for (final id in ['p0', 'group_a']) {
    testWidgets('pinned $id avatar flies to the chat header and back', (
      t,
    ) async {
      final group = id.startsWith('group_');
      final name = group ? 'Friends' : names.first;
      if (group) {
        await prefs().put('local_groups', [
          {
            'id': id,
            'name': name,
            'lastMessageTime': '2026-12-20T14:30:00',
            'lastMessageText': 'last',
            'unreadCount': 2,
          },
        ]);
      }
      await prefs().put('pinned_chat_ids', ['p1', id]);
      container.read(appearanceSettingsProvider.notifier).setPinGrid(true);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder: (context) => ChatsScreen(
                onChatClick: (selected) => Navigator.of(context).push(
                  ChatPageRoute<void>(
                    builder: (ctx) => Scaffold(
                      body: ChatHeader(
                        chatId: selected,
                        name: name,
                        avatarUrl: '',
                        onBack: () => Navigator.pop(ctx),
                        onProfile: null,
                        isGroup: group,
                        presence: '',
                        online: false,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      // Tap while an unpin is still moving this chat into the first slot.
      await prefs().put('pinned_chat_ids', [id]);
      await t.pump();
      await t.pump(const Duration(milliseconds: 120));
      final pin = find.byKey(ValueKey('pin_$id')).hitTestable();
      await t.tap(pin);
      final flight = find.ancestor(
        of: find.byWidgetPredicate((w) => w is UserAvatar && w.identity == id),
        matching: find.byType(FittedBox),
      );
      Future<void> checkFlight() async {
        await t.pump();
        await t.pump(const Duration(milliseconds: 90));
        expect(flight, findsNWidgets(2));
        expect(t.getSize(flight.first).width, inExclusiveRange(46, 86));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }

      await checkFlight();
      expect(find.byType(ChatHeader), findsOneWidget);
      Navigator.of(t.element(find.byType(ChatHeader))).pop();
      await checkFlight();
      expect(pin, findsOneWidget);
    });
  }

  for (final group in [false, true]) {
    final kind = group ? 'group' : 'direct';
    testWidgets(
      '$kind preview reaches the first saved message without reading',
      (t) async {
        final chat = ChatItem(
          id: group ? 'group_long' : 'long',
          name: 'Long thread',
          message: 'Entry 96',
          time: '',
          isGroup: group,
          unreadCount: 97,
          avatarUrl: '',
        );
        await StorageService.historyRepository.upsertBatch(
          'me',
          kind,
          chat.id,
          [
            for (var i = 0; i < 97; i++)
              {
                'id': 'id_${i.toString().padLeft(3, '0')}',
                'text': 'Entry $i',
                if (group) 'senderId': 'p1' else 'sender_id': 'p1',
                if (group) 'senderName': 'Alex',
                // Page boundaries fall inside messages with the same timestamp.
                'timestampMs': 1700000000000 + i ~/ 10,
              },
          ],
        );
        await t.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showInboxPreview(context, chat),
                  child: const Text('Preview'),
                ),
              ),
            ),
          ),
        );
        await t.tap(find.text('Preview'));
        await t.pumpAndSettle();
        expect(find.text('Entry 96'), findsOneWidget);
        expect(find.text('Entry 0'), findsNothing);
        final list = find.byType(ListView);
        for (
          var i = 0;
          i < 22 && find.text('Entry 0').evaluate().isEmpty;
          i++
        ) {
          await t.drag(list, const Offset(0, 280));
          await t.pumpAndSettle();
        }
        expect(find.text('Entry 0'), findsOneWidget);
        await t.drag(list, const Offset(0, 380));
        await t.pumpAndSettle();
        // Preview bubbles deliberately ignore taps. Check their visible bounds.
        final first = t.getRect(find.text('Entry 0'));
        final viewport = t.getRect(list);
        expect(first.top, greaterThanOrEqualTo(viewport.top));
        expect(first.bottom, lessThanOrEqualTo(viewport.bottom));
        expect(find.text('Entry 0').hitTestable(), findsNothing);
        expect(find.text('Mark as read'), findsOneWidget);
        expect(StorageService.pendingReadsBox.isEmpty, isTrue);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('Accessibility saves List and Grid for the active account', (
    tester,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const AccessibilitySettingsScreen(),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('Grid'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grid'));
    await tester.pumpAndSettle();
    expect(prefs().get('appearance_pin_grid'), isTrue);
    await tester.tap(find.text('List'));
    await tester.pumpAndSettle();
    expect(prefs().get('appearance_pin_grid'), isFalse);
  });

  Future<void> show(WidgetTester t) async {
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: ChatsScreen(
            onChatClick: opened.add,
            onChatInfo: (c) => info.add(c.id),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> hold(WidgetTester t, String name) async {
    await t.longPress(find.text(name).first);
    await t.pumpAndSettle();
  }

  testWidgets(
    'tall preview starts near safe top and uses real chat and media bubbles',
    (t) async {
      await t.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await show(t);
      await hold(t, 'Alex');
      expect(t.getTopLeft(find.text('Alex').last).dy, lessThan(40));
      expect(find.byType(IMessageBubble), findsOneWidget);
      expect(find.byType(ImageBubble), findsOneWidget);
      expect(find.byType(FileBubble), findsOneWidget);
      expect(t.widget<FileBubble>(find.byType(FileBubble)).msg.isVideo, isTrue);
      await t.tapAt(t.getCenter(find.byType(FileBubble)));
      await t.pumpAndSettle();
      expect(find.text('Contact info'), findsOneWidget);
      expect(opened, isEmpty);
      expect(StorageService.pendingReadsBox.isEmpty, isTrue);
    },
  );

  testWidgets(
    'group preview renders a photo album and video without opening the chat',
    (t) async {
      await t.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await prefs().put('local_groups', [
        {
          'id': 'group_media',
          'name': 'Gallery',
          'lastMessageTime': '2026-12-22T14:30:00',
          'lastMessageText': 'Video',
          'lastMessageId': 'clip',
          'unreadCount': 3,
        },
      ]);
      await show(t);
      await hold(t, 'Gallery');
      expect(find.byType(StackedMediaCards), findsOneWidget);
      expect(find.byType(ImageBubble), findsNWidgets(2));
      expect(find.byType(FileBubble), findsOneWidget);
      expect(find.text('Mark as read'), findsOneWidget);
      expect(prefs().get('local_groups').first['unreadCount'], 3);
      expect(opened, isEmpty);
    },
  );

  test(
    'pin limit applies to unique valid IDs, preserving their original order',
    () {
      expect(
        SettingsSyncService.pinsFrom([
          'b',
          'a',
          'b',
          null,
          '',
          'c',
          'd',
          'e',
          'f',
          'g',
        ]).toList(),
        ['b', 'a', 'c', 'd', 'e', 'f'],
      );
    },
  );
  testWidgets(
    'holding, dismissing and opening contact info never read the chat',
    (t) async {
      await show(t);
      await hold(t, 'Leah');
      expect(find.text('Meet at six?'), findsOneWidget);
      expect(find.text('hidden text'), findsNothing);
      expect(find.text('Mark as read'), findsOneWidget);
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      expect(find.text('Mark as read'), findsNothing);
      await hold(t, 'Leah');
      await t.tap(find.text('Contact info'));
      await t.pumpAndSettle();
      expect(info, ['p0']);
      expect(opened, isEmpty);
      expect(container.read(conversationsProvider).first.unreadCount, 1);
      expect(StorageService.pendingReadsBox.isEmpty, isTrue);
    },
  );
  testWidgets('explicit read clears the badge and respects disabled receipts', (
    t,
  ) async {
    await prefs().put('privacy_read_receipts', false);
    await show(t);
    await hold(t, 'Leah');
    await t.tap(find.text('Mark as read'));
    await t.pumpAndSettle();
    expect(container.read(conversationsProvider).first.unreadCount, 0);
    expect(StorageService.pendingReadsBox.isEmpty, isTrue);
    expect(opened, isEmpty);
  });
  testWidgets('previewing a pinned group never sends a read until requested', (
    t,
  ) async {
    await prefs().put('local_groups', [
      {
        'id': 'group_a',
        'name': 'Friends',
        'lastMessageId': latest,
        'lastMessageTime': '2026-12-20T14:30:00',
        'lastMessageText': 'last',
        'unreadCount': 2,
      },
    ]);
    await prefs().put('pinned_chat_ids', ['group_a']);
    container.read(appearanceSettingsProvider.notifier).setPinGrid(true);
    final calls = <String>[];
    await http.runWithClient(
      () async {
        await show(t);
        await hold(t, 'Friends');
        expect(find.text('See you there'), findsOneWidget);
        expect(find.text('Group info'), findsOneWidget);
        expect(find.text('Unpin'), findsWidgets);
        expect(calls, isEmpty);
        expect(opened, isEmpty);
        await t.tap(find.text('Mark as read'));
        await t.pumpAndSettle();
        expect(calls, ['/api/groups/group_a/read']);
        expect(prefs().get('local_groups').first['unreadCount'], 0);
        await t.pump(const Duration(milliseconds: 1300));
        await t.pumpAndSettle();
      },
      () => MockClient((req) async {
        if (req.method == 'GET') return http.Response('{"groups":[]}', 200);
        calls.add(req.url.path);
        expect(req.body, contains(latest));
        return http.Response('{}', 200);
      }),
    );
  });

  testWidgets(
    'swipe pin keeps a single row and grid changes survive provider recreation',
    (t) async {
      await http.runWithClient(() async {
        await show(t);
        await t.drag(find.text('Alex'), const Offset(420, 0));
        await t.pumpAndSettle();
        expect(SettingsSyncService.pinnedChats, {'p1'});
        expect(find.text('Alex'), findsOneWidget);
        expect(
          t.getCenter(find.text('Alex')).dy,
          lessThan(t.getCenter(find.text('Leah')).dy),
        );
        container.read(appearanceSettingsProvider.notifier).setPinGrid(true);
        container.invalidate(appearanceSettingsProvider);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('pin_p1')), findsOneWidget);
        expect(find.text('Alex'), findsOneWidget);
      }, () => MockClient((req) async => http.Response('{}', 200)));
    },
  );

  testWidgets('explicit mark read queues the direct receipt once', (t) async {
    await show(t);
    await hold(t, 'Leah');
    expect(StorageService.pendingReadsBox.isEmpty, isTrue);
    await t.tap(find.text('Mark as read'));
    await t.pumpAndSettle();
    expect(StorageService.pendingReadsBox.get('me:p0'), [latest]);
    expect(container.read(conversationsProvider).first.unreadCount, 0);
  });

  testWidgets(
    'six grid pins replace rows, cap a seventh and move back on unpin',
    (t) async {
      await t.binding.setSurfaceSize(const Size(375, 812));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await prefs().put('pinned_chat_ids', [for (var i = 0; i < 6; i++) 'p$i']);
      container.read(appearanceSettingsProvider.notifier).setPinGrid(true);
      await http.runWithClient(() async {
        await show(t);
        for (final name in names) {
          expect(find.text(name), findsOneWidget);
        }
        expect(
          t.getCenter(find.text('Leah')).dy,
          t.getCenter(find.text('Maya')).dy,
        );
        expect(
          t.getCenter(find.text('Milo')).dy,
          greaterThan(t.getCenter(find.text('Maya')).dy),
        );
        await t.tap(find.text('Milo'));
        await t.pumpAndSettle();
        expect(opened, ['p3']);
        await hold(t, 'Sam');
        await t.tap(find.text('Pin').last);
        await t.pumpAndSettle();
        expect(find.textContaining('up to 6'), findsOneWidget);
        await hold(t, 'Alex');
        await t.tap(find.text('Unpin').last);
        await t.pumpAndSettle();
        expect(SettingsSyncService.pinnedChats, hasLength(5));
        expect(find.text('Alex'), findsOneWidget);
        await hold(t, 'Sam');
        await t.tap(find.text('Pin').last);
        await t.pumpAndSettle();
        expect(SettingsSyncService.pinnedChats.last, 'p6');
        expect(find.byKey(const ValueKey('pin_p6')), findsOneWidget);
        container.read(appearanceSettingsProvider.notifier).setPinGrid(false);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('pin_p6')), findsNothing);
        expect(find.text('Sam'), findsOneWidget);
      }, () => MockClient((req) async => http.Response('{}', 200)));
    },
  );
}
