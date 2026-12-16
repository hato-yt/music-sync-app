/// Applies spec §6.3 when rewriting an existing track:
/// - added_by / added_at keep their first values
/// - status / updated_at / error come from the new processing result
/// - other fields only fill null/missing values; first non-null wins
/// - unknown fields from the existing file are preserved
Map<String, dynamic> mergeTrackData(
  Map<String, dynamic> newData,
  Map<String, dynamic>? existing,
) {
  if (existing == null) {
    return Map<String, dynamic>.from(newData);
  }
  final merged = <String, dynamic>{};
  for (final key in _trackKeyOrder) {
    if (key == 'added_by' || key == 'added_at') {
      final oldValue = existing[key];
      merged[key] = oldValue ?? newData[key];
    } else if (key == 'updated_at' || key == 'status' || key == 'error') {
      merged[key] = newData[key];
    } else {
      final oldValue = existing[key];
      merged[key] = oldValue ?? newData[key];
    }
  }
  for (final entry in existing.entries) {
    if (!merged.containsKey(entry.key)) {
      merged[entry.key] = entry.value;
    }
  }
  return merged;
}

const List<String> _trackKeyOrder = [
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
];
