class Playlist {
  const Playlist({
    required this.playlistId,
    required this.name,
    required this.description,
    required this.sourceUrl,
    required this.trackIds,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
    required this.updatedBy,
    this.extra = const {},
  });

  final String playlistId;
  final String name;
  final String? description;
  final String? sourceUrl;
  final List<String> trackIds;
  final String createdBy;
  final String createdAt;
  final String updatedAt;
  final String updatedBy;
  final Map<String, dynamic> extra;

  factory Playlist.fromJson(Map<String, dynamic> json) {
    final rawTracks = json['track_ids'];
    final trackIds = <String>[];
    if (rawTracks is List) {
      for (final entry in rawTracks) {
        if (entry is String && entry.isNotEmpty && !trackIds.contains(entry)) {
          trackIds.add(entry);
        }
      }
    }
    return Playlist(
      playlistId: (json['playlist_id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      description: json['description'] as String?,
      sourceUrl: json['source_url'] as String?,
      trackIds: trackIds,
      createdBy: (json['created_by'] ?? '').toString(),
      createdAt: (json['created_at'] ?? '').toString(),
      updatedAt: (json['updated_at'] ?? '').toString(),
      updatedBy: (json['updated_by'] ?? '').toString(),
      extra: _playlistExtra(json),
    );
  }

  static const Set<String> _keys = {
    'playlist_id',
    'name',
    'description',
    'source_url',
    'track_ids',
    'created_by',
    'created_at',
    'updated_at',
    'updated_by',
  };

  Map<String, dynamic> toJson() {
    final data = <String, dynamic>{
      'playlist_id': playlistId,
      'name': name,
      'description': description,
      'source_url': sourceUrl,
      'track_ids': List<String>.from(trackIds),
      'created_by': createdBy,
      'created_at': createdAt,
      'updated_at': updatedAt,
      'updated_by': updatedBy,
    };
    data.addAll(extra);
    return data;
  }

  Playlist copyWith({
    String? name,
    String? description,
    bool clearDescription = false,
    String? sourceUrl,
    List<String>? trackIds,
    String? updatedAt,
    String? updatedBy,
  }) {
    return Playlist(
      playlistId: playlistId,
      name: name ?? this.name,
      description: clearDescription ? null : description ?? this.description,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      trackIds: trackIds ?? List<String>.from(this.trackIds),
      createdBy: createdBy,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      updatedBy: updatedBy ?? this.updatedBy,
      extra: extra,
    );
  }

  bool get isValid =>
      playlistId.isNotEmpty &&
      name.trim().isNotEmpty &&
      createdBy.trim().isNotEmpty &&
      createdAt.trim().isNotEmpty &&
      updatedAt.trim().isNotEmpty &&
      updatedBy.trim().isNotEmpty;
}

Map<String, dynamic> _playlistExtra(Map<String, dynamic> json) => {
      for (final entry in json.entries)
        if (!Playlist._keys.contains(entry.key)) entry.key: entry.value,
    };
