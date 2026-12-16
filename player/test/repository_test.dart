import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/core/app_config.dart';
import 'package:music_sync_player/core/app_info.dart';
import 'package:music_sync_player/core/json_io.dart';
import 'package:music_sync_player/sync/stignore.dart';
import 'package:music_sync_player/sync/sync_repository.dart';

const _deviceA = 'AAAAAAA-BBBBBBB-CCCCCCC-DDDDDDD';
const _deviceB = 'HHHHHHH-IIIIIII-JJJJJJJ-KKKKKKK';
const _video = 'dQw4w9WgXcQ';

void main() {
  late Directory root;
  late SyncRepository repository;
  late AppConfig config;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('musicsync-repo-');
    config = AppConfig(
      syncFolder: root.path,
      deviceId: _deviceA,
      deviceName: 'PC-Desktop',
    );
    repository = SyncRepository(config);
    await repository.ensureStructure();
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('loads valid tracks and ignores reserved/invalid files', () async {
    await _writeTrack(root, _video);
    await File('${root.path}/tracks/_example.json').writeAsString('{}');
    await File('${root.path}/tracks/bad.json').writeAsString('{"video_id":"x"}');

    final snapshot = await repository.loadSnapshot();

    expect(snapshot.tracks.map((t) => t.videoId), [_video]);
    expect(snapshot.warnings, isNotEmpty);
    expect(snapshot.ownState.deviceId, _deviceA);
  });

  test('save appends a save operation; unsave appends a cancel operation and '
      'never touches audio (spec §8.2/§8.4)', () async {
    await _writeTrack(root, _video);
    final audio = File('${root.path}/audio/$_video.m4a');
    await audio.writeAsBytes([1, 2, 3]);

    await repository.setSaved(_video, true);
    var own = await repository.readOwnState();
    expect(own.operations, hasLength(1));
    expect(own.operations.single.trackId, _video);
    expect(own.operations.single.saved, isTrue);
    expect(own.operations.single.opId, startsWith('AAAAAAA-'));
    expect(audio.existsSync(), isTrue);

    await repository.setSaved(_video, false);
    own = await repository.readOwnState();
    expect(own.operations, hasLength(2));
    expect(own.operations.last.saved, isFalse);
    // 保存取消・保存状態の参照は行わず、音声はそのまま残る。
    expect(audio.existsSync(), isTrue);

    final snapshot = await repository.loadSnapshot();
    expect(snapshot.sharedSaved[_video], isFalse);
  });

  test('legacy saved_tracks is migrated to operations (spec §8.5)', () async {
    await _writeTrack(root, _video);
    final stateFile = File('${root.path}/state/$_deviceA.json');
    await atomicWriteString(
      stateFile,
      encodeJson({
        'device_id': _deviceA,
        'device_name': 'PC-Desktop',
        'saved_tracks': [_video],
        'app': 'AppName',
        'app_version': '0.2.0',
        'updated_at': '2026-12-04T10:00:00+09:00',
      }),
    );

    final snapshot = await repository.loadSnapshot();
    expect(snapshot.sharedSaved[_video], isTrue);
    // 読み替えた自端末の state は operations 形式へ書き直される。
    final json = decodeJsonObject(
      await stateFile.readAsString(),
      stateFile.path,
    );
    expect(json.containsKey('operations'), isTrue);
    expect(json.containsKey('saved_tracks'), isFalse);
    final ops = json['operations'] as List;
    expect(ops, hasLength(1));
    expect(ops.single['track_id'], _video);
    expect(ops.single['saved'], isTrue);
  });

  test('unsave from another device cancels the shared state (spec §4.3)',
      () async {
    await _writeTrack(root, _video);
    final audio = File('${root.path}/audio/$_video.m4a');
    await audio.writeAsBytes([1, 2, 3]);
    await atomicWriteString(
      File('${root.path}/state/$_deviceB.json'),
      encodeJson({
        'device_id': _deviceB,
        'device_name': 'Android-Phone',
        'operations': [
          {
            'op_id': 'HHHHHHH-1000-0001',
            'track_id': _video,
            'saved': true,
            'updated_at': '2026-12-04T10:00:00+09:00',
          },
        ],
        'updated_at': '2026-12-04T10:00:00+09:00',
      }),
    );

    // 保存した端末とは別の端末（自端末）から取消を伝播できる。
    await repository.setSaved(_video, false);

    final snapshot = await repository.loadSnapshot();
    expect(snapshot.sharedSaved[_video], isFalse);
    expect(snapshot.opIds, contains('HHHHHHH-1000-0001'));
    expect(audio.existsSync(), isTrue);
  });

  test('enqueue creates a requested queue file and detects duplicates', () async {
    final first = await repository.enqueueTrack(
      'https://youtu.be/$_video',
    );
    expect(first.duplicate, isFalse);
    expect(first.request.status, 'requested');
    expect(first.request.requestedBy, 'PC-Desktop');
    expect(first.request.targetId, _video);
    expect(
      File('${root.path}/queue/${first.request.requestId}.json').existsSync(),
      isTrue,
    );

    final second = await repository.enqueueTrack(
      'https://www.youtube.com/watch?v=$_video',
    );
    expect(second.duplicate, isTrue);
    expect(second.request.requestId, first.request.requestId);
  });

  test('playlist create/update/reorder uses canonical JSON keys', () async {
    await _writeTrack(root, _video);
    final playlist = await repository.createPlaylist(
      name: 'お気に入り',
      description: 'test',
    );
    expect(playlist.createdBy, 'PC-Desktop');
    expect(playlist.updatedBy, 'PC-Desktop');
    final file = repository.playlistFile(playlist.playlistId);
    expect(file.existsSync(), isTrue);

    final updated = await repository.updatePlaylist(
      playlist,
      trackIds: [_video, 'aaaaaaaaaaa'],
    );
    expect(updated.trackIds, [_video, 'aaaaaaaaaaa']);
    final json = decodeJsonObject(
      await file.readAsString(),
      file.path,
    );
    expect(
      json.keys.toList(),
      [
        'playlist_id',
        'name',
        'description',
        'source_url',
        'track_ids',
        'created_by',
        'created_at',
        'updated_at',
        'updated_by',
      ],
    );

    await repository.deletePlaylist(playlist.playlistId);
    expect(file.existsSync(), isFalse);
  });

  test('state serialization keeps the spec key order', () async {
    await repository.readOwnState(createIfMissing: true);
    final json = decodeJsonObject(
      await repository.ownStateFile().readAsString(),
      repository.ownStateFile().path,
    );
    expect(
      json.keys.toList(),
      [
        'device_id',
        'device_name',
        'operations',
        'app',
        'app_version',
        'updated_at',
      ],
    );
  });

  test('stignore regeneration is full and keeps manual tail', () async {
    final file = File('${root.path}/.stignore');
    await file.writeAsString('''$kManagedBeginMarker
!/audio/old.m4a
(?d)*.tmp
/audio/**
$kManagedEndMarker
manual-rule
''');
    await repository.regenerateStignore([_video], isKeeper: false);
    final text = await file.readAsString();
    expect(text, contains('manual-rule'));
    expect(text, isNot(contains('old.m4a')));
    expect(parseManagedBlockSavedIds(text), {_video});

    // 保管役（PC）は音声を既定除外しない（spec §9.2）。
    await repository.regenerateStignore(const [], isKeeper: true);
    final keeper = await file.readAsString();
    expect(keeper, contains('manual-rule'));
    expect(parseManagedBlockSavedIds(keeper), isEmpty);
    expect(RegExp(r'^/audio/\*\*$', multiLine: true).hasMatch(keeper), isFalse);
  });
}

Future<void> _writeTrack(Directory root, String videoId) async {
  final file = File('${root.path}/tracks/$videoId.json');
  await atomicWriteString(
    file,
    encodeJson({
      'video_id': videoId,
      'title': 'Never Gonna Give You Up',
      'artist': 'Rick Astley',
      'album': 'Whenever You Need Somebody',
      'album_artist': 'Rick Astley',
      'track_number': 1,
      'year': 1987,
      'genre': null,
      'duration_sec': 213,
      'source_url': 'https://www.youtube.com/watch?v=$videoId',
      'thumbnail_url': 'https://i.ytimg.com/vi/$videoId/default.jpg',
      'audio_file': 'audio/$videoId.m4a',
      'musicbrainz': null,
      'metadata_source': 'youtube',
      'added_by': 'PC-Desktop',
      'added_at': '2026-11-30T18:00:00+09:00',
      'updated_at': '2026-11-30T18:05:00+09:00',
      'status': 'ready',
      'error': null,
    }),
  );
}
