import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/core/app_config.dart';
import 'package:music_sync_player/core/json_io.dart';
import 'package:music_sync_player/models/track.dart';
import 'package:music_sync_player/services/fetch_state.dart';
import 'package:music_sync_player/state/app_state.dart';

/// AppState の保存・取得ルール（spec v0.9 §8.2/§8.3/§8.4）のインプロセス検証。
///
/// - 基準時点で既に見えている保存済み曲 → 手動取得待ち（自動取得しない）
/// - 基準確定後に届いた保存操作 → 自動取得（.stignore 例外へ追加）
/// - 手動取得待ちのタップ → 共有保存意思を変えず取得だけ行う
/// - 保存取消 → 例外除去 → 猶予経過後にローカル音声を削除（Android）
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

  test('保存取消は例外を外し、猶予経過後にローカル音声を削除する（§8.4・Android）',
      () async {
    await _writeTrack(root, videoUnsave);
    await File('${root.path}/audio/$videoUnsave.m4a').writeAsBytes([1, 2, 3]);
    state = AppState(
      ConfigStore.forDirectory(configDir),
      isKeeper: false,
      fetchState: fetchState,
    );
    await state.saveConfig(config());
    await state.saveTrack(trackOf(videoUnsave));
    await state.refresh(silent: true);
    expect(state.isSharedSaved(videoUnsave), isTrue);
    expect(state.isFetched(videoUnsave), isTrue);
    expect(state.hasLocalAudio(videoUnsave), isTrue);

    final message = await state.toggleSaved(trackOf(videoUnsave));
    expect(message, contains('除外の反映を確認してから'));
    expect(state.isSharedSaved(videoUnsave), isFalse,
        reason: '取消操作が共有保存状態へ伝播');
    expect(state.isFetched(videoUnsave), isFalse);
    expect(state.hasLocalAudio(videoUnsave), isTrue,
        reason: '猶予中はローカル音声が残る');
    final excluded = await _stignore(root);
    expect(excluded, isNot(contains('!/audio/$videoUnsave.m4a')));

    await Future<void>.delayed(const Duration(seconds: 4));
    await state.refresh(silent: true);
    // 削除は snapshot 計算後に行われるため、まずディスク実在で検証する。
    expect(
      File('${root.path}/audio/$videoUnsave.m4a').existsSync(),
      isFalse,
      reason: '猶予経過後にローカルコピーを削除する',
    );
    await state.refresh(silent: true);
    expect(state.hasLocalAudio(videoUnsave), isFalse,
        reason: '次の再読込で表示も未所持へ追随する');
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
