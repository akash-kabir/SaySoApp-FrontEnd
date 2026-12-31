import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:sayso_app/features/chat/presentation/widgets/photo_motion.dart';
import 'package:sayso_app/services/media/transfer_progress.dart';

void main() {
  testWidgets('visible progress matches this photo and completed album items', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              PhotoProgress(id: 'photo'),
              PhotoProgress(completed: 2, total: 8),
            ],
          ),
        ),
      ),
    );
    TransferProgress.active.update('other', 67);
    TransferProgress.active.update('photo', 42);
    await tester.pump();
    expect(find.text('42%'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(find.text('67%'), findsNothing);
    TransferProgress.active.finish('other');
    TransferProgress.active.finish('photo');
    await tester.pump();
    expect(find.text('42%'), findsNothing);
  });
  test(
    'progress follows transferred bytes without changing data or guessing sizes',
    () async {
      final chunks = [
        [1, 2],
        [3],
        [4, 5],
      ];
      final reports = <int>[];
      final stream = TransferProgress.measure(
        Stream.fromIterable(chunks),
        5,
        reports.add,
      );
      expect(await stream.toList(), chunks);
      expect(reports, [40, 60, 100]);
      reports.clear();
      expect(
        await TransferProgress.measure(
          Stream.fromIterable(chunks),
          null,
          reports.add,
        ).toList(),
        chunks,
      );
      expect(reports, isEmpty);
    },
  );
  test(
    'parallel transfers keep separate progress and release finished items',
    () {
      final progress = TransferProgress();
      progress.update('one', 10);
      progress.update('two', 70);
      progress.finish('one');
      expect(progress['one'], isNull);
      expect(progress['two'], 70);
      progress.dispose();
    },
  );
}
