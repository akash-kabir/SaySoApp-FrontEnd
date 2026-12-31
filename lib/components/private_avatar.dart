import 'dart:typed_data';

import '../services/api/api_service.dart';

Future<Uint8List> fetchPrivateAvatar(String reference) async {
  final path = reference.substring('sayso-avatar:'.length);
  if (!RegExp(r'^[0-9a-f-]{36}/[0-9a-f-]{36}$').hasMatch(path)) {
    throw const FormatException();
  }
  final res = await ApiService.get('/users/avatar/$path');
  if (res.statusCode != 200) throw StateError('Avatar unavailable');
  return res.bodyBytes;
}
