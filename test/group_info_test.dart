import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sayso_app/core/theme/app_theme.dart';
import 'package:sayso_app/screens/group_info_screen.dart';
import 'package:sayso_app/components/user_avatar.dart';

void main() {
  testWidgets('shows the chat header immediately without a cached roster', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    await tester.pumpWidget(
      MaterialApp(
        home: GroupInfoScreen(
          groupId: 'cold',
          initialName: 'From chat',
          get: (_) => response.future,
        ),
      ),
    );
    expect(find.text('From chat'), findsOneWidget);
    final avatar = tester.widget<UserAvatar>(find.byType(UserAvatar).first);
    expect(avatar.identity, 'cold');
    expect(avatar.name, 'From chat');
    expect(find.byType(CupertinoActivityIndicator), findsNothing);
    expect(find.byType(RefreshIndicator), findsNothing);
    response.complete(http.Response('{}', 503));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets(
      'group photo and title scroll with the members while Back stays fixed (dark=$dark)',
      (tester) async {
        final viewport = Size(360, dark ? 500 : 440);
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const name = 'Studio with a very long group name for testing';
        var requests = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
            home: MediaQuery(
              data: MediaQueryData(
                size: viewport,
                padding: const EdgeInsets.only(top: 32),
                textScaler: TextScaler.linear(dark ? 1.8 : 1),
              ),
              child: GroupInfoScreen(
                groupId: 'group_1',
                get: (_) async {
                  requests++;
                  return http.Response('''{"group":{
                "id":"group_1","name":"$name","created_by":"1",
                "members":[{"id":"1","name":"Mira","role":"admin"},
                           {"id":"2","name":"Ray","role":"member"}]
              }}''', 200);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final title = find.text(name);
        final back = find.byTooltip('Back');
        final subtitle = find.text('Admin · Mira');
        expect(find.text('2 People'), findsOneWidget);
        final position = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
        expect(subtitle, findsOneWidget);
        expect(position.maxScrollExtent, greaterThan(0));
        expect(find.byType(SliverPersistentHeader), findsNothing);
        final backRect = tester.getRect(back);
        final expandedY = tester.getCenter(title).dy;
        final peopleY = tester.getCenter(find.text('2 People')).dy;
        final avatar = find.byType(UserAvatar).first;
        final initialAvatar = tester.getRect(avatar);
        final photoSize = tester.getSize(avatar);
        expect(tester.getTopLeft(find.byType(CustomScrollView)).dy, 0);
        expect(initialAvatar.top, 32 + 26);
        expect(backRect.top, greaterThanOrEqualTo(32));
        expect(initialAvatar.overlaps(backRect), isFalse);
        expect(
          find.byWidgetPredicate(
            (w) => w is Hero && w.tag == 'contact-back-group_1',
          ),
          findsOneWidget,
        );
        Future<void> scrollTo(double fraction) async {
          position.jumpTo(position.maxScrollExtent * fraction);
          await tester.pump();
          expect(tester.getRect(back), backRect);
          expect(title, findsOneWidget);
          expect(
            tester.getCenter(title).dy,
            closeTo(expandedY - position.pixels, .1),
          );
          expect(
            tester.getCenter(find.text('2 People')).dy,
            closeTo(peopleY - position.pixels, .1),
          );
          expect(tester.getSize(avatar), photoSize);
          expect(
            tester.getRect(avatar).top,
            closeTo(initialAvatar.top - position.pixels, .1),
          );
          expect(tester.takeException(), isNull);
        }

        await scrollTo(.4);
        final middleY = tester.getCenter(title).dy;
        expect(middleY, lessThan(expandedY));
        await scrollTo(.75);
        expect(subtitle, findsOneWidget);
        final risingY = tester.getCenter(title).dy;
        await scrollTo(1);
        expect(tester.getRect(avatar).top, lessThan(32));
        expect(tester.getCenter(title).dy, lessThan(risingY));
        expect(tester.getCenter(title).dx, closeTo(180, .1));
        expect(tester.widget<Text>(title).style?.fontSize, 22);
        await scrollTo(.4);
        expect(tester.getCenter(title).dy, closeTo(middleY, .1));
        await scrollTo(0);
        expect(tester.getCenter(title).dy, closeTo(expandedY, .1));
        expect(subtitle, findsOneWidget);
        await tester.dragFrom(const Offset(180, 340), const Offset(0, 400));
        await tester.pumpAndSettle();
        expect(find.byType(RefreshIndicator), findsNothing);
        expect(requests, 1);
      },
    );
  }

  testWidgets('retry loads the group and filters members by role', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: GroupInfoScreen(
          groupId: 'group_1',
          get: (path) async {
            requests.add(path);
            if (requests.length == 1) return http.Response('{}', 503);
            return http.Response('''{"group":{
            "id":"group_1","name":"Studio","created_by":"1",
            "members":[{"id":"1","name":"Mira","role":"admin"},
                       {"id":"2","name":"Ray","role":"member"}]
          }}''', 200);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(requests, ['/groups/group_1', '/groups/group_1']);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('2 People'));
    await tester.pumpAndSettle();
    expect(find.text('Ray'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'creator');
    await tester.pumpAndSettle();
    expect(find.text('Ray'), findsNothing);
    expect(find.text('Mira'), findsWidgets);
    expect(find.text('Admin'), findsOneWidget);
  });
}
