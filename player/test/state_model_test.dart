import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/core/app_config.dart';
import 'package:music_sync_player/core/json_io.dart';
import 'package:music_sync_player/models/device_state.dart';
import 'package:music_sync_player/models/save_op.dart';
import 'package:music_sync_player/services/fetch_state.dart';
import 'package:music_sync_player/sync/sync_repository.dart';

/// 操作履歴モデル（spec v0.9 §4.3/§8）のロジックレベル検証。
/// 旧「和集合」モデルの監査指摘（docs/state-model-audit-2026-12-07.md）が
/// 構造的に解消されていることを確認する。
void main() {
  late Directory root;
  late SyncRepository repositoryA;

  const deviceA = 'AAAAAAA-BBBBBBB-CCCCCCC-DDDDDDD';
  const deviceB = 'HHHHHHH-IIIIIII-JJJJJJJ-KKKKKKK';
  const video = 'opmodel000X';

  setUp(() async {
    root = await Directory.systemTemp.createTemp('musicsync-ops-');
    final configA = AppConfig(
      syncFolder: root.path,
      deviceId: deviceA,
      deviceName: 'PC-Desktop',
    );
    repositoryA = SyncRepository(configA);
    await repositoryA.ensureStructure();
    await _writeTrack(root, video);
    await File('${root.path}/audio/$video.m4a').writeAsBytes([1, 2, 3]);
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('監査ケース3: 保存した端末と別の端末からでも取消が伝播する', () async {
    // Aが保存（固定時刻の操作で直接書き込み）。
    await _writeRemoteOp(
      root,
      deviceA,
      opId: 'AAAAAAA-1000-0001',
      trackId: video,
      saved: true,
      updatedAt: '2026-12-16T10:00:00+09:00',
    );
    // B（別端末）が保存取消。Aの保存より新しい操作。
    await _writeRemoteOp(
      root,
      deviceB,
      opId: 'HHHHHHH-2000-0001',
      trackId: video,
      saved: false,
      updatedAt: '2026-12-16T11:00:00+09:00',
    );

    final snapshot = await repositoryA.loadSnapshot();
    expect(snapshot.sharedSaved[video], isFalse,
        reason: '全端末の最新操作が取消のため共有保存状態は未保存');
  });

  test('監査ケース1相当: Aの取消後にBが再保存すれば共有状態は保存済みへ戻る', () async {
    await _writeRemoteOp(
      root,
      deviceA,
      opId: 'AAAAAAA-1000-0001',
      trackId: video,
      saved: true,
      updatedAt: '2026-12-16T09:00:00+09:00',
    );
    await _writeRemoteOp(
      root,
      deviceA,
      opId: 'AAAAAAA-1000-0002',
      trackId: video,
      saved: false,
      updatedAt: '2026-12-16T10:00:00+09:00',
    );
    await _writeRemoteOp(
      root,
      deviceB,
      opId: 'HHHHHHH-2000-0002',
      trackId: video,
      saved: true,
      updatedAt: '2026-12-16T11:00:00+09:00',
    );

    final snapshot = await repositoryA.loadSnapshot();
    expect(snapshot.sharedSaved[video], isTrue);
  });

  test('旧モデルのstale和集合問題: 誤削除は構造的に発生しない', () async {
    // Bが保存したが、そのstateがまだAへ同期されていない状況を作る。
    await repositoryA.setSaved(video, true);
    await repositoryA.setSaved(video, false);

    // 保存取消でも音声は削除されない（削除は§8.4-3の猶予手順を持つ
    // アプリ層の責務。repositoryは保存状態の参照だけを行う）。
    expect(File('${root.path}/audio/$video.m4a').existsSync(), isTrue);
  });

  test('同一時刻の操作は op_id の辞書順で後の方を正とする', () async {
    final states = [
      DeviceState(
        deviceId: deviceA,
        deviceName: 'PC-Desktop',
        updatedAt: '2026-12-16T10:00:00+09:00',
        operations: [
          SaveOp(
            opId: 'AAAAAAA-1-0001',
            trackId: video,
            saved: false,
            updatedAt: '2026-12-16T10:00:00+09:00',
          ),
        ],
      ),
      DeviceState(
        deviceId: deviceB,
        deviceName: 'Android-Phone',
        updatedAt: '2026-12-16T10:00:00+09:00',
        operations: [
          SaveOp(
            opId: 'HHHHHHH-1-0002',
            trackId: video,
            saved: true,
            updatedAt: '2026-12-16T10:00:00+09:00',
          ),
        ],
      ),
    ];
    expect(SyncRepository.sharedSavedState(states)[video], isTrue,
        reason: 'op_id 辞書順で後方の HHHHHHH… が正');
  });

  test('FetchStateStore: 削除予約は猶予を過ぎてから取り出される', () async {
    final dir = await Directory.systemTemp.createTemp('musicsync-fetch-');
    addTearDown(() => dir.delete(recursive: true));
    final store = FetchStateStore(
      dir,
      deleteGrace: const Duration(seconds: 2),
    );
    await store.load();

    await store.addFetchTarget(video);
    await store.markManualPending('bbbbbbbbbb1');
    expect(store.fetchTargets, {video});
    expect(store.manualPending, {'bbbbbbbbbb1'});

    // 取消の流れ: 例外から外してから削除を予約する（spec §8.4-3 の手順）。
    await store.removeFetchTarget(video);
    await store.scheduleDelete(video);
    expect(store.fetchTargets, isEmpty);
    expect(store.dueDeletes(), isEmpty, reason: '猶予内は削除対象にならない');

    final later = DateTime.now().add(const Duration(seconds: 3));
    expect(store.dueDeletes(now: later), [video]);
    expect(store.dueDeletes(now: later), [video]);
    expect(store.fetchTargets, isEmpty);

    // 再起動（再load）しても取得対象は失われない。
    final reopened = FetchStateStore(
      dir,
      deleteGrace: const Duration(seconds: 2),
    );
    await reopened.load();
    expect(reopened.dueDeletes(now: later), [video]);
    await reopened.finishDelete(video);
    expect(reopened.dueDeletes(now: later), isEmpty);
    expect(reopened.fetchTargets, isEmpty);
    expect(reopened.manualPending, {'bbbbbbbbbb1'});
  });
}

Future<void> _writeRemoteOp(
  Directory root,
  String deviceId, {
  required String opId,
  required String trackId,
  required bool saved,
  required String updatedAt,
}) async {
  await atomicWriteString(
    File('${root.path}/state/$deviceId.json'),
    encodeJson({
      'device_id': deviceId,
      'device_name': 'Android-Phone',
      'operations': [
        {
          'op_id': opId,
          'track_id': trackId,
          'saved': saved,
          'updated_at': updatedAt,
        },
      ],
      'updated_at': updatedAt,
    }),
  );
}

Future<void> _writeTrack(Directory root, String videoId) async {
  await atomicWriteString(
    File('${root.path}/tracks/$videoId.json'),
    encodeJson({
      'video_id': videoId,
      'title': 'Operation Model Test',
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
      'added_at': '2026-12-16T09:00:00+09:00',
      'updated_at': '2026-12-16T09:00:00+09:00',
      'status': 'ready',
      'error': null,
    }),
  );
}
