import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../components/chat/chat_header.dart';
import '../../../../components/chat/chat_skeleton.dart';
import '../../../../components/chat/search_match.dart';
import '../../../../components/user_avatar.dart';
import '../../../../core/theme/app_colors.dart' show BuildContextColors;
import '../../../../core/theme/app_palette.dart';
import '../../../../screens/group_chat_screen.dart';
import '../../../../services/storage/storage_service.dart';
import '../../../../shared/widgets/empty_state_text.dart';
import '../../../contacts/domain/contact_model.dart';
import '../providers/groups_provider.dart';
import '../providers/people_picker.dart';

/// Full-screen "New message" screen matching the base app theme,
/// with username/name search, dedicated "Create group chat" screen, and contacts.
class NewChatPickerSheet extends StatefulWidget {
  const NewChatPickerSheet({super.key});

  static Future<void> show(BuildContext context) {
    return Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const NewChatPickerSheet()));
  }

  @override
  State<NewChatPickerSheet> createState() => _NewChatPickerSheetState();
}

class _NewChatPickerSheetState extends State<NewChatPickerSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = peopleQuery(_searchCtrl.text);
    return Scaffold(
      backgroundColor: context.colors.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: context.colors.scaffoldBackground,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back, color: AppPalette.primaryDark),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'New message',
          style: TextStyle(
            color: context.colors.textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // "To:" inline search bar (searches username/name in user data)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: context.colors.inputBackground,
                borderRadius: BorderRadius.circular(32),
              ),
              child: Row(
                children: [
                  Text(
                    'To:',
                    style: TextStyle(
                      color: context.colors.textSecondary,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      style: TextStyle(
                        color: context.colors.textPrimary,
                        fontSize: 15.5,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Search by username or name',
                        hintStyle: TextStyle(
                          color: context.colors.textTertiary,
                          fontSize: 15.5,
                        ),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 6),
                      ),
                    ),
                  ),
                  if (_searchCtrl.text.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        _searchCtrl.clear();
                        setState(() {});
                      },
                      child: Icon(
                        CupertinoIcons.clear_circled_solid,
                        color: context.colors.textSecondary,
                        size: 18,
                      ),
                    ),
                ],
              ),
            ),
          ),

          // "Create group chat" row -> opens dedicated CreateGroupChatScreen
          InkWell(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const CreateGroupChatScreen()),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: context.colors.surface,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.group_add_outlined,
                      color: context.colors.textPrimary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      'Create group chat',
                      style: TextStyle(
                        color: context.colors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Icon(
                    CupertinoIcons.chevron_right,
                    color: context.colors.textSecondary,
                    size: 18,
                  ),
                ],
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: Row(
              children: [
                Text(
                  query.isEmpty ? 'Suggested' : 'Results',
                  style: TextStyle(
                    color: context.colors.textSecondary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _PeopleResults(
              query: query,
              onPick: (user) {
                final router = GoRouter.of(context);
                Navigator.of(context).pop();
                router.push('/chat-room', extra: user);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class CreateGroupChatScreen extends StatefulWidget {
  const CreateGroupChatScreen({super.key, this.initialContact});
  final SaysoContact? initialContact;

  @override
  State<CreateGroupChatScreen> createState() => _CreateGroupChatScreenState();
}

class _CreateGroupChatScreenState extends State<CreateGroupChatScreen> {
  final _nameCtrl = TextEditingController();
  final _filterCtrl = TextEditingController();
  final _selected = <String, SaysoContact>{};
  final _keys = GroupKeyPreparation(StorageService.historyOwner);
  bool _isCreating = false;
  String? _groupId;
  bool _hasName = false;
  bool get _canCreate =>
      !_isCreating && _groupId == null && _selected.isNotEmpty && _hasName;

  @override
  void initState() {
    super.initState();
    final peer = widget.initialContact;
    if (peer != null && peer.id.isNotEmpty && peer.id != _keys.owner) {
      _selected[peer.id] = peer;
      _keys.prepare(peer);
    }
  }

  @override
  void dispose() {
    _keys.dispose();
    _nameCtrl.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  Future<void> _createGroup() async {
    if (!_canCreate || !_keys.current) return;
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    FocusScope.of(context).unfocus();
    setState(() => _isCreating = true);
    try {
      final created = await GroupsService.createServerGroup(
        name: _nameCtrl.text.trim(),
        chosen: _selected.values.toList(),
        preparation: _keys,
      );
      if (!mounted ||
          !_keys.current ||
          ModalRoute.of(context)?.isActive != true) {
        return;
      }
      final id = created['id'] as String;
      _keys.dispose();
      setState(() {
        _groupId = id;
        _isCreating = false;
      });
    } catch (_) {
      if (!mounted || !_keys.current) return;
      setState(() => _isCreating = false);
      if (ModalRoute.isCurrentOf(context) != true) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not confirm group creation. Check your chats before retrying.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keep the draft on this route. Only a confirmed group can start
    // history sync, open group settings or send messages.
    final id = _groupId;
    if (id != null) {
      return GroupChatScreen(
        groupId: id,
        groupName: _nameCtrl.text.trim(),
        membersText: _selected.values.map(contactTitle).join(', '),
        onBack: () => Navigator.of(context).pop(),
      );
    }
    if (_isCreating) {
      return Scaffold(
        backgroundColor: context.colors.scaffoldBackground,
        body: Column(
          children: [
            ChatHeader(
              chatId: null,
              isGroup: true,
              name: _nameCtrl.text.trim(),
              avatarUrl: '',
              presence: _selected.values.map(contactTitle).join(', '),
              online: false,
              onBack: () => Navigator.of(context).pop(),
              onProfile: null,
            ),
            Expanded(
              child: Center(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    'Creating group…',
                    style: TextStyle(
                      color: context.colors.textSecondary,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    final query = peopleQuery(_filterCtrl.text);
    return Scaffold(
      backgroundColor: context.colors.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: context.colors.scaffoldBackground,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back, color: AppPalette.primaryDark),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'New group chat',
          style: TextStyle(
            color: context.colors.textPrimary,
            fontSize: 19,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          TextButton(
            onPressed: _canCreate ? _createGroup : null,
            child: Text(
              'Create',
              style: TextStyle(
                color: !_canCreate
                    ? context.colors.textTertiary
                    : AppPalette.primaryDark,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _nameCtrl,
              onChanged: (value) {
                final hasName = value.trim().isNotEmpty;
                if (hasName != _hasName) setState(() => _hasName = hasName);
              },
              style: TextStyle(color: context.colors.textPrimary),
              decoration: InputDecoration(
                hintText: 'Group name (required)',
                hintStyle: TextStyle(color: context.colors.textSecondary),
                filled: true,
                fillColor: context.colors.inputBackground,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 14,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(32),
                  borderSide: BorderSide.none,
                ),
                isDense: true,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
              controller: _filterCtrl,
              onChanged: (_) => setState(() {}),
              style: TextStyle(color: context.colors.textPrimary),
              decoration: InputDecoration(
                hintText: 'Search by username or name',
                suffixIcon: _filterCtrl.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () => setState(_filterCtrl.clear),
                        icon: const Icon(
                          CupertinoIcons.clear_circled_solid,
                          size: 18,
                        ),
                      ),
                hintStyle: TextStyle(color: context.colors.textSecondary),
                prefixIcon: Icon(
                  CupertinoIcons.search,
                  color: context.colors.textSecondary,
                  size: 18,
                ),
                filled: true,
                fillColor: context.colors.inputBackground,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 14,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(32),
                  borderSide: BorderSide.none,
                ),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: _PeopleResults(
              query: query,
              selected: _selected,
              onPick: (person) => setState(() {
                if (_selected.remove(person.id) == null) {
                  _selected[person.id] = person;
                  _keys.prepare(person);
                }
              }),
            ),
          ),
        ],
      ),
    );
  }
}

class _PeopleResults extends ConsumerWidget {
  const _PeopleResults({
    required this.query,
    required this.onPick,
    this.selected,
  });
  final String query;
  final ValueChanged<SaysoContact> onPick;
  final Map<String, SaysoContact>? selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final search = query.length < 2
        ? null
        : ref.watch(peopleSearchProvider(query));
    final users = matchingPeople(
      local: ref.watch(pickerContactsProvider),
      query: query,
      remote: search?.asData?.value ?? const [],
      blocked: Set<String>.from(
        StorageService.userPrefsBox.get('blocked_contacts') ?? const [],
      ),
      owner: StorageService.historyOwner,
      selected: selected?.values ?? const [],
    );
    final failed = search?.hasError ?? false;
    return Column(
      children: [
        if (search?.isLoading == true && users.isNotEmpty)
          const LinearProgressIndicator(minHeight: 2),
        if (failed)
          TextButton(
            onPressed: () => ref.invalidate(peopleSearchProvider(query)),
            child: const Text('Search unavailable. Tap to retry.'),
          ),
        Expanded(
          child: users.isEmpty && search?.isLoading == true
              ? const ChatSkeleton.people()
              : users.isEmpty && !failed
              ? EmptyStateText(
                  query.isEmpty
                      ? 'No contacts yet. Search by username above.'
                      : query.length < 2
                      ? 'Type at least two characters to search.'
                      : 'No matching users found.',
                )
              : ListView.builder(
                  itemCount: users.length,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemBuilder: (context, index) {
                    final user = users[index];
                    final handle = contactHandle(user);
                    final title = contactTitle(user);
                    final checked = selected?.containsKey(user.id) == true;
                    final row = ListTile(
                      leading: UserAvatar(
                        imageUrl: user.avatarUrl,
                        name: title,
                        identity: user.id,
                        size: 46,
                      ),
                      title: searchResultText(
                        title,
                        style: TextStyle(
                          color: context.colors.textPrimary,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: handle == null
                          ? null
                          : searchResultText(
                              handle,
                              style: TextStyle(
                                color: context.colors.textSecondary,
                                fontSize: 13.5,
                              ),
                            ),
                      trailing: selected == null
                          ? null
                          : Icon(
                              checked
                                  ? CupertinoIcons.check_mark_circled_solid
                                  : CupertinoIcons.circle,
                              semanticLabel: checked
                                  ? 'Selected'
                                  : 'Not selected',
                              color: checked
                                  ? AppPalette.primaryDark
                                  : context.colors.textSecondary,
                            ),
                      onTap: () => onPick(user),
                    );
                    return SearchResultEntry(
                      key: ValueKey(user.id),
                      child: row,
                    );
                  },
                ),
        ),
      ],
    );
  }
}
