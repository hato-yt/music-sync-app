import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/core/app_config.dart';
import 'package:music_sync_player/core/json_io.dart';
import 'package:music_sync_player/models/track.dart';
import 'package:music_sync_player/services/fetch_state.dart';
import 'package:music_sync_player/services/syncthing_verifier.dart';
import 'package:music_sync_player/state/app_state.dart';

/// AppState の保存・取得ルール（spec v0.9 §8.2/§8.3/§8.4）のインプロセス検証。
///
/// - 基準時点で既に見えている保存済み曲 → 手動取得待ち（自動取得しない）
/// - 基準確定後に届いた保存操作 → 自動取得（.stignore 例外へ追加）
/// - 手動取得待ちのタップ → 共有保存意思を変えず取得だけ行う
/// - 保存取消後、同期除外と他端末のコピーを確認できた場合だけ端末内の音声を削除
/// - PC（保管役）は保存取消でも音声を削除せず、音声を既定除外しない
void main() {
  const deviceA = 'PHONE000-AND0001-CCCCCCC-DDDDDDD';
  const deviceB = 'PC000000-PC00001-AAAAAAA-BBBBBBB';
  const videoBaseline = 'baselg00001';
  const videoNew = 'newsave0001';
  const videoUnsave = 'unsave00001';
  const videoKeeper = 'keeper00001';

  late Directory root;
  late Directory configDir;
  late FetchStateStore fetchState;
  late AppState state;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('musicsync-rules-');
    configDir = await Directory.systemTemp.createTemp('musicsync-cfg-');
    for (final name in [
      'tracks',
      'playlists',
      'state',
      'queue',
      'audio',
      'thumbs',
    ]) {
      await Directory('${root.path}/$name').create(recursive: true);
    }
    fetchState = FetchStateStore(
      configDir,
      deleteGrace: const Duration(seconds: 2),
    );
  });

  tearDown(() async {
    state.dispose();
    try {
      await root.delete(recursive: true);
    } on FileSystemException {
      // 直前の watcher が掴んだままの瞬稀ケースは無視
    }
    await configDir.delete(recursive: true);
  });

  AppConfig config({String deviceId = deviceA}) => AppConfig(
        syncFolder: root.path,
        deviceId: deviceId,
        deviceName: 'TestPhone',
      );

  Track trackOf(String videoId) {
    final json = _trackJson(videoId);
    return Track.fromJson(json);
  }

  test('基準前の保存は手動取得待ち、基準後の保存は自動取得される（§8.3）',
      () async {
    await _writeTrack(root, videoBaseline);
    // アプリ起動前に他端末の保存操作が同期済み（基準時点で見えている状態）。
    await _writeRemoteState(root, deviceB, [
      _op('PC000000-1-0001', videoBaseline, true,
          '2026-12-16T10:00:00+09:00'),
    ]);
    state = AppState(
      ConfigStore.forDirectory(configDir),
      isKeeper: false,
      fetchState: fetchState,
    );
    await state.saveConfig(config());

    expect(state.isSharedSaved(videoBaseline), isTrue);
    expect(state.isManualPending(videoBaseline), isTrue,
        reason: '基準時に既に見えている保存済み曲は手動取得待ち');
    expect(state.isFetched(videoBaseline), isFalse);
    final before = await _stignore(root);
    expect(before, isNot(contains('!/audio/$videoBaseline.m4a')));
    expect(before, contains('/audio/**'));

    // 基準確定後に他端末の保存操作が届く。
    await _writeTrack(root, videoNew);
    await _writeRemoteState(root, deviceB, [
      _op('PC000000-1-0001', videoBaseline, true,
          '2026-12-16T10:00:00+09:00'),
      _op('PC000000-1-0002', videoNew, true, '2026-12-16T11:00:00+09:00'),
    ]);
    await state.refresh(silent: true);

    expect(state.isFetched(videoNew), isTrue,
        reason: '基準後に受け取った保存操作は自動取得対象');
    expect(state.isManualPending(videoNew), isFalse);
    expect(state.isManualPending(videoBaseline), isTrue);
    final after = await _stignore(root);
    expect(after, contains('!/audio/$videoNew.m4a'));
    expect(after, isNot(contains('!/audio/$videoBaseline.m4a')),
        reason: '手動取得待ちの曲は例外に入らない');

    // 手動取得待ちをタップ → 取得だけ行い、state には追記しない。
    final message = await state.fetchPendingTrack(trackOf(videoBaseline));
    expect(state.isFetched(videoBaseline), isTrue);
    expect(state.isManualPending(videoBaseline), isFalse);
    expect(message, isNot(contains('保存')));
    final own = await state.repository!.readOwnState();
    expect(own.operations, isEmpty,
        reason: '手動取得は共有保存意思を変えない（state への追記なし）');
    final fetched = await _stignore(root);
    expect(fetched, contains('!/audio/$videoBaseline.m4a'));
  });

  test('保存取消後にSyncthingの確認を待ち、確認後にこの端末の音声だけを削除する', () async {
    await _writeTrack(root, videoUnsave);
    await File('${root.path}/audio/$videoUnsave.m4a').writeAsBytes([1, 2, 3]);
    final verifier = _Verifier();
    fetchState = FetchStateStore(configDir, deleteGrace: Duration.zero);
    state = AppState(
      ConfigStore.forDirectory(configDir),
      isKeeper: false,
      fetchState: fetchState,
      verifier: verifier,
    );
    await state.saveConfig(config());
    await state.saveTrack(trackOf(videoUnsave));
    await state.refresh(silent: true);
    expect(state.isSharedSaved(videoUnsave), isTrue);
    expect(state.isFetched(videoUnsave), isTrue);
    expect(state.hasLocalAudio(videoUnsave), isTrue);

    final message = await state.toggleSaved(trackOf(videoUnsave));
    expect(message, contains('同期除外'));
    expect(state.isSharedSaved(videoUnsave), isFalse,
        reason: '取消操作が共有保存状態へ伝播');
    expect(state.isFetched(videoUnsave), isFalse);
    expect(state.hasLocalAudio(videoUnsave), isTrue,
        reason: '猶予中はローカル音声が残る');
    final excluded = await _stignore(root);
    expect(excluded, isNot(contains('!/audio/$videoUnsave.m4a')));

    await state.refresh(silent: true);
    expect(verifier.calls, greaterThan(0));
    expect(state.hasLocalAudio(videoUnsave), isTrue);
    expect(state.isDeletePending(videoUnsave), isTrue);
    verifier.approved = true;
    await state.refresh(silent: true);
    expect(
      File('${root.path}/audio/$videoUnsave.m4a').existsSync(),
      isFalse,
      reason: '確認後にローカルコピーを削除する',
    );
    expect(state.hasLocalAudio(videoUnsave), isFalse);
    expect(state.isDeletePending(videoUnsave), isFalse);
  });

  Future<File> preparePhone({SyncthingVerifier? verifier}) async {
    await _writeTrack(root, videoNew);
    final file = File('${root.path}/audio/$videoNew.m4a');
    await file.writeAsBytes([1, 2, 3]);
    fetchState = FetchStateStore(configDir, deleteGrace: Duration.zero);
    state = AppState(
      ConfigStore.forDirectory(configDir),
      isKeeper: false,
      fetchState: fetchState,
      verifier: verifier ?? const SyncthingVerifier(),
    );
    await state.saveConfig(config());
    await state.saveTrack(trackOf(videoNew));
    expect(state.isFetched(videoNew), isTrue);
    return file;
  }

  test('APIキーがなければ削除を保留し、再保存で予約を取り消す', () async {
    final file = await preparePhone();
    await state.toggleSaved(trackOf(videoNew));
    await state.refresh();
    expect(state.isDeletePending(videoNew), isTrue);
    expect(file.existsSync(), isTrue);
    await state.saveTrack(trackOf(videoNew));
    expect(state.isDeletePending(videoNew), isFalse);
    expect(await _stignore(root), contains('!/audio/$videoNew.m4a'));
  });

  test('除外規則の書き込みに失敗した場合は削除を予約せず、次回再試行する', () async {
    final verifier = _Verifier()..approved = true;
    final file = await preparePhone(verifier: verifier);
    final ignore = state.repository!.stignoreFile;
    final before = await ignore.readAsString();
    await ignore.delete();
    final obstruction = await Directory(ignore.path).create();
    await state.toggleSaved(trackOf(videoNew));
    await state.refresh();
    expect(state.error, isNotNull);
    expect(file.existsSync(), isTrue);
    expect(verifier.calls, 0);
    expect(state.isDeletePending(videoNew), isFalse);
    expect(state.isFetched(videoNew), isTrue);
    await obstruction.delete();
    await ignore.writeAsString(before);
    await state.refresh();
    expect(state.error, isNull);
    expect(await _stignore(root), isNot(contains('!/audio/$videoNew.m4a')));
    expect(file.existsSync(), isFalse);
  });

  test('管理ブロックの前に手動の例外がある場合は削除しない', () async {
    final file = await preparePhone(verifier: _Verifier()..approved = true);
    final ignore = state.repository!.stignoreFile;
    await ignore.writeAsString('!/audio/**\n${await ignore.readAsString()}');
    await state.toggleSaved(trackOf(videoNew));
    expect(state.error, isNull);
    expect(state.isDeletePending(videoNew), isTrue);
    expect(file.existsSync(), isTrue);
  });

  test('複数曲の保存・再読込・取消が重なっても履歴と取得状態が一致する', () async {
    await preparePhone();
    await _writeTrack(root, videoKeeper);
    await _writeTrack(root, videoBaseline);
    await Future.wait<Object?>([
      state.saveTrack(trackOf(videoKeeper)),
      state.refresh(),
      state.toggleSaved(trackOf(videoNew)),
      state.saveTrack(trackOf(videoBaseline)),
      state.toggleSaved(trackOf(videoNew)),
    ]);
    expect(state.error, isNull);
    expect((await state.repository!.readOwnState()).operations, hasLength(5));
    expect(fetchState.fetchTargets, {videoKeeper, videoBaseline, videoNew});
    expect(fetchState.pendingDeletes, isEmpty);
    final text = await _stignore(root);
    for (final id in fetchState.fetchTargets) {
      expect(text, contains('!/audio/$id.m4a'));
      expect(state.isSharedSaved(id), isTrue);
    }
  });

  test('他端末の履歴の欠損と破損で古い取消を採用せず、復旧後に新しい取消を反映する', () async {
    final verifier = _Verifier()..approved = true;
    final file = await preparePhone(verifier: verifier);
    final saved = _op('remote-1', videoNew, true, '2090-01-01T00:00:00Z');
    await _writeRemoteState(root, deviceB, [saved]);
    await state.refresh();
    await state.repository!.setSaved(videoNew, false);
    final other = File('${root.path}/state/$deviceB.json');
    await other.delete();
    await state.refresh();
    expect(state.isSharedSaved(videoNew), isTrue);
    expect(state.isFetched(videoNew), isTrue);
    expect(file.existsSync(), isTrue);
    await other.writeAsString('{');
    await state.saveConfig(config());
    expect(state.snapshot!.warnings, isNotEmpty);
    expect(state.isFetched(videoNew), isTrue);
    final cancelled = _op('remote-2', videoNew, false, '2090-01-02T00:00:00Z');
    for (final op in [
      {...cancelled}..remove('saved'),
      {...cancelled, 'saved': 'false'},
      {...cancelled, 'updated_at': 'invalid'},
      {...cancelled, 'op_id': 'remote-1'},
    ]) {
      await _writeRemoteState(root, deviceB, [saved, op]);
      await state.refresh();
      expect(state.snapshot!.warnings, isNotEmpty);
      expect(state.isFetched(videoNew), isTrue);
      expect(file.existsSync(), isTrue);
    }
    expect(verifier.calls, 0);
    await _writeRemoteState(root, deviceB, [saved, cancelled]);
    await state.refresh();
    expect(state.error, isNull);
    expect(state.isSharedSaved(videoNew), isFalse);
    expect(file.existsSync(), isFalse);
  });

  test('Syncthingの応答を待つ間に再保存されたら削除しない', () async {
    final verifier = _Verifier()
      ..approved = true
      ..onCheck = () => _writeRemoteState(root, deviceB, [
        _op('remote-save', videoNew, true, '2090-01-01T00:00:00Z'),
      ]);
    final file = await preparePhone(verifier: verifier);
    await state.toggleSaved(trackOf(videoNew));
    expect(verifier.calls, 1);
    expect(file.existsSync(), isTrue);
    await state.refresh();
    expect(state.isDeletePending(videoNew), isFalse);
    expect(state.isFetched(videoNew), isTrue);
  });

  test('予約済みでも再起動時に保存履歴が欠けていれば削除しない', () async {
    final verifier = _Verifier();
    final file = await preparePhone(verifier: verifier);
    final old = _op('old', videoNew, false, '2000-01-01T00:00:00Z');
    await _writeRemoteState(root, deviceB, [old]);
    await state.toggleSaved(trackOf(videoNew));
    expect(state.isDeletePending(videoNew), isTrue);
    final other = File('${root.path}/state/$deviceB.json');
    await other.delete();
    verifier.approved = true;
    state.dispose();
    state = AppState(
      ConfigStore.forDirectory(configDir),
      isKeeper: false,
      fetchState: FetchStateStore(configDir, deleteGrace: Duration.zero),
      verifier: verifier,
    );
    await state.saveConfig(config());
    expect(state.snapshot!.warnings, isNotEmpty);
    expect(state.isDeletePending(videoNew), isTrue);
    expect(file.existsSync(), isTrue);
    await _writeRemoteState(root, deviceB, [old]);
    await state.refresh();
    expect(state.snapshot!.warnings, isEmpty);
    expect(file.existsSync(), isFalse);
  });

  test('別の同期フォルダに同じ曲と取消があっても削除予約を引き継がない', () async {
    final verifier = _Verifier();
    final file = await preparePhone(verifier: verifier);
    await state.toggleSaved(trackOf(videoNew));
    expect(state.isDeletePending(videoNew), isTrue);
    final other = await Directory('${root.path}/other').create();
    for (final name in ['tracks', 'audio', 'state']) {
      await Directory('${other.path}/$name').create();
    }
    await _writeTrack(other, videoNew);
    final copy = await file.copy('${other.path}/audio/$videoNew.m4a');
    await _writeRemoteState(other, deviceB, [
      _op('other', videoNew, false, '2026-01-01T00:00:00Z'),
    ]);
    verifier.approved = true;
    await state.saveConfig(config().copyWith(syncFolder: other.path));
    expect(state.error, isNull);
    expect(state.isDeletePending(videoNew), isFalse);
    expect(copy.existsSync(), isTrue);
    expect(file.existsSync(), isTrue);
  });

  test('PC（保管役）は保存取消でも音声を削除せず、音声を既定除外しない（§8.1-2/§9.2）',
      () async {
    await _writeTrack(root, videoKeeper);
    final audio = File('${root.path}/audio/$videoKeeper.m4a');
    await audio.writeAsBytes([1, 2, 3]);
    state = AppState(
      ConfigStore.forDirectory(configDir),
      isKeeper: true,
      fetchState: fetchState,
    );
    await state.saveConfig(config(deviceId: deviceB));
    await state.saveTrack(trackOf(videoKeeper));
    await state.refresh(silent: true);
    expect(state.isSharedSaved(videoKeeper), isTrue);

    final keeperStignore = await _stignore(root);
    expect(keeperStignore, contains('(?d)*.tmp'));
    expect(RegExp(r'^/audio/\*\*$', multiLine: true).hasMatch(keeperStignore),
        isFalse,
        reason: 'PCは音声マスター保管役のため音声を既定除外しない');

    final message = await state.toggleSaved(trackOf(videoKeeper));
    expect(message, contains('音声マスター'));
    expect(state.isSharedSaved(videoKeeper), isFalse);
    expect(audio.existsSync(), isTrue, reason: 'PCは取消でも音声を保持する');
  });
}

class _Verifier extends SyncthingVerifier {
  bool approved = false;
  int calls = 0;
  Future<void> Function()? onCheck;

  @override
  Future<Set<String>> confirmed(
    AppConfig config,
    Map<String, int> sizes,
  ) async {
    calls++;
    await onCheck?.call();
    return approved ? sizes.keys.toSet() : {};
  }
}

Map<String, dynamic> _op(String opId, String trackId, bool saved, String updatedAt) => {
      'op_id': opId,
      'track_id': trackId,
      'saved': saved,
      'updated_at': updatedAt,
    };

Future<void> _writeRemoteState(
  Directory root,
  String deviceId,
  List<Map<String, dynamic>> operations,
) async {
  await atomicWriteString(
    File('${root.path}/state/$deviceId.json'),
    encodeJson({
      'device_id': deviceId,
      'device_name': 'RemoteDevice',
      'operations': operations,
      'updated_at': '2026-12-16T11:00:00+09:00',
    }),
  );
}

Future<String> _stignore(Directory root) async =>
    File('${root.path}/.stignore').readAsString();

Map<String, dynamic> _trackJson(String videoId) => {
      'video_id': videoId,
      'title': 'Rules Test $videoId',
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
      'added_by': 'RemoteDevice',
      'added_at': '2026-12-16T09:00:00+09:00',
      'updated_at': '2026-12-16T09:00:00+09:00',
      'status': 'ready',
      'error': null,
    };

Future<void> _writeTrack(Directory root, String videoId) async {
  await atomicWriteString(
    File('${root.path}/tracks/$videoId.json'),
    encodeJson(_trackJson(videoId)),
  );
}
