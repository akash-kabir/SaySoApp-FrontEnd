import 'package:flutter/cupertino.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../components/settings_page.dart';

import '../components/user_avatar.dart';
import '../features/chat/presentation/providers/chat_provider.dart';
import '../features/contacts/domain/contact_model.dart';
import '../services/storage/storage_service.dart';

class _StarredEntry {
  final String peerId;
  final SaysoContact? peer;
  final ChatMessage message;

  const _StarredEntry({
    required this.peerId,
    required this.peer,
    required this.message,
  });
}

class StarredMessagesScreen extends ConsumerStatefulWidget {
  final String? peerId;
  const StarredMessagesScreen({super.key, this.peerId});

  @override
  ConsumerState<StarredMessagesScreen> createState() =>
      _StarredMessagesScreenState();
}

class _StarredMessagesScreenState extends ConsumerState<StarredMessagesScreen> {
  final _owner = StorageService.historyOwner;
  List<_StarredEntry>? _entries;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _loadStarred();
  }

  Future<void> _loadStarred() async {
    final found = <_StarredEntry>[];
    final repo = StorageService.historyRepository;
    try {
      for (final id in repo.threads(_owner, 'direct')) {
        if (widget.peerId != null && widget.peerId != id) continue;
        SaysoContact? peer;
        final raw = StorageService.contactsBox.get(id);
        if (raw is Map) {
          try {
            peer = SaysoContact.fromJson({
              ...Map<String, dynamic>.from(raw),
              'id': id,
            });
          } catch (_) {
            // The message remains available even if its contact was removed.
          }
        }
        await for (final batch in repo.batches(_owner, 'direct', id)) {
          if (!mounted || StorageService.historyOwner != _owner) return;
          for (final row in batch) {
            if (row['is_starred'] != true) continue;
            try {
              final message = ChatMessage.fromMap(row);
              if (!message.isDeleted) {
                found.add(
                  _StarredEntry(peerId: id, peer: peer, message: message),
                );
              }
            } catch (_) {
              // Skip malformed legacy entries without dropping the other stars.
            }
          }
        }
      }
      found.sort((a, b) => b.message.timestamp.compareTo(a.message.timestamp));
      if (mounted && StorageService.historyOwner == _owner) {
        setState(() {
          _entries = found;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _unstar(_StarredEntry entry) async {
    if (StorageService.historyOwner != _owner) return;
    try {
      await StorageService.historyRepository.patch(
        _owner,
        'direct',
        entry.peerId,
        entry.message.id,
        {'is_starred': false},
      );
      if (mounted) setState(() => _entries?.remove(entry));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not remove star. Try again.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final entries = _entries;
    return SettingsPage(
      title: 'Starred',
      child: _failed
          ? Center(
              child: TextButton(
                onPressed: _loadStarred,
                child: const Text('Try loading starred messages again'),
              ),
            )
          : entries == null
          ? const Center(child: CupertinoActivityIndicator())
          : entries.isEmpty
          ? Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 80,
                      height: 80,
                      decoration: BoxDecoration(
                        color: colors.surface,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        CupertinoIcons.star_fill,
                        color: Color(0xFFFFB020),
                        size: 36,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'No starred messages',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'In a direct chat, hold a message, tap Select, then tap Star.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors.textSecondary,
                        height: 1.4,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final entry = entries[index];
                final message = entry.message;
                final name =
                    StorageService.nickname(entry.peerId) ??
                    entry.peer?.name ??
                    'Chat';
                final local = message.timestamp.toLocal();
                final time = DateUtils.isSameDay(local, DateTime.now())
                    ? TimeOfDay.fromDateTime(local).format(context)
                    : MaterialLocalizations.of(context).formatShortDate(local);
                return Material(
                  color: colors.surface,
                  clipBehavior: Clip.antiAlias,
                  borderRadius: BorderRadius.circular(26),
                  child: InkWell(
                    onTap: entry.peer == null
                        ? null
                        : () async {
                            await context.push('/chat-room', extra: entry.peer);
                            if (mounted &&
                                _owner == StorageService.historyOwner) {
                              await _loadStarred();
                            }
                          },
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 10, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              UserAvatar(
                                identity: entry.peerId,
                                name: name,
                                imageUrl: entry.peer?.avatarUrl ?? '',
                                size: 38,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: colors.textPrimary,
                                      ),
                                    ),
                                    Text(
                                      time,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: colors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Unstar',
                                onPressed: () => _unstar(entry),
                                icon: const Icon(
                                  CupertinoIcons.star_fill,
                                  color: Color(0xFFFFB020),
                                  size: 21,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '${message.isMe ? "You · " : ""}${message.previewText}',
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.35,
                              color: colors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
