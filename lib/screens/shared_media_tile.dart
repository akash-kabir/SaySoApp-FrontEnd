import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../components/info_tiles.dart';
import '../components/chat/chat_skeleton.dart';
import '../core/theme/app_colors.dart';
import '../services/storage/storage_service.dart';
import 'contact_media_grid.dart';

class SharedMediaTile extends StatefulWidget {
  const SharedMediaTile({super.key, required this.id, this.group = false});
  final String? id;
  final bool group;

  @override
  State<SharedMediaTile> createState() => _SharedMediaTileState();
}

class _SharedMediaTileState extends State<SharedMediaTile> {
  final _owner = StorageService.historyOwner;
  late final _media = ValueNotifier(
    ContactMediaGrid.load(widget.id, group: widget.group),
  );
  StreamSubscription<void>? _historyChanges;

  @override
  void initState() {
    super.initState();
    if (_owner.isNotEmpty && widget.id?.isNotEmpty == true) {
      _historyChanges = StorageService.historyRepository
          .watchThread(_owner, widget.group ? 'group' : 'direct', widget.id!)
          .listen((_) => _refreshMedia());
    }
  }

  void _refreshMedia() {
    if (mounted && _owner == StorageService.historyOwner) {
      _media.value = ContactMediaGrid.load(widget.id, group: widget.group);
    }
  }

  @override
  void dispose() {
    _historyChanges?.cancel();
    _media.dispose();
    super.dispose();
  }

  void _openMedia() {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(
        title: 'Shared Media',
        builder: (context) => Scaffold(
          backgroundColor: context.colors.scaffoldBackground,
          appBar: CupertinoNavigationBar(
            previousPageTitle: 'Back',
            backgroundColor: context.colors.scaffoldBackground,
            border: null,
            middle: Text(
              'Shared Media',
              style: TextStyle(color: context.colors.textPrimary),
            ),
          ),
          body: SafeArea(
            top: false,
            bottom: false,
            child: ContactMediaGrid(media: _media, retry: _refreshMedia),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tiles = InfoTiles(context, rounded: true);
    return tiles.section([
      ValueListenableBuilder(
        valueListenable: _media,
        builder: (_, future, _) => FutureBuilder(
          future: future,
          builder: (context, result) => Column(
            children: [
              tiles.row(
                CupertinoIcons.photo_on_rectangle,
                'Shared Media',
                value: result.data?.length.toString(),
                trailing:
                    !result.hasData &&
                        result.connectionState == ConnectionState.waiting
                    ? const ChatSkeleton.count()
                    : null,
                onTap: _openMedia,
              ),
              if (result.hasData) ContactMediaGrid.preview(result.requireData),
            ],
          ),
        ),
      ),
    ]);
  }
}
