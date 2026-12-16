import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/json_io.dart';
import '../core/time.dart';

final RegExp _conflictPattern =
    RegExp(r'^(.+)\.sync-conflict-\d{8}-\d{6}-[A-Z0-9]+\.json$');

/// Resolves Syncthing conflict copies in tracks/, playlists/ and queue/
/// following spec §10. Returns human-readable log lines.
Future<List<String>> sweepConflicts(Directory syncFolder) async {
  final log = <String>[];
  for (final subdir in const ['tracks', 'playlists', 'queue']) {
    final directory = Directory(p.join(syncFolder.path, subdir));
    if (!await directory.exists()) {
      continue;
    }
    final files = await directory
        .list()
        .where((entity) => entity is File)
        .cast<File>()
        .where((file) => _conflictPattern.hasMatch(p.basename(file.path)))
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));

    for (final conflict in files) {
      final match = _conflictPattern.firstMatch(p.basename(conflict.path));
      if (match == null) {
        continue;
      }
      final canonical =
          File(p.join(directory.path, '${match.group(1)}.json'));
      final other = tryReadJsonObject(conflict);
      if (other == null) {
        await deleteIfExists(conflict);
        log.add('読み取れない競合コピーを削除: ${p.basename(conflict.path)}');
        continue;
      }
      final current = tryReadJsonObject(canonical);
      if (current == null) {
        await atomicWriteString(canonical, encodeJson(other));
        await deleteIfExists(conflict);
        log.add(
          '正規ファイルが無いため競合コピーを採用: ${p.basename(conflict.path)} → ${p.basename(canonical.path)}',
        );
        continue;
      }
      final winner = pickConflictWinner(current, other, subdir);
      if (identical(winner, other)) {
        await atomicWriteString(canonical, encodeJson(other));
        log.add(
          '競合コピーを正として採用（新しい方）: ${p.basename(conflict.path)} → ${p.basename(canonical.path)}',
        );
      } else {
        log.add(
          '競合コピーを削除（正規ファイルが新しい）: ${p.basename(conflict.path)}',
        );
      }
      await deleteIfExists(conflict);
    }
  }
  return log;
}

/// Returns either [current] or [other] by identity so callers can tell which
/// JSON object won even when values are equal.
Map<String, dynamic> pickConflictWinner(
  Map<String, dynamic> current,
  Map<String, dynamic> other,
  String subdir,
) {
  final timestampKey = subdir == 'queue' ? 'processed_at' : 'updated_at';
  var comparison = compareTimestamp(current, other, timestampKey);
  if (comparison == 0 && timestampKey == 'processed_at') {
    comparison = compareTimestamp(current, other, 'updated_at');
  }
  if (comparison != 0) {
    return comparison > 0 ? current : other;
  }

  final currentDone = _isDone(current);
  final otherDone = _isDone(other);
  if (currentDone != otherDone) {
    return currentDone ? current : other;
  }

  final currentCount = _elementCount(current);
  final otherCount = _elementCount(other);
  if (currentCount != otherCount) {
    return currentCount > otherCount ? current : other;
  }

  final currentWriter = _writerName(current);
  final otherWriter = _writerName(other);
  final writerComparison = currentWriter.compareTo(otherWriter);
  if (writerComparison != 0) {
    return writerComparison > 0 ? current : other;
  }
  return current;
}

bool _isDone(Map<String, dynamic> data) {
  final status = data['status'];
  return status == 'ready' || status == 'done';
}

int _elementCount(Map<String, dynamic> data) {
  for (final key in const ['track_ids', 'saved_tracks']) {
    final value = data[key];
    if (value is List) {
      return value.length;
    }
  }
  return data.length;
}

String _writerName(Map<String, dynamic> data) {
  for (final key in const [
    'updated_by',
    'added_by',
    'created_by',
    'requested_by',
  ]) {
    final value = data[key];
    if (value is String && value.isNotEmpty) {
      return value;
    }
  }
  return '';
}
