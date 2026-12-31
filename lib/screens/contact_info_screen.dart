import 'dart:convert';
import 'package:cached_network_image/cached_network_image.dart';
import '../core/utils/ui_helpers.dart';
import '../features/chat/presentation/widgets/photo_motion.dart';
import '../services/api/api_service.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:flutter/cupertino.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../components/info_header.dart';
import '../components/chat/chat_page_route.dart';
import '../shared/widgets/chat_prompts.dart';
import '../components/user_avatar.dart';
import '../features/chat/presentation/widgets/new_chat_picker_sheet.dart';
import '../features/contacts/domain/contact_model.dart';
import '../features/chat/presentation/providers/groups_provider.dart';
import '../services/api/settings_sync_service.dart';
import '../services/storage/storage_service.dart';
import '../components/chat/chat_background.dart';
import 'group_chat_screen.dart';

import 'shared_media_tile.dart';
import '../components/info_tiles.dart';

class ContactInfoScreen extends StatefulWidget {
  final VoidCallback onBack;
  final String contactName;
  final String avatarUrl;
  final String phone;
  final String? username;
  final String? peerId;
  final ValueChanged<String>? onGroupClick;

  const ContactInfoScreen({
    super.key,
    required this.onBack,
    this.contactName = 'Sayso User',
    this.avatarUrl = '',
    this.phone = '',
    this.username,
    this.peerId,
    this.onGroupClick,
  });

  @override
  State<ContactInfoScreen> createState() => _ContactInfoScreenState();
}

class _ContactInfoScreenState extends State<ContactInfoScreen> {
  late String _username;
  late String _avatarUrl;
  String _publicKey = '';
  late final _owner = StorageService.historyOwner;
  bool _savingAlerts = false;
  bool _groupsExpanded = false;
  bool? _pendingMessages;
  String? get _nickname => StorageService.nickname(widget.peerId);
  String get _displayName => _nickname ?? widget.contactName;
  bool _isBlocked = false;

  String get _peerKey =>
      widget.peerId?.isNotEmpty == true ? widget.peerId! : widget.contactName;
  String get _profileKey => 'profile:$_owner:$_peerKey';
  Map get _privacy =>
      StorageService.userPrefsBox.get('privacy_settings') as Map? ?? const {};
  bool get _muted => _privacy['mute:$_peerKey'] == true;

  @override
  void initState() {
    super.initState();
    final prefs = StorageService.userPrefsBox;
    final local = prefs.get(_profileKey) as Map?;
    final cached = StorageService.contactsBox.get(_peerKey);
    _username = widget.username?.trim() ?? '';
    if (_username.isEmpty && cached is Map) {
      _username = cached['username']?.toString().trim() ?? '';
    }
    if (_username.isEmpty) _username = local?['username']?.toString() ?? '';
    _avatarUrl = widget.avatarUrl;
    if (_avatarUrl.isEmpty && cached is Map) {
      _avatarUrl = cached['avatar_url']?.toString() ?? '';
    }
    final blocked = List<String>.from(
      prefs.get('blocked_contacts') ?? const [],
    );
    _isBlocked =
        blocked.contains(_peerKey) || blocked.contains(widget.contactName);
    if (_owner.isNotEmpty && widget.peerId?.isNotEmpty == true) {
      _loadProfile();
    }
  }

  Future<void> _loadProfile() async {
    try {
      final res = await ApiService.get('/users/$_peerKey');
      if (!mounted ||
          _owner != StorageService.historyOwner ||
          res.statusCode != 200) {
        return;
      }
      final data = jsonDecode(res.body);
      setState(() {
        _publicKey = data['identity_public_key']?.toString() ?? '';
        _username = data['username']?.toString().trim() ?? _username;
        _avatarUrl = data['avatar_url']?.toString() ?? _avatarUrl;
      });
      await StorageService.userPrefsBox.put(_profileKey, {
        'username': _username,
      });
    } catch (_) {
      // Continue to show the locally cached contact when offline.
    }
  }

  Future<void> _setAlert(bool enabled) async {
    if (_savingAlerts ||
        _isBlocked ||
        _owner.isEmpty ||
        _owner != StorageService.historyOwner ||
        widget.peerId?.isNotEmpty != true) {
      return;
    }
    final key = 'mute:$_peerKey';
    final stored = !enabled;
    setState(() {
      _savingAlerts = true;
      _pendingMessages = enabled;
    });
    try {
      final response = await ApiService.put(
        '/users/settings',
        body: {
          'privacy': {key: stored},
        },
      );
      if (_owner != StorageService.historyOwner) return;
      if (response.statusCode != 200) throw StateError('Settings unavailable');
      await StorageService.userPrefsBox.put('privacy_settings', {
        ..._privacy,
        key: stored,
      });
    } catch (_) {
      if (mounted) {
        _showSnack('Could not save notifications. Try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _savingAlerts = false;
          _pendingMessages = null;
        });
      }
    }
  }

  Future<void> _editNickname() async {
    final peer = widget.peerId;
    if (peer == null || peer.isEmpty || _owner.isEmpty) return;
    var draft = _nickname ?? '';
    final result = await showInfoSheet<String>(
      context: context,
      builder: (ctx) {
        final colors = ctx.colors;
        return ChatPreferenceSheet(
          title: 'Nickname',
          children: [
            Row(
              children: [
                UserAvatar(
                  imageUrl: _avatarUrl,
                  name: widget.contactName,
                  identity: peer,
                  size: 44,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.contactName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        'Only visible to you on this device.',
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            TextFormField(
              initialValue: draft,
              autofocus: true,
              maxLength: 40,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              onTapOutside: (_) => FocusScope.of(ctx).unfocus(),
              onChanged: (value) => draft = value,
              onFieldSubmitted: (value) => Navigator.pop(ctx, value),
              style: TextStyle(color: colors.textPrimary, fontSize: 16),
              decoration: InputDecoration(
                hintText: 'Enter a nickname',
                hintStyle: TextStyle(color: colors.textSecondary),
                filled: true,
                fillColor: ChatPreferenceSheet.fieldColor(ctx),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 15,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(26),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(26),
                  borderSide: BorderSide(color: colors.primary, width: 1.5),
                ),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                shape: const StadiumBorder(),
                backgroundColor: colors.bubbleOutgoing,
                foregroundColor: colors.textOnPrimary,
              ),
              onPressed: () => Navigator.pop(ctx, draft),
              child: const Text(
                'Save',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
            if (_nickname != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, ''),
                child: Text(
                  'Remove nickname',
                  style: TextStyle(
                    color: CupertinoColors.systemRed.resolveFrom(ctx),
                  ),
                ),
              ),
          ],
        );
      },
    );
    if (!mounted || result == null || _owner != StorageService.historyOwner) {
      return;
    }
    try {
      await StorageService.setNickname(peer, result);
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) _showSnack('Could not save nickname. Try again.');
    }
  }

  bool _inGroup(Map group) {
    final members = group['memberIds'];
    return members is List &&
        members.contains(_owner) &&
        members.contains(widget.peerId);
  }

  void _openGroup(Map group) {
    final id = group['id'].toString();
    if (widget.onGroupClick != null) {
      widget.onGroupClick!(id);
      return;
    }
    final name = group['name']?.toString() ?? 'Group';
    Navigator.of(context).push(
      ChatPageRoute(
        builder: (ctx) => GroupChatScreen(
          groupId: id,
          groupName: name,
          membersText: group['membersText']?.toString() ?? '',
          avatarUrl: group['avatarUrl']?.toString() ?? '',
          onBack: () => Navigator.pop(ctx),
        ),
      ),
    );
  }

  void _openCreateGroupWithContact() {
    final id = widget.peerId;
    if (id == null ||
        id.isEmpty ||
        _isBlocked ||
        _owner != StorageService.historyOwner) {
      return;
    }
    final cached = StorageService.contactsBox.get(id);
    final peer = SaysoContact(
      id: id,
      phoneHash: '',
      name: widget.contactName,
      username: _username,
      avatarUrl: _avatarUrl,
      identityPublicKey: _publicKey.isNotEmpty
          ? _publicKey
          : (cached is Map
                ? cached['identity_public_key']?.toString() ?? ''
                : ''),
    );
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CreateGroupChatScreen(initialContact: peer),
      ),
    );
  }

  Future<void> _openAddToGroupSheet() async {
    final groups =
        (StorageService.userPrefsBox.get('local_groups') as List? ?? const [])
            .whereType<Map>()
            .where((g) => !_inGroup(g))
            .toList();
    if (groups.isEmpty) {
      _showSnack('No other groups to add this contact to.');
      return;
    }

    await showInfoSheet<void>(
      context: context,
      scrollControlled: false,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 10),
              child: Text(
                'Add to group',
                style: TextStyle(
                  color: ctx.colors.textPrimary,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Divider(height: 0.5, color: ctx.colors.divider),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: groups.length,
                itemBuilder: (_, i) {
                  final g = groups[i];
                  final gName = g['name']?.toString() ?? 'Group';
                  final gId = g['id']?.toString() ?? '';
                  return ListTile(
                    leading: UserAvatar(
                      identity: gId,
                      imageUrl: g['avatarUrl']?.toString() ?? '',
                      name: gName,
                      size: 40,
                    ),
                    title: Text(
                      gName,
                      style: TextStyle(color: ctx.colors.textPrimary),
                    ),
                    subtitle: Text(
                      g['membersText']?.toString() ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: ctx.colors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      try {
                        final added = await GroupsService.inviteMember(
                          gId,
                          widget.peerId ?? '',
                        );
                        if (!added) {
                          if (mounted) {
                            _showSnack(
                              'Invite failed. Check creator permissions, privacy and group keys.',
                            );
                          }
                          return;
                        }
                      } catch (_) {
                        if (mounted) {
                          _showSnack(
                            'Could not confirm membership. Check your connection and try again.',
                          );
                        }
                        return;
                      }
                      if (mounted) {
                        _showSnack('Added ${widget.contactName} to $gName');
                        widget.onGroupClick?.call(gId);
                      }
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _saveBlockedContacts() {
    final list = List<String>.from(
      StorageService.userPrefsBox.get('blocked_contacts') ?? const [],
    );
    if (_isBlocked) {
      if (!list.contains(_peerKey)) list.add(_peerKey);
    } else {
      list.remove(_peerKey);
      list.remove(widget.contactName);
    }
    StorageService.userPrefsBox.put('blocked_contacts', list);
    SettingsSyncService.pushBlockedIds(list);
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _confirmClearChat() async {
    final ok = await confirmChatAction(
      context,
      title: 'Clear Chat',
      message: 'Clear all local messages with ${widget.contactName}?',
      action: 'Clear',
      destructive: true,
    );
    if (!mounted || ok != true || widget.peerId == null) return;
    try {
      await StorageService.historyRepository.clearThread(
        StorageService.historyOwner,
        'direct',
        widget.peerId!,
      );
      if (!mounted) return;
      _showSnack('Chat cleared');
    } catch (_) {
      if (mounted) _showSnack('Could not clear chat. Try again.');
    }
  }

  Future<void> _confirmBlock() async {
    final title = _isBlocked
        ? 'Unblock ${widget.contactName}'
        : 'Block ${widget.contactName}';
    final content = _isBlocked
        ? '${widget.contactName} will be able to message you again.'
        : 'Blocked contacts can no longer message you.';
    final ok = await confirmChatAction(
      context,
      title: title,
      message: content,
      action: _isBlocked ? 'Unblock' : 'Block',
      destructive: !_isBlocked,
    );
    if (ok == true && mounted) {
      setState(() => _isBlocked = !_isBlocked);
      _saveBlockedContacts();
      _showSnack(
        _isBlocked
            ? '${widget.contactName} blocked'
            : '${widget.contactName} unblocked',
      );
    }
  }

  Future<void> _openPhoto(BuildContext source) async {
    final url = _avatarUrl.trim();
    final ImageProvider? image =
        url.startsWith('https://') || url.startsWith('http://')
        ? CachedNetworkImageProvider(url)
        : await getAvatarProvider(url);
    if (image == null ||
        !source.mounted ||
        !mounted ||
        _owner != StorageService.historyOwner ||
        _avatarUrl.trim() != url ||
        ModalRoute.of(source)?.isCurrent != true) {
      return;
    }
    await Navigator.of(source).push(
      photoRoute(source, (viewer) {
        return Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              ZoomablePhoto(
                child: Image(
                  image: image,
                  fit: BoxFit.contain,
                  semanticLabel: 'Profile photo',
                  errorBuilder: (_, _, _) => const Center(
                    child: Text(
                      'Photo unavailable',
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: IconButton(
                    tooltip: 'Close photo',
                    icon: const Icon(
                      CupertinoIcons.xmark_circle_fill,
                      color: Colors.white,
                      size: 30,
                    ),
                    onPressed: () => Navigator.pop(viewer),
                  ),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final handle = _username.isEmpty
        ? ''
        : '@${_username.replaceFirst(RegExp(r"^@"), "")}';
    final header = InfoHeader(
      chatId: widget.peerId,
      name: _displayName,
      onAvatarTap:
          _avatarUrl.trim().isEmpty || isGeneratedAvatar(_avatarUrl.trim())
          ? null
          : _openPhoto,
      avatar: UserAvatar(
        imageUrl: _avatarUrl,
        name: _displayName,
        identity: _peerKey,
        size: InfoHeader.profileDiameter(context),
      ),
      subtitle: handle,
      onSubtitleTap: handle.isEmpty
          ? null
          : () async {
              await Clipboard.setData(ClipboardData(text: handle));
              if (mounted) _showSnack('Username copied');
            },
    );
    return InfoScaffold(
      chatId: _peerKey,
      onBack: widget.onBack,
      body: CustomScrollView(
        key: const PageStorageKey('contact-info'),
        physics: InfoHeader.physics,
        slivers: [
          header,
          SliverToBoxAdapter(child: _info()),
        ],
      ),
    );
  }

  Widget _info() {
    final tiles = InfoTiles(context, rounded: true);
    final identified = _owner.isNotEmpty && widget.peerId?.isNotEmpty == true;
    final enabled = identified && !_isBlocked && !_savingAlerts;
    final prefs = StorageService.userPrefsBox;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SharedMediaTile(key: ValueKey(widget.peerId), id: widget.peerId),
          const SizedBox(height: 8),
          tiles.section([
            tiles.row(
              CupertinoIcons.chat_bubble,
              'Message notifications',
              toggle: _pendingMessages ?? !_muted,
              onChanged: enabled ? _setAlert : null,
            ),
          ]),
          tiles.heading('Chat preferences'),
          tiles.section([
            tiles.row(
              LucideIcons.image,
              'Background',
              onTap: () => ChatBackground.choose(context, _peerKey),
            ),
            tiles.row(
              CupertinoIcons.pencil,
              'Nickname',
              value: _nickname,
              onTap: identified ? _editNickname : null,
            ),
          ]),
          tiles.heading('Groups'),
          ValueListenableBuilder(
            valueListenable: prefs.listenable(keys: ['local_groups']),
            builder: (context, box, _) {
              final groups = (box.get('local_groups') as List? ?? const [])
                  .whereType<Map>()
                  .where(_inGroup)
                  .toList();
              Widget action(IconData icon, String label, VoidCallback? onTap) {
                return Expanded(
                  child: InkWell(
                    onTap: onTap,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 56),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            icon,
                            size: 20,
                            color: onTap == null
                                ? context.colors.textSecondary
                                : context.colors.textPrimary,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: onTap == null
                                    ? context.colors.textSecondary
                                    : context.colors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }

              final expanded = _groupsExpanded && groups.isNotEmpty;
              return tiles.section([
                Row(
                  children: [
                    action(
                      LucideIcons.users,
                      'Create',
                      identified && !_isBlocked
                          ? _openCreateGroupWithContact
                          : null,
                    ),
                    SizedBox(
                      height: 26,
                      child: VerticalDivider(
                        width: 1,
                        color: context.colors.divider,
                      ),
                    ),
                    action(LucideIcons.userPlus, 'Add', _openAddToGroupSheet),
                  ],
                ),
                AnimatedSize(
                  alignment: Alignment.topCenter,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: Column(
                    children: [
                      tiles.row(
                        CupertinoIcons.person_2,
                        'Common Groups',
                        value: groups.length.toString(),
                        expanded: expanded,
                        onTap: groups.isEmpty
                            ? null
                            : () => setState(() => _groupsExpanded = !expanded),
                      ),
                      if (expanded)
                        for (final group in groups) ...[
                          Divider(
                            height: 1,
                            indent: 54,
                            color: context.colors.divider,
                          ),
                          tiles.row(
                            LucideIcons.users,
                            group['name']?.toString() ?? 'Group',
                            avatar: UserAvatar(
                              imageUrl: group['avatarUrl']?.toString() ?? '',
                              identity: group['id']?.toString(),
                              name: group['name']?.toString(),
                              size: 24,
                            ),
                            onTap: () => _openGroup(group),
                          ),
                        ],
                    ],
                  ),
                ),
              ]);
            },
          ),
          const SizedBox(height: 16),
          tiles.section([
            tiles.row(
              LucideIcons.trash2,
              'Clear Chat',
              destructive: true,
              onTap: _confirmClearChat,
            ),
            tiles.row(
              LucideIcons.ban,
              _isBlocked ? 'Unblock Contact' : 'Block Contact',
              destructive: true,
              onTap: _confirmBlock,
            ),
          ]),
        ],
      ),
    );
  }
}
