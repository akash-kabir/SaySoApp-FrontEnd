import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

/// Album metadata and lazy, 60-item pages for one photo picker session.
class PhotoPickerAlbums extends ChangeNotifier {
  PhotoPickerAlbums({this.onAlbumError});

  final VoidCallback? onAlbumError;
  static const _pageSize = 60;
  final _counts = <String, Future<int>>{};
  final _pages = <int, List<AssetEntity>>{};
  final _pendingPages = <int>{};

  // Ignore native requests that finish after switching albums or closing.
  int _version = 0;
  List<AssetPathEntity> _albums = const [];
  AssetPathEntity? _currentAlbum;
  int _totalAssets = 0;
  bool _isLoading = true;
  bool _hasPermission = false;
  bool _limited = false;

  List<AssetPathEntity> get albums => _albums;
  AssetPathEntity? get currentAlbum => _currentAlbum;
  int get totalAssets => _totalAssets;
  bool get isLoading => _isLoading;
  bool get hasPermission => _hasPermission;
  bool get limited => _limited;

  @override
  void dispose() {
    _version++;
    super.dispose();
  }

  Future<void> load(RequestType type, {bool manage = false}) async {
    final version = ++_version;
    try {
      final request = PermissionRequestOption(
        androidPermission: AndroidPermission(type: type, mediaLocation: false),
      );
      if (manage) {
        await PhotoManager.presentLimited(type: type);
        if (version != _version) return;
      }
      final access = manage
          ? await PhotoManager.getPermissionState(requestOption: request)
          : await PhotoManager.requestPermissionExtend(requestOption: request);
      if (version != _version) return;
      _hasPermission = access.hasAccess;
      _limited = access == PermissionState.limited;
      if (!_hasPermission) {
        _finishLoading();
        return;
      }
      final albums = await PhotoManager.getAssetPathList(
        type: type,
        filterOption: FilterOptionGroup()
          ..addOrderOption(
            const OrderOption(type: OrderOptionType.createDate, asc: false),
          ),
      );
      if (version != _version) return;
      _albums = albums;
      _counts.clear();
      _currentAlbum = null;
      if (albums.isEmpty) {
        _clearPages();
        _finishLoading();
        return;
      }
      await selectAlbum(albums.first);
    } catch (_) {
      if (version != _version) return;
      _hasPermission = false;
      _finishLoading();
    }
  }

  Future<int> countFor(AssetPathEntity album) =>
      _counts.putIfAbsent(album.id, () => album.assetCountAsync);

  Future<void> selectAlbum(AssetPathEntity album) async {
    if (_currentAlbum?.id == album.id) return;
    final version = ++_version;
    _currentAlbum = album;
    _clearPages();
    _isLoading = true;
    notifyListeners();
    try {
      final count = await countFor(album);
      if (version != _version) return;
      _totalAssets = count;
    } catch (_) {
      if (version != _version) return;
      _counts.remove(album.id);
      _currentAlbum = null;
      _finishLoading();
      onAlbumError?.call();
      return;
    }
    if (_totalAssets == 0) {
      _finishLoading();
      return;
    }
    await loadPageAt(0);
  }

  AssetEntity? assetAt(int index) {
    final page = _pages[index ~/ _pageSize];
    final offset = index % _pageSize;
    return page != null && offset < page.length ? page[offset] : null;
  }

  // Missing items in a completed page need an explicit retry.
  bool canRetryAt(int index) =>
      _pages.containsKey(index ~/ _pageSize) && assetAt(index) == null;

  Future<void> retryAt(int index) {
    _pages.remove(index ~/ _pageSize);
    notifyListeners();
    return loadPageAt(index);
  }

  Future<void> loadPageAt(int index) async {
    final page = index ~/ _pageSize;
    final album = _currentAlbum;
    final version = _version;
    if (album == null || _pages.containsKey(page) || !_pendingPages.add(page)) {
      return;
    }
    List<AssetEntity> assets;
    try {
      assets = await album.getAssetListPaged(page: page, size: _pageSize);
    } catch (_) {
      assets = const [];
    }
    if (version != _version) return;
    _pendingPages.remove(page);
    _pages[page] = assets;
    _finishLoading();
  }

  void _clearPages() {
    _totalAssets = 0;
    _pages.clear();
    _pendingPages.clear();
  }

  void _finishLoading() {
    _isLoading = false;
    notifyListeners();
  }
}
