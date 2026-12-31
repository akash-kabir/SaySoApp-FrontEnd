import 'package:flutter/foundation.dart';

/// Only active transfers have entries. Never persist progress or file data.
class TransferProgress extends ChangeNotifier {
  static final active = TransferProgress();
  final _percent = <String, int>{};

  int? operator [](String? id) => _percent[id];

  void update(String? id, int value) {
    if (id == null || id.isEmpty || _percent[id] == value) return;
    _percent[id] = value;
    notifyListeners();
  }

  void finish(String? id) {
    if (_percent.remove(id) != null) notifyListeners();
  }

  static Stream<List<int>> measure(
    Stream<List<int>> source,
    int? total,
    ValueChanged<int> report,
  ) {
    if (total == null || total <= 0) return source;
    var bytes = 0;
    var previous = -1;
    return source.map((chunk) {
      bytes += chunk.length;
      final percent = (bytes * 100 ~/ total).clamp(0, 100);
      if (percent != previous) report(previous = percent);
      return chunk;
    });
  }
}
