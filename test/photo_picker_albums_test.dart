import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sayso_app/shared/widgets/photo_picker_albums.dart';

class _Album extends AssetPathEntity {
  _Album(String id, this.fetch, {this.count = 61}) : super(id: id, name: id);
  final int count;
  final Future<List<AssetEntity>> Function(int page) fetch;
  @override
  Future<int> get assetCountAsync async => count;

  @override
  Future<List<AssetEntity>> getAssetListPaged({
    required int page,
    required int size,
    RequestType? type,
  }) {
    expect(size, 60);
    return fetch(page);
  }
}

AssetEntity _asset(String id) =>
    AssetEntity(id: id, typeInt: 1, width: 320, height: 240);

void main() {
  late PhotoPickerAlbums library;
  setUp(() => library = PhotoPickerAlbums());
  tearDown(() => library.dispose());

  test('pages load once on demand, and a failed page can be retried', () async {
    final calls = <int>[];
    final album = _Album('A', (page) async {
      calls.add(page);
      if (page == 1 && calls.length == 2) throw StateError('read failed');
      return [_asset('page$page')];
    });
    await library.selectAlbum(album);
    expect(library.totalAssets, 61);
    expect(library.assetAt(0)!.id, 'page0');
    expect(library.canRetryAt(60), isFalse);
    await Future.wait([library.loadPageAt(60), library.loadPageAt(60)]);
    expect(calls, [0, 1]);
    expect(library.canRetryAt(60), isTrue);
    await library.retryAt(60);
    expect(calls, [0, 1, 1]);
    expect(library.assetAt(60)!.id, 'page1');
    expect(library.canRetryAt(60), isFalse);
  });

  test(
    'late page from previous album cannot replace selected photos',
    () async {
      final pending = Completer<List<AssetEntity>>();
      final started = Completer<void>();
      final load = library.selectAlbum(
        _Album('old', (_) {
          started.complete();
          return pending.future;
        }),
      );
      await started.future;
      await library.selectAlbum(_Album('new', (_) async => [_asset('new')]));
      pending.complete([_asset('old')]);
      await load;
      expect(library.currentAlbum!.id, 'new');
      expect(library.assetAt(0)!.id, 'new');
      expect(library.isLoading, isFalse);
    },
  );

  test(
    'switching to an empty album clears the old grid without paging',
    () async {
      await library.selectAlbum(_Album('old', (_) async => [_asset('old')]));
      final calls = <int>[];
      await library.selectAlbum(
        _Album('empty', (page) async {
          calls.add(page);
          return [];
        }, count: 0),
      );
      expect(calls, isEmpty);
      expect(library.totalAssets, 0);
      expect(library.assetAt(0), isNull);
      expect(library.isLoading, isFalse);
    },
  );
}
