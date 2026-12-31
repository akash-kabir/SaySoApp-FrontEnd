import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../components/chat/chat_background.dart';
import '../components/chat/chat_skeleton.dart';
import '../components/chat/search_match.dart';
import '../components/info_header.dart';
import '../components/info_tiles.dart';
import '../components/search_bar_field.dart';
import '../components/user_avatar.dart';
import '../core/theme/app_colors.dart' show BuildContextColors;
import '../core/theme/app_palette.dart';
import '../features/chat/presentation/providers/groups_provider.dart';
import '../services/api/api_service.dart';
import '../services/api/websocket_service.dart';
import '../services/storage/storage_service.dart';
import '../shared/widgets/chat_prompts.dart';
import '../shared/widgets/empty_state_text.dart';
import 'shared_media_tile.dart';

const Color _accentBlue = AppPalette.primaryDark;
const Color _errorRed = Color(0xFFFF453A);

class GroupInfoScreen extends StatefulWidget {
  final String groupId;
  final String initialName;
  final String initialAvatarUrl;
  final Future<http.Response> Function(String) get;
  final Future<http.Response> Function(String, {Map<String, dynamic>? body})
  put;

  const GroupInfoScreen({
    super.key,
    required this.groupId,
    this.initialName = 'Group Info',
    this.initialAvatarUrl = '',
    this.get = ApiService.get,
    this.put = ApiService.put,
  });

  @override
  State<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends State<GroupInfoScreen> {
  final ScrollController _scrollController = ScrollController();

  final _roster = ValueNotifier<_GroupInfoData?>(null);
  _GroupInfoData? get _groupInfo => _roster.value;
  String? _currentUserId;
  String? _errorMessage;
  int _requestVersion = 0;
  Future<void>? _refresh;
  bool? _pendingAdd;

  @override
  void initState() {
    super.initState();
    _roster.value = _GroupInfoData.cached(widget.groupId);
    WebSocketService.addListener(_onGroupUpdate);
    _loadCurrentUserId();
    _loadGroupInfo();
  }

  @override
  void didUpdateWidget(covariant GroupInfoScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.groupId != widget.groupId) {
      _roster.value = _GroupInfoData.cached(widget.groupId);
      _errorMessage = null;
      _loadGroupInfo();
    }
  }

  @override
  void dispose() {
    WebSocketService.removeListener(_onGroupUpdate);
    _roster.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onGroupUpdate(Map<String, dynamic> event) {
    if (!_changing &&
        event['type'] == 'group_updated' &&
        event['group_id'] == widget.groupId) {
      _loadGroupInfo();
    }
  }

  Future<void> _loadCurrentUserId() async {
    try {
      final cached = StorageService.getCachedToken('user_id');
      final id = (cached != null && cached.isNotEmpty)
          ? cached
          : await StorageService.getToken('user_id');
      if (!mounted) return;
      if (id != null && id.isNotEmpty) {
        setState(() => _currentUserId = id);
      }
    } catch (_) {
      // Optional visual indicator only; safe to ignore if storage is unavailable.
    }
  }

  Future<void> _loadGroupInfo() => _refresh = _fetchGroupInfo();

  Future<void> _fetchGroupInfo() async {
    final requestId = ++_requestVersion;
    final trimmedId = widget.groupId.trim();

    if (trimmedId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Invalid group ID.';
      });
      return;
    }

    if (_errorMessage != null) setState(() => _errorMessage = null);

    try {
      final encodedId = Uri.encodeComponent(trimmedId);
      final response = await widget.get('/groups/$encodedId');
      if (!mounted || requestId != _requestVersion) return;

      if (response.statusCode != 200) {
        setState(() {
          if (const [401, 403, 404].contains(response.statusCode)) {
            _roster.value = null;
          }
          _errorMessage = _extractErrorMessage(
            response.statusCode,
            response.body,
          );
        });
        return;
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        throw const FormatException('Invalid group payload.');
      }

      final rawGroup = decoded['group'];
      if (rawGroup is! Map) {
        throw const FormatException('Missing group object in response.');
      }

      final parsed = _GroupInfoData.fromJson(
        Map<String, dynamic>.from(rawGroup),
        fallbackId: trimmedId,
      );

      setState(() {
        _roster.value = parsed;
        _errorMessage = null;
      });
    } on TimeoutException {
      if (!mounted || requestId != _requestVersion) return;
      setState(() {
        _errorMessage =
            'Request timed out. Check your connection and try again.';
      });
    } on FormatException {
      if (!mounted || requestId != _requestVersion) return;
      setState(() {
        _errorMessage = 'Could not read group details from server response.';
      });
    } catch (_) {
      if (!mounted || requestId != _requestVersion) return;
      setState(() {
        _errorMessage =
            'Could not load group info. Check your connection and try again.';
      });
    }
  }

  String _extractErrorMessage(int statusCode, String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        for (final key in const ['error', 'message', 'detail']) {
          final value = decoded[key]?.toString().trim();
          if (value != null && value.isNotEmpty) {
            return value;
          }
        }
      }
    } catch (_) {}

    switch (statusCode) {
      case 401:
        return 'Session expired. Please sign in again.';
      case 403:
        return 'You do not have permission to view this group.';
      case 404:
        return 'This group could not be found.';
      default:
        return 'Failed to load group info (HTTP $statusCode).';
    }
  }

  @override
  Widget build(BuildContext context) {
    return InfoScaffold(
      chatId: widget.groupId,
      onBack: () => Navigator.of(context).maybePop(),
      loadingTitle: _groupInfo == null && _errorMessage != null
          ? 'Group Info'
          : null,
      body: _buildBody(),
    );
  }

  bool _changing = false;

  // Paint cached actions immediately. A tap during refresh waits for that same
  // request, then uses the verified roster and key version for the action.
  Future<void> _openAction(
    _GroupInfoData displayed, {
    required bool add,
  }) async {
    if (_changing || _pendingAdd != null) return;
    if (displayed.cachedActions) {
      setState(() => _pendingAdd = add);
      try {
        await _refresh;
      } finally {
        if (mounted) setState(() => _pendingAdd = null);
      }
    }
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        _currentUserId != StorageService.historyOwner ||
        _changing) {
      return;
    }
    final group = _groupInfo;
    if (group == null || group.id != displayed.id || !group.supported) return;
    final me = group.members.where((m) => m.id == _currentUserId).firstOrNull;
    if (me == null) return;
    if (add) {
      if (me.isAdmin) await _addPeople(group);
    } else {
      await _change(group, me);
    }
  }

  Future<void> _change(
    _GroupInfoData group,
    _GroupMember member, {
    _MemberAction? command,
  }) async {
    if (_changing || !identical(_groupInfo, group)) return;
    final leaving = member.id == _currentUserId;
    final role = command == _MemberAction.role;
    final action = leaving
        ? 'Leave Group'
        : role
        ? member.roleAction
        : 'Remove member';
    _GroupMember? successor;
    if (leaving && member.isCreator && group.members.length > 1) {
      final others = group.members.where((m) => m.id != member.id).toList();
      successor = others.length == 1
          ? others.single
          : await _pick('Choose the next admin', others);
      if (!mounted || successor == null || !identical(_groupInfo, group)) {
        return;
      }
    }
    final leaveText = successor != null
        ? '${successor.displayName} will become admin. You’ll stop receiving group messages.'
        : group.members.length == 1
        ? 'You’re the last person. Leaving will close this group.'
        : 'You’ll stop receiving messages from this group.';
    final confirmed = await confirmChatAction(
      context,
      title: action,
      action: action,
      destructive: leaving || !role || member.isAdmin,
      barrierDismissible: true,
      message: leaving
          ? leaveText
          : role
          ? member.isAdmin
                ? '${member.displayName} will stay in the group as a member.'
                : '${member.displayName} will be able to add and remove people and change roles.'
          : 'Remove ${member.displayName}? They’ll keep messages they already received.',
    );
    if (!mounted ||
        confirmed != true ||
        _changing ||
        !identical(_groupInfo, group) ||
        _currentUserId != StorageService.historyOwner ||
        group.id != widget.groupId) {
      return;
    }
    setState(() => _changing = true);
    var ok = false;
    try {
      if (role) {
        final response = await widget.put(
          '/groups/${Uri.encodeComponent(group.id)}/members/${Uri.encodeComponent(member.id)}/role',
          body: {
            'role': member.isAdmin ? 'member' : 'admin',
            'expected_version': group.version,
          },
        );
        ok = response.statusCode == 200;
      } else {
        ok = await GroupsService.changeMembers(
          group.id,
          remove: member.id,
          nextAdmin: successor?.id,
          expected: group.version,
        );
      }
    } catch (_) {
      // Re-read authoritative membership after an ambiguous network result.
    }
    if (!mounted) return;
    setState(() => _changing = false);
    if (ok && leaving) {
      Navigator.of(context).pop(true);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? role
                    ? 'Role updated.'
                    : 'Member removed.'
              : 'Could not confirm the change. Check membership and try again.',
        ),
      ),
    );
    await _loadGroupInfo();
  }

  Widget _buildBody() {
    final group = _groupInfo;
    if (group == null && _errorMessage != null) {
      return _ErrorState(message: _errorMessage!, onRetry: _loadGroupInfo);
    }

    final creator = group?.creator;
    final header = InfoHeader(
      chatId: widget.groupId,
      name: group?.name ?? widget.initialName,
      avatar: UserAvatar(
        identity: widget.groupId,
        name: group?.name ?? widget.initialName,
        size: InfoHeader.profileDiameter(context),
        imageUrl: group?.avatarUrl ?? widget.initialAvatarUrl,
      ),
      subtitle: creator == null ? '' : 'Admin · ${creator.displayName}',
    );
    return CustomScrollView(
      controller: _scrollController,
      physics: InfoHeader.physics,
      slivers: [
        header,
        if (group != null)
          _details(group)
        else
          const SliverToBoxAdapter(child: ChatSkeleton.details()),
      ],
    );
  }

  Widget _details(_GroupInfoData group) {
    final self = group.members.where((m) => m.id == _currentUserId).firstOrNull;
    final active =
        self != null && _currentUserId == StorageService.historyOwner;
    final admin = active && self.isAdmin;
    final tiles = InfoTiles(context, rounded: true);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 26),
      sliver: SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_changing) const LinearProgressIndicator(),
            if (_errorMessage != null)
              _InlineRetryBanner(
                message: _errorMessage!,
                onRetry: _loadGroupInfo,
              ),
            tiles.section([
              _PeopleTile(members: group.members, onTap: _openPeople),
            ]),
            if (active) ...[
              const SizedBox(height: 8),
              SharedMediaTile(
                key: ValueKey(group.id),
                id: group.id,
                group: true,
              ),
              const SizedBox(height: 8),
              tiles.section([
                tiles.row(
                  CupertinoIcons.chat_bubble,
                  'Message notifications',
                  toggle: _savingMessage ?? !_muted(group.id),
                  onChanged: _savingMessage == null
                      ? (v) => _setMessages(group.id, v)
                      : null,
                ),
              ]),
              tiles.heading('Chat preferences'),
              tiles.section([
                tiles.row(
                  LucideIcons.image,
                  'Background',
                  onTap: () => ChatBackground.choose(context, group.id),
                ),
              ]),
              if (group.supported ||
                  (group.cachedActions && _errorMessage == null)) ...[
                tiles.heading('Groups'),
                tiles.section([
                  if (admin)
                    tiles.row(
                      LucideIcons.userPlus,
                      'Add People',
                      trailing: _pendingAdd == true
                          ? const CupertinoActivityIndicator()
                          : null,
                      onTap: _changing
                          ? null
                          : () => _openAction(group, add: true),
                    ),
                  tiles.row(
                    LucideIcons.logOut,
                    'Leave Group',
                    destructive: true,
                    trailing: _pendingAdd == false
                        ? const CupertinoActivityIndicator()
                        : null,
                    onTap: _changing
                        ? null
                        : () => _openAction(group, add: false),
                  ),
                ]),
              ],
            ],
          ],
        ),
      ),
    );
  }

  bool? _savingMessage;
  Map get _privacy =>
      StorageService.userPrefsBox.get('privacy_settings') as Map? ?? const {};
  bool _muted(String group) => _privacy['mute:$group'] == true;

  Future<void> _setMessages(String id, bool enabled) async {
    if (_savingMessage != null ||
        _currentUserId != StorageService.historyOwner) {
      return;
    }
    setState(() => _savingMessage = enabled);
    final key = 'mute:$id';
    try {
      final response = await ApiService.put(
        '/users/settings',
        body: {
          'privacy': {key: !enabled},
        },
      );
      if (response.statusCode != 200) throw StateError('Settings unavailable');
      if (_currentUserId == StorageService.historyOwner) {
        await StorageService.userPrefsBox.put('privacy_settings', {
          ..._privacy,
          key: !enabled,
        });
      }
    } catch (_) {
      if (mounted) _notice('Could not save notifications. Try again.');
    } finally {
      if (mounted) setState(() => _savingMessage = null);
    }
  }

  void _notice(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _openPeople() {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(
        title: 'People',
        builder: (page) => Scaffold(
          backgroundColor: page.colors.scaffoldBackground,
          appBar: AppBar(
            backgroundColor: page.colors.scaffoldBackground,
            surfaceTintColor: Colors.transparent,
            centerTitle: true,
            leading: IconButton(
              tooltip: 'Back',
              icon: const Icon(
                CupertinoIcons.back,
                color: _accentBlue,
                size: 26,
              ),
              onPressed: () => Navigator.pop(page),
            ),
            title: Text(
              'People',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: page.colors.textPrimary,
              ),
            ),
          ),
          body: SafeArea(
            top: false,
            child: ValueListenableBuilder<_GroupInfoData?>(
              valueListenable: _roster,
              builder: (_, group, _) {
                if (group == null) {
                  return _ErrorState(
                    message: _errorMessage ?? 'Group unavailable.',
                    onRetry: _loadGroupInfo,
                  );
                }
                final admin =
                    group.supported &&
                    _currentUserId == StorageService.historyOwner &&
                    group.members.any(
                      (m) => m.id == _currentUserId && m.isAdmin,
                    );
                return _PeopleList(
                  members: group.members,
                  viewer: _currentUserId,
                  onAction: admin
                      ? (member, action) =>
                            _change(group, member, command: action)
                      : null,
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<_GroupMember?> _pick(String title, List<_GroupMember> people) {
    return showInfoSheet<_GroupMember>(
      context: context,
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(
          top: 12,
          bottom: MediaQuery.viewInsetsOf(sheet).bottom,
        ),
        child: FractionallySizedBox(
          heightFactor: .85,
          child: SafeArea(
            top: false,
            child: _PeopleList(members: people, pickerTitle: title),
          ),
        ),
      ),
    );
  }

  Future<void> _addPeople(_GroupInfoData group) async {
    if (_changing) return;
    final excluded = {
      for (final member in group.members) member.id,
      ...List<String>.from(
        StorageService.userPrefsBox.get('blocked_contacts') ?? const [],
      ),
    };
    final available = <String, _GroupMember>{};
    for (final raw in StorageService.contactsBox.values.whereType<Map>()) {
      final id = raw['id']?.toString() ?? '';
      if (id.isEmpty ||
          excluded.contains(id) ||
          excluded.contains(raw['name'])) {
        continue;
      }
      available[id] = _GroupMember(
        id: id,
        name:
            StorageService.nickname(id) ??
            raw['name']?.toString() ??
            raw['username']?.toString() ??
            '',
        avatarUrl: raw['avatar_url']?.toString() ?? '',
        role: '',
        isCreator: false,
      );
    }
    final people = available.values.toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final selected = await _pick('Add People', people);
    if (!mounted ||
        selected == null ||
        !identical(_groupInfo, group) ||
        _changing) {
      return;
    }
    final ok = await confirmChatAction(
      context,
      title: 'Add ${selected.displayName} to ${group.name}?',
      action: 'Add',
    );
    if (!mounted ||
        ok != true ||
        !identical(_groupInfo, group) ||
        _currentUserId != StorageService.historyOwner) {
      return;
    }
    setState(() => _changing = true);
    var added = false;
    try {
      added = await GroupsService.changeMembers(
        group.id,
        add: selected.id,
        expected: group.version,
      );
    } catch (_) {
      // Refresh below to reconcile an interrupted response.
    }
    if (!mounted) return;
    setState(() => _changing = false);
    _notice(
      added
          ? 'Added ${selected.displayName}.'
          : 'Could not confirm the invite. Check the member list.',
    );
    await _loadGroupInfo();
  }
}

class _PeopleTile extends StatelessWidget {
  const _PeopleTile({required this.members, required this.onTap});
  final List<_GroupMember> members;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final visible = members.take(3).toList();
    final colors = context.colors;
    final count = members.length;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            if (visible.isNotEmpty) ...[
              SizedBox(
                width: 36 + 13.0 * (visible.length - 1),
                height: 36,
                child: ExcludeSemantics(
                  child: Stack(
                    children: [
                      for (var i = visible.length - 1; i >= 0; i--)
                        PositionedDirectional(
                          start: 13.0 * i,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: colors.surface,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(1.5),
                              child: UserAvatar(
                                identity: visible[i].id,
                                imageUrl: visible[i].avatarUrl,
                                name: visible[i].displayName,
                                size: 33,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    count == 1 ? '1 Person' : '$count People',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                  if (visible.isNotEmpty)
                    Text(
                      visible.map((m) => m.displayName).join(', '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              CupertinoIcons.chevron_right_circle,
              size: 19,
              color: colors.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

enum _MemberAction { role, remove }

class _PeopleList extends StatefulWidget {
  const _PeopleList({
    required this.members,
    this.pickerTitle,
    this.viewer,
    this.onAction,
  });
  final String? pickerTitle;
  final List<_GroupMember> members;
  final String? viewer;
  final Future<void> Function(_GroupMember, _MemberAction)? onAction;
  bool get roster => pickerTitle == null;

  @override
  State<_PeopleList> createState() => _PeopleListState();
}

class _PeopleListState extends State<_PeopleList> {
  bool _busy = false;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final people = widget.members
        .where(
          (m) =>
              m.displayName.toLowerCase().contains(query) ||
              (widget.roster &&
                  (m.roleLabel.toLowerCase().contains(query) ||
                      (m.isCreator && 'creator'.contains(query)))),
        )
        .toList();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          if (!widget.roster)
            Text(
              widget.pickerTitle!,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: context.colors.textPrimary,
              ),
            ),
          const SizedBox(height: 12),
          SearchBarField(
            controller: _search,
            hintText: widget.roster
                ? 'Search members or roles'
                : 'Search people',
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: people.isEmpty
                ? EmptyStateText(
                    widget.members.isEmpty && !widget.roster
                        ? 'No other contacts to add.'
                        : 'No matching people.',
                  )
                : ListView.builder(
                    itemCount: people.length,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemBuilder: (ctx, index) {
                      final member = people[index];
                      if (!widget.roster) {
                        final tile = ListTile(
                          leading: UserAvatar(
                            identity: member.id,
                            imageUrl: member.avatarUrl,
                            name: member.displayName,
                            size: 36,
                          ),
                          title: searchResultText(
                            member.displayName,
                            style: TextStyle(color: ctx.colors.textPrimary),
                          ),
                          onTap: () => Navigator.pop(ctx, member),
                        );
                        return SearchResultEntry(
                          key: ValueKey(member.id),
                          child: tile,
                        );
                      }
                      final canManage =
                          widget.onAction != null &&
                          !member.isCreator &&
                          member.id != widget.viewer;
                      final row = _MemberRow(
                        member: member,
                        isCurrentUser: member.id == widget.viewer,
                        isFirst: index == 0,
                        isLast: index == people.length - 1,
                        trailing: canManage
                            ? PopupMenuButton<_MemberAction>(
                                enabled: !_busy,
                                tooltip: 'Manage ${member.displayName}',
                                icon: Icon(
                                  CupertinoIcons.ellipsis,
                                  color: _busy
                                      ? context.colors.textSecondary
                                      : _accentBlue,
                                ),
                                color: context.colors.surface,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                onSelected: (action) async {
                                  final manage = widget.onAction;
                                  if (_busy ||
                                      manage == null ||
                                      !widget.members.contains(member)) {
                                    return;
                                  }
                                  setState(() => _busy = true);
                                  try {
                                    await manage(member, action);
                                  } finally {
                                    if (mounted) setState(() => _busy = false);
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: _MemberAction.role,
                                    child: Text(member.roleAction),
                                  ),
                                  const PopupMenuItem(
                                    value: _MemberAction.remove,
                                    child: Text(
                                      'Remove from Group',
                                      style: TextStyle(color: _errorRed),
                                    ),
                                  ),
                                ],
                              )
                            : null,
                      );
                      return SearchResultEntry(
                        key: ValueKey(member.id),
                        child: row,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _GroupInfoData {
  final String id;
  final String name;
  final String avatarUrl;
  final String createdBy;
  final bool supported;
  final bool cachedActions;
  final int version;
  final List<_GroupMember> members;

  const _GroupInfoData({
    required this.id,
    required this.name,
    required this.avatarUrl,
    required this.createdBy,
    required this.supported,
    required this.cachedActions,
    required this.version,
    required this.members,
  });

  _GroupMember? get creator {
    if (createdBy.isEmpty) return null;
    for (final member in members) {
      if (member.id == createdBy) return member;
    }
    return null;
  }

  // Use the group list for display only. Membership changes need a fresh
  // server response with the current permissions and key version.
  static _GroupInfoData? cached(String id) {
    final owner = StorageService.historyOwner;
    if (owner.isEmpty || id.isEmpty) return null;
    final groups = StorageService.userPrefsBox.get('local_groups');
    if (groups is! List) return null;
    for (final row in groups.whereType<Map>()) {
      if (row['id'] != id) continue;
      final ids = row['memberIds'];
      final meta = row['memberMeta'];
      if (ids is! List || !ids.contains(owner) || meta is! Map) return null;
      final members = <Map<String, dynamic>>[];
      for (final memberId in ids) {
        final member = meta[memberId];
        if (member is! Map) return null;
        members.add({
          'id': memberId,
          'name': member['name'],
          'avatar_url': member['avatar'],
          'role': member['role'],
        });
      }
      return _GroupInfoData.fromJson(
        {
          'name': row['name'],
          'avatar_url': row['avatarUrl'],
          'created_by': row['createdBy'],
          'members': members,
        },
        fallbackId: id,
        cachedActions: row['synced'] == true,
      );
    }
    return null;
  }

  factory _GroupInfoData.fromJson(
    Map<String, dynamic> json, {
    required String fallbackId,
    bool cachedActions = false,
  }) {
    final id = json['id']?.toString().trim();
    final rawName = json['name']?.toString().trim();
    final avatarUrl = json['avatar_url']?.toString().trim() ?? '';
    final createdBy = json['created_by']?.toString().trim() ?? '';

    final rawMembers = json['members'];
    final parsedMembers = <_GroupMember>[];
    if (rawMembers is List) {
      for (final item in rawMembers) {
        if (item is Map) {
          final map = Map<String, dynamic>.from(item);
          final memberId = map['id']?.toString().trim() ?? '';
          final memberName = map['name']?.toString().trim() ?? '';
          final memberAvatar = map['avatar_url']?.toString().trim() ?? '';
          final memberRole = map['role']?.toString().trim() ?? '';
          final isCreator = createdBy.isNotEmpty && memberId == createdBy;

          parsedMembers.add(
            _GroupMember(
              id: memberId,
              name: memberName,
              avatarUrl: memberAvatar,
              role: memberRole,
              isCreator: isCreator,
            ),
          );
        }
      }
    }

    parsedMembers.sort((a, b) {
      final rankA = a.sortRank;
      final rankB = b.sortRank;
      if (rankA != rankB) return rankA.compareTo(rankB);
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });

    return _GroupInfoData(
      id: (id != null && id.isNotEmpty) ? id : fallbackId,
      name: (rawName != null && rawName.isNotEmpty) ? rawName : 'Unnamed Group',
      avatarUrl: avatarUrl,
      createdBy: createdBy,
      supported: json['rotation_supported'] == true,
      cachedActions: cachedActions,
      version: json['key_version'] as int? ?? 1,
      members: parsedMembers,
    );
  }
}

class _GroupMember {
  final String id;
  final String name;
  final String avatarUrl;
  final String role;
  final bool isCreator;

  const _GroupMember({
    required this.id,
    required this.name,
    required this.avatarUrl,
    required this.role,
    required this.isCreator,
  });

  String get displayName => name.isNotEmpty ? name : 'Sayso User';

  String get roleAction => isAdmin ? 'Dismiss as Admin' : 'Make Admin';

  String get normalizedRole => role.trim().toLowerCase();

  bool get isAdmin =>
      normalizedRole == 'admin' ||
      normalizedRole == 'owner' ||
      normalizedRole == 'superadmin';

  int get sortRank {
    if (isCreator) return 0;
    if (isAdmin) return 1;
    if (normalizedRole.isNotEmpty && normalizedRole != 'member') return 2;
    return 3;
  }

  String get roleLabel {
    final trimmed = role.trim();
    if (trimmed.isEmpty) {
      return isCreator ? 'Creator' : 'Member';
    }
    return trimmed
        .split(RegExp(r'[\s_-]+'))
        .where((part) => part.isNotEmpty)
        .map(
          (part) => part.length == 1
              ? part.toUpperCase()
              : '${part[0].toUpperCase()}${part.substring(1).toLowerCase()}',
        )
        .join(' ');
  }
}

class _MemberRow extends StatelessWidget {
  final _GroupMember member;
  final bool isCurrentUser;
  final bool isFirst;
  final bool isLast;
  final Widget? trailing;

  const _MemberRow({
    this.trailing,
    required this.member,
    required this.isCurrentUser,
    required this.isFirst,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    final BorderRadius borderRadius = BorderRadius.vertical(
      top: isFirst ? const Radius.circular(20) : Radius.zero,
      bottom: isLast ? const Radius.circular(20) : Radius.zero,
    );

    return Container(
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: borderRadius,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                UserAvatar(
                  identity: member.id,
                  imageUrl: member.avatarUrl,
                  name: member.displayName,
                  size: 36,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, bounds) {
                      final label = Row(
                        children: [
                          Flexible(
                            child: searchResultText(
                              member.displayName,
                              style: TextStyle(
                                color: context.colors.textPrimary,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w500,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ),
                          if (isCurrentUser) ...[
                            const SizedBox(width: 6),
                            Text(
                              '(You)',
                              style: TextStyle(
                                color: context.colors.textSecondary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ],
                      );
                      final roles = Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        alignment: WrapAlignment.end,
                        children: [
                          _RolePill(
                            label: member.isCreator
                                ? 'Admin'
                                : member.roleLabel,
                            backgroundColor: member.isAdmin
                                ? const Color(0x260A84FF)
                                : context.colors.divider,
                            textColor: member.isAdmin
                                ? _accentBlue
                                : context.colors.textSecondary,
                          ),
                        ],
                      );
                      // Let badges wrap below the name when space is tight.
                      final scale =
                          MediaQuery.textScalerOf(context).scale(15) / 15;
                      if (bounds.maxWidth < 160 * scale) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [label, const SizedBox(height: 6), roles],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: label),
                          const SizedBox(width: 8),
                          roles,
                        ],
                      );
                    },
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
          if (!isLast)
            Container(
              margin: const EdgeInsets.only(left: 72),
              height: 0.6,
              color: context.colors.divider,
            ),
        ],
      ),
    );
  }
}

class _RolePill extends StatelessWidget {
  final String label;
  final Color backgroundColor;
  final Color textColor;

  const _RolePill({
    required this.label,
    required this.backgroundColor,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(10),
      ),
      child: searchResultText(
        label,
        style: TextStyle(
          color: textColor,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 56, 24, 32),
      child: Center(
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 360),
          padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
          decoration: BoxDecoration(
            color: context.colors.surface,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(
                  color: Color(0x22FF453A),
                  shape: BoxShape.circle,
                ),
                child: const Center(
                  child: Icon(LucideIcons.xCircle, color: _errorRed, size: 24),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Couldn\'t load group info',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: context.colors.textPrimary,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: context.colors.textSecondary,
                  fontSize: 13.5,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: CupertinoButton(
                  color: _accentBlue,
                  borderRadius: BorderRadius.circular(14),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  onPressed: onRetry,
                  child: const Text(
                    'Retry',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InlineRetryBanner extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _InlineRetryBanner({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _errorRed.withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      child: Row(
        children: [
          const Icon(LucideIcons.xCircle, color: _errorRed, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: context.colors.textSecondary,
                fontSize: 13,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            minimumSize: Size.zero,
            onPressed: onRetry,
            child: const Text(
              'Retry',
              style: TextStyle(
                color: _accentBlue,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
