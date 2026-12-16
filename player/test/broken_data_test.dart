import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/core/app_config.dart';
import 'package:music_sync_player/core/json_io.dart';
import 'package:music_sync_player/sync/sync_repository.dart';

/// フェーズ5 §4「JSON競合と壊れたデータ」のマトリクス:
/// 壊れたJSON・必須項目不足・未知項目・欠けたファイルがあっても
/// アプリ全体はクラッシュせず、他の曲は通常どおり使えることを検証する。
void main() {
  late Directory root;
  late SyncRepository repository;

  const device = 'AAAAAAA-BBBBBBB-CCCCCCC-DDDDDDD';

  setUp(() async {
    root = await Directory.systemTemp.createTemp('musicsync-broken-');
    final config = AppConfig(
      syncFolder: root.path,
      deviceId: device,
      deviceName: 'PC-Desktop',
    );
    repository = SyncRepository(config);
    await repository.ensureStructure();
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('壊れたJSON・必須項目不足・未知項目を含むライブラリを読み込める', () async {
    // 正常曲
    await _writeTrack(root, 'goodtrack01', title: '正常曲');
    // 破損JSON（パース不能）
    await File('${root.path}/tracks/brokenparse1.json')
        .writeAsString('{ broken', encoding: utf8);
    // 必須項目不足（duration_sec 欠落）
    await _writeRawTrack(root, 'baddurati01', {
      'video_id': 'baddurati01',
      'title': '期間不明',
      'source_url': 'https://www.youtube.com/watch?v=baddurati01',
      'audio_file': 'audio/baddurati01.m4a',
      'added_by': 'X',
      'added_at': '2026-12-07T09:00:00+09:00',
      'status': 'ready',
    });
    // 未知項目を含む曲（前方互換: 未知フィールドは保持されたまま読める）
    final extraJson = _trackJson('futuretrk01');
    extraJson['unknown_future_field'] = {'x': 1};
    await _writeRawTrack(root, 'futuretrk01', extraJson);

    final snapshot = await repository.loadSnapshot(sweep: false);

    expect(snapshot.tracks.length, 2);
    expect(snapshot.tracks.map((t) => t.videoId),
        containsAll(['goodtrack01', 'futuretrk01']));
    expect(snapshot.warnings.length, 2,
        reason: '破損1件+形式不正1件の警告が出る');
    // 未知項目はextraに保持され、書き戻しても失われない
    final future = snapshot.tracks.firstWhere((t) => t.videoId == 'futuretrk01');
    expect(future.extra.containsKey('unknown_future_field'), isTrue);
  });

  test('音声欠け・曲JSON欠け・サムネ欠けの組合せでも一覧は崩れない', () async {
    await _writeTrack(root, 'hasaudio001', title: '音源あり');
    await File('${root.path}/audio/hasaudio001.m4a').writeAsBytes([1]);
    await _writeTrack(root, 'noaudio0001', title: '音源なし');
    // 音声だけあって曲JSONが無い（孤児音声）→ 一覧には出ないが例外も出ない
    await File('${root.path}/audio/orphanaud01.m4a').writeAsBytes([1]);
    // サムネだけ無い曲
    await _writeTrack(root, 'nothumb0001', title: 'サムネなし');
    await File('${root.path}/audio/nothumb0001.m4a').writeAsBytes([1]);

    final snapshot = await repository.loadSnapshot(sweep: false);
    expect(snapshot.tracks.length, 3);
    expect(await repository.audioExists('hasaudio001'), isTrue);
    expect(await repository.audioExists('noaudio0001'), isFalse);
    expect(await repository.audioExists('nothumb0001'), isTrue);
    expect(await repository.thumbsExist('nothumb0001'), isFalse);
  });

  test('存在しない曲IDを参照するプレイリストは表示を壊さず、参照を除去できる', () async {
    await _writeTrack(root, 'realtrack01', title: '実在曲');
    final playlist = await repository.createPlaylist(
      name: '欠落参照',
      trackIds: ['realtrack01', 'ghosttrck01'],
    );
    final snapshot = await repository.loadSnapshot(sweep: false);
    final loaded = snapshot.playlistsById[playlist.playlistId]!;
    expect(loaded.trackIds, ['realtrack01', 'ghosttrck01']);
    // tracksByIdには実在曲のみ（表示側はこれを「先行登録」として扱う）
    expect(snapshot.tracksById.containsKey('ghosttrck01'), isFalse);

    // 除去操作
    final updated = await repository.updatePlaylist(
      loaded,
      trackIds: loaded.trackIds.where((id) => id != 'ghosttrck01').toList(),
    );
    expect(updated.trackIds, ['realtrack01']);
  });

  test('壊れたプレイリスト・state・queueも警告扱いで読み飛ばされる', () async {
    await _writeTrack(root, 'goodtrack02', title: '正常曲2');
    await File('${root.path}/playlists/brokenplst.json')
        .writeAsString('not-json', encoding: utf8);
    await File('${root.path}/playlists/_reserved.json')
        .writeAsString('{}', encoding: utf8);
    await File('${root.path}/state/brokenstate.json')
        .writeAsString('###', encoding: utf8);
    await File('${root.path}/queue/brokenqueue.json')
        .writeAsString('@@@', encoding: utf8);
    await File('${root.path}/queue/_example.json').writeAsString('{}');

    final snapshot = await repository.loadSnapshot(sweep: false);
    expect(snapshot.tracks.length, 1);
    expect(snapshot.playlists, isEmpty);
    // _予約ファイルは無視され、壊れた3ファイル分の警告が出る
    final warningText = snapshot.warnings.join('\n');
    expect(warningText, contains('brokenplst'));
    expect(warningText, contains('brokenstate'));
    expect(warningText, contains('brokenqueue'));
    expect(warningText, isNot(contains('_reserved')));
  });

  test('同じvideo_idのキューを二重投入しても冪等（既存リクエストを返す）', () async {
    final first = await repository.enqueueTrack(
      'https://www.youtube.com/watch?v=dupcheck0001',
    );
    expect(first.duplicate, isFalse);
    final second = await repository.enqueueTrack(
      'https://youtu.be/dupcheck0001',
    );
    expect(second.duplicate, isTrue);
    expect(second.request.requestId, first.request.requestId);
  });
}

Map<String, dynamic> _trackJson(String videoId) => {
      'video_id': videoId,
      'title': 'Track $videoId',
      'artist': 'Tester',
      'album': null,
      'album_artist': null,
      'track_number': null,
      'year': null,
      'genre': null,
      'duration_sec': 213,
      'source_url': 'https://www.youtube.com/watch?v=$videoId',
      'thumbnail_url': null,
      'audio_file': 'audio/$videoId.m4a',
      'musicbrainz': null,
      'metadata_source': 'youtube',
      'added_by': 'PC-Desktop',
      'added_at': '2026-12-07T09:00:00+09:00',
      'updated_at': '2026-12-07T09:00:00+09:00',
      'status': 'ready',
      'error': null,
    };

Future<void> _writeRawTrack(
  Directory root,
  String videoId,
  Map<String, dynamic> json,
) async {
  await atomicWriteString(
    File('${root.path}/tracks/$videoId.json'),
    encodeJson(json),
  );
}

Future<void> _writeTrack(
  Directory root,
  String videoId, {
  required String title,
}) async {
  final json = _trackJson(videoId);
  json['title'] = title;
  await _writeRawTrack(root, videoId, json);
}
