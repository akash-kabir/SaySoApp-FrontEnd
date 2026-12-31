import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../components/user_avatar.dart';
import '../core/theme/app_colors.dart' show BuildContextColors;
import '../core/theme/app_palette.dart';
import '../features/chat/presentation/providers/chat_provider.dart' as domain;
import '../features/chat/presentation/providers/conversations_provider.dart';
import '../features/contacts/domain/contact_model.dart';
import '../features/contacts/presentation/providers/contacts_provider.dart';

class ForwardToScreen extends StatefulWidget {
  final List<SaysoContact> candidates;
  final int messageCount;

  const ForwardToScreen({
    super.key,
    required this.candidates,
    this.messageCount = 1,
  });

  static Future<void> forward(
    BuildContext context,
    WidgetRef ref,
    List<domain.ChatMessage> messages, {
    required String owner,
  }) async {
    if (messages.any((m) => m.isLocation || m.isPoll || m.isPollVote)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Old polls and locations can’t be forwarded.')),
      );
      return;
    }
    final contactsState = ref.read(contactsProvider);
    final convPeers = ref.read(conversationsProvider).map((c) => c.peer);
    final seen = <String>{};
    final candidates = <SaysoContact>[];
    for (final c in [...contactsState.contacts, ...convPeers]) {
      if (c.id.isNotEmpty && seen.add(c.id)) {
        candidates.add(c);
      }
    }

    final target = await push(
      context,
      candidates: candidates,
      messageCount: messages.length,
    );

    if (target == null || !context.mounted) return;
    final ok = await ref
        .read(domain.chatProvider.notifier)
        .forwardMessagesTo(target, messages, owner: owner);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Forwarded to ${target.name.isNotEmpty ? target.name : 'contact'}'
                : 'Could not forward message',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  static Future<SaysoContact?> push(
    BuildContext context, {
    required List<SaysoContact> candidates,
    int messageCount = 1,
  }) {
    return Navigator.of(context).push<SaysoContact>(
      CupertinoPageRoute<SaysoContact>(
        builder: (_) =>
            ForwardToScreen(candidates: candidates, messageCount: messageCount),
      ),
    );
  }

  @override
  State<ForwardToScreen> createState() => _ForwardToScreenState();
}

class _ForwardToScreenState extends State<ForwardToScreen> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchController.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? widget.candidates
        : widget.candidates.where((contact) {
            final name = contact.name.toLowerCase();
            final phone = (contact.phoneNumber ?? '').toLowerCase();
            return name.contains(query) || phone.contains(query);
          }).toList();

    return Scaffold(
      backgroundColor: context.colors.scaffoldBackground,
      body: SafeArea(
        child: Column(
          children: [
            // Top bar: Back button + Title
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: context.colors.inputBackground,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: context.colors.divider,
                          width: 0.6,
                        ),
                      ),
                      child: Center(
                        child: Icon(
                          CupertinoIcons.back,
                          color: context.colors.textPrimary,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Forward to',
                          style: TextStyle(
                            color: context.colors.textPrimary,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.4,
                            height: 1.15,
                          ),
                        ),
                        if (widget.messageCount > 1)
                          Text(
                            '${widget.messageCount} messages',
                            style: TextStyle(
                              color: context.colors.textSecondary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Pill search bar matching the Messages search screen
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
              child: Container(
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: context.colors.inputBackground,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: context.colors.divider, width: 0.6),
                ),
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.search,
                      color: context.colors.textSecondary,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        onChanged: (_) => setState(() {}),
                        style: TextStyle(
                          color: context.colors.textPrimary,
                          fontSize: 15.5,
                        ),
                        cursorColor: AppPalette.primaryDark,
                        decoration: InputDecoration(
                          hintText: 'Search',
                          hintStyle: TextStyle(
                            color: context.colors.textSecondary,
                            fontSize: 15.5,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    if (_searchController.text.isNotEmpty)
                      GestureDetector(
                        onTap: () {
                          _searchController.clear();
                          setState(() {});
                        },
                        child: Icon(
                          CupertinoIcons.xmark_circle_fill,
                          color: context.colors.textSecondary,
                          size: 18,
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // Contact list
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        widget.candidates.isEmpty
                            ? 'No contacts available'
                            : 'No matching contacts',
                        style: TextStyle(
                          color: context.colors.textSecondary,
                          fontSize: 15.5,
                        ),
                      ),
                    )
                  : ListView.builder(
                      physics: const ClampingScrollPhysics(),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final contact = filtered[index];
                        final displayName = contact.name.isNotEmpty
                            ? contact.name
                            : (contact.phoneNumber ?? 'Sayso User');
                        final subtitle =
                            contact.name.isNotEmpty &&
                                (contact.phoneNumber?.isNotEmpty ?? false)
                            ? contact.phoneNumber!
                            : '';

                        return InkWell(
                          onTap: () => Navigator.of(context).pop(contact),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  10,
                                  16,
                                  10,
                                ),
                                child: Row(
                                  children: [
                                    UserAvatar(
                                      imageUrl: contact.avatarUrl,
                                      name: displayName,
                                      identity: contact.id,
                                      size: 48,
                                      isOnline: false,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            displayName,
                                            style: TextStyle(
                                              color: context.colors.textPrimary,
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          if (subtitle.isNotEmpty) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              subtitle,
                                              style: TextStyle(
                                                color: context
                                                    .colors
                                                    .textSecondary,
                                                fontSize: 13.5,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      CupertinoIcons.chevron_forward,
                                      color: context.colors.textTertiary,
                                      size: 16,
                                    ),
                                  ],
                                ),
                              ),
                              if (index < filtered.length - 1)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 76,
                                    right: 16,
                                  ),
                                  child: Container(
                                    height: 0.5,
                                    color: context.colors.textPrimary
                                        .withValues(alpha: 0.08),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
