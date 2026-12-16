import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/json_io.dart';

/// 再生キューと再生位置の永続化（アプリ再起動後の復元用）。
/// 保存先は同期フォルダ外のアプリデータ領域（端末ローカルの状態）。
class StoredTrack {
  const StoredTrack({
    required this.videoId,
    required this.title,
    required this.artist,
    required this.album,
  });

  final String videoId;
  final String title;
  final String artist;
  final String album;

  Map<String, dynamic> toJson() => {
        'video_id': videoId,
        'title': title,
        'artist': artist,
        'album': album,
      };

  static StoredTrack? fromJson(Map<String, dynamic> json) {
    final videoId = (json['video_id'] ?? '').toString();
    if (videoId.isEmpty) {
      return null;
    }
    return StoredTrack(
      videoId: videoId,
      title: (json['title'] ?? videoId).toString(),
      artist: (json['artist'] ?? '').toString(),
      album: (json['album'] ?? '').toString(),
    );
  }
}

class PlaybackState {
  const PlaybackState({
    required this.tracks,
    required this.index,
    required this.positionMs,
    required this.savedAt,
    this.loop = 'none',
    this.shuffle = false,
  });

  final List<StoredTrack> tracks;
  final int index;
  final int positionMs;
  final String savedAt;

  /// 'none' | 'all' | 'one'
  final String loop;
  final bool shuffle;

  Map<String, dynamic> toJson() => {
        'tracks': [for (final track in tracks) track.toJson()],
        'index': index,
        'position_ms': positionMs,
        'saved_at': savedAt,
        'loop': loop,
        'shuffle': shuffle,
      };

  static PlaybackState? fromJson(Map<String, dynamic> json) {
    final rawTracks = json['tracks'];
    if (rawTracks is! List || rawTracks.isEmpty) {
      return null;
    }
    final tracks = <StoredTrack>[];
    for (final entry in rawTracks) {
      if (entry is Map) {
        final track = StoredTrack.fromJson(entry.cast<String, dynamic>());
        if (track != null) {
          tracks.add(track);
        }
      }
    }
    if (tracks.isEmpty) {
      return null;
    }
    final index = _asInt(json['index']) ?? 0;
    final positionMs = _asInt(json['position_ms']) ?? 0;
    final rawLoop = (json['loop'] ?? 'none').toString();
    return PlaybackState(
      tracks: tracks,
      index: index.clamp(0, tracks.length - 1),
      positionMs: positionMs < 0 ? 0 : positionMs,
      savedAt: (json['saved_at'] ?? '').toString(),
      loop: switch (rawLoop) {
        'all' => 'all',
        'one' => 'one',
        _ => 'none',
      },
      shuffle: json['shuffle'] == true,
    );
  }
}

class PlaybackStateStore {
  PlaybackStateStore(this.directory);

  /// アプリデータ領域のディレクトリ（同期フォルダの外）。
  final Directory directory;

  File get file => File(p.join(directory.path, 'playback_state.json'));

  Future<PlaybackState?> load() async {
    final json = tryReadJsonObject(file);
    if (json == null) {
      return null;
    }
    return PlaybackState.fromJson(json);
  }

  Future<void> save(PlaybackState state) async {
    await atomicWriteString(file, encodeJson(state.toJson()));
  }

  Future<void> clear() async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // Best effort.
    }
  }
}

int? _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value);
  }
  return null;
}
