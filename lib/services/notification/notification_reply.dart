import 'dart:async';
import 'dart:convert';

import '../../components/chat/group_timeline_row.dart';
import '../../features/chat/presentation/providers/chat_provider.dart'
    as direct;
import '../../features/chat/presentation/providers/conversations_provider.dart';
import '../../features/chat/presentation/providers/groups_provider.dart';
import '../../features/contacts/domain/contact_model.dart';
import '../../features/contacts/peer_profile.dart';
import '../../models/chat_models.dart';
import '../../models/message_format.dart';
import '../api/websocket_service.dart';
import '../crypto/crypto_service.dart';
import '../device_lock.dart';
import '../storage/message_outbox.dart';
import '../storage/storage_service.dart';

/// A panel reply is a normal outgoing message. Never switch the active chat
/// or store a plaintext reply in the Android intent queue or preferences.
class NotificationReply {
  static Future<bool> send(
    Map<String, String> args,
    ConversationsNotifier inbox,
  ) async {
    final owner = args['owner'] ?? '';
    final chat = args['chat'] ?? '';
    final text = args['text']?.trim() ?? '';
    final session = StorageService.sessionVersion;
    bool current() =>
        owner.isNotEmpty &&
        owner == StorageService.historyOwner &&
        session == StorageService.sessionVersion &&
        !DeviceLock.app &&
        StorageService.getCachedToken('access_token')?.isNotEmpty == true;
    if (!current() || text.isEmpty || chat.isEmpty || chat == owner) {
      return false;
    }
    try {
      await CryptoService.init();
      if (!current()) return false;
      final outbox = MessageOutbox.instance;
      final time = DateTime.now();
      final id = MessageOutbox.newId();
      if (chat.startsWith('group_')) {
        final row = await queueGroup(outbox, owner, chat, id, text, time);
        if (row == null) return false;
        if (current()) GroupsService.showNotificationReply(chat, row);
      } else {
        var peer = inbox.notificationPeer(chat);
        if (peer == null || peer.identityPublicKey.isEmpty) {
          final cached = StorageService.contactsBox.get(chat);
          if (cached is Map) {
            peer = SaysoContact.fromJson(Map<String, dynamic>.from(cached));
          }
        }
        if (peer == null || peer.id != chat || peer.identityPublicKey.isEmpty) {
          peer = await peerProfile(
            owner,
            chat,
          ).timeout(const Duration(seconds: 2));
        }
        if (!current() || peer == null || peer.id != chat) return false;
        final row = await queueDirect(outbox, owner, peer, id, text, time);
        if (current()) inbox.showNotificationReply(peer, row, time);
      }
      if (current()) WebSocketService.checkHealthOrReconnect();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, dynamic>> queueDirect(
    MessageOutbox outbox,
    String owner,
    SaysoContact peer,
    String id,
    String text,
    DateTime time,
  ) async {
    final message = direct.ChatMessage(
      id: id,
      senderId: owner,
      text: text,
      isMe: true,
      timestamp: time,
      status: direct.MessageStatus.sending,
    );
    final row = message.toMap();
    await outbox.enqueue(
      account: owner,
      peer: peer.id,
      row: row,
      wireText: message.wireText(owner: owner, peer: peer.id),
      publicKey: peer.identityPublicKey.trim(),
    );
    return row;
  }

  static Future<Map<String, dynamic>?> queueGroup(
    MessageOutbox outbox,
    String owner,
    String group,
    String id,
    String text,
    DateTime time,
  ) async {
    final payload = GroupsService.encryptEnvelope(
      group,
      jsonEncode({'text': text}),
    );
    if (payload == null) return null;
    final row = GroupTimelineRow.outgoing(
      ChatMessage(
        id: id,
        text: text,
        timestamp: messageTime(time),
        isMe: true,
        status: MessageReceiptStatus.sending,
      ),
      time,
    ).takeChanges(owner)!;
    await outbox.enqueueGroup(
      account: owner,
      peer: group,
      row: row,
      payload: payload,
    );
    return row;
  }
}
