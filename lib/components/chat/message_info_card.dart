import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart' show BuildContextColors;
import '../../models/message_format.dart';
import '../../services/api/api_service.dart';
import '../../services/storage/storage_service.dart';

class MessageReceipts {
  const MessageReceipts({
    this.delivered,
    this.seen,
    this.readers = const {},
    this.readerInfo = const {},
  });

  final DateTime? delivered;
  final DateTime? seen;
  final Set<String> readers;
  final Map<String, ({String username, DateTime? seen})> readerInfo;

  // Keep recent direct timings in memory only for this sign-in.
  static final _recent = <(int, String), MessageReceipts>{};
  static MessageReceipts? cached(String id) =>
      _recent[(StorageService.sessionVersion, id)];

  static Future<MessageReceipts> load(String id) async {
    final key = (StorageService.sessionVersion, id);
    final saved = _recent[key];
    if (saved?.seen != null && saved?.delivered != null) return saved!;
    final response = await ApiService.get(
      '/messages/${Uri.encodeComponent(id)}/receipts',
    );
    if (response.statusCode != 200) throw StateError('Receipts unavailable');
    final result = fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    if (key.$1 == StorageService.sessionVersion &&
        (result.delivered != null ||
            result.seen != null ||
            result.readers.isNotEmpty)) {
      _recent[key] = result;
      if (_recent.length > 64) _recent.remove(_recent.keys.first);
    }
    return result;
  }

  static MessageReceipts fromJson(Map<String, dynamic> data) {
    DateTime? time(String key) =>
        DateTime.tryParse(data[key] as String? ?? '')?.toLocal();
    final details = data['reader_info'] as Map? ?? const {};
    return MessageReceipts(
      delivered: time('delivered_at'),
      seen: time('seen_at'),
      readers: (data['readers'] as List).whereType<String>().toSet(),
      readerInfo: {
        for (final entry in details.entries)
          entry.key as String: (
            username: (entry.value['username'] as String? ?? '').trim(),
            seen: DateTime.tryParse(
              entry.value['seen_at'] as String? ?? '',
            )?.toLocal(),
          ),
      },
    );
  }
}

class MessageInfoCard extends StatefulWidget {
  const MessageInfoCard({
    super.key,
    required this.timestamp,
    required this.actions,
    required this.onLoad,
    this.initial,
    this.delivered = false,
    this.seen = false,
    this.groupNames,
    this.readers = const {},
  });

  final String timestamp;
  final Widget actions;
  final Future<MessageReceipts> Function()? onLoad;
  final MessageReceipts? initial;
  final bool delivered;
  final bool seen;
  final Map<String, String>? groupNames;
  final Set<String> readers;

  @override
  State<MessageInfoCard> createState() => _MessageInfoCardState();
}

class _MessageInfoCardState extends State<MessageInfoCard> {
  bool info = false;
  // The menu is keyed by message ID. Start once as the actions open.
  late final request = widget.onLoad!();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final group = widget.groupNames != null;
    final secondary = TextStyle(color: colors.textSecondary, fontSize: 13);
    final reduced = MediaQuery.disableAnimationsOf(context);
    Widget resize(Widget child) => reduced ? child : AnimatedSize(
      duration: const Duration(milliseconds: 160),
      alignment: Alignment.topRight,
      curve: Curves.easeOutCubic,
      child: child,
    );
    return resize(
      SizedBox(
        width: info && group
            ? (MediaQuery.sizeOf(context).width - 28).clamp(0.0, 330.0)
            : 220,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const SizedBox(width: 16),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    child: Text(
                      info
                          ? (group ? 'Seen by' : 'Sent  ${widget.timestamp}')
                          : widget.timestamp,
                      style: secondary,
                    ),
                  ),
                ),
                if (widget.onLoad != null)
                  IconButton(
                    tooltip: info ? 'Back to actions' : 'Message info',
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 40,
                    ),
                    padding: EdgeInsets.zero,
                    color: colors.textSecondary,
                    icon: AnimatedSwitcher(
                      duration: reduced ? Duration.zero : const Duration(milliseconds: 130),
                      child: Icon(
                        info ? CupertinoIcons.chevron_back : CupertinoIcons.info,
                        key: ValueKey(info),
                        size: 20,
                      ),
                    ),
                    onPressed: () => setState(() => info = !info),
                  ),
              ],
            ),
            Divider(height: .5, thickness: .5, color: colors.divider),
            widget.onLoad == null
                ? widget.actions
                : FutureBuilder<MessageReceipts>(
                    future: request,
                    builder: (context, snapshot) {
                      if (!info) return widget.actions;
                      final data = snapshot.data ?? widget.initial;
                      final ids = {...widget.readers, ...?data?.readers};
                      Widget row(String label, [String? value]) => Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 11,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            if (value != null) ...[
                              const SizedBox(width: 12),
                              Text(value, style: secondary),
                            ],
                          ],
                        ),
                      );
                      if (group && ids.isNotEmpty) {
                        String name(String id) {
                          final username = data?.readerInfo[id]?.username ?? '';
                          return username.isEmpty
                              ? widget.groupNames![id] ?? 'Member'
                              : '@$username';
                        }

                        final sorted = ids.toList()
                          ..sort((a, b) => name(a).compareTo(name(b)));
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final id in sorted)
                              row(
                                name(id),
                                switch (data?.readerInfo[id]?.seen) {
                                  final at? => messageTime(at),
                                  null => '—',
                                },
                              ),
                          ],
                        );
                      }
                      if (group) {
                        if (snapshot.hasError) {
                          return row('Receipts unavailable');
                        }
                        return row(data == null ? '—' : 'No views reported');
                      }
                      String time(DateTime? at, bool confirmed) => at != null
                          ? messageTime(at)
                          : (confirmed ? '✓' : '—');
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          row(
                            'Delivered',
                            time(
                              data?.delivered,
                              widget.delivered || widget.seen,
                            ),
                          ),
                          Divider(
                            height: .5,
                            thickness: .5,
                            color: colors.divider,
                          ),
                          row('Seen', time(data?.seen, widget.seen)),
                        ],
                      );
                    },
                  ),
          ],
        ),
      ),
    );
  }
}
