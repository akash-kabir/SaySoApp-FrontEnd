import 'dart:async';
import 'package:flutter/material.dart';
import '../components/chat/chat_page_route.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme/theme_provider.dart';
import '../features/auth/presentation/providers/auth_provider.dart';
import '../features/chat/presentation/providers/conversations_provider.dart';
import '../features/chat/presentation/providers/groups_provider.dart';
import '../features/contacts/presentation/providers/contacts_provider.dart';
import '../providers/chat_providers.dart';
import '../services/api/settings_sync_service.dart';
import '../services/api/websocket_service.dart';
import '../services/media/media_service.dart';
import '../services/notification/notification_service.dart';
import '../services/notification/chat_alerts.dart';
import '../services/notification/notification_inbox.dart';
import '../services/notification/notification_reply.dart';
import '../services/storage/storage_service.dart';
import 'chats_screen.dart';
import 'contact_info_screen.dart';
import 'direct_chat_screen.dart';
import 'group_chat_screen.dart';
import 'group_info_screen.dart';
import '../models/chat_models.dart' show ChatItem;

class MainTabsScreen extends ConsumerStatefulWidget {
  const MainTabsScreen({super.key});

  @override
  ConsumerState<MainTabsScreen> createState() => _MainTabsScreenState();
}

class _MainTabsScreenState extends ConsumerState<MainTabsScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();

    // Background sync user profile, contacts, settings, groups, conversations, and push notifications
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || StorageService.historyOwner.isEmpty) return;
      ref.invalidate(themeModeProvider);
      ref.invalidate(appLanguageProvider);
      ref.read(authProvider.notifier).fetchAndSaveUserProfile();
      ref.read(contactsProvider.notifier).syncContacts();
      ref.read(conversationsProvider.notifier).refresh();
      GroupsService.catchUpInbox();
      WidgetsBinding.instance.addObserver(this);
      WebSocketService.addListener(_onGlobalGroupWsEvent);
      WebSocketService.addReconnectCallback(_reconnected);
      MediaService.flushDownloads();
      SettingsSyncService.pullFromServer().then((_) {
        if (mounted) {
          ref.invalidate(privacySettingsProvider);
        }
      });
      unawaited(
        ChatAlerts.listen((call) async {
          if (!mounted) return null;
          if (call.method == 'reply') {
            final inbox = ref.read(conversationsProvider.notifier);
            return NotificationReply.send(
              Map<String, String>.from(call.arguments as Map),
              inbox,
            );
          }
          if (call.method == 'read') _processReads();
          if (call.method == 'lookup') {
            try {
              await NotificationInbox.lookup(call);
            } catch (_) {
              debugPrint('Notification preview unavailable');
            }
          }
          return null;
        }),
      );
      _processReads();
      NotificationService.initialize(
        onNotificationTap: (peerId) async {
          final owner = StorageService.historyOwner;
          final reply = await ChatAlerts.takeReply(peerId);
          if (mounted && owner == StorageService.historyOwner) {
            await _openChat(peerId, focusComposer: reply);
          }
        },
        onForegroundMessage: (message) {
          if (!mounted) return;
          final type = message.data['type'];
          if ((type == 'message' || type == 'group_message') &&
              !WebSocketService.isConnected) {
            WebSocketService.checkHealthOrReconnect();
            ref.read(conversationsProvider.notifier).refresh();
          }
        },
      );
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      ref.read(conversationsProvider.notifier).flushPreviews();
    }
    if (state == AppLifecycleState.resumed) {
      _processReads();
      WebSocketService.checkHealthOrReconnect();
      ref.read(conversationsProvider.notifier).refresh();
      if (WebSocketService.isConnected) GroupsService.catchUpInbox();
    }
  }

  void _reconnected() {
    _processReads();
    MediaService.flushDownloads();
    // Only direct messages are replayed by the socket.
    GroupsService.catchUpInbox();
  }

  void _onGlobalGroupWsEvent(Map<String, dynamic> event) {
    final type = event['type']?.toString();
    if (type == 'group_updated') {
      GroupsService.syncGroups();
      return;
    }
    if (type == 'message') {
      final rid = event['receiver_id']?.toString() ?? '';
      if (rid.startsWith('group_')) {
        GroupsService.storeIncoming(rid, event).catchError((Object _) {
          debugPrint('Group persistence failed');
          return null;
        });
      }
    }
  }

  @override
  void dispose() {
    unawaited(ChatAlerts.listen(null));
    WidgetsBinding.instance.removeObserver(this);
    WebSocketService.removeReconnectCallback(_reconnected);
    WebSocketService.removeListener(_onGlobalGroupWsEvent);
    super.dispose();
  }

  Future<void> _reading = Future.value();

  void _processReads() {
    final owner = StorageService.historyOwner;
    bool current() =>
        mounted && owner.isNotEmpty && StorageService.historyOwner == owner;
    _reading = _reading
        .then((_) async {
          if (!current()) return;
          final reads = await ChatAlerts.reads(owner);
          if (!current() || reads.isEmpty) return;
          final inbox = ref.read(conversationsProvider.notifier);
          await inbox.importNotifications();
          for (final entry in reads.entries) {
            if (!current()) return;
            final chat = entry.key;
            final group = chat.startsWith('group_');
            final ids = entry.value;
            final history = StorageService.historyRepository;
            if (ids.isEmpty) continue;
            if (!history.contains(
              owner,
              group ? 'group' : 'direct',
              chat,
              ids.last,
            )) {
              // A tap can beat the background file handoff.
              await Future<void>.delayed(const Duration(seconds: 1));
              if (!current()) return;
              await inbox.importNotifications();
              if (!current() ||
                  !history.contains(
                    owner,
                    group ? 'group' : 'direct',
                    chat,
                    ids.last,
                  )) {
                continue;
              }
            }
            if (group) {
              if (!await GroupsService.markGroupRead(chat, owner, ids.last)) {
                continue;
              }
            } else {
              final latest = ref
                  .read(conversationsProvider)
                  .where((c) => c.peer.id == chat)
                  .firstOrNull
                  ?.lastMessageId;
              if (ids.contains(latest)) inbox.markAsRead(chat);
              WebSocketService.sendReadAck(
                chat,
                ids
                    .where((id) => history.contains(owner, 'direct', chat, id))
                    .toList(),
              );
            }
            if (current()) await ChatAlerts.complete(owner, chat, ids.last);
          }
        })
        .catchError((Object _) {
          debugPrint('Notification read deferred until reconnect');
        });
  }

  Future<void> _openChat(String chatId, {bool focusComposer = false}) async {
    final isGroup = chatId.startsWith('group_');
    if (isGroup) {
      final cached = StorageService.userPrefsBox.get('local_groups');
      if (cached is! List ||
          !cached.any((g) => g is Map && g['id'] == chatId)) {
        await GroupsService.syncGroups();
        if (!mounted) return;
      }
    }
    final rawGroups = StorageService.userPrefsBox.get('local_groups');
    if (rawGroups is List) {
      for (final item in rawGroups) {
        if (item is Map && item['id']?.toString() == chatId) {
          final g = Map<String, dynamic>.from(item);
          if (!mounted) return;
          Navigator.of(context).push(
            ChatPageRoute(
              builder: (ctx) {
                final gName = g['name']?.toString() ?? 'Group';
                return GroupChatScreen(
                  focusComposer: focusComposer,
                  groupId: chatId,
                  groupName: gName,
                  membersText: g['membersText']?.toString() ?? '',
                  avatarUrl: g['avatarUrl']?.toString() ?? '',
                  onBack: () => Navigator.of(ctx).pop(),
                );
              },
            ),
          );
          return;
        }
      }
    }

    if (isGroup) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Group unavailable. Check your connection or membership.',
          ),
        ),
      );
      return;
    }
    if (!ref.read(conversationsProvider).any((c) => c.peer.id == chatId)) {
      await ref.read(conversationsProvider.notifier).refresh();
      if (!mounted) return;
    }
    final conversations = ref.read(conversationsProvider);
    final match = conversations.where((c) => c.peer.id == chatId).firstOrNull;
    if (match == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Chat unavailable. Reconnect and try again.'),
        ),
      );
      return;
    }
    Navigator.of(context).push(
      ChatPageRoute(
        builder: (context) {
          final peer = match.peer;
          final name = peer.name.isNotEmpty
              ? peer.name
              : (peer.phoneNumber ?? 'Sayso User');
          final phone = peer.phoneNumber ?? '';
          final avatar = peer.avatarUrl;
          return DirectChatScreen(
            focusComposer: focusComposer,
            peer: peer,
            onBack: () => Navigator.of(context).pop(),
            contactName: name,
            avatarUrl: avatar,
            onProfileClick: () => _openContactInfo(
              peerId: peer.id,
              username: peer.username,
              name: name,
              phone: phone,
              avatarUrl: avatar,
            ),
          );
        },
      ),
    );
  }

  void _previewInfo(ChatItem chat) {
    if (chat.isGroup) {
      Navigator.of(context).push(ChatPageRoute<bool>(
        builder: (_) => GroupInfoScreen(
          groupId: chat.id,
          initialName: chat.name,
          initialAvatarUrl: chat.avatarUrl,
        ),
      ));
      return;
    }
    final peer = ref.read(conversationsProvider)
        .where((c) => c.peer.id == chat.id).firstOrNull?.peer;
    if (peer == null) return;
    _openContactInfo(
      peerId: peer.id,
      username: peer.username,
      name: peer.name.isEmpty ? chat.name : peer.name,
      phone: peer.phoneNumber ?? '',
      avatarUrl: peer.avatarUrl,
    );
  }

  void _openContactInfo({
    String? peerId,
    String? username,
    required String name,
    required String phone,
    required String avatarUrl,
  }) {
    Navigator.of(context).push(
      ChatPageRoute<void>(
        builder: (context) {
          return ContactInfoScreen(
            peerId: peerId,
            username: username,
            onBack: () => Navigator.of(context).pop(),
            contactName: name,
            phone: phone,
            avatarUrl: avatarUrl,
            onGroupClick: (group) {
              Navigator.of(context).pop();
              _openChat(group);
            },
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.colors.scaffoldBackground,
      resizeToAvoidBottomInset: false,
      body: ChatsScreen(onChatClick: _openChat, onChatInfo: _previewInfo),
    );
  }
}
