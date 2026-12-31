/// Overlap two photo transfers. The second upload waits for `previous`
/// before publishing, so a faster transfer cannot reorder the conversation.
/// Videos and other large files keep their single-file memory budget.
Future<void> transferAlbum<T>(
  List<T> items, {
  required bool Function(T) isPhoto,
  required Future<void> Function(T item, Future<void>? previous) transfer,
}) async {
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    if (i + 1 < items.length && isPhoto(item) && isPhoto(items[i + 1])) {
      final first = transfer(item, null);
      i++;
      await Future.wait([first, transfer(items[i], first)]);
    } else {
      await transfer(item, null);
    }
  }
}
