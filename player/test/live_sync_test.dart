import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/core/app_config.dart';
import 'package:music_sync_player/core/json_io.dart';
import 'package:music_sync_player/sync/sync_repository.dart';

/// 実Syncthing 2ノード（/tmp/opencode/phase5）を使った統合テスト。
/// `flutter test test/live_sync_test.dart --dart-define=LIVE_SYNC=1` のときのみ実行。
void main() {
  const liveFlag = bool.fromEnvironment('LIVE_SYNC');
  if (!liveFlag) {
    return;
  }

  late Directory rootA;
  late Directory rootB;
  late SyncRepository repoA;
  late SyncRepository repoB;

  setUpAll(() {
    rootA = Directory('/tmp/opencode/phase6/sync-a');
    rootB = Directory('/tmp/opencode/phase6/sync-b');
    repoA = SyncRepository(AppConfig(
      syncFolder: rootA.path,
      deviceId: '3SWSBHC-PC00001-AAAAAAA-BBBBBBB',
      deviceName: 'TestPC',
    ));
    repoB = SyncRepository(AppConfig(
      syncFolder: rootB.path,
      deviceId: 'J3KG7H4-AND0001-CCCCCCC-DDDDDDD',
      deviceName: 'TestAndroid',
    ));
  });

  test('Bでの保存タップ→A側音源がBへ自動取得される（操作履歴モデル）', () async {
    const video = 'livetest001';
    final created = <File>[];
    try {
      final trackJson = _trackJson(video);
      final trackFile = File('${rootA.path}/tracks/$video.json');
      final audioFile = File('${rootA.path}/audio/$video.m4a');
      final thumbFile = File('${rootA.path}/thumbs/$video.jpg');
      await atomicWriteString(trackFile, encodeJson(trackJson));
      await audioFile.writeAsBytes(List.filled(4096, 7));
      await thumbFile.writeAsBytes(List.filled(1024, 9));
      created..add(trackFile)..add(audioFile)..add(thumbFile);

      // A（PC・保管役）: 音声を既定除外しない管理ブロック（spec §9.2）。
      await repoA.regenerateStignore(const [], isKeeper: true);

      // B（Android）: 保存操作を追記し、取得対象として例外へ追加
      // （spec §8.2 のアプリ手順: setSaved → 例外反映）。
      await repoB.setSaved(video, true);
      await repoB.regenerateStignore([video], isKeeper: false);

      final bAudio = File('${rootB.path}/audio/$video.m4a');
      final arrived = await _waitFor(
          () => bAudio.existsSync(), const Duration(seconds: 30));
      expect(arrived, isTrue, reason: 'Bへ音源が自動取得されること');
      expect(
        await _waitFor(
          () => File('${rootB.path}/tracks/$video.json').existsSync(),
          const Duration(seconds: 15),
        ),
        isTrue,
        reason: '曲メタデータも伝播していること',
      );

      // Bの保存操作（state）がAへ伝播し、Aから見た共有保存状態も保存済みになる。
      // stateファイルは累積履歴のため、Aが最新の保存操作を受け取った時点で
      // 共有保存状態が保存済みに反転することを待つ。
      final sharedAtA = await _waitFor(
        () async {
          final snapshot = await repoA.loadSnapshot();
          return snapshot.sharedSaved[video] == true;
        },
        const Duration(seconds: 30),
      );
      expect(sharedAtA, isTrue,
          reason: 'Bの保存操作がAへ伝播し、Aから見た共有保存状態が保存済みになること');
    } finally {
      // 取消操作を追記して例外を外す。Bのローカル音声は除外中のため削除が
      // 伝播しない（＝保管コピーを守る性質）ので、直接掃除する。
      await repoB.setSaved(video, false);
      await repoB.regenerateStignore(const [], isKeeper: false);
      await repoA.setSaved(video, false);
      for (final file in created) {
        if (file.existsSync()) {
          await file.delete();
        }
      }
      final bAudio = File('${rootB.path}/audio/$video.m4a');
      if (bAudio.existsSync()) {
        await bAudio.delete();
      }
      final bTrack = File('${rootB.path}/tracks/$video.json');
      await _waitFor(() => !bTrack.existsSync(), const Duration(seconds: 15));
      final bThumb = File('${rootB.path}/thumbs/$video.jpg');
      if (bThumb.existsSync()) {
        await bThumb.delete();
      }
    }
  });

  test('Bから投入したqueueリクエストがAへ伝播する', () async {
    const video = 'liveque0001';
    File? queueFileB;
    try {
      final result = await repoB.enqueueTrack(
        'https://www.youtube.com/watch?v=$video',
      );
      expect(result.duplicate, isFalse);
      queueFileB = File('${rootB.path}/queue/${result.request.requestId}.json');

      final queueFileA =
          File('${rootA.path}/queue/${result.request.requestId}.json');
      final arrived = await _waitFor(
          () => queueFileA.existsSync(), const Duration(seconds: 30));
      expect(arrived, isTrue, reason: 'queueリクエストがA側へ届くこと');
    } finally {
      if (queueFileB != null && queueFileB.existsSync()) {
        await queueFileB.delete();
      }
    }
  });

  test('Bで作成したプレイリストがAへ伝播する', () async {
    final playlist = await repoB.createPlaylist(name: 'live-test-pl');
    try {
      final fileA =
          File('${rootA.path}/playlists/${playlist.playlistId}.json');
      final arrived = await _waitFor(
          () => fileA.existsSync(), const Duration(seconds: 30));
      expect(arrived, isTrue);
    } finally {
      await repoB.deletePlaylist(playlist.playlistId);
    }
  });

  test('監査ケース2: アプリ未起動時に届いた保存操作は手動取得待ち（音声は降りてこない）',
      () async {
    const video = 'offlinete01';
    final created = <File>[];
    try {
      await _seedTrackOnA(rootA, video);
      created.addAll(_trackFiles(rootA, video));
      // A（保管役）の管理ブロックには音声除外が無い。
      await repoA.regenerateStignore(const [], isKeeper: true);
      // アプリが閉じている間にAで保存操作が行われた（Bは知らない）。
      await repoA.setSaved(video, true);

      // Bには state（保存操作）が届くが、.stignore に例外が無いため音声は届かない。
      final bStateFile = File(
          '${rootB.path}/state/3SWSBHC-PC00001-AAAAAAA-BBBBBBB.json');
      final stateArrived = await _waitFor(
          () => bStateFile.existsSync(), const Duration(seconds: 30));
      expect(stateArrived, isTrue, reason: 'AのstateがBへ伝播すること');
      await Future<void>.delayed(const Duration(seconds: 8));
      expect(
        File('${rootB.path}/audio/$video.m4a').existsSync(),
        isFalse,
        reason: '例外なしではBへ音声が降りてこない（手動取得待ち相当）',
      );

      // ユーザーが手動取得をタップした想定: 例外を追加すると音声が届く。
      await repoB.setSaved(video, true);
      await repoB.regenerateStignore([video], isKeeper: false);
      final arrived = await _waitFor(() =>
          File('${rootB.path}/audio/$video.m4a').existsSync(),
          const Duration(seconds: 30));
      expect(arrived, isTrue, reason: '例外追加でBへ音声が取得されること');
    } finally {
      await _cleanupTrack(rootA, rootB, repoA, repoB, video, created);
    }
  });

  test('監査ケース3: スマホからの取消が両端末の共有保存状態を未保存へ揃える',
      () async {
    const video = 'canceltes01';
    final created = <File>[];
    try {
      await _seedTrackOnA(rootA, video);
      created.addAll(_trackFiles(rootA, video));
      await repoA.regenerateStignore(const [], isKeeper: true);
      await repoA.setSaved(video, true);
      await repoB.setSaved(video, true);
      await repoB.regenerateStignore([video], isKeeper: false);
      expect(
        await _waitFor(() =>
            File('${rootB.path}/audio/$video.m4a').existsSync(),
            const Duration(seconds: 30)),
        isTrue,
      );

      // B（保存した端末とは別端末の立場）で取消を伝播させる。
      await repoB.setSaved(video, false);
      final aUnsaved = await _waitFor(
        () async {
          final snapshot = await repoA.loadSnapshot();
          return snapshot.sharedSaved[video] != true;
        },
        const Duration(seconds: 30),
      );
      expect(aUnsaved, isTrue, reason: 'Aから見た共有保存状態が未保存になること');
      // A（保管役）の音声マスターは残る。
      expect(
        File('${rootA.path}/audio/$video.m4a').existsSync(),
        isTrue,
        reason: 'PC保管役は保存取消でも音声を保持する（spec §8.1-2）',
      );
    } finally {
      await _cleanupTrack(rootA, rootB, repoA, repoB, video, created);
    }
  });

  test('監査ケース4: アプリ未起動時に新曲が追加されても音声だけ先に同期されない',
      () async {
    const video = 'newtrack001';
    final created = <File>[];
    try {
      await _seedTrackOnA(rootA, video);
      created.addAll(_trackFiles(rootA, video));

      final trackArrived = await _waitFor(
        () => File('${rootB.path}/tracks/$video.json').existsSync(),
        const Duration(seconds: 30),
      );
      expect(trackArrived, isTrue, reason: '曲メタデータは伝播する');
      await Future<void>.delayed(const Duration(seconds: 8));
      expect(
        File('${rootB.path}/audio/$video.m4a').existsSync(),
        isFalse,
        reason: 'Bは音声を既定除外しているため音声だけは先に届かない',
      );
    } finally {
      await _cleanupTrack(rootA, rootB, repoA, repoB, video, created);
    }
  });

  test('監査ケース5: スマホ側の削除がPCの保管コピーへ伝播しない', () async {
    const video = 'keeperdel01';
    final created = <File>[];
    try {
      await _seedTrackOnA(rootA, video);
      created.addAll(_trackFiles(rootA, video));
      await repoA.regenerateStignore(const [], isKeeper: true);
      await repoA.setSaved(video, true);
      await repoB.setSaved(video, true);
      await repoB.regenerateStignore([video], isKeeper: false);
      expect(
        await _waitFor(() =>
            File('${rootB.path}/audio/$video.m4a').existsSync(),
            const Duration(seconds: 30)),
        isTrue,
      );

      // Bで保存取消: 例外を外し、除外の反映（猶予）を待ってからローカル削除する
      // （アプリの §8.4-3 手順: scheduleDelete → grace → 削除に相当）。
      await repoB.setSaved(video, false);
      await repoB.regenerateStignore(const [], isKeeper: false);
      await Future<void>.delayed(const Duration(seconds: 10));
      final bAudio = File('${rootB.path}/audio/$video.m4a');
      if (bAudio.existsSync()) {
        await bAudio.delete();
      }

      // Aの保管コピーは無傷のまま残る。
      await Future<void>.delayed(const Duration(seconds: 10));
      expect(
        File('${rootA.path}/audio/$video.m4a').existsSync(),
        isTrue,
        reason: '除外後に削除したBのローカルコピー削除はAへ伝播しない',
      );
    } finally {
      await _cleanupTrack(rootA, rootB, repoA, repoB, video, created);
    }
  });

  test('監査ケース5続き: 取消→ローカル削除→再保存でPC保管コピーから再取得できる',
      () async {
    const video = 'refetch0001';
    final created = <File>[];
    try {
      await _seedTrackOnA(rootA, video);
      created.addAll(_trackFiles(rootA, video));
      await repoA.regenerateStignore(const [], isKeeper: true);

      // 1) Bが保存して音声を取得
      await repoB.setSaved(video, true);
      await repoB.regenerateStignore([video], isKeeper: false);
      expect(
        await _waitFor(() =>
            File('${rootB.path}/audio/$video.m4a').existsSync(),
            const Duration(seconds: 30)),
        isTrue,
      );

      // 2) Bが保存取消: 例外を外し、反映猶予後にローカル削除
      await repoB.setSaved(video, false);
      await repoB.regenerateStignore(const [], isKeeper: false);
      await Future<void>.delayed(const Duration(seconds: 10));
      final bAudio = File('${rootB.path}/audio/$video.m4a');
      if (bAudio.existsSync()) {
        await bAudio.delete();
      }
      expect(File('${rootA.path}/audio/$video.m4a').existsSync(), isTrue,
          reason: 'A（保管役）の音声マスターは無傷');

      // 3) 再保存 → PCの保管コピーから再び取得できる
      //    （旧和集合モデルの「孤児失速」: 誰も追跡しない音声は再保存しても
      //    供給されなかった問題が、保管役モデルで構造的に解消されることを実証）
      await repoB.setSaved(video, true);
      await repoB.regenerateStignore([video], isKeeper: false);
      final refetched = await _waitFor(
        () => File('${rootB.path}/audio/$video.m4a').existsSync(),
        const Duration(seconds: 30),
      );
      expect(refetched, isTrue,
          reason: '再保存でPCの保管コピーから再取得できること');
    } finally {
      await _cleanupTrack(rootA, rootB, repoA, repoB, video, created);
    }
  });
}

Future<void> _seedTrackOnA(Directory rootA, String video) async {
  final trackFile = File('${rootA.path}/tracks/$video.json');
  final audioFile = File('${rootA.path}/audio/$video.m4a');
  final thumbFile = File('${rootA.path}/thumbs/$video.jpg');
  await atomicWriteString(trackFile, encodeJson(_trackJson(video)));
  await audioFile.writeAsBytes(List.filled(4096, 7));
  await thumbFile.writeAsBytes(List.filled(1024, 9));
}

List<File> _trackFiles(Directory root, String video) => [
      File('${root.path}/tracks/$video.json'),
      File('${root.path}/audio/$video.m4a'),
      File('${root.path}/thumbs/$video.jpg'),
    ];

Future<void> _cleanupTrack(
  Directory rootA,
  Directory rootB,
  SyncRepository repoA,
  SyncRepository repoB,
  String video,
  List<File> created,
) async {
  try {
    await repoA.setSaved(video, false);
  } on Object {
    // 未保存なら何もしない
  }
  try {
    await repoB.setSaved(video, false);
  } on Object {
    // 未保存なら何もしない
  }
  await repoB.regenerateStignore(const [], isKeeper: false);
  for (final file in created) {
    if (file.existsSync()) {
      await file.delete();
    }
  }
  for (final dir in [rootA, rootB]) {
    for (final file in _trackFiles(dir, video)) {
      if (file.existsSync()) {
        await file.delete();
      }
    }
  }
  await Future<void>.delayed(const Duration(seconds: 3));
}

Future<bool> _waitFor(Object Function() probe, Duration timeout) async {
  Future<bool> eval() async {
    final result = probe();
    if (result is Future<bool>) {
      return await result;
    }
    return result == true;
  }

  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await eval()) {
      return true;
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  return await eval();
}

Map<String, dynamic> _trackJson(String videoId) => {
      'video_id': videoId,
      'title': 'Live $videoId',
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
      'added_by': 'TestPC',
      'added_at': '2026-12-11T12:00:00+09:00',
      'updated_at': '2026-12-11T12:00:00+09:00',
      'status': 'ready',
      'error': null,
    };
