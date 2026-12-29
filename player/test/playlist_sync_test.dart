import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/core/app_config.dart';
import 'package:music_sync_player/core/exceptions.dart';
import 'package:music_sync_player/core/json_io.dart';
import 'package:music_sync_player/models/playlist.dart';
import 'package:music_sync_player/state/app_state.dart';
import 'package:music_sync_player/sync/sync_repository.dart';

void main() {
  const a = 'aaaaaaaaaaa';
  const b = 'bbbbbbbbbbb';
  const c = 'ccccccccccc';
  const d = 'ddddddddddd';
  late Directory root;
  late AppState state;
  late SyncRepository repo;
  late Playlist shown;
  late File file;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('musicsync-playlist-');
    final folder = await Directory('${root.path}/sync').create();
    state = AppState(ConfigStore.forDirectory(root), isKeeper: true);
    await state.saveConfig(
      AppConfig(
        syncFolder: folder.path,
        deviceId: 'AAAAAAA-BBBBBBB-CCCCCCC-DDDDDDD',
        deviceName: 'PC',
        pollIntervalSec: 300,
      ),
    );
    repo = state.repository!;
    shown = await repo.createPlaylist(name: '元の名前', trackIds: [a, b, c]);
    file = repo.playlistFile(shown.playlistId);
    await state.refresh(silent: true);
  });

  tearDown(() async {
    state.dispose();
    await root.delete(recursive: true);
  });

  // 同じ秒の更新も検証するため、updated_at は表示時の値のままにする。
  Future<void> sync({String? name, List<String>? ids}) {
    final data = shown
        .copyWith(name: name, trackIds: ids, updatedBy: 'Phone')
        .toJson();
    data['custom'] = 42;
    return atomicWriteString(file, encodeJson(data));
  }

  Playlist latest() => Playlist.fromJson(tryReadJsonObject(file)!);

  test('追加画面を開いた後に届いた名前、曲順、追加・削除、未知の項目が残る', () async {
    await sync(name: '別端末', ids: [c, d, a]);
    const e = 'eeeeeeeeeee';
    final count = await state.addTracksToPlaylist(shown, [d, e, e]);
    expect(count, 1);
    final result = latest();
    expect(result.name, '別端末');
    expect(result.trackIds, [c, d, a, e]);
    expect(result.extra['custom'], 42);
    expect(state.snapshot!.playlists.single.trackIds, result.trackIds);
    final saved = await file.readAsString();
    expect(await state.addTrackToPlaylist(shown, e), 0);
    expect(await file.readAsString(), saved);
  });

  test('同時に追加した曲と、別端末で変更した名前がすべて残る', () async {
    await sync(name: '別端末');
    await Future.wait([
      state.addTrackToPlaylist(shown, d),
      state.addTrackToPlaylist(shown, 'eeeeeeeeeee'),
    ]);
    expect(latest().trackIds, unorderedEquals([a, b, c, d, 'eeeeeeeeeee']));
    expect(latest().name, '別端末');
  });

  test('名前の変更と曲の削除はそれぞれ変更した項目だけを更新する', () async {
    await sync(ids: [c, a, d]);
    await state.renamePlaylist(shown, '変更');
    expect(latest().trackIds, [c, a, d]);
    await state.removeTrackFromPlaylist(shown, a);
    expect(latest().trackIds, [c, d]);
    expect(latest().name, '変更');
  });

  test('並び替えは表示時の行番号を最新の曲順にそのまま当てはめない', () async {
    await sync(ids: [d, a, b, c]);
    await state.reorderPlaylist(shown, 2, 0);
    expect(latest().trackIds, [d, c, a, b]);
    await state.reorderPlaylist(shown, 0, 3);
    expect(latest().trackIds, [d, c, a, b]);
    await sync(ids: [a, d, c]);
    await state.reorderPlaylist(shown, 0, 3);
    expect(latest().trackIds, [d, c, a]);
  });

  test('移動する曲や移動先が消えていれば曲を戻さず中止する', () async {
    await sync(ids: [d, a, b]);
    for (final (from, to) in [(2, 0), (0, 3)]) {
      await expectLater(
        state.reorderPlaylist(shown, from, to),
        throwsA(isA<SyncException>()),
      );
    }
    expect(latest().trackIds, [d, a, b]);
    expect(state.snapshot!.playlists.single.trackIds, [d, a, b]);
  });

  test('別端末で名前と曲が変わった後の上書きや削除を中止する', () async {
    await sync(name: '別端末', ids: [d]);
    final saved = await file.readAsString();
    await expectLater(
      state.renamePlaylist(shown, '上書き'),
      throwsA(isA<SyncException>()),
    );
    await expectLater(
      state.deletePlaylist(shown),
      throwsA(isA<SyncException>()),
    );
    expect(await file.readAsString(), saved);
    await state.deletePlaylist(state.snapshot!.playlists.single);
    expect(file.existsSync(), isFalse);
  });

  test('別端末で削除されたプレイリストを古い表示から作り直さない', () async {
    await file.delete();
    await expectLater(
      state.addTrackToPlaylist(shown, d),
      throwsA(isA<SyncException>()),
    );
    expect(file.existsSync(), isFalse);
    expect(state.snapshot!.playlists, isEmpty);
  });

  test('再読込から置換までの間に同期が入った場合も上書きしない', () async {
    final remote = shown.copyWith(trackIds: [b, a, c, d]);
    await expectLater(
      repo.updatePlaylist(
        shown,
        editTracks: (ids) {
          file.writeAsStringSync(encodeJson(remote.toJson()));
          ids.remove(b);
        },
      ),
      throwsA(isA<SyncException>()),
    );
    expect(latest().trackIds, remote.trackIds);
    expect(
      repo.playlistsDir.listSync().where((f) => f.path.endsWith('.tmp')),
      isEmpty,
    );
  });

  test('同じ時刻に曲順だけが変わった場合も古い一覧で置換・削除しない', () async {
    final remote = shown.copyWith(trackIds: [b, a, c]);
    await atomicWriteString(file, encodeJson(remote.toJson()));
    await expectLater(
      repo.updatePlaylist(shown, trackIds: [a, c]),
      throwsA(isA<SyncException>()),
    );
    await expectLater(
      state.deletePlaylist(shown),
      throwsA(isA<SyncException>()),
    );
    expect(latest().trackIds, remote.trackIds);
  });

  test('読み込めない最新版を古い表示内容で上書きしない', () async {
    await file.writeAsString('{');
    await expectLater(
      state.addTrackToPlaylist(shown, d),
      throwsA(isA<SyncException>()),
    );
    expect(await file.readAsString(), '{');
  });
}
