import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/core/json_io.dart';
import 'package:music_sync_player/sync/conflict_resolver.dart';

void main() {
  test('newer updated_at wins and the conflict copy is removed', () async {
    final root = await Directory.systemTemp.createTemp('musicsync-conflict-');
    addTearDown(() => root.delete(recursive: true));
    final tracks = Directory('${root.path}/tracks');
    await tracks.create(recursive: true);
    final canonical = File('${tracks.path}/dQw4w9WgXcQ.json');
    final conflict = File(
      '${tracks.path}/dQw4w9WgXcQ.sync-conflict-20261204-120000-ABCDEFG.json',
    );
    await atomicWriteString(
      canonical,
      encodeJson({
        'playlist_id': 'x',
        'updated_at': '2026-12-04T10:00:00+09:00',
        'track_ids': ['a'],
      }),
    );
    await atomicWriteString(
      conflict,
      encodeJson({
        'playlist_id': 'x',
        'updated_at': '2026-12-04T11:00:00+09:00',
        'track_ids': ['a', 'b'],
      }),
    );

    final log = await sweepConflicts(root);

    expect(log, isNotEmpty);
    expect(await conflict.exists(), isFalse);
    final resolved = decodeJsonObject(
      await canonical.readAsString(),
      canonical.path,
    );
    expect(resolved['updated_at'], '2026-12-04T11:00:00+09:00');
    expect(resolved['track_ids'], ['a', 'b']);
  });

  test('ready status wins when timestamps are identical', () {
    final current = {
      'updated_at': '2026-12-04T10:00:00+09:00',
      'status': 'failed',
      'track_ids': ['a', 'b'],
    };
    final other = {
      'updated_at': '2026-12-04T10:00:00+09:00',
      'status': 'ready',
      'track_ids': ['a'],
    };
    expect(identical(pickConflictWinner(current, other, 'tracks'), other), isTrue);
  });

  test('element count then writer name break ties deterministically', () {
    final current = {
      'updated_at': '2026-12-04T10:00:00+09:00',
      'status': 'ready',
      'track_ids': ['a', 'b'],
      'updated_by': 'A',
    };
    final other = {
      'updated_at': '2026-12-04T10:00:00+09:00',
      'status': 'ready',
      'track_ids': ['a'],
      'updated_by': 'B',
    };
    expect(identical(pickConflictWinner(current, other, 'playlists'), current),
        isTrue);
  });
}
