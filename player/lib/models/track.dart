import '../core/youtube_url.dart';

class MusicBrainzIds {
  const MusicBrainzIds({this.recordingId, this.releaseId});

  final String? recordingId;
  final String? releaseId;

  factory MusicBrainzIds.fromJson(Map<String, dynamic>? json) {
    if (json == null) {
      return const MusicBrainzIds();
    }
    return MusicBrainzIds(
      recordingId: json['recording_id'] as String?,
      releaseId: json['release_id'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'recording_id': recordingId,
        'release_id': releaseId,
      };

  bool get isEmpty => recordingId == null && releaseId == null;
}

class Track {
  const Track({
    required this.videoId,
    required this.title,
    required this.artist,
    required this.album,
    required this.albumArtist,
    required this.trackNumber,
    required this.year,
    required this.genre,
    required this.durationSec,
    required this.sourceUrl,
    required this.thumbnailUrl,
    required this.audioFile,
    required this.musicbrainz,
    required this.metadataSource,
    required this.addedBy,
    required this.addedAt,
    required this.updatedAt,
    required this.status,
    required this.error,
    this.extra = const {},
  });

  final String videoId;
  final String title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final int? trackNumber;
  final int? year;
  final String? genre;
  final int durationSec;
  final String sourceUrl;
  final String? thumbnailUrl;
  final String audioFile;
  final MusicBrainzIds? musicbrainz;
  final String? metadataSource;
  final String addedBy;
  final String addedAt;
  final String? updatedAt;
  final String status;
  final String? error;

  /// Unknown fields are preserved when a playlist/track is rewritten.
  final Map<String, dynamic> extra;

  factory Track.fromJson(Map<String, dynamic> json) {
    return Track(
      videoId: (json['video_id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      artist: json['artist'] as String?,
      album: json['album'] as String?,
      albumArtist: json['album_artist'] as String?,
      trackNumber: _asInt(json['track_number']),
      year: _asInt(json['year']),
      genre: json['genre'] as String?,
      durationSec: _asInt(json['duration_sec']) ?? 0,
      sourceUrl: (json['source_url'] ?? '').toString(),
      thumbnailUrl: json['thumbnail_url'] as String?,
      audioFile: (json['audio_file'] ?? '').toString(),
      musicbrainz: json['musicbrainz'] is Map
          ? MusicBrainzIds.fromJson(
              (json['musicbrainz'] as Map).cast<String, dynamic>(),
            )
          : null,
      metadataSource: json['metadata_source'] as String?,
      addedBy: (json['added_by'] ?? '').toString(),
      addedAt: (json['added_at'] ?? '').toString(),
      updatedAt: json['updated_at'] as String?,
      status: (json['status'] ?? '').toString(),
      error: json['error'] as String?,
      extra: _extra(json, _trackKeys),
    );
  }

  static const Set<String> _trackKeys = {
    'video_id',
    'title',
    'artist',
    'album',
    'album_artist',
    'track_number',
    'year',
    'genre',
    'duration_sec',
    'source_url',
    'thumbnail_url',
    'audio_file',
    'musicbrainz',
    'metadata_source',
    'added_by',
    'added_at',
    'updated_at',
    'status',
    'error',
  };

  Map<String, dynamic> toJson() {
    final data = <String, dynamic>{
      'video_id': videoId,
      'title': title,
      'artist': artist,
      'album': album,
      'album_artist': albumArtist,
      'track_number': trackNumber,
      'year': year,
      'genre': genre,
      'duration_sec': durationSec,
      'source_url': sourceUrl,
      'thumbnail_url': thumbnailUrl,
      'audio_file': audioFile,
      'musicbrainz': musicbrainz?.toJson(),
      'metadata_source': metadataSource,
      'added_by': addedBy,
      'added_at': addedAt,
      'updated_at': updatedAt,
      'status': status,
      'error': error,
    };
    data.addAll(extra);
    return data;
  }

  bool get isReady => status == 'ready';
  bool get isFailed => status == 'failed';

  /// Minimal validation of the fields the player relies on (spec §4.1).
  bool get isValid {
    if (!isValidVideoId(videoId) || title.trim().isEmpty) {
      return false;
    }
    if (durationSec < 1) {
      return false;
    }
    if (sourceUrl != canonicalVideoUrl(videoId)) {
      return false;
    }
    if (audioFile != 'audio/$videoId.m4a') {
      return false;
    }
    if (addedBy.trim().isEmpty || addedAt.trim().isEmpty) {
      return false;
    }
    const statuses = {'queued', 'downloading', 'ready', 'failed'};
    return statuses.contains(status);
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

Map<String, dynamic> _extra(
  Map<String, dynamic> json,
  Set<String> knownKeys,
) {
  return {
    for (final entry in json.entries)
      if (!knownKeys.contains(entry.key)) entry.key: entry.value,
  };
}
