import 'package:flutter/material.dart';

import '../../features/chat/presentation/providers/chat_provider.dart'
    show ChatMessage;
import '../../features/chat/presentation/widgets/audio_bubble.dart';
import '../../features/chat/presentation/widgets/image_bubble.dart';
import '../../features/chat/presentation/widgets/rich_attachment_bubbles.dart';
import 'imessage_bubble.dart';
import 'stacked_media_cards.dart';

/// The timeline supplies stacks. The reply wall shows individual attachments.
Widget? buildChatMedia(
  ChatMessage? message, {
  required bool isMe,
  required bool isGroup,
  required List<ChatMessage> allMessages,
  List<ChatMessage>? stack,
}) {
  if (message == null || message.isDeleted) return null;
  final id = message.id;
  if (message.isStackableMedia) {
    if (stack != null && albumDisplayCount(stack) > 1) {
      return StackedMediaCards(messages: stack, isMe: isMe);
    }
    final tileId = message.timelineId;
    final imageId = isGroup && !isMe ? message.mediaUrl ?? id : tileId;
    final single = message.isVideo
        ? FileBubble(key: ValueKey('vid_$tileId'), msg: message, isMe: isMe)
        : ImageBubble(key: ValueKey('img_$imageId'), msg: message, isMe: isMe);
    return ClipPath(
      clipper: IMessageBubbleClipper(isMe: isMe, showTail: true),
      child: single,
    );
  }
  if (message.isAudio) {
    return AudioBubble(key: ValueKey('audio_$id'), msg: message, isMe: isMe);
  }
  if (message.isFile) return FileBubble(msg: message, isMe: isMe);
  if (message.isLocation) return LocationBubble(msg: message, isMe: isMe);
  if (message.isPoll) {
    return PollBubble(msg: message, allMessages: allMessages, isMe: isMe);
  }
  return null;
}
