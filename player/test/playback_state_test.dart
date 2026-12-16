import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/services/playback_state.dart';

/// S4実装: 再生キュー・再生位置の永続化（PlaybackStateStore）の検証。
/// PlayerService本体（just_audio依存）は実機/実デスクトップでの確認対象。
void main() {
  late Directory root;
  late PlaybackStateStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('musicsync-playback-');
    store = PlaybackStateStore(root);
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  PlaybackState sampleState() => PlaybackState(
        tracks: const [
          StoredTrack(
              videoId: 'aaaaaaaaaa1',
              title: '曲1',
              artist: 'アーティスト1',
              album: 'アルバム1'),
          StoredTrack(
              videoId: 'bbbbbbbbbb1', title: '曲2', artist: '', album: ''),
        ],
        index: 1,
        positionMs: 63400,
        savedAt: '2026-12-11T18:00:00+09:00',
      );

  test('保存→読込のラウンドトリップ', () async {
    await store.save(sampleState());
    final loaded = await store.load();
    expect(loaded, isNotNull);
    expect(loaded!.tracks.length, 2);
    expect(loaded.tracks[0].videoId, 'aaaaaaaaaa1');
    expect(loaded.tracks[0].title, '曲1');
    expect(loaded.tracks[1].artist, isEmpty);
    expect(loaded.index, 1);
    expect(loaded.positionMs, 63400);
  });

  test('破損・不在ファイルはnullを返し、アプリは続行できる', () async {
    expect(await store.load(), isNull);
    await File('${root.path}/playback_state.json')
        .writeAsString('{ broken', encoding: utf8);
    expect(await store.load(), isNull);
  });

  test('範囲外のindex・負の再生位置は正規化される', () async {
    final state = PlaybackState(
      tracks: const [
        StoredTrack(videoId: 'cccccccccc1', title: 'x', artist: '', album: ''),
      ],
      index: 99,
      positionMs: -5,
      savedAt: '',
    );
    final loaded = PlaybackState.fromJson(state.toJson());
    expect(loaded!.index, 0);
    expect(loaded.positionMs, 0);
  });

  test('video_idが空の曲は読み込み時に除外され、空になったら状態を返さない', () async {
    final json = sampleState().toJson();
    (json['tracks'] as List).add({'video_id': '', 'title': 'invalid'});
    final loaded = PlaybackState.fromJson(json);
    expect(loaded!.tracks.length, 2);

    final emptyJson = {
      'tracks': [
        {'video_id': ''}
      ],
      'index': 0,
      'position_ms': 0,
    };
    expect(PlaybackState.fromJson(emptyJson), isNull);
  });

  test('全曲再生不能時のクリア導線: clearでファイルが消える', () async {
    await store.save(sampleState());
    expect(await store.file.exists(), isTrue);
    await store.clear();
    expect(await store.file.exists(), isFalse);
  });

  test('保存はアトミック（.tmp経由）で書かれる', () async {
    await store.save(sampleState());
    final tmp = File('${store.file.path}.tmp');
    expect(await store.file.exists(), isTrue);
    expect(await tmp.exists(), isFalse);
    final text = await store.file.readAsString();
    expect(text.endsWith('\n'), isTrue);
    expect(text.contains('position_ms'), isTrue);
  });

  test('ループ・シャッフル設定のラウンドトリップ', () async {
    final state = PlaybackState(
      tracks: sampleState().tracks,
      index: 0,
      positionMs: 0,
      savedAt: '',
      loop: 'one',
      shuffle: true,
    );
    await store.save(state);
    final loaded = await store.load();
    expect(loaded!.loop, 'one');
    expect(loaded.shuffle, isTrue);
  });

  test('旧形式・不正値はデフォルト（loop=none, shuffle=false）に正規化', () {
    final json = sampleState().toJson();
    json.remove('loop');
    json.remove('shuffle');
    final legacy = PlaybackState.fromJson(json);
    expect(legacy!.loop, 'none');
    expect(legacy.shuffle, isFalse);

    final invalid = sampleState().toJson();
    invalid['loop'] = 'xxx';
    invalid['shuffle'] = 'yes';
    final normalized = PlaybackState.fromJson(invalid);
    expect(normalized!.loop, 'none');
    expect(normalized.shuffle, isFalse);
  });
}
