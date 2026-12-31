class ChatItem {
  final String id;
  final String name;
  final String message;
  final String? lastMessageId;
  final String time;
  final int unreadCount;
  final bool isPinned;
  final String avatarUrl;
  final bool hasCheckmark;
  final bool isCheckmarkRead;
  final bool isGroup;
  final String? draft;

  const ChatItem({
    required this.id,
    required this.name,
    required this.message,
    this.lastMessageId,
    required this.time,
    this.unreadCount = 0,
    this.isPinned = false,
    required this.avatarUrl,
    this.hasCheckmark = false,
    this.isCheckmarkRead = false,
    this.isGroup = false,
    this.draft,
  });

  ChatItem copyWith({String? id, String? name, bool? isPinned}) => ChatItem(
    id: id ?? this.id,
    name: name ?? this.name,
    message: message,
    lastMessageId: lastMessageId,
    time: time,
    unreadCount: unreadCount,
    isPinned: isPinned ?? this.isPinned,
    avatarUrl: avatarUrl,
    hasCheckmark: hasCheckmark,
    isCheckmarkRead: isCheckmarkRead,
    isGroup: isGroup,
    draft: draft,
  );
}

enum MessageReceiptStatus { sending, sent, delivered, read }

class ChatMessage {
  final String id;
  final String? senderName;
  final String? senderAvatar;
  final String text;
  final String timestamp;
  final bool isMe;
  final bool hasPhotos;
  final List<String> photoUrls;
  final Map<String, int> reactions;
  final String? singleReaction;
  final String? clientId;
  final String? replyToId;
  final bool isDeleted;
  final String? replyToSender;
  final String? replyToText;
  final MessageReceiptStatus status;
  final bool isVoiceNote;
  final String? voiceDuration;

  // Keep the same row mounted when a send receives its server ID.
  String get timelineId =>
      isMe && clientId?.isNotEmpty == true ? clientId! : id;

  const ChatMessage({
    required this.id,
    this.senderName,
    this.senderAvatar,
    required this.text,
    this.timestamp = '',
    required this.isMe,
    this.hasPhotos = false,
    this.photoUrls = const [],
    this.reactions = const {},
    this.singleReaction,
    this.clientId,
    this.replyToId,
    this.isDeleted = false,
    this.replyToSender,
    this.replyToText,
    this.status = MessageReceiptStatus.read,
    this.isVoiceNote = false,
    this.voiceDuration,
  });

  ChatMessage copyWith({
    String? id,
    String? senderName,
    String? senderAvatar,
    String? text,
    String? timestamp,
    bool? isMe,
    bool? hasPhotos,
    List<String>? photoUrls,
    Map<String, int>? reactions,
    String? singleReaction,
    bool clearSingleReaction = false,
    String? replyToSender,
    String? replyToText,
    MessageReceiptStatus? status,
    bool? isVoiceNote,
    String? voiceDuration,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      senderName: senderName ?? this.senderName,
      senderAvatar: senderAvatar ?? this.senderAvatar,
      text: text ?? this.text,
      timestamp: timestamp ?? this.timestamp,
      isMe: isMe ?? this.isMe,
      hasPhotos: hasPhotos ?? this.hasPhotos,
      photoUrls: photoUrls ?? this.photoUrls,
      reactions: reactions ?? this.reactions,
      singleReaction: clearSingleReaction
          ? null
          : (singleReaction ?? this.singleReaction),
      clientId: clientId ?? (id != null && id != this.id ? this.id : null),
      replyToId: replyToId,
      isDeleted: isDeleted,
      replyToSender: replyToSender ?? this.replyToSender,
      replyToText: replyToText ?? this.replyToText,
      status: status ?? this.status,
      isVoiceNote: isVoiceNote ?? this.isVoiceNote,
      voiceDuration: voiceDuration ?? this.voiceDuration,
    );
  }
}
