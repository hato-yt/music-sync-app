import 'dart:io';

import '../core/time.dart';

String devicePrefix(String deviceId) {
  final trimmed = deviceId.trim();
  return trimmed.isEmpty ? 'unknown' : trimmed.substring(0, trimmed.length < 7 ? trimmed.length : 7);
}

/// request_id / local playlist_id generation (spec §5.3 / §5.4).
Future<String> generateUniqueId(Directory directory, String deviceId) async {
  final prefix = devicePrefix(deviceId);
  await directory.create(recursive: true);
  for (var attempt = 0; attempt < 100; attempt++) {
    final id =
        '$prefix-${DateTime.now().millisecondsSinceEpoch}-${randomHex(4)}';
    if (!await File('${directory.path}/$id.json').exists()) {
      return id;
    }
  }
  throw StateError('一意なIDを生成できませんでした');
}
