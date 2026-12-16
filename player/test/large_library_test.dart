import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/core/app_config.dart';
import 'package:music_sync_player/core/json_io.dart';
import 'package:music_sync_player/sync/sync_repository.dart';

/// フェーズ5 §6「大きなライブラリでも一覧表示と検索が極端に遅くならない」の計測。
/// 500曲分のtracks JSONを生成してloadSnapshotと絞り込みを測定する。
void main() {
  test('500曲のライブラリを読み込める（目安: loadSnapshot 3秒未満）', () async {
    final root = await Directory.systemTemp.createTemp('musicsync-large-');
    addTearDown(() => root.delete(recursive: true));
    final config = AppConfig(
      syncFolder: root.path,
      deviceId: 'AAAAAAA-BBBBBBB-CCCCCCC-DDDDDDD',
      deviceName: 'PC-Desktop',
    );
    final repository = SyncRepository(config);
    await repository.ensureStructure();

    const count = 500;
    final sw = Stopwatch()..start();
    for (var i = 0; i < count; i++) {
      final videoId = 'large${i.toString().padLeft(6, '0')}';
      await atomicWriteString(
        File('${root.path}/tracks/$videoId.json'),
        encodeJson(_trackJson(videoId, i)),
      );
    }
    final writeSec = sw.elapsedMilliseconds / 1000;
    sw.reset();

    final snapshot = await repository.loadSnapshot(sweep: false);
    final loadSec = sw.elapsedMilliseconds / 1000;
    expect(snapshot.tracks.length, count);

    sw.reset();
    final query = 'track 123'.toLowerCase();
    final filtered = snapshot.tracks
        .where((t) =>
            t.title.toLowerCase().contains(query) ||
            (t.artist ?? '').toLowerCase().contains(query))
        .toList();
    final filterSec = sw.elapsedMilliseconds / 1000;
    expect(filtered, isNotEmpty);

    // 保存状態の和集合算出も含めて時間を報告
    // ignore: avoid_print
    print(
      'large library: write=${writeSec.toStringAsFixed(2)}s '
      'loadSnapshot=${loadSec.toStringAsFixed(2)}s '
      'filter=$filterSec}s tracks=${snapshot.tracks.length}',
    );
    expect(loadSec, lessThan(3.0),
        reason: '500曲のloadSnapshotが3秒を超えたら要改善');
  });
}

Map<String, dynamic> _trackJson(String videoId, int index) => {
      'video_id': videoId,
      'title': 'Track $index',
      'artist': 'Artist ${index % 20}',
      'album': 'Album ${index % 10}',
      'album_artist': 'Album Artist ${index % 10}',
      'track_number': (index % 99) + 1,
      'year': 2020 + (index % 6),
      'genre': null,
      'duration_sec': 180 + (index % 120),
      'source_url': 'https://www.youtube.com/watch?v=$videoId',
      'thumbnail_url': null,
      'audio_file': 'audio/$videoId.m4a',
      'musicbrainz': null,
      'metadata_source': 'youtube',
      'added_by': 'PC-Desktop',
      'added_at': '2026-12-01T10:00:00+09:00',
      'updated_at': '2026-12-01T10:00:00+09:00',
      'status': 'ready',
      'error': null,
    };
