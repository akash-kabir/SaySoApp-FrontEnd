import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sayso_app/screens/backup_screen.dart';
import 'package:sayso_app/services/storage/storage_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive/hive.dart';
import 'dart:io';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('sayso_onboard');
    StorageService.userPrefsBox = await Hive.openBox(
      'backup_ui',
      path: folder.path,
      encryptionCipher: HiveAesCipher(Hive.generateSecureKey()),
    );
    FlutterSecureStorage.setMockInitialValues({});
    await StorageService.saveToken('user_id', 'fixture');
  });
  tearDownAll(() async {
    await StorageService.userPrefsBox.close();
    await folder.delete(recursive: true);
  });

  testWidgets(
    'setup offers Drive, local restore and Skip without starting a backup',
    (tester) async {
      var continued = false;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: BackupScreen(
              onFinish: () {
                continued = true;
              },
            ),
          ),
        ),
      );
      expect(find.text('Restore chats'), findsOneWidget);
      expect(find.text('Check Google Drive'), findsNothing);
      expect(find.text('Import backup'), findsOneWidget);
      expect(find.text('Export backup'), findsNothing);
      final skip = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Skip'),
      );
      // Hive uses real filesystem futures outside the simulated widget clock.
      await tester.runAsync(skip.onPressed! as Future<void> Function());
      await tester.pumpAndSettle();
      expect(continued, true);
      expect(StorageService.userPrefsBox.get('restore_offered_fixture'), true);
    },
  );

  testWidgets(
    'media toggles are independent and password errors keep the form open',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: BackupScreen())),
      );
      expect(find.text('Photos'), findsOneWidget);
      await tester.tap(find.text('Videos'));
      await tester.tap(find.text('Documents'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<SwitchListTile>(find.byType(SwitchListTile))
            .map((e) => e.value),
        [true, true, true, false],
      );
      await tester.ensureVisible(find.text('Export backup'));
      await tester.tap(find.text('Export backup'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Continue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Use at least 10 characters.'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    },
  );
}
