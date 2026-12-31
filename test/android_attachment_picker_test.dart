import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/attachment_picker_sheet.dart';
import 'package:sayso_app/shared/widgets/custom_photo_picker_sheet.dart';

void main() {
  const channel = MethodChannel('com.fluttercandies/photo_manager');

  for (final brightness in Brightness.values) {
    testWidgets(
      'Android $brightness picker loads only the first page and current album count',
      (tester) async {
        final calls = <MethodCall>[];
        tester.view.devicePixelRatio = 3;
        tester.view.physicalSize = const Size(1080, 2340);
        tester.view.padding = const FakeViewPadding(top: 98);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetPadding);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            calls.add(call);
            switch (call.method) {
              case 'requestPermissionExtend':
                return PermissionState.authorized.index;
              case 'getAssetPathList':
                return {
                  'data': [
                    {'id': 'all', 'name': 'All', 'isAll': true},
                    {'id': 'test', 'name': 'Test', 'isAll': false},
                  ],
                };
              case 'getAssetCountFromPath':
                return 10000;
              case 'getAssetListPaged':
                return {
                  'data': List.generate(
                    60,
                    (i) => {
                      'id': 'item$i',
                      'type': i == 0 ? 2 : 1,
                      'width': 640,
                      'height': 480,
                      'duration': 15,
                      'createDt': 1600000000,
                    },
                  ),
                };
              default:
                return null;
            }
          },
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(body: AttachmentPickerSheet(onSelected: (_) {})),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(GridView), findsOneWidget);
        expect(find.text('Gallery'), findsOneWidget);
        expect(find.text('Camera'), findsOneWidget);
        expect(find.text('0:15'), findsOneWidget);
        expect(
          calls.where((c) => c.method == 'getAssetCountFromPath'),
          hasLength(1),
        );
        expect(
          calls.where((c) => c.method == 'getAssetListPaged'),
          hasLength(1),
        );
        expect(
          calls.first.arguments['androidPermission']['type'],
          RequestType.common.value,
        );

        // Move across the toolbar handoff in both directions on an S23.
        final sheet = tester
            .widget<DraggableScrollableSheet>(
              find.byType(DraggableScrollableSheet),
            )
            .controller!;
        const inset = 98 / 3;
        const switchY = inset + 50;
        Future<double> firstRowAt(double top) async {
          sheet.jumpTo(1 - top / 780);
          await tester.pumpAndSettle();
          final grid = find.byType(GridView);
          final padding = tester.widget<GridView>(grid).padding!;
          return tester.getTopLeft(grid).dy +
              padding.resolve(TextDirection.ltr).top;
        }

        double cornerRadius() {
          final clip = find
              .ancestor(
                of: find.byType(GridView),
                matching: find.byType(ClipRRect),
              )
              .first;
          final radius = tester.widget<ClipRRect>(clip).borderRadius;
          return radius.resolve(TextDirection.ltr).topLeft.x;
        }

        final before = await firstRowAt(switchY + 1);
        expect(cornerRadius(), 22);
        final after = await firstRowAt(switchY - 1);
        expect(cornerRadius(), closeTo(22, 1));
        expect(after, inInclusiveRange(before - 2.01, before));
        expect(await firstRowAt(0), closeTo(inset + 60, 0.01));
        expect(cornerRadius(), 0);
        expect(await firstRowAt(switchY - 1), closeTo(after, 0.01));
        expect(await firstRowAt(switchY + 1), closeTo(before, 0.01));
        expect(await firstRowAt(780 * 0.42), closeTo(780 * 0.42 + 24, 0.01));
      },
    );
  }

  testWidgets(
    'limited profile access offers reselection and requests only images',
    (tester) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        if (call.method == 'getAssetPathList') return {'data': []};
        return PermissionState.limited.index;
      });
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: CustomPhotoPickerSheet())),
      );
      await tester.pumpAndSettle();
      expect(
        calls.first.arguments['androidPermission']['type'],
        RequestType.image.value,
      );
      expect(find.text('Manage access'), findsOneWidget);
      expect(find.text('Camera'), findsOneWidget);
    },
  );

  testWidgets('Android attachments still work without library permission', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => PermissionState.denied.index,
    );
    tester.view.physicalSize = const Size(320, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final brightness in Brightness.values) {
      AttachmentType? selection;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selection = await AttachmentPickerSheet.show(context);
                },
                child: const Text('Attach'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Attach'));
      await tester.pumpAndSettle();
      expect(find.text('Photos and videos'), findsOneWidget);
      expect(find.text('Camera'), findsOneWidget);
      expect(find.text('Location'), findsNothing);
      expect(find.text('Poll'), findsNothing);
      expect(find.byType(GridView), findsNothing);
      await tester.tap(find.text('File'));
      await tester.pumpAndSettle();
      expect(selection, AttachmentType.document);
    }
  });

  testWidgets('profile picker offers single photos and camera only', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => PermissionState.denied.index,
    );
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: CustomPhotoPickerSheet())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Choose photo'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Photos and videos'), findsNothing);
    expect(find.byType(GridView), findsNothing);
  });
}
