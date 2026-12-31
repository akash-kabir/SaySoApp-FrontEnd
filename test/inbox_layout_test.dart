import 'package:sayso_app/features/pip/pip.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/components/avatar_palette.dart';
import 'package:sayso_app/components/user_avatar.dart';
import 'package:sayso_app/core/theme/app_colors.dart';
import 'package:sayso_app/core/theme/screen_theme.dart';
import 'package:sayso_app/features/chat/presentation/providers/conversations_provider.dart';
import 'package:sayso_app/features/contacts/domain/contact_model.dart';
import 'package:sayso_app/screens/chats_screen.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

class _Inbox extends ConversationsNotifier {
  @override
  List<Conversation> build() => [
    for (final n in [1, 3, 2])
      Conversation(
        peer: SaysoContact(
          id: 'p$n',
          name: 'Person $n',
          phoneHash: '',
          avatarUrl: '',
          identityPublicKey: '',
        ),
        lastMessageTime: DateTime(2026, 1, n),
        lastMessageText: 'Hello $n',
        isLastMessageMe: n == 3,
        isLastMessageRead: n == 3,
        unreadCount: n == 2 ? 2 : 0,
      ),
  ];
}

class _Empty extends ConversationsNotifier {
  @override
  List<Conversation> build() => [];
}

void main() {
  setUp(() async {
    StorageService.userPrefsBox = await Hive.openBox(
      'layout',
      bytes: Uint8List(0),
    );
  });
  tearDown(() => StorageService.userPrefsBox.close());

  testWidgets('typing replaces only its own preview and returns to last text', (tester) async {
    final container = ProviderContainer(overrides: [
      conversationsProvider.overrideWith(_Inbox.new),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: Scaffold(body: ChatsScreen(onChatClick: (_) {}))),
    ));
    await tester.pumpAndSettle();
    final typing = container.read(typingUsersProvider.notifier);
    typing.setTyping('p3', true);
    await tester.pumpAndSettle();
    expect(find.text('Typing…'), findsOneWidget);
    expect(find.text('Hello 2'), findsOneWidget);
    expect(find.text('Hello 3'), findsNothing);
    typing.setTyping('p3', false);
    await tester.pumpAndSettle();
    expect(find.text('Hello 3'), findsOneWidget);
    expect(find.text('Typing…'), findsNothing);
  });

  test('24 distinct gradients with stable fallback colours', () {
    expect(avatarGradients.toSet(), hasLength(24));
    expect({for (var i = 0; i < 500; i++) avatarGradient('user-$i')}, hasLength(24));
    expect(avatarGradient(' user '), avatarGradient('user'));
  });

  testWidgets(
    'filter animation stays clear of the first avatar with enlarged text',
    (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [conversationsProvider.overrideWith(_Inbox.new)],
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
              child: ChatsScreen(onChatClick: (_) {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Hello 3'), findsOneWidget);
      expect(find.text('Seen'), findsNothing);
      // The tappable row merges the count with its name, time and preview.
      expect(
        find.bySemanticsLabel(RegExp(r'\b2 unread messages\b')),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.text('Person 3')).dy,
        lessThan(tester.getTopLeft(find.text('Person 1')).dy),
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 75));
      await tester.pump();
      final firstChatAvatar = find.byWidgetPredicate(
        (widget) => widget is UserAvatar && widget.identity == 'p3',
      );
      for (final ms in [40, 80, 150]) {
        await tester.pump(Duration(milliseconds: ms));
        final listTop = tester.getTopLeft(find.byType(CustomScrollView)).dy;
        expect(
          tester.getTopLeft(firstChatAvatar).dy,
          greaterThanOrEqualTo(listTop),
        );
      }
      expect(
        tester.getBottomLeft(find.text('Unread (1)')).dy,
        lessThan(tester.getTopLeft(firstChatAvatar).dy),
      );
      // With enlarged text the unread count pushes Groups along the horizontal strip.
      await tester.ensureVisible(find.text('Groups'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Groups'));
      await tester.pumpAndSettle();
      expect(find.text('No group chats'), findsOneWidget);
      await tester.tap(find.text('Show all chats'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 9));
      await tester.pumpAndSettle();
      expect(find.text('Unread (1)'), findsNothing);
      expect(find.text('Person 3'), findsOneWidget);
    },
  );

  testWidgets('empty content centred between header and search', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [conversationsProvider.overrideWith(_Empty.new)],
        child: MaterialApp(home: ChatsScreen(onChatClick: (_) {})),
      ),
    );
    await tester.pumpAndSettle();
    final top = tester.getTopLeft(find.byType(CustomScrollView)).dy;
    final bottom = tester.getCenter(find.text('Search')).dy - 23;
    expect(find.byType(Pip), findsNothing);
    final text = tester.getCenter(find.text('No messages yet')).dy;
    expect(text, closeTo((top + bottom) / 2, 1));
  });

  testWidgets(
    'Android bar follows app brightness, authentication always black',
    (tester) async {
      for (final dark in [false, true]) {
        for (final auth in [false, true]) {
          const child = SizedBox.expand();
          await tester.pumpWidget(
            MaterialApp(
              theme: dark ? ThemeData.dark() : ThemeData.light(),
              home: auth
                  ? const ScreenTheme.auth(child: child)
                  : const ScreenTheme(child: child),
            ),
          );
          await tester.pumpAndSettle();
          final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
            find
                .descendant(
                  of: find.byType(ScreenTheme),
                  matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
                )
                .first,
          );
          expect(
            region.value.systemNavigationBarColor,
            auth
                ? Colors.black
                : dark
                ? AppColors.dark.scaffoldBackground
                : Colors.white,
          );
          expect(region.value.systemNavigationBarContrastEnforced, isFalse);
          expect(
            region.value.systemNavigationBarIconBrightness,
            auth || dark ? Brightness.light : Brightness.dark,
          );
        }
      }
    },
  );
}
