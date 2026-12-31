import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_service.dart';
import '../storage/message_outbox.dart';
import '../storage/storage_service.dart';

/// Route a mutation by the original message, regardless of who reacted.
(String, String)? messageEventThread(Map<String, dynamic> event, String owner) {
  final receiver = event['receiver_id'];
  final sender = event['sender_id'];
  if (receiver is! String || receiver.isEmpty || owner.isEmpty) return null;
  if (receiver.startsWith('group_')) return ('group', receiver);
  if (receiver.startsWith('channel_') || sender is! String || sender.isEmpty) {
    return null;
  }
  if (sender == owner) return ('direct', receiver);
  if (receiver == owner) return ('direct', sender);
  return null;
}

/// Coalesce the burst of route changes during a Wi-Fi/mobile handover.
/// The first event describes the route already used by connect().
class SocketNetworkWatch {
  SocketNetworkWatch(
    Stream<List<ConnectivityResult>> changes,
    VoidCallback retry, {
    ValueChanged<bool>? onAvailability,
  }) {
    var first = true;
    _subscription = changes
        .distinct((a, b) => setEquals(a.toSet(), b.toSet()))
        .listen(
          (routes) {
            _settle?.cancel();
            final available = routes.any((r) => r != ConnectivityResult.none);
            onAvailability?.call(available);
            if (!first && available) {
              _settle = Timer(const Duration(milliseconds: 300), retry);
            }
            first = false;
          },
          onError: (Object _) {
            // Socket heartbeat and backoff still work without network signals.
          },
        );
  }

  late final StreamSubscription<List<ConnectivityResult>> _subscription;
  Timer? _settle;

  void dispose() {
    _settle?.cancel();
    unawaited(_subscription.cancel());
  }
}

enum ChatConnection { normal, reconnecting, offline }

class WebSocketService {
  static final _connection = ValueNotifier(ChatConnection.normal);
  static ValueListenable<ChatConnection> get connection => _connection;

  static WebSocketChannel? _channel;
  static bool _isConnected = false;
  static bool _isConnecting = false;
  static int _session = 0;
  static String? _owner;
  static final _random = Random();
  static final List<void Function(Map<String, dynamic>)> _listeners = [];
  static Timer? _pingTimer;
  static Timer? _reconnectTimer;
  static SocketNetworkWatch? _networkWatch;
  static DateTime _lastActivity = DateTime.now();

  static void _networkRestored() {
    if (_owner == null ||
        _owner != StorageService.historyOwner ||
        StorageService.getCachedToken('access_token') == null) {
      return;
    }

    // A socket on the previous route can still accept writes locally.
    // Invalidate even an unfinished handshake, preserving listeners and jobs.
    _session++;
    _isConnecting = false;
    final channel = _channel;
    if (channel != null) _lost(channel);
    _reconnectAttempts = 0;
    unawaited(connect());
  }

  static void checkHealthOrReconnect({
    Duration staleAfter = const Duration(seconds: 35),
  }) {
    if (StorageService.getCachedToken('access_token') == null) return;
    if (!isConnected) {
      connect();
      return;
    }
    if (DateTime.now().difference(_lastActivity) > staleAfter) {
      _lost(_channel!);
      connect();
    } else {
      _send({'type': 'ping'});
    }
  }

  static void _lost(WebSocketChannel channel) {
    if (!identical(channel, _channel)) return;
    _channel = null;
    _isConnected = false;
    _pingTimer?.cancel();
    _retryTimer?.cancel();
    _close(channel);
    _scheduleReconnect();
  }

  static Future<void> _close(WebSocketChannel channel) async {
    try {
      await channel.sink.close();
    } catch (_) {
      // The peer may have closed the connection first.
    }
  }

  static bool _send(Map<String, dynamic> data) {
    if (!isConnected) return false;
    final channel = _channel!;
    try {
      channel.sink.add(jsonEncode(data));
      return true;
    } catch (_) {
      _lost(channel);
      return false;
    }
  }

  static String _watch = '';
  static void watchPresence(String peer) {
    _watch = peer;
    _send({'type': 'watch_presence', 'peer_id': peer});
  }

  static bool get isConnected =>
      _isConnected && _channel != null && _owner == StorageService.historyOwner;

  static bool trySendMessage(
    String owner,
    String receiverId,
    String encryptedPayload,
    String clientId,
    String? recipientKey,
    String? mediaId,
  ) =>
      owner.isNotEmpty &&
      owner == _owner &&
      _send({
        'type': 'message',
        'receiver_id': receiverId,
        'encrypted_payload': encryptedPayload,
        'client_id': clientId,
        'recipient_key': ?recipientKey,
        'media_id': ?mediaId,
      });

  // Use the same IP setup as ApiService, but with the ws:// protocol
  static final String _wsBaseUrl = ApiService.baseUrl.replaceFirst(
    'http',
    'ws',
  );

  static void addListener(void Function(Map<String, dynamic>) listener) {
    if (!_listeners.contains(listener)) {
      _listeners.add(listener);
    }
  }

  static void removeListener(void Function(Map<String, dynamic>) listener) {
    _listeners.remove(listener);
  }

  static bool _isTokenExpired(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return true;
      final payload = utf8.decode(
        base64Url.decode(base64Url.normalize(parts[1])),
      );
      final map = jsonDecode(payload) as Map<String, dynamic>;
      final exp = map['exp'] as int?;
      if (exp == null) return false;
      final expiry = DateTime.fromMillisecondsSinceEpoch(exp * 1000);
      return DateTime.now().isAfter(
        expiry.subtract(const Duration(seconds: 45)),
      );
    } catch (_) {
      return false;
    }
  }

  static Future<bool> connect({
    void Function(Map<String, dynamic>)? onMessageReceived,
  }) async {
    final owner = StorageService.historyOwner;
    if (owner.isEmpty) return false;
    if (_owner != null && _owner != owner) disconnect();
    _owner = owner;
    if (onMessageReceived != null) addListener(onMessageReceived);
    if (isConnected) return true;
    if (_isConnecting) return false;

    _isConnecting = true;
    _reconnectTimer?.cancel();
    final session = _session;
    bool current() =>
        session == _session && owner == StorageService.historyOwner;
    WebSocketChannel? opening;
    try {
      var token = StorageService.getCachedToken('access_token');
      if (token == null) return false;
      _networkWatch ??= SocketNetworkWatch(
        Connectivity().onConnectivityChanged,
        _networkRestored,
        onAvailability: (available) {
          if (!available) {
            _connection.value = ChatConnection.offline;
          } else if (_connection.value == ChatConnection.offline) {
            _connection.value = ChatConnection.reconnecting;
          }
        },
      );
      if (_isTokenExpired(token)) {
        final refreshed = await ApiService.refreshTokens();
        if (!current()) return false;
        token = StorageService.getCachedToken('access_token');
        if (token == null) return false;
        if (!refreshed) {
          _scheduleReconnect();
          return false;
        }
      }
      final uri = Uri.parse(
        '$_wsBaseUrl/ws',
      ).replace(queryParameters: {'token': token});
      final channel = WebSocketChannel.connect(uri);
      opening = channel;
      await channel.ready.timeout(const Duration(seconds: 8));
      if (!current()) {
        unawaited(_close(channel));
        return false;
      }

      _channel = channel;
      _confirmsReceipts = null;
      _isConnected = true;
      _connection.value = ChatConnection.normal;
      _lastActivity = DateTime.now();
      _reconnectAttempts = 0;
      channel.stream.listen(
        (message) {
          if (!current() || !identical(_channel, channel)) return;
          _lastActivity = DateTime.now();
          try {
            final data = jsonDecode(message) as Map<String, dynamic>;
            final type = data['type'];
            if (type == 'pong') {
              if (_confirmsReceipts == null) {
                _confirmsReceipts = data['receipt_confirmations'] == true;
                _groupDelivery = data['group_delivery'] == true;
                _flush(retry: true);
              }
              return;
            }
            if (type == 'delivery_confirmed' || type == 'read_confirmed') {
              _receipts.confirm(data);
              if (_receipts.isEmpty) _retryTimer?.cancel();
              return;
            }
            for (final listener in _listeners.toList()) {
              if (!current() || !identical(_channel, channel)) return;
              try {
                listener(data);
              } catch (_) {
                debugPrint('[WebSocket] Listener failed');
              }
            }
          } on FormatException {
            debugPrint('[WebSocket] Invalid JSON frame');
          } on TypeError {
            debugPrint('[WebSocket] Invalid event format');
          }
        },
        onDone: () => _lost(channel),
        onError: (Object _) => _lost(channel),
      );

      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        if (!current() || !identical(_channel, channel)) return;
        if (DateTime.now().difference(_lastActivity) >
            const Duration(seconds: 45)) {
          _lost(channel);
          return;
        }
        _send({'type': 'ping'});
      });

      if (_watch.isNotEmpty) watchPresence(_watch);
      _receipts.bind(StorageService.pendingReadsBox, owner);
      if (!_send({'type': 'ping'})) return false;
      for (final cb in _reconnectCallbacks.toList()) {
        if (!current() || !identical(_channel, channel)) return false;
        try {
          cb();
        } catch (_) {}
      }
      if (!current() || !identical(_channel, channel)) return false;
      unawaited(
        MessageOutbox.instance.flush().catchError((Object _) {
          debugPrint('[WebSocket] Outbox flush failed');
        }),
      );
      return true;
    } catch (_) {
      if (opening != null) unawaited(_close(opening));
      if (current()) {
        _isConnected = false;
        _channel = null;
        _pingTimer?.cancel();
        _scheduleReconnect();
      }
      return false;
    } finally {
      if (session == _session) _isConnecting = false;
    }
  }

  static int _reconnectAttempts = 0;

  static Future<void> _checkSession() async {
    try {
      // The API interceptor handles confirmed revocation. A dropped socket
      // alone is never enough to sign someone out.
      await ApiService.get('/users/me');
    } catch (_) {
      // Offline devices keep their session and normal reconnect schedule.
    }
  }

  static void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    if (StorageService.getCachedToken('access_token') == null) return;
    if (_connection.value != ChatConnection.offline) {
      _connection.value = ChatConnection.reconnecting;
    }
    if (_reconnectAttempts == 0) unawaited(_checkSession());
    final session = _session;
    final ceilingMs = min(30000, 1000 << min(5, _reconnectAttempts));
    _reconnectAttempts++;
    final delay = ceilingMs ~/ 2 + _random.nextInt(ceilingMs ~/ 2);
    _reconnectTimer = Timer(Duration(milliseconds: delay), () {
      if (session != _session || _owner != StorageService.historyOwner) return;
      if (!isConnected && !_isConnecting) connect();
    });
  }

  static final _receipts = PendingReceipts();
  static bool? _confirmsReceipts;
  static bool _groupDelivery = false;
  static bool get _readsEnabled =>
      StorageService.userPrefsBox.get(
        'privacy_read_receipts',
        defaultValue: true,
      ) ==
      true;

  static void discardPendingReads() {
    final owner = StorageService.historyOwner;
    if (owner.isEmpty) return;
    _receipts.bind(StorageService.pendingReadsBox, owner);
    _receipts.discardReads();
  }

  // A legacy/local-only row must not invalidate the whole server ACK batch.
  static final _serverId = RegExp(
    r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$',
    caseSensitive: false,
  );
  static Timer? _flushTimer;
  static Timer? _retryTimer;

  static void _queue(String type, String peer, List<String> ids) {
    final owner = StorageService.historyOwner;
    if (owner.isEmpty || (_owner != null && _owner != owner)) return;
    if (type == 'read_ack' && !_readsEnabled) return;
    _owner = owner;
    _receipts.bind(StorageService.pendingReadsBox, owner);
    _receipts.add(type, peer, ids.where(_serverId.hasMatch));
    if (!isConnected || _receipts.isEmpty) return;
    _flushTimer ??= Timer(const Duration(milliseconds: 20), _flush);
  }

  static void _flush({bool retry = false}) {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (!isConnected || _receipts.isEmpty || _confirmsReceipts == null) return;
    if (!_readsEnabled) _receipts.discardReads();
    _receipts.flush(
      _send,
      retry: retry,
      confirmations: _confirmsReceipts!,
      groupDelivery: _groupDelivery,
    );
    if (isConnected && _retryTimer?.isActive != true && !_receipts.isEmpty) {
      _retryTimer = Timer(
        const Duration(seconds: 15),
        () => _flush(retry: true),
      );
    }
  }

  static void sendDeliveryAck(String peerId, List<String> messageIds) {
    if (messageIds.isNotEmpty) _queue('delivery_ack', peerId, messageIds);
  }

  static void sendReadAck(String peerId, List<String> messageIds) =>
      _queue('read_ack', peerId, messageIds);

  static void sendTypingStatus(String peerId, bool isTyping) {
    _send({'type': 'typing', 'receiver_id': peerId, 'is_typing': isTyping});
  }

  static final List<void Function()> _reconnectCallbacks = [];

  static void addReconnectCallback(void Function() cb) {
    if (!_reconnectCallbacks.contains(cb)) _reconnectCallbacks.add(cb);
  }

  static void removeReconnectCallback(void Function() cb) {
    _reconnectCallbacks.remove(cb);
  }

  static bool sendDeleteMessage(String peerId, String messageId) {
    final payload = {
      'type': 'delete_message',
      'peer_id': peerId,
      'message_id': messageId,
    };
    return _send(payload);
  }

  static bool sendReaction(String peerId, String messageId, String reaction) {
    final payload = {
      'type': 'reaction',
      'peer_id': peerId,
      'message_id': messageId,
      'reaction': reaction,
    };
    return _send(payload);
  }

  static void disconnect() {
    _session++;
    _networkWatch?.dispose();
    _networkWatch = null;
    _connection.value = ChatConnection.normal;
    _owner = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    final channel = _channel;
    if (channel != null) unawaited(_close(channel));
    _channel = null;
    _isConnected = false;
    _isConnecting = false;
    _watch = '';
    _receipts.clear();
    _listeners.clear();
    _reconnectCallbacks.clear();
  }
}

// A successful sink write isn't a receipt confirmation. Retain IDs across
// transport failures and only retry in-flight IDs on a timeout or reconnect.
// Direct messages replay until delivered. Group deliveries and read receipts
// have no such replay guarantee and survive restart in encrypted storage.
class PendingReceipts {
  final _pending = <(String, String), Map<String, bool>>{};
  Box? _reads;
  String _owner = '';

  void bind(Box reads, String owner) {
    if (_owner == owner && identical(_reads, reads)) return;
    clear();
    if (owner.isEmpty) return;
    _owner = owner;
    _reads = reads;
    for (final key in reads.keys.whereType<String>()) {
      if (!key.startsWith('$owner:')) continue;
      final ids = reads.get(key);
      if (ids is! List || ids.isEmpty) continue;
      final peer = key.substring(owner.length + 1);
      final type = peer.startsWith('group_') ? 'delivery_ack' : 'read_ack';
      _pending[(type, peer)] = {
        for (final id in ids.whereType<String>()) id: false,
      };
    }
  }

  void _persist((String, String) receipt) {
    final (type, peer) = receipt;
    if (type != 'read_ack' && !peer.startsWith('group_')) return;
    final box = _reads;
    if (box == null) return;
    final key = '$_owner:$peer';
    final ids = _pending[receipt]?.keys.toList() ?? <String>[];
    final write = ids.isEmpty ? box.delete(key) : box.put(key, ids);
    unawaited(
      write.catchError((Object _) {
        debugPrint('[WebSocket] Could not persist pending receipts');
      }),
    );
  }

  void discardReads() {
    for (final key in _pending.keys.where((k) => k.$1 == 'read_ack').toList()) {
      _pending.remove(key);
      _persist(key);
    }
  }

  bool get isEmpty => _pending.isEmpty;
  void clear() {
    _pending.clear();
    _owner = '';
    _reads = null;
  }

  void add(String type, String peer, Iterable<String> ids) {
    if (peer.isEmpty || (type == 'read_ack' && peer.startsWith('group_'))) {
      return;
    }
    final previous = _pending[(type, peer)]?.length ?? 0;
    for (final id in ids) {
      if (id.isEmpty) continue;
      (_pending[(type, peer)] ??= {}).putIfAbsent(id, () => false);
    }
    if ((_pending[(type, peer)]?.length ?? 0) != previous) {
      _persist((type, peer));
    }
  }

  void confirm(Map<String, dynamic> event) {
    final type = switch (event['type']) {
      'delivery_confirmed' => 'delivery_ack',
      'read_confirmed' => 'read_ack',
      _ => null,
    };
    final peer = event['peer_id'];
    final ids = event['message_ids'];
    if (type == null || peer is! String || ids is! List) return;
    final key = (type, peer);
    final batch = _pending[key];
    if (batch == null) return;
    for (final id in ids.whereType<String>()) {
      batch.remove(id);
    }
    if (batch.isEmpty) _pending.remove(key);
    _persist(key);
  }

  void flush(
    bool Function(Map<String, dynamic>) send, {
    bool retry = false,
    bool confirmations = true,
    bool groupDelivery = true,
  }) {
    for (final entry in _pending.entries.toList()) {
      if (entry.key.$2.startsWith('group_') && !groupDelivery) {
        _pending.remove(entry.key);
        _persist(entry.key);
        continue;
      }
      final batch = entry.value;
      final ids = batch.keys.where((id) => retry || !batch[id]!).toList();
      for (var start = 0; start < ids.length; start += 100) {
        final chunk = ids.sublist(start, min(start + 100, ids.length));
        if (!send({
          'type': entry.key.$1,
          'peer_id': entry.key.$2,
          'message_ids': chunk,
        })) {
          return;
        }
        // Older servers never confirm a receipt. Repeating a legacy read
        // would incorrectly clear unread messages that arrived since then.
        for (final id in chunk) {
          if (confirmations) {
            batch[id] = true;
          } else {
            batch.remove(id);
          }
        }
        if (!confirmations) {
          if (batch.isEmpty) _pending.remove(entry.key);
          _persist(entry.key);
        }
      }
    }
  }
}
