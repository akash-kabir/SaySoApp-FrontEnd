import 'package:photo_manager/photo_manager.dart';

enum PhotoSelectionResult { added, duplicate, countLimit, sizeLimit }

/// Insertion order determines both the numbered badges and the send order.
class PhotoPickerSelection {
  static const maxCount = 20;
  static const maxBytes = 100 * 1024 * 1024;

  final _items = <String, ({AssetEntity asset, int bytes})>{};

  int get length => _items.length;
  bool get isEmpty => _items.isEmpty;
  bool get isFull => length >= maxCount;
  bool contains(String id) => _items.containsKey(id);

  List<AssetEntity> snapshot() =>
      _items.values.map((item) => item.asset).toList(growable: false);

  // Wait for both writes even on failure, so cleanup cannot race a late write.
  Stream<T> prepare<T>(Future<T> Function(AssetEntity, int) prepareItem) async* {
    final items = snapshot();
    for (var i = 0; i < items.length; i += 2) {
      final pair = await Future.wait([
        prepareItem(items[i], i),
        if (i + 1 < items.length) prepareItem(items[i + 1], i + 1),
      ]);
      for (final item in pair) {
        yield item;
      }
    }
  }

  int numberOf(String id) {
    if (!contains(id)) return 0;
    var number = 0;
    for (final key in _items.keys) {
      number++;
      if (key == id) return number;
    }
    return 0;
  }

  // The selection may have changed while the native file size was loading.
  PhotoSelectionResult add(AssetEntity asset, int bytes) {
    if (contains(asset.id)) return PhotoSelectionResult.duplicate;
    if (isFull) return PhotoSelectionResult.countLimit;
    var total = bytes;
    for (final item in _items.values) {
      total += item.bytes;
    }
    if (total > maxBytes) return PhotoSelectionResult.sizeLimit;
    _items[asset.id] = (asset: asset, bytes: bytes);
    return PhotoSelectionResult.added;
  }

  void remove(String id) => _items.remove(id);
  void clear() => _items.clear();
}
