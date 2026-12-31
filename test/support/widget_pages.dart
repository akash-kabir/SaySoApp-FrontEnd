import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

// Widget tests use a fake clock. Keep page reads in memory while testing
// real Hive writes. history_repository_test covers real lazy-box disk I/O.
class WidgetPages extends Fake implements LazyBox<dynamic> {
  WidgetPages(this.box);
  final Box<dynamic> box;
  @override
  Future<dynamic> get(dynamic key, {dynamic defaultValue}) async =>
      box.get(key, defaultValue: defaultValue);
  @override
  bool containsKey(dynamic key) => box.containsKey(key);
  @override
  Future<void> put(dynamic key, dynamic value) => box.put(key, value);
  @override
  Future<void> putAll(Map<dynamic, dynamic> entries) => box.putAll(entries);
  @override
  Future<void> delete(dynamic key) => box.delete(key);
  @override
  Future<void> flush() => box.flush();
  @override
  Future<void> close() => box.close();
}
