import 'package:flutter/widgets.dart';
import '../../models/message_format.dart';

import '../../features/chat/presentation/providers/chat_provider.dart'
    as domain;
import '../../models/chat_models.dart';
import '../../models/reply_index.dart';
import 'day_header_label.dart';

/// Preserve UI message identity across receipts. The domain equality operator
/// omits text and reply content, so reuse only the same immutable instance.
class ChatTimeline {
  List<domain.ChatMessage>? _source;
  String? _name;
  var _display = Expando<ChatMessage>();
  final byId = <String, domain.ChatMessage>{};
  final _positions = <String, int>{};
  int lastReadOutgoingIndex = -1;

  int? reversedIndex(String id, int typingOffset) {
    final position = _positions[id];
    return position == null ? null : rows.length - 1 - position + typingOffset;
  }

  ReplyIndex replies = ReplyIndex(const []);
  List<ChatMessage> rows = const [];
  List<DateTime> times = const [];

  void update(List<domain.ChatMessage> source, String contactName) {
    final renamed = contactName != _name;
    if (!renamed && identical(source, _source)) return;
    if (renamed) _display = Expando<ChatMessage>();
    _name = contactName;
    _source = source;
    byId.clear();
    _positions.clear();
    lastReadOutgoingIndex = -1;
    rows = [];
    times = [];
    // Some older direct replies contain just the quoted text and sender.
    // Count only those quotes so repeated messages never get guessed links.
    final legacyQuotes = <String, int>{
      for (final m in source)
        if (m.repliedMessage case final quote?
            when !m.isMe &&
                quote.id.isEmpty &&
                quote.isMe &&
                quote.text.isNotEmpty)
          quote.text: 0,
    };
    domain.ChatMessage? previous;
    for (final message in source) {
      if (message.isPollVote) continue;
      if (message.isMe && message.status == domain.MessageStatus.read) {
        lastReadOutgoingIndex = rows.length;
      }
      byId[message.id] = message;
      times.add(message.timestamp);
      if (message.isMe && legacyQuotes.containsKey(message.text)) {
        legacyQuotes[message.text] = legacyQuotes[message.text]! + 1;
      }
      final quote = message.repliedMessage;
      if (!message.isMe &&
          quote != null &&
          quote.id.isEmpty &&
          quote.isMe &&
          previous != null &&
          previous.isMe &&
          !previous.isDeleted &&
          !previous.isMedia &&
          previous.text == quote.text &&
          legacyQuotes[quote.text] == 1) {
        // Infer adjacency for display only. Re-evaluate after paging or replay.
        rows.add(_row(message, contactName, adjacentId: previous.id));
      } else {
        rows.add(_display[message] ??= _row(message, contactName));
      }
      _positions[rows.last.timelineId] = rows.length - 1;
      previous = message;
    }
    replies = ReplyIndex(rows);
  }

  ChatMessage _row(
    domain.ChatMessage m,
    String contactName, {
    String? adjacentId,
  }) {
    return ChatMessage(
      id: m.id,
      clientId: m.clientId,
      isDeleted: m.isDeleted,
      replyToId: adjacentId ?? m.repliedMessage?.id,
      text: m.previewText,
      timestamp: messageTime(m.timestamp),
      isMe: m.isMe,
      status: switch (m.status) {
        domain.MessageStatus.sent => MessageReceiptStatus.sent,
        domain.MessageStatus.delivered => MessageReceiptStatus.delivered,
        domain.MessageStatus.read => MessageReceiptStatus.read,
        domain.MessageStatus.sending ||
        domain.MessageStatus.failed ||
        domain.MessageStatus.deleted => MessageReceiptStatus.sending,
      },
      singleReaction: m.reaction,
      replyToText: m.repliedMessage?.previewText,
      replyToSender: m.repliedMessage == null
          ? null
          : (m.repliedMessage!.isMe ? 'You' : contactName),
    );
  }
}

bool hasTimelineGapBefore(List<DateTime> times, int index) =>
    index > 0 &&
    index < times.length &&
    (startsChatDay(times, index) ||
        times[index].difference(times[index - 1]).inMinutes.abs() >= 2);

/// Only the last row in each run renders the stack. Keep its members in send
/// order so the viewer, read receipts and selection see the same messages.
bool shouldSkipMediaRow(
  int index, {
  required List<ChatMessage> rows,
  required List<DateTime> times,
  required ReplyIndex replies,
  required Map<String, domain.ChatMessage> byId,
  required Map<String, List<domain.ChatMessage>> stacks,
  required bool isGroup,
}) {
  final row = rows[index];
  domain.ChatMessage? mediaAt(int i) {
    final item = rows[i];
    final media = byId[item.id];
    if (media == null ||
        media.isDeleted ||
        media.status == domain.MessageStatus.failed ||
        !media.isStackableMedia ||
        item.isMe != row.isMe ||
        replies.linked(item)) {
      return null;
    }
    return media;
  }

  final current = mediaAt(index);
  if (current == null) {
    stacks.remove(row.id);
    return false;
  }

  final album = current.album;
  bool belongs(domain.ChatMessage other, int gapIndex) {
    if (isGroup && other.senderId != current.senderId) return false;
    final otherAlbum = other.album;
    if (album == null && otherAlbum == null) {
      return !hasTimelineGapBefore(times, gapIndex);
    }
    return album != null &&
        otherAlbum != null &&
        album.id == otherAlbum.id &&
        album.count == otherAlbum.count;
  }

  if (index + 1 < rows.length) {
    final next = mediaAt(index + 1);
    if (next != null && belongs(next, index + 1)) {
      stacks.remove(row.id);
      return true;
    }
  }

  final stack = [current];
  for (var i = index - 1; i >= 0; i--) {
    final previous = mediaAt(i);
    if (previous == null || !belongs(previous, i + 1)) break;
    stack.add(previous);
  }
  final ordered = stack.reversed.toList(growable: false);
  if (album != null) {
    ordered.sort((a, b) => a.album!.index.compareTo(b.album!.index));
  }
  stacks[row.id] = ordered;
  return false;
}

/// Owned by a mounted list item. Evict the child when the item scrolls away.
class ChatBubbleBody extends StatefulWidget {
  const ChatBubbleBody({
    super.key,
    required this.inputs,
    required this.buildBody,
  });
  final Object? inputs;
  final Widget Function() buildBody;

  @override
  State<ChatBubbleBody> createState() => _ChatBubbleBodyState();
}

class _ChatBubbleBodyState extends State<ChatBubbleBody> {
  Widget? _body;

  @override
  void didUpdateWidget(ChatBubbleBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.inputs == null || oldWidget.inputs != widget.inputs) {
      _body = null;
    }
  }

  @override
  void reassemble() {
    super.reassemble();
    _body = null;
  }

  @override
  Widget build(BuildContext context) => _body ??= widget.buildBody();
}
