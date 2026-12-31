import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'chat_prompts.dart';
import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/utils/image_utils.dart';
import 'photo_picker_albums.dart';
import 'photo_picker_selection.dart';
import 'photo_picker_thumbnails.dart';

/// Full-featured Telegram-style gallery viewer & photo picker.
/// Starts as a draggable bottom sheet (~58%), transforms into a full-screen overlay,
/// features an album filter dropdown (Gallery ▼) with counts/thumbnails,
/// search filter, and a draggable sliding fast-scroll handle with a rolling month text animation.
class CustomPhotoPickerSheet extends StatefulWidget {
  final bool enableCrop;
  final CropStyle cropStyle;
  final bool wallpaper;
  final String title;
  final Widget? topActionsBar;
  final Widget? bottomActionsBar;
  final bool allowMultiSelect;

  const CustomPhotoPickerSheet({
    super.key,
    this.enableCrop = true,
    this.cropStyle = CropStyle.circle,
    this.wallpaper = false,
    this.title = 'Choose photo or video',
    this.topActionsBar,
    this.bottomActionsBar,
    this.allowMultiSelect = false,
  });

  /// Static helper to show the Telegram-style gallery bottom sheet / overlay
  static Future<File?> show(
    BuildContext context, {
    bool enableCrop = true,
    CropStyle cropStyle = CropStyle.circle,
    bool wallpaper = false,
    String title = 'Choose photo or video',
  }) {
    return showChatSheet<File?>(
      context: context,
      gallery: true,
      builder: (ctx) => CustomPhotoPickerSheet(
        enableCrop: enableCrop,
        cropStyle: wallpaper ? CropStyle.rectangle : cropStyle,
        wallpaper: wallpaper,
        title: title,
      ),
    );
  }

  @override
  State<CustomPhotoPickerSheet> createState() => _CustomPhotoPickerSheetState();
}

class _CustomPhotoPickerSheetState extends State<CustomPhotoPickerSheet> {
  final ImagePicker _cameraPicker = ImagePicker();
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  final TextEditingController _searchController = TextEditingController();

  late final _library = PhotoPickerAlbums(
    onAlbumError: () =>
        _showLimitNotice('Couldn’t load this album. Try again.'),
  );

  double _sheetExtent = 0.58;
  bool _isAlbumDropdownOpen = false;
  bool _isSearchActive = false;
  bool _isClosing = false;
  bool _isSendingMulti = false;
  int _preparedCount = 0;
  String _searchQuery = '';
  final _selection = PhotoPickerSelection();
  String? _limitWarningText;
  Timer? _limitWarningTimer;

  // Draggable Fast-Scroll Handle & Rolling Date state
  String _currentDateLabel = '';
  String _currentMonth = '';
  String _currentYear = '';
  bool _isDatePillVisible = false;
  bool _isDraggingHandle = false;
  final _scrollProgress = ValueNotifier<double>(0);
  double _lastScrollPixels = 0.0;
  bool _isScrollingDown = true;
  Timer? _datePillTimer;
  final Map<String, double> _monthWidths = {};

  static const List<String> _monthNames = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  @override
  void initState() {
    super.initState();
    _sheetController.addListener(_onSheetExtentChanged);
    _searchController.addListener(_onSearchChanged);
    _library.addListener(_onLibraryChanged);
    _library.load(_mediaType);
  }

  @override
  void dispose() {
    _datePillTimer?.cancel();
    _limitWarningTimer?.cancel();
    _sheetController.removeListener(_onSheetExtentChanged);
    _sheetController.dispose();
    _scrollProgress.dispose();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _library.dispose();
    super.dispose();
  }

  void _onSheetExtentChanged() {
    if (mounted) {
      setState(() {
        _sheetExtent = _sheetController.size;
        // If collapsed back down, close album dropdown
        if (_sheetExtent < 0.75 && _isAlbumDropdownOpen) {
          _isAlbumDropdownOpen = false;
        }
      });
    }
  }

  void _onSearchChanged() {
    setState(() {
      _searchQuery = _searchController.text.trim().toLowerCase();
    });
  }

  RequestType get _mediaType =>
      widget.enableCrop ? RequestType.image : RequestType.common;

  void _onLibraryChanged() {
    setState(() {
      if (_library.isLoading) {
        _isAlbumDropdownOpen = false;
        _currentDateLabel = '';
        _scrollProgress.value = 0;
      }
    });
    _updateVisibleDate();
  }

  void _updateVisibleDate() {
    if (_library.totalAssets == 0) return;
    final index = (_scrollProgress.value * (_library.totalAssets - 1)).round();
    final asset = _library.assetAt(index);
    if (asset != null) _updateDateLabel(asset.createDateTime);
  }

  void _updateDateLabel(DateTime dt) {
    final month = _monthNames[dt.month - 1];
    final year = '${dt.year}';
    final newLabel = '$month $year';
    if (newLabel != _currentDateLabel) {
      setState(() {
        _currentMonth = month;
        _currentYear = year;
        _currentDateLabel = newLabel;
      });
    }
  }

  double _getMonthWidth(String month, TextStyle style) {
    if (month.isEmpty) return 40.0;
    final cacheKey = '$month-${_isDraggingHandle ? 1 : 0}';
    final cached = _monthWidths[cacheKey];
    if (cached != null) return cached;
    final painter = TextPainter(
      text: TextSpan(text: month, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final w = painter.width.ceilToDouble();
    _monthWidths[cacheKey] = w;
    return w;
  }

  void _showDatePill() {
    _datePillTimer?.cancel();
    if (!_isDatePillVisible && mounted) {
      setState(() => _isDatePillVisible = true);
    }
    if (!_isDraggingHandle) {
      _datePillTimer = Timer(const Duration(milliseconds: 1800), () {
        if (mounted && !_isDraggingHandle) {
          setState(() => _isDatePillVisible = false);
        }
      });
    }
  }

  void _switchAlbum(AssetPathEntity album) {
    if (_library.currentAlbum?.id == album.id) {
      setState(() => _isAlbumDropdownOpen = false);
      return;
    }
    _library.selectAlbum(album);
  }

  bool _picking = false;

  Future<void> _pickMedia({required bool camera}) async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      if (camera) {
        await _handleCameraCapture();
        return;
      }
      if (!widget.allowMultiSelect) {
        final photo = await _cameraPicker.pickImage(
          source: ImageSource.gallery,
          maxWidth: 2048,
          maxHeight: 2048,
          requestFullMetadata: false,
        );
        if (photo != null && mounted) {
          await _processAndReturnFile(File(photo.path));
        }
        return;
      }
      final selected = await _cameraPicker.pickMultipleMedia(
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 85,
        limit: PhotoPickerSelection.maxCount,
        requestFullMetadata: false,
      );
      if (!mounted || selected.isEmpty) return;
      // Older Android document providers may ignore the selection limit.
      var bytes = 0;
      for (final file in selected) {
        bytes += await file.length();
        if (!mounted) return;
        if (selected.length > PhotoPickerSelection.maxCount ||
            bytes > PhotoPickerSelection.maxBytes) {
          _showLimitNotice('Choose up to 20 items and 100 MB in total.');
          return;
        }
      }
      if (mounted) {
        Navigator.pop(context, selected.map((f) => File(f.path)).toList());
      }
    } catch (_) {
      if (mounted) _showLimitNotice('Couldn’t open that selection. Try again.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Widget _androidPicker() {
    return Material(
      color: context.colors.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        bottom: widget.bottomActionsBar == null,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(
                  CupertinoIcons.photo,
                  color: CupertinoColors.activeBlue,
                ),
                title: Text(
                  widget.allowMultiSelect
                      ? 'Photos and videos'
                      : 'Choose photo',
                ),
                onTap: _picking ? null : () => _pickMedia(camera: false),
              ),
              ListTile(
                leading: const Icon(
                  CupertinoIcons.camera,
                  color: CupertinoColors.activeBlue,
                ),
                title: const Text('Camera'),
                onTap: _picking ? null : () => _pickMedia(camera: true),
              ),
              if (_limitWarningText != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Text(
                    _limitWarningText!,
                    style: TextStyle(color: context.colors.textPrimary),
                  ),
                ),
              ?widget.bottomActionsBar,
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleCameraCapture() async {
    try {
      bool recordVideo = false;
      if (!widget.enableCrop) {
        final choice = await showCupertinoModalPopup<String>(
          context: context,
          builder: (ctx) => CupertinoActionSheet(
            actions: [
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(ctx, 'photo'),
                child: const Text('Take Photo'),
              ),
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(ctx, 'video'),
                child: const Text('Record Video'),
              ),
            ],
            cancelButton: CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
          ),
        );
        if (choice == null || !mounted) return;
        recordVideo = choice == 'video';
      }

      if (recordVideo) {
        final XFile? video = await _cameraPicker.pickVideo(
          source: ImageSource.camera,
        );
        if (video == null || !mounted) return;
        Navigator.of(context).pop([File(video.path)]);
        return;
      }

      final XFile? captured = await _cameraPicker.pickImage(
        source: ImageSource.camera,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 85,
      );
      if (captured == null || !mounted) return;

      final File rawFile = File(captured.path);
      final File normalized = await ImageUtils.normalizeImageFile(rawFile);
      await _processAndReturnFile(normalized);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Camera error: $e')));
      }
    }
  }

  void _showLimitNotice(String message) {
    if (!mounted) return;
    _limitWarningTimer?.cancel();
    setState(() => _limitWarningText = message);
    _limitWarningTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _limitWarningText = null);
      }
    });
  }

  void _deselect({String? id}) {
    if (_isSendingMulti) return;
    _limitWarningTimer?.cancel();
    setState(() {
      _limitWarningText = null;
      if (id == null) {
        _selection.clear();
      } else {
        _selection.remove(id);
      }
    });
  }

  Future<void> _toggleAssetSelection(AssetEntity asset) async {
    if (_selection.contains(asset.id)) {
      _deselect(id: asset.id);
      return;
    }

    if (_selection.isFull) {
      _showLimitNotice('Max limit reached');
      return;
    }

    final int assetBytes;
    try {
      final f = await asset.file;
      if (f == null) throw const FileSystemException();
      assetBytes = await f.length();
    } catch (_) {
      _showLimitNotice('Couldn’t open this item. Try another.');
      return;
    }

    if (!mounted || _isSendingMulti) return;
    switch (_selection.add(asset, assetBytes)) {
      case PhotoSelectionResult.added:
        setState(() {});
      case PhotoSelectionResult.duplicate:
        return;
      case PhotoSelectionResult.countLimit:
        _showLimitNotice('Max limit reached');
      case PhotoSelectionResult.sizeLimit:
        _showLimitNotice('Max 100 MB limit reached');
    }
  }

  Future<void> _sendSelectedAssets() async {
    if (_selection.isEmpty || _isSendingMulti || _picking) return;
    setState(() {
      _preparedCount = 0;
      _isSendingMulti = true;
    });
    final files = <File>[];
    final temporary = <File>[];
    var handedOff = false;
    try {
      var totalBytes = 0;
      final tempDir = await getTemporaryDirectory();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final batch = DateTime.now().microsecondsSinceEpoch;
      final prepared = _selection.prepare((asset, index) async {
        final bytes = asset.type == AssetType.image
            ? await asset.thumbnailDataWithSize(
                const ThumbnailSize(1280, 1280),
                quality: 85,
              )
            : null;
        if (bytes != null && bytes.isNotEmpty) {
          final file = File('${tempDir.path}/multi_${batch}_$index.jpg');
          temporary.add(file);
          await file.writeAsBytes(bytes);
          return (file, bytes.length);
        }
        final original = await asset.file;
        if (original == null) throw const FileSystemException();
        return (original, await original.length());
      });
      await for (final (file, length) in prepared) {
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        totalBytes += length;
        if (totalBytes > PhotoPickerSelection.maxBytes) {
          _showLimitNotice('Choose up to 100 MB in total.');
          return;
        }
        files.add(file);
        setState(() => _preparedCount = files.length);
      }
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(files);
        handedOff = true;
      }
    } catch (_) {
      _showLimitNotice(
        'Couldn’t open an item. Check your selection and try again.',
      );
    } finally {
      if (!handedOff) {
        for (final file in temporary) {
          try {
            await file.delete();
          } on FileSystemException {
            /* Already removed. */
          }
        }
      }
      if (mounted) setState(() => _isSendingMulti = false);
    }
  }

  Future<void> _handleAssetTap(AssetEntity asset) async {
    if (_picking || _isSendingMulti) return;
    if (widget.allowMultiSelect) {
      await _toggleAssetSelection(asset);
      return;
    }
    _picking = true;
    try {
      if (asset.type == AssetType.video) {
        final File? videoFile = await asset.file;
        if (videoFile == null || !mounted) return;
        Navigator.of(context).pop(videoFile);
        return;
      }

      // Fetch high-res oriented bytes using native Glide (fast, crisp, and pre-rotated)
      final Uint8List? bytes = await asset.thumbnailDataWithSize(
        widget.wallpaper
            ? const ThumbnailSize(1920, 1920)
            : const ThumbnailSize(1280, 1280),
        quality: 85,
      );

      File file;
      if (bytes != null && bytes.isNotEmpty) {
        final tempDir = await getTemporaryDirectory();
        final tempFile = File(
          '${tempDir.path}/crop_${DateTime.now().microsecondsSinceEpoch}.jpg',
        );
        await tempFile.writeAsBytes(bytes, flush: true);
        file = tempFile;
      } else {
        final File? fallback = await asset.file;
        if (fallback == null || !mounted) return;
        file = fallback;
      }

      if (!mounted) return;
      await _processAndReturnFile(file);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not open image: $e')));
      }
    } finally {
      _picking = false;
    }
  }

  Future<void> _processAndReturnFile(File rawFile) async {
    if (!widget.enableCrop) {
      if (mounted) Navigator.of(context).pop(rawFile);
      return;
    }

    if (!mounted) return;
    final screen = MediaQuery.sizeOf(context);
    final CroppedFile? cropped = await ImageCropper().cropImage(
      sourcePath: rawFile.path,
      aspectRatio: widget.wallpaper
          ? CropAspectRatio(ratioX: screen.width, ratioY: screen.height)
          : const CropAspectRatio(ratioX: 1, ratioY: 1),
      maxWidth: widget.wallpaper ? 1080 : null,
      maxHeight: widget.wallpaper ? 2160 : null,
      compressQuality: widget.wallpaper ? 87 : 100,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: 'Move and scale',
          toolbarColor: context.colors.scaffoldBackground,
          toolbarWidgetColor: context.colors.textPrimary,
          backgroundColor: context.colors.scaffoldBackground,
          dimmedLayerColor: Colors.black.withValues(alpha: 0.8),
          cropStyle: widget.cropStyle,
          lockAspectRatio: true,
          hideBottomControls: true,
          initAspectRatio: widget.wallpaper
              ? CropAspectRatioPreset.original
              : CropAspectRatioPreset.square,
        ),
        IOSUiSettings(
          title: 'Move and scale',
          cancelButtonTitle: 'Cancel',
          doneButtonTitle: 'Choose',
          cropStyle: widget.cropStyle,
          aspectRatioLockEnabled: true,
          resetButtonHidden: true,
          aspectRatioPickerButtonHidden: true,
        ),
      ],
    );

    if (cropped != null && mounted) {
      Navigator.of(context).pop(File(cropped.path));
    }
  }

  void _closeSheet() {
    if (_isClosing) return;
    setState(() => _isClosing = true);
    Navigator.of(context).pop();
  }

  void _onSheetPointerUp() {
    if (!_sheetController.isAttached || _isClosing) return;
    final extent = _sheetController.size;
    if (extent < 0.40) {
      _closeSheet();
    } else if (extent < 0.58) {
      _sheetController.animateTo(
        0.58,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _handleBackOrCollapse() {
    if (_isAlbumDropdownOpen) {
      setState(() => _isAlbumDropdownOpen = false);
      return;
    }
    if (_isSearchActive) {
      setState(() {
        _isSearchActive = false;
        _searchController.clear();
      });
      return;
    }
    if (_sheetExtent > 0.75) {
      _sheetController.animateTo(
        0.58,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
    } else {
      Navigator.of(context).pop();
    }
  }

  String _cleanAlbumName(String raw) {
    if (raw.trim().isEmpty) return 'Other media';
    if (raw.toLowerCase() == 'recent' || raw == 'All') return 'All media';
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    if (!_library.isLoading &&
        !_library.hasPermission &&
        defaultTargetPlatform == TargetPlatform.android) {
      return _androidPicker();
    }
    // Get hardware status bar and navigation bar insets from the root view
    final viewInsets = MediaQueryData.fromView(View.of(context));
    final double topSafeArea = viewInsets.padding.top;
    final double bottomSafeArea = viewInsets.padding.bottom;
    final double screenHeight = MediaQuery.sizeOf(context).height;

    // Trigger when the sheet's top edge comes within 2dp of the top pills' bottom border
    final double pillBottomY = topSafeArea + 48.0;
    final double sheetTopY = screenHeight * (1.0 - _sheetExtent);
    final bool isAtTop = sheetTopY <= (pillBottomY + 2.0);

    // The controls swap at the threshold, but the sheet keeps following the
    // finger. Only reserve the full toolbar inset once it fills the screen.
    final expansion = (1 - sheetTopY / (pillBottomY + 2)).clamp(0.0, 1.0);
    final cornerRadius = 22.0 * (1 - expansion);
    final handleOpacity = ((sheetTopY - pillBottomY - 2) / 24).clamp(0.0, 1.0);
    final gridTop = 24.0 + (topSafeArea + 36) * expansion;
    final bottomBarSpace = _selection.isEmpty ? 82.0 * (1 - expansion) : 82.0;
    final gridBottom =
        bottomSafeArea + 4.0 + (widget.allowMultiSelect ? bottomBarSpace : 0.0);

    return Listener(
      onPointerUp: (_) => _onSheetPointerUp(),
      child: Stack(
        children: [
          DraggableScrollableSheet(
            controller: _sheetController,
            initialChildSize: 0.58,
            minChildSize: 0.0,
            maxChildSize: 1.0,
            snap: false,
            builder: (context, scrollController) {
              return Container(
                decoration: BoxDecoration(
                  color: context.colors.scaffoldBackground,
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(cornerRadius),
                  ),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final double totalHeight = constraints.maxHeight;
                    final topMin = 52.0 + (topSafeArea + 8) * expansion;
                    final double bottomMax =
                        totalHeight - (40.0 + bottomSafeArea);
                    final double trackHeight = (bottomMax - topMin - 38.0)
                        .clamp(60.0, 3000.0);
                    return ClipRRect(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(cornerRadius),
                      ),
                      child: Stack(
                        children: [
                          // Edge-to-edge photo grid inside the sheet
                          Positioned.fill(
                            child: _buildBody(
                              scrollController,
                              gridBottom,
                              gridTop: gridTop,
                            ),
                          ),

                          if (handleOpacity > 0)
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              child: IgnorePointer(
                                child: Opacity(
                                  opacity: handleOpacity,
                                  child: _buildBottomSheetHeader(),
                                ),
                              ),
                            ),

                          // Telegram Draggable Fast-Scroll Handle (Thumb capsule + Date bubble)
                          if (_currentDateLabel.isNotEmpty)
                            ValueListenableBuilder<double>(
                              valueListenable: _scrollProgress,
                              builder: (_, progress, child) => Positioned(
                                top: topMin + progress * trackHeight,
                                right: 2,
                                child: child!,
                              ),
                              child: IgnorePointer(
                                ignoring:
                                    !_isDatePillVisible && !_isDraggingHandle,
                                child: AnimatedOpacity(
                                  duration: const Duration(milliseconds: 160),
                                  opacity:
                                      (_isDatePillVisible || _isDraggingHandle)
                                      ? 1
                                      : 0,
                                  child: _buildDraggableDateHandle(
                                    scrollController: scrollController,
                                    trackHeight: trackHeight,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              );
            },
          ),

          // Top floating pills at screen upper level (invisible when collapsed or closing)
          if (!_isClosing)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !isAtTop,
                child: AnimatedOpacity(
                  opacity: isAtTop ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: AnimatedSlide(
                    offset: isAtTop ? Offset.zero : const Offset(0, -0.5),
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: _buildFullScreenAppBar(topSafeArea),
                  ),
                ),
              ),
            ),

          // Telegram Album Selector Dropdown Overlay (above the sheet, below top pills)
          if (_isAlbumDropdownOpen)
            Positioned.fill(
              top: isAtTop ? (topSafeArea + 56) : 50,
              child: _buildAlbumDropdownOverlay(),
            ),

          if (_limitWarningText != null && _selection.isEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: bottomSafeArea + 86,
              child: IgnorePointer(
                child: Material(
                  color: context.colors.surface,
                  elevation: 4,
                  borderRadius: BorderRadius.circular(18),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      _limitWarningText!,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ),
          ?_buildBottomBar(isAtTop, screenHeight, bottomSafeArea),
        ],
      ),
    );
  }

  Widget? _buildBottomBar(
    bool isAtTop,
    double screenHeight,
    double bottomSafeArea,
  ) {
    final showSend = widget.allowMultiSelect && !_selection.isEmpty;
    final actions = widget.bottomActionsBar;
    if (!showSend && actions == null) return null;

    final hidden = !showSend && isAtTop;
    final slide = _sheetExtent < 0.58
        ? (0.58 - _sheetExtent) * screenHeight
        : 0.0;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: hidden,
        child: Transform.translate(
          offset: Offset(0, slide),
          child: AnimatedSlide(
            offset: hidden ? const Offset(0, 1.6) : Offset.zero,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeInOutCubic,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 320),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: _flipBar,
              child: showSend
                  ? _buildSendBar(bottomSafeArea)
                  : KeyedSubtree(
                      key: const ValueKey('bottom_actions_bar'),
                      child: actions!,
                    ),
            ),
          ),
        ),
      ),
    );
  }

  static Widget _flipBar(Widget child, Animation<double> animation) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final angle = (1.0 - animation.value) * (3.1415926 / 2);
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0015)
            ..rotateX(angle),
          child: Opacity(
            opacity: animation.value.clamp(0.0, 1.0),
            child: child,
          ),
        );
      },
    );
  }

  Widget _buildSendBar(double bottomSafeArea) {
    final warning = _limitWarningText;
    final shadows = [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.45),
        blurRadius: 16,
        offset: const Offset(0, 6),
      ),
    ];
    return Padding(
      key: const ValueKey('multi_send_bar'),
      padding: EdgeInsets.fromLTRB(14, 0, 14, 10 + bottomSafeArea),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: warning == null ? _sendSelectedAssets : null,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                height: 60,
                decoration: BoxDecoration(
                  color: warning != null
                      ? const Color(0xFFFF453A)
                      : const Color(0xFF0A84FF),
                  borderRadius: BorderRadius.circular(30),
                  boxShadow: shadows,
                ),
                child: Center(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: warning == null
                        ? _buildSendLabel()
                        : Text(
                            warning,
                            key: ValueKey<String?>(warning),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          GestureDetector(
            onTap: _deselect,
            child: Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: shadows,
              ),
              child: const Icon(
                Icons.close_rounded,
                color: Colors.black,
                size: 24,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSendLabel() {
    return Row(
      key: ValueKey('send_row_$_isSendingMulti'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_isSendingMulti)
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              value: _preparedCount / _selection.length,
              backgroundColor: Colors.white30,
              strokeWidth: 2,
              color: Colors.white,
            ),
          )
        else
          const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 20),
        const SizedBox(width: 8),
        Text(
          _isSendingMulti ? 'Preparing $_preparedCount/' : 'Send ',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        _RollingCounter(
          value: _selection.length,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  // Telegram Fast-Scroll Handle matching reference screenshot (Date bubble + Up/Down arrows capsule)
  Widget _buildDraggableDateHandle({
    required ScrollController scrollController,
    required double trackHeight,
  }) {
    final TextStyle monthStyle = TextStyle(
      color: context.colors.textPrimary,
      fontSize: _isDraggingHandle ? 13.5 : 12.0,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
    );
    final double monthWidth = _getMonthWidth(_currentMonth, monthStyle);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) {
        _isDraggingHandle = true;
        _showDatePill();
      },
      onVerticalDragUpdate: (details) {
        if (!scrollController.hasClients) return;
        final maxScroll = scrollController.position.maxScrollExtent;
        if (maxScroll <= 0) return;

        final double deltaY = details.primaryDelta ?? 0;
        if (deltaY.abs() > 0.1) {
          _isScrollingDown = deltaY > 0;
        }

        final double deltaFraction = deltaY / trackHeight;
        final double newProgress = (_scrollProgress.value + deltaFraction)
            .clamp(0.0, 1.0);

        _scrollProgress.value = newProgress;

        final targetOffset = newProgress * maxScroll;
        scrollController.jumpTo(targetOffset);

        _updateVisibleDate();
        _showDatePill();
      },
      onVerticalDragEnd: (_) {
        _isDraggingHandle = false;
        _showDatePill();
      },
      onVerticalDragCancel: () {
        _isDraggingHandle = false;
        _showDatePill();
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Date bubble pill (Smoothly animated shrinking/expanding width!)
          AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            height: _isDraggingHandle ? 38 : 32,
            padding: EdgeInsets.symmetric(
              horizontal: _isDraggingHandle ? 14 : 11,
            ),
            decoration: BoxDecoration(
              color: _isDraggingHandle
                  ? context.colors.surface.withValues(alpha: 0.96)
                  : context.colors.surface.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(_isDraggingHandle ? 19 : 16),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 1. Month slot: animates width continuously while rolling!
                AnimatedContainer(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  width: monthWidth,
                  height: 22,
                  alignment: Alignment.centerRight,
                  child: ClipRect(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 240),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder:
                          (Widget child, Animation<double> animation) {
                            final isIncoming =
                                (child.key as ValueKey<String>?)?.value ==
                                _currentMonth;
                            final offsetAnimation = Tween<Offset>(
                              begin: isIncoming
                                  ? (_isScrollingDown
                                        ? const Offset(0.0, 1.0)
                                        : const Offset(0.0, -1.0))
                                  : (_isScrollingDown
                                        ? const Offset(0.0, -1.0)
                                        : const Offset(0.0, 1.0)),
                              end: Offset.zero,
                            ).animate(animation);

                            return SlideTransition(
                              position: offsetAnimation,
                              child: FadeTransition(
                                opacity: animation,
                                child: child,
                              ),
                            );
                          },
                      layoutBuilder: (currentChild, previousChildren) {
                        return Stack(
                          alignment: Alignment.centerRight,
                          children: [...previousChildren, ?currentChild],
                        );
                      },
                      child: Text(
                        _currentMonth,
                        key: ValueKey<String>(_currentMonth),
                        style: monthStyle,
                        maxLines: 1,
                      ),
                    ),
                  ),
                ),

                const SizedBox(width: 4),

                // 2. Fixed 4-digit Year (does NOT flip with the month!)
                if (_currentYear.isNotEmpty)
                  Text(
                    _currentYear,
                    style: TextStyle(
                      color: context.colors.textPrimary,
                      fontSize: _isDraggingHandle ? 13.5 : 12.0,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                    ),
                  ),
              ],
            ),
          ),

          // Insets more gap when handle is held/dragged!
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            width: _isDraggingHandle ? 13 : 6,
          ),

          // Telegram Capsule Grip Thumb with up/down chevrons (NO BORDER, scales slightly when held)
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            width: _isDraggingHandle ? 24 : 22,
            height: _isDraggingHandle ? 42 : 38,
            decoration: BoxDecoration(
              color: _isDraggingHandle
                  ? context.colors.border.withValues(alpha: 0.95)
                  : context.colors.border.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(_isDraggingHandle ? 12 : 11),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.4),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  LucideIcons.chevronUp,
                  size: 11,
                  color: context.colors.textPrimary,
                ),
                SizedBox(height: 1),
                Icon(
                  LucideIcons.chevronDown,
                  size: 11,
                  color: context.colors.textPrimary,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Bottom Sheet Header (~58% collapsed state) - zero overflow
  Widget _buildBottomSheetHeader() {
    return Container(
      padding: const EdgeInsets.only(top: 10, bottom: 10),
      child: Center(
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: context.colors.border,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }

  // Full Screen Telegram App Bar (padded below physical hardware status bar)
  Widget _buildFullScreenAppBar(double topSafeArea) {
    if (_isSearchActive) {
      return Container(
        padding: EdgeInsets.only(top: topSafeArea, left: 8, right: 8),
        decoration: BoxDecoration(
          color: context.colors.scaffoldBackground,
          border: Border(
            bottom: BorderSide(color: context.colors.surface, width: 1),
          ),
        ),
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              IconButton(
                icon: Icon(
                  LucideIcons.arrowLeft,
                  color: context.colors.textPrimary,
                  size: 22,
                ),
                onPressed: () {
                  setState(() {
                    _isSearchActive = false;
                    _searchController.clear();
                  });
                },
              ),
              Expanded(
                child: TextField(
                  controller: _searchController,
                  autofocus: true,
                  style: TextStyle(
                    color: context.colors.textPrimary,
                    fontSize: 16,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Search albums or dates...',
                    hintStyle: TextStyle(
                      color: context.colors.textSecondary,
                      fontSize: 15,
                    ),
                    border: InputBorder.none,
                  ),
                ),
              ),
              if (_searchController.text.isNotEmpty)
                IconButton(
                  icon: Icon(
                    LucideIcons.x,
                    color: context.colors.textSecondary,
                    size: 18,
                  ),
                  onPressed: () => _searchController.clear(),
                ),
            ],
          ),
        ),
      );
    }

    final currentTitle = _library.currentAlbum != null
        ? _cleanAlbumName(_library.currentAlbum!.name)
        : 'Gallery';

    return Container(
      padding: EdgeInsets.fromLTRB(12, topSafeArea + 8, 12, 50),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.0, 0.45, 0.78, 1.0],
          colors: [
            Color(0xEE000000),
            Color(0x99000000),
            Color(0x33000000),
            Color(0x00000000),
          ],
        ),
      ),
      child: Row(
        children: [
          // Floating circular back pill
          GestureDetector(
            onTap: _handleBackOrCollapse,
            child: ClipOval(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0x991C1C1E),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0x24FFFFFF),
                      width: 0.6,
                    ),
                  ),
                  child: const Center(
                    child: Icon(
                      LucideIcons.arrowLeft,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Centered floating "All Media ▼" frosted pill
          Expanded(
            child: Center(
              child: GestureDetector(
                onTap: () {
                  setState(() {
                    _isAlbumDropdownOpen = !_isAlbumDropdownOpen;
                  });
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: Container(
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: const Color(0x991C1C1E),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: const Color(0x24FFFFFF),
                          width: 0.6,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              currentTitle,
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          AnimatedRotation(
                            turns: _isAlbumDropdownOpen ? 0.5 : 0.0,
                            duration: const Duration(milliseconds: 200),
                            child: const Icon(
                              LucideIcons.chevronDown,
                              color: Colors.white,
                              size: 17,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Floating circular close (cross) pill
          GestureDetector(
            onTap: _closeSheet,
            child: ClipOval(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0x991C1C1E),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0x24FFFFFF),
                      width: 0.6,
                    ),
                  ),
                  child: const Center(
                    child: Icon(LucideIcons.x, color: Colors.white, size: 19),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Telegram Dropdown Menu Listing Albums with Thumbnails & Counts
  Widget _buildAlbumDropdownOverlay() {
    final filteredAlbums = _searchQuery.isEmpty
        ? _library.albums
        : _library.albums
              .where(
                (a) => _cleanAlbumName(
                  a.name,
                ).toLowerCase().contains(_searchQuery),
              )
              .toList();

    return GestureDetector(
      onTap: () => setState(() => _isAlbumDropdownOpen = false),
      behavior: HitTestBehavior.opaque,
      child: Container(
        color: Colors.black.withValues(alpha: 0.65),
        alignment: Alignment.topCenter,
        child: GestureDetector(
          onTap: () {}, // Prevent taps inside menu from closing
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 6, 12, 24),
            constraints: const BoxConstraints(maxHeight: 380),
            decoration: BoxDecoration(
              color: context.colors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: context.colors.border, width: 1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.5),
                  blurRadius: 20,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 6),
                shrinkWrap: true,
                itemCount: filteredAlbums.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  indent: 64,
                  color: context.colors.border,
                ),
                itemBuilder: (context, index) {
                  final album = filteredAlbums[index];
                  final isSelected = _library.currentAlbum?.id == album.id;
                  final count = _library.countFor(album);

                  return InkWell(
                    onTap: () => _switchAlbum(album),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          // Album leading thumbnail or icon
                          PhotoPickerAlbumThumbnail(
                            key: ValueKey(album.id),
                            album: album,
                          ),
                          const SizedBox(width: 14),

                          // Album title
                          Expanded(
                            child: Text(
                              _cleanAlbumName(album.name),
                              style: TextStyle(
                                color: isSelected
                                    ? context.colors.textPrimary
                                    : context.colors.textPrimary,
                                fontSize: 16,
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),

                          // Count badge
                          FutureBuilder<int>(
                            future: count,
                            builder: (context, snapshot) => Text(
                              snapshot.data?.toString() ?? '',
                              style: TextStyle(
                                color: context.colors.textSecondary,
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),

                          if (isSelected) ...[
                            const SizedBox(width: 8),
                            Icon(
                              LucideIcons.check,
                              color: context.colors.textPrimary,
                              size: 18,
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    ScrollController sheetScrollController,
    double gridBottom, {
    required double gridTop,
  }) {
    if (_library.isLoading) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          color: context.colors.textPrimary,
        ),
      );
    }

    if (!_library.hasPermission) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                LucideIcons.imageOff,
                size: 46,
                color: context.colors.textSecondary,
              ),
              const SizedBox(height: 14),
              Text(
                'Photo Access Needed',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: context.colors.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Allow photo access to choose pictures directly from your device library.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: context.colors.textSecondary,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF5F5F7),
                  foregroundColor: Colors.black,
                  shape: const StadiumBorder(),
                ),
                onPressed: () => PhotoManager.openSetting(),
                child: const Text('Open Settings'),
              ),
            ],
          ),
        ),
      );
    }

    // Grid: Item 0 is Camera Tile, followed by all album media
    final leading = _library.limited ? 2 : 1;
    final totalCount = _library.totalAssets + leading;

    return NotificationListener<ScrollNotification>(
      onNotification: (ScrollNotification scrollInfo) {
        if (scrollInfo is ScrollUpdateNotification &&
            !_isDraggingHandle &&
            scrollInfo.metrics.maxScrollExtent > 0) {
          final double pixels = scrollInfo.metrics.pixels;
          if ((pixels - _lastScrollPixels).abs() > 0.5) {
            _isScrollingDown = pixels >= _lastScrollPixels;
            _lastScrollPixels = pixels;
          }

          final double newProgress =
              (pixels / scrollInfo.metrics.maxScrollExtent).clamp(0.0, 1.0);
          _scrollProgress.value = newProgress;
          _updateVisibleDate();
          _showDatePill();
        }
        return false;
      },
      child: GridView.builder(
        controller: sheetScrollController,
        padding: EdgeInsets.fromLTRB(2, gridTop, 2, gridBottom),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 2,
          crossAxisSpacing: 2,
          childAspectRatio: 1.0,
        ),
        itemCount: totalCount,
        itemBuilder: (context, index) {
          if (index == 0) {
            return _buildCameraTile();
          }

          if (_library.limited && index == 1) {
            return TextButton.icon(
              onPressed: _isSendingMulti
                  ? null
                  : () => _library.load(_mediaType, manage: true),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('Manage access'),
            );
          }
          final assetIndex = index - leading;
          final asset = _library.assetAt(assetIndex);
          if (asset == null) {
            if (_library.canRetryAt(assetIndex)) {
              return IconButton(
                tooltip: 'Retry loading photos',
                icon: const Icon(Icons.refresh),
                onPressed: () => _library.retryAt(assetIndex),
              );
            }
            _library.loadPageAt(assetIndex);
            return ColoredBox(color: context.colors.surface);
          }

          return PhotoPickerAssetTile(
            key: ValueKey(asset.id),
            asset: asset,
            showSelection: widget.allowMultiSelect,
            selectionNumber: _selection.numberOf(asset.id),
            onTap: () => _handleAssetTap(asset),
          );
        },
      ),
    );
  }

  Widget _buildCameraTile() {
    return InkWell(
      onTap: _picking || _isSendingMulti
          ? null
          : () => _pickMedia(camera: true),
      child: Container(
        color: context.colors.surface,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: context.colors.border,
                shape: BoxShape.circle,
              ),
              child: Icon(
                LucideIcons.camera,
                color: context.colors.textPrimary,
                size: 24,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Camera',
              style: TextStyle(
                color: context.colors.textPrimary,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Slot-machine / odometer rolling digit counter (rolls up on increment, down on decrement).
class _RollingCounter extends StatefulWidget {
  final int value;
  final TextStyle style;

  const _RollingCounter({required this.value, required this.style});

  @override
  State<_RollingCounter> createState() => _RollingCounterState();
}

class _RollingCounterState extends State<_RollingCounter> {
  bool _isIncrement = true;

  @override
  void didUpdateWidget(covariant _RollingCounter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) {
      _isIncrement = widget.value > oldWidget.value;
    }
  }

  @override
  Widget build(BuildContext context) {
    final digits = widget.value.toString().split('');
    return ClipRect(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < digits.length; i++)
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) {
                final isIncoming = child.key == ValueKey('d_${i}_${digits[i]}');
                final dy = _isIncrement
                    ? (isIncoming ? 0.9 : -0.9)
                    : (isIncoming ? -0.9 : 0.9);
                return SlideTransition(
                  position: Tween<Offset>(
                    begin: Offset(0, dy),
                    end: Offset.zero,
                  ).animate(animation),
                  child: FadeTransition(opacity: animation, child: child),
                );
              },
              child: Text(
                digits[i],
                key: ValueKey('d_${i}_${digits[i]}'),
                style: widget.style,
              ),
            ),
        ],
      ),
    );
  }
}
