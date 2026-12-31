import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sayso_app/shared/widgets/photo_picker_selection.dart';

AssetEntity _asset(int id) =>
    AssetEntity(id: '$id', typeInt: 1, width: 640, height: 480);

void main() {
  late PhotoPickerSelection selection;
  setUp(() => selection = PhotoPickerSelection());

  test(
    'prepares at most two items and returns them in selection order',
    () async {
      for (var i = 0; i < 9; i++) {
        selection.add(_asset(i), 1);
      }
      var active = 0;
      var peak = 0;
      final result = await selection.prepare((asset, index) async {
        active++;
        if (active > peak) peak = active;
        if (index.isEven) await Future<void>.delayed(Duration.zero);
        active--;
        return asset.id;
      }).toList();
      expect(peak, 2);
      expect(result, List.generate(9, (i) => '$i'));
    },
  );

  test('cancellation or failure finishes only the active pair', () async {
    for (var i = 0; i < 5; i++) {
      selection.add(_asset(i), 1);
    }
    final completed = <int>[];
    final first = await selection.prepare((_, i) async {
      completed.add(i);
      return i;
    }).first;
    expect(first, 0);
    expect(completed, [0, 1]);
    completed.clear();
    await expectLater(
      selection.prepare((_, i) async {
        if (i == 0) throw StateError('failed');
        await Future<void>.delayed(Duration.zero);
        completed.add(i);
      }).drain<void>(),
      throwsStateError,
    );
    expect(completed, [1]);
  });

  test('badge numbers follow send order after removal and reselection', () {
    selection.add(_asset(3), 10);
    selection.add(_asset(1), 10);
    selection.add(_asset(2), 10);
    final previous = selection.snapshot();

    selection.remove('1');
    expect(selection.numberOf('1'), 0);
    expect(selection.numberOf('2'), 2);
    selection.add(_asset(1), 10);
    expect(selection.numberOf('3'), 1);
    expect(selection.numberOf('1'), 3);
    expect(selection.snapshot().map((a) => a.id), ['3', '2', '1']);
    expect(previous.map((a) => a.id), ['3', '1', '2']);
  });

  test(
    'duplicate size callbacks cannot replace an item or use extra bytes',
    () {
      const limit = 100 * 1024 * 1024;
      final original = _asset(1);
      selection.add(original, 1);
      expect(selection.add(_asset(1), limit), PhotoSelectionResult.duplicate);
      expect(selection.snapshot().single, same(original));
      expect(selection.add(_asset(2), limit - 1), PhotoSelectionResult.added);
    },
  );

  test('20 items fit and removing one makes room for another', () {
    for (var i = 0; i < 20; i++) {
      expect(selection.add(_asset(i), 1), PhotoSelectionResult.added);
    }
    expect(selection.isFull, isTrue);
    expect(selection.add(_asset(20), 1), PhotoSelectionResult.countLimit);
    expect(selection.length, 20);
    selection.remove('0');
    expect(selection.add(_asset(20), 1), PhotoSelectionResult.added);
    expect(selection.numberOf('20'), 20);
  });

  test('100 MB fits exactly and deselecting or clearing releases bytes', () {
    const limit = 100 * 1024 * 1024;
    selection.add(_asset(1), limit - 1);
    expect(selection.add(_asset(2), 2), PhotoSelectionResult.sizeLimit);
    expect(selection.numberOf('2'), 0);
    expect(selection.add(_asset(2), 1), PhotoSelectionResult.added);
    expect(selection.add(_asset(3), 1), PhotoSelectionResult.sizeLimit);
    selection.remove('1');
    expect(selection.add(_asset(3), limit - 1), PhotoSelectionResult.added);
    selection.clear();
    expect(selection.isEmpty, isTrue);
    expect(selection.add(_asset(4), limit), PhotoSelectionResult.added);
    expect(selection.numberOf('4'), 1);
  });
}
