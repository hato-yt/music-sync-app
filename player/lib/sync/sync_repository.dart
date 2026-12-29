import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:path/path.dart' as p;

import '../core/app_config.dart';
import '../core/app_info.dart';
import '../core/exceptions.dart';
import '../core/json_io.dart';
import '../core/time.dart';
import '../core/youtube_url.dart';
import '../models/device_state.dart';
import '../models/playlist.dart';
import '../models/queue_request.dart';
import '../models/save_op.dart';
import '../models/track.dart';
import 'conflict_resolver.dart';
import 'ids.dart';
import 'stignore.dart';

class LibrarySnapshot {
  const LibrarySnapshot({
    required this.tracks,
    required this.playlists,
    required this.states,
    required this.historyComplete,
    required this.sharedSaved,
    required this.opIds,
    required this.localAudioIds,
    required this.ownState,
    required this.warnings,
  });

  final List<Track> tracks;
  final List<Playlist> playlists;
  final List<DeviceState> states;
  final bool historyComplete;

  /// 曲ごとの共有保存状態（全端末の最新操作。spec §8.1-1）。
  /// 値が true の曲のみ「保存済み」として表示する。
  final Map<String, bool> sharedSaved;

  /// 現在見えている全操作の op_id（基準確定に使用。spec §8.3）。
  final Set<String> opIds;

  /// この端末の audio/ に実在する曲（取得済みの目安）。
  final Set<String> localAudioIds;
  final DeviceState ownState;
  final List<String> warnings;

  Map<String, Track> get tracksById => {
        for (final track in tracks) track.videoId: track,
      };

  Map<String, Playlist> get playlistsById => {
        for (final playlist in playlists) playlist.playlistId: playlist,
      };
}

class EnqueueResult {
  const EnqueueResult({required this.request, required this.duplicate});

  final QueueRequest request;
  final bool duplicate;
}

class SyncRepository {
  SyncRepository(this.config);

  final AppConfig config;

  Directory get root => Directory(config.syncFolder);

  Directory get tracksDir => Directory(p.join(root.path, 'tracks'));
  Directory get playlistsDir => Directory(p.join(root.path, 'playlists'));
  Directory get stateDir => Directory(p.join(root.path, 'state'));
  Directory get queueDir => Directory(p.join(root.path, 'queue'));
  Directory get audioDir => Directory(p.join(root.path, 'audio'));
  Directory get thumbsDir => Directory(p.join(root.path, 'thumbs'));
  File get stignoreFile => File(p.join(root.path, '.stignore'));

  File trackFile(String videoId) =>
      File(p.join(tracksDir.path, '$videoId.json'));
  File audioFile(String videoId) =>
      File(p.join(audioDir.path, '$videoId.m4a'));
  File thumbFile(String videoId) =>
      File(p.join(thumbsDir.path, '$videoId.jpg'));
  File ownStateFile() =>
      File(p.join(stateDir.path, '${config.deviceId}.json'));
  File playlistFile(String playlistId) =>
      File(p.join(playlistsDir.path, '$playlistId.json'));

  Future<void> ensureStructure() async {
    if (!await root.exists()) {
      throw SyncException('同期フォルダが見つかりません: ${root.path}');
    }
    for (final directory in [
      tracksDir,
      playlistsDir,
      stateDir,
      queueDir,
      audioDir,
      thumbsDir,
    ]) {
      await directory.create(recursive: true);
    }
  }

  Future<LibrarySnapshot> loadSnapshot({bool sweep = true}) async {
    await ensureStructure();
    final warnings = <String>[];
    if (sweep) {
      warnings.addAll(await sweepConflicts(root));
    }
    await pruneOldQueue(warnings);

    final tracks = <Track>[];
    for (final file in await _jsonFiles(tracksDir)) {
      final json = tryReadJsonObject(file);
      if (json == null) {
        warnings.add('tracks/${p.basename(file.path)} を読み取れないため無視しました');
        continue;
      }
      final track = Track.fromJson(json);
      if (!track.isValid) {
        warnings.add('tracks/${p.basename(file.path)} が仕様形式ではないため無視しました');
        continue;
      }
      tracks.add(track);
    }
    tracks.sort((a, b) {
      final byDate = (b.addedAt).compareTo(a.addedAt);
      return byDate != 0 ? byDate : a.title.compareTo(b.title);
    });

    final playlists = <Playlist>[];
    for (final file in await _jsonFiles(playlistsDir)) {
      final json = tryReadJsonObject(file);
      if (json == null) {
        warnings.add('playlists/${p.basename(file.path)} を読み取れないため無視しました');
        continue;
      }
      final playlist = Playlist.fromJson(json);
      if (!playlist.isValid ||
          p.basename(file.path) != '${playlist.playlistId}.json') {
        warnings.add(
          'playlists/${p.basename(file.path)} が仕様形式ではないため無視しました',
        );
        continue;
      }
      playlists.add(playlist);
    }
    playlists.sort((a, b) => a.name.compareTo(b.name));

    final history = await readHistory(warnings, createOwn: true);
    final states = history.states;

    final localAudioIds = <String>{};
    for (final track in tracks) {
      if (await audioFile(track.videoId).exists()) {
        localAudioIds.add(track.videoId);
      }
    }

    return LibrarySnapshot(
      tracks: tracks,
      playlists: playlists,
      states: states,
      historyComplete: history.complete,
      sharedSaved: sharedSavedState(states),
      opIds: {
        for (final state in states)
          for (final op in state.operations) op.opId,
      },
      localAudioIds: localAudioIds,
      ownState: states.first,
      warnings: warnings,
    );
  }

  /// 自端末の履歴は常に先頭。削除直前の確認では欠けたファイルを作成しない。
  Future<({List<DeviceState> states, bool complete})> readHistory(
    List<String> warnings, {
    bool createOwn = false,
  }) async {
    final states = [await readOwnState(createIfMissing: createOwn)];
    var complete = true;
    for (final file in await _jsonFiles(stateDir)) {
      final id = p.basenameWithoutExtension(file.path);
      if (id == config.deviceId) continue;
      final json = tryReadJsonObject(file);
      if (json == null ||
          json['device_id'] != id ||
          !DeviceState.isWellFormed(json)) {
        complete = false;
        warnings.add('state/$id.json を確認できないため、音声の削除を保留しました');
        continue;
      }
      states.add(DeviceState.fromJson(json));
    }
    return (states: states, complete: complete);
  }

  /// 曲ごとに全端末の最新操作を集め、共有保存状態を返す（spec §4.3/§8.1）。
  static Map<String, bool> sharedSavedState(List<DeviceState> states) {
    final latest = <String, SaveOp>{};
    for (final state in states) {
      for (final op in state.operations) {
        final current = latest[op.trackId];
        if (current == null || op.compareTime(current) > 0) {
          latest[op.trackId] = op;
        }
      }
    }
    return {
      for (final entry in latest.entries) entry.key: entry.value.saved,
    };
  }

  Future<List<File>> _jsonFiles(Directory directory) async {
    if (!await directory.exists()) {
      return [];
    }
    final files = <File>[];
    await for (final entity in directory.list()) {
      if (entity is! File) {
        continue;
      }
      final name = p.basename(entity.path);
      if (name.startsWith('_') ||
          name.contains('.sync-conflict-') ||
          !name.endsWith('.json')) {
        continue;
      }
      files.add(entity);
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  Future<DeviceState> readOwnState({bool createIfMissing = false}) =>
      withFileLock(
        ownStateFile(),
        () => _readOwnState(createIfMissing: createIfMissing),
      );

  // 初回作成と旧形式の移行も、保存操作と同じロックの中で行います。
  Future<DeviceState> _readOwnState({required bool createIfMissing}) async {
    await ensureStructure();
    final file = ownStateFile();
    final String contents;
    try {
      contents = await file.readAsString();
    } on PathNotFoundException {
      if (!createIfMissing) {
        throw SyncException(
          'state/${config.deviceId}.json が見つかりません。設定を確認してください',
        );
      }
      final state = DeviceState(
        deviceId: config.deviceId,
        deviceName: config.deviceName,
        operations: const [],
        app: kAppName,
        appVersion: kAppVersion,
        updatedAt: isoNow(),
      );
      await _writeOwnState(state);
      return state;
    }
    final json = decodeJsonObject(contents, file.path);
    if (!DeviceState.isWellFormed(json)) {
      throw SyncException('state/${p.basename(file.path)} の保存履歴が不正です');
    }
    final legacy = DeviceState.operationsWasMigrated(json);
    final state = DeviceState.fromJson(json);
    if (state.deviceId != config.deviceId) {
      throw SyncException(
        'state/${p.basename(file.path)} の device_id が設定と一致しません',
      );
    }
    final normalized = DeviceState(
      deviceId: config.deviceId,
      deviceName: config.deviceName,
      operations: state.operations,
      app: kAppName,
      appVersion: kAppVersion,
      updatedAt: state.updatedAt,
      extra: state.extra,
    );
    if (legacy) {
      // 旧形式（saved_tracks）を読み替えた場合、次の書き込みタイミングで
      // operations 形式へ移行する（spec §8.5）。
      await _writeOwnState(normalized);
    }
    return normalized;
  }

  Future<void> _writeOwnState(DeviceState state) async {
    final data = DeviceState(
      deviceId: config.deviceId,
      deviceName: config.deviceName,
      operations: state.operations,
      app: kAppName,
      appVersion: kAppVersion,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
      extra: state.extra,
    );
    await atomicWriteString(ownStateFile(), encodeJson(data.toJson()));
  }

  /// op_id を生成する（spec §5.4: §5.3 と同一規則・operations 内で一意）。
  String generateOpId(Iterable<String> existingOpIds) {
    final existing = existingOpIds.toSet();
    final prefix = devicePrefix(config.deviceId);
    for (var attempt = 0; attempt < 100; attempt++) {
      final opId =
          '$prefix-${DateTime.now().millisecondsSinceEpoch}-${randomHex(4)}';
      if (!existing.contains(opId)) {
        return opId;
      }
    }
    throw StateError('一意な op_id を生成できませんでした');
  }

  /// 保存・取消の操作を自分の state へ追記する（spec §8.2/§8.4）。
  /// 音声の取得・削除は行わない（呼び出し側で §8.3/§8.4 の手順を扱う）。
  Future<DeviceState> setSaved(String videoId, bool saved) =>
      withFileLock(ownStateFile(), () => _appendSaveOp(videoId, saved));

  Future<DeviceState> _appendSaveOp(String videoId, bool saved) async {
    if (!isValidVideoId(videoId)) {
      throw SyncException('video_id が不正です: $videoId');
    }
    final own = await _readOwnState(createIfMissing: true);
    final op = SaveOp(
      opId: generateOpId([
        for (final existing in own.operations) existing.opId,
      ]),
      trackId: videoId,
      saved: saved,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    final updated = own.copyWith(operations: [...own.operations, op]);
    await _writeOwnState(updated);
    return updated;
  }

  /// `.stignore` の管理ブロックを再生成する（spec §9.2）。
  ///
  /// PC（保管役）は音声を既定除外しない。Android は端末内の取得状態
  /// （fetchTargets）から例外行を列挙し、`/audio/**` で既定除外する。
  Future<void> regenerateStignore(
    Iterable<String> fetchIds, {
    required bool isKeeper,
  }) async {
    final existing = await stignoreFile.exists()
        ? await stignoreFile.readAsString()
        : null;
    final fetchSet = fetchIds.toSet();
    if (stignoreMatchesFetchIds(
          existing,
          isKeeper: isKeeper,
          fetchIds: fetchSet,
        )) {
      return;
    }
    final text = buildStignore(
      existing: existing,
      isKeeper: isKeeper,
      fetchVideoIds: fetchSet,
    );
    await atomicWriteString(
      stignoreFile,
      text,
      beforeReplace: () {
        final current = stignoreFile.existsSync()
            ? stignoreFile.readAsStringSync()
            : null;
        if (current != existing) {
          throw SyncException('.stignore が変更されたため、次の再読込で更新します');
        }
      },
    );
    if (await stignoreFile.readAsString() != text) {
      throw SyncException('.stignore の更新を確認できませんでした');
    }
  }

  Future<EnqueueResult> enqueueTrack(String rawUrl) async {
    final videoId = extractVideoId(rawUrl);
    if (videoId == null) {
      throw SyncException(
        'YouTubeの動画URL（watch?v=… / youtu.be/… / shorts/…）を指定してください',
      );
    }
    final sourceUrl = canonicalVideoUrl(videoId);
    await ensureStructure();
    final existing = await findOpenRequest(videoId: videoId, sourceUrl: sourceUrl);
    if (existing != null) {
      return EnqueueResult(request: existing, duplicate: true);
    }
    final requestId = await generateUniqueId(queueDir, config.deviceId);
    final request = QueueRequest(
      requestId: requestId,
      type: 'track',
      sourceUrl: sourceUrl,
      targetId: videoId,
      requestedBy: config.deviceName,
      requestedAt: isoNow(),
      status: 'requested',
      processedBy: null,
      processedAt: null,
      error: null,
      retryCount: 0,
    );
    await atomicWriteString(
      File(p.join(queueDir.path, '$requestId.json')),
      encodeJson(request.toJson()),
    );
    return EnqueueResult(request: request, duplicate: false);
  }

  Future<QueueRequest?> findOpenRequest({
    String? videoId,
    String? sourceUrl,
  }) async {
    if (!await queueDir.exists()) {
      return null;
    }
    for (final file in await _jsonFiles(queueDir)) {
      final json = tryReadJsonObject(file);
      if (json == null) {
        continue;
      }
      final request = QueueRequest.fromJson(json);
      if (!request.isOpen) {
        continue;
      }
      if ((videoId != null && request.targetId == videoId) ||
          (sourceUrl != null && request.sourceUrl == sourceUrl)) {
        return request;
      }
    }
    return null;
  }

  Future<void> claimRequest(QueueRequest request) async {
    final updated = request.copyWith(
      status: 'processing',
      processedBy: config.deviceName,
      processedAt: null,
      error: null,
    );
    await atomicWriteString(
      File(p.join(queueDir.path, '${request.requestId}.json')),
      encodeJson(updated.toJson()),
    );
  }

  Future<void> finishRequest(
    QueueRequest request, {
    required bool success,
    String? error,
  }) async {
    final updated = request.copyWith(
      status: success ? 'done' : 'failed',
      processedBy: config.deviceName,
      processedAt: isoNow(),
      error: success ? null : (error ?? '不明なエラー'),
      retryCount: success ? request.retryCount : request.retryCount + 1,
    );
    final data = updated.toJson();
    if (success) {
      data['error'] = null;
    }
    await atomicWriteString(
      File(p.join(queueDir.path, '${request.requestId}.json')),
      encodeJson(data),
    );
  }

  Future<void> pruneOldQueue(List<String> warnings) async {
    if (!await queueDir.exists()) {
      return;
    }
    final now = DateTime.now();
    for (final file in await _jsonFiles(queueDir)) {
      final json = tryReadJsonObject(file);
      if (json == null) {
        warnings.add('queue/${p.basename(file.path)} を読み取れないため無視しました');
        continue;
      }
      final request = QueueRequest.fromJson(json);
      if (request.status != 'done' && request.status != 'failed') {
        continue;
      }
      final processedAt = parseIso8601(request.processedAt);
      if (processedAt != null &&
          now.difference(processedAt).inDays >= 7) {
        try {
          await file.delete();
          warnings.add('7日経過した queue/${p.basename(file.path)} を削除しました');
        } on FileSystemException {
          // Another device may have removed it first.
        }
      }
    }
  }

  Future<Map<String, dynamic>?> readRawTrack(String videoId) async =>
      tryReadJsonObject(trackFile(videoId));

  Future<Playlist> createPlaylist({
    required String name,
    String? description,
    List<String> trackIds = const [],
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw SyncException('プレイリスト名を入力してください');
    }
    await ensureStructure();
    final playlistId = await generateUniqueId(playlistsDir, config.deviceId);
    final now = isoNow();
    final playlist = Playlist(
      playlistId: playlistId,
      name: trimmed,
      description: _emptyToNull(description),
      sourceUrl: null,
      trackIds: _unique(trackIds),
      createdBy: config.deviceName,
      createdAt: now,
      updatedAt: now,
      updatedBy: config.deviceName,
    );
    final file = playlistFile(playlistId);
    await atomicWriteString(file, encodeJson(playlist.toJson()));
    return playlist;
  }

  // 表示中に同期された変更を残すため、曲の追加・削除・移動は最新の曲順に適用する。
  Future<Playlist> updatePlaylist(
    Playlist playlist, {
    String? name,
    String? description,
    bool clearDescription = false,
    List<String>? trackIds,
    void Function(List<String> ids)? editTracks,
  }) {
    assert(trackIds == null || editTracks == null);
    final file = playlistFile(playlist.playlistId);
    return withFileLock(file, () async {
      final latest = _readPlaylistForEdit(playlist.playlistId);
      final nextName = name?.trim() ?? latest.name;
      if (nextName.isEmpty) {
        throw SyncException('プレイリスト名を入力してください');
      }
      final nextDescription = description == null && !clearDescription
          ? latest.description
          : _emptyToNull(clearDescription ? null : description);
      final ids = List.of(trackIds ?? latest.trackIds);
      editTracks?.call(ids);
      final nextIds = _unique(ids);
      final nameChanged = nextName != latest.name;
      final descriptionChanged = nextDescription != latest.description;
      final tracksChanged = !listEquals(nextIds, latest.trackIds);
      if (latest.createdAt != playlist.createdAt ||
          latest.createdBy != playlist.createdBy ||
          (nameChanged && latest.name != playlist.name) ||
          (descriptionChanged && latest.description != playlist.description) ||
          (trackIds != null &&
              tracksChanged &&
              !listEquals(playlist.trackIds, latest.trackIds))) {
        throw _playlistChanged();
      }
      if (!nameChanged && !descriptionChanged && !tracksChanged) {
        return latest;
      }
      final updated = latest.copyWith(
        name: nextName,
        description: nextDescription,
        clearDescription: nextDescription == null,
        trackIds: nextIds,
        updatedAt: isoNow(),
        updatedBy: config.deviceName,
      );
      await atomicWriteString(
        file,
        encodeJson(updated.toJson()),
        beforeReplace: () => _checkPlaylistUnchanged(latest),
      );
      return updated;
    });
  }

  Future<void> deletePlaylist(String playlistId, {Playlist? expected}) {
    final file = playlistFile(playlistId);
    return withFileLock(file, () async {
      if (expected != null) {
        if (expected.playlistId != playlistId) {
          throw _playlistChanged();
        }
        _checkPlaylistUnchanged(expected);
      }
      file.deleteSync();
    });
  }

  Playlist _readPlaylistForEdit(String playlistId) {
    final json = tryReadJsonObject(playlistFile(playlistId));
    if (json == null) {
      throw SyncException('プレイリストを読み込めないため、操作を中止しました');
    }
    final latest = Playlist.fromJson(json);
    final ids = json['track_ids'];
    if (!latest.isValid ||
        latest.playlistId != playlistId ||
        ids is! List ||
        ids.length != latest.trackIds.length) {
      throw SyncException('プレイリストの形式が不正なため、操作を中止しました');
    }
    return latest;
  }

  // updated_at の精度は秒単位のため、同じ秒の編集も含めて内容を比較する。
  void _checkPlaylistUnchanged(Playlist expected) {
    final latest = _readPlaylistForEdit(expected.playlistId);
    if (encodeJson(latest.toJson()) != encodeJson(expected.toJson())) {
      throw _playlistChanged();
    }
  }

  SyncException _playlistChanged() =>
      SyncException('プレイリストが更新されました。内容を確認してもう一度操作してください');

  Future<bool> audioExists(String videoId) => audioFile(videoId).exists();

  Future<bool> thumbsExist(String videoId) => thumbFile(videoId).exists();
}

List<String> _unique(Iterable<String> values) {
  final seen = <String>{};
  final result = <String>[];
  for (final value in values) {
    if (value.isNotEmpty && seen.add(value)) {
      result.add(value);
    }
  }
  return result;
}

String? _emptyToNull(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}
