import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/chat_page_route.dart';
import 'package:sayso_app/components/info_header.dart';
import 'package:sayso_app/components/user_avatar.dart';

void main() {
  for (final id in ['peer', 'group_1']) {
    testWidgets('$id avatar follows the route and stays mounted on scroll', (
      tester,
    ) async {
      const avatar = UserAvatar(imageUrl: '', name: 'Sky', size: 46);
      final header = InfoHeader(
        chatId: id,
        name: 'Sky',
        avatar: const UserAvatar(imageUrl: '', name: 'Sky', size: 212),
      );
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: GestureDetector(
                  onTap: () async {
                    result = await Navigator.of(context).push(
                      ChatPageRoute<bool>(
                        builder: (ctx) => InfoScaffold(
                          onBack: () => Navigator.of(ctx).pop(true),
                          body: CustomScrollView(
                            slivers: [
                              header,
                              const SliverToBoxAdapter(
                                child: SizedBox(height: 900),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                  child: Hero(
                    transitionOnUserGestures: true,
                    tag: 'inbox-avatar-$id',
                    child: avatar,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(UserAvatar));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 95));
      expect(find.byType(FittedBox), findsNWidgets(2));
      await tester.pumpAndSettle();
      final before = tester.element(find.byType(UserAvatar));
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      scroll.jumpTo(36);
      await tester.pump();
      expect(tester.element(find.byType(UserAvatar)), same(before));
      expect(tester.widget<HeroMode>(find.byType(HeroMode)).enabled, isFalse);
      scroll.jumpTo(0);
      await tester.pump();
      expect(tester.widget<HeroMode>(find.byType(HeroMode)).enabled, isTrue);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(find.byType(InfoScaffold), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('reduced motion disables profile flight', (tester) async {
    const header = InfoHeader(
      chatId: 'peer',
      name: 'Sky',
      avatar: SizedBox.square(dimension: 212),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: CustomScrollView(slivers: [header]),
        ),
      ),
    );
    expect(tester.widget<HeroMode>(find.byType(HeroMode)).enabled, isFalse);
  });
}
