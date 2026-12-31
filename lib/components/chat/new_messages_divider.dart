import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../models/chat_models.dart';

/// Capture the inbox badge before opening the chat clears it. Anchor to
/// message IDs so pagination, new arrivals and receipt changes can't move it.
class UnreadBoundary {
  int _count = 0;
  String? _latest;
  String? _first;

  void capture(int count, String? latest) {
    if (count <= 0 || _first != null || _count > 0) return;
    _count = count;
    _latest = latest;
  }

  int indexIn(List<ChatMessage> rows) {
    if (_first != null) {
      return rows.lastIndexWhere((row) => row.id == _first && !row.isDeleted);
    }
    if (_count == 0 || rows.isEmpty) return -1;
    final end = _latest == null || _latest!.isEmpty
        ? rows.length - 1
        : rows.lastIndexWhere((row) => row.id == _latest);
    var remaining = _count;
    for (var i = end; i >= 0; i--) {
      if (rows[i].isMe || rows[i].isDeleted) continue;
      if (--remaining == 0) {
        _first = rows[i].id;
        _count = 0;
        _latest = null;
        return i;
      }
    }
    // The boundary may be on an older page or still syncing.
    return -1;
  }
}

class NewMessagesDivider extends StatelessWidget {
  const NewMessagesDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final color = context.colors.primary;
    final line = Expanded(child: Divider(color: color.withValues(alpha: .4)));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          line,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              'New messages',
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          line,
        ],
      ),
    );
  }
}
