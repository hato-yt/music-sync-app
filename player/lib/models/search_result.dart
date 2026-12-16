import '../core/youtube_url.dart';

class SearchResult {
  const SearchResult({
    required this.videoId,
    required this.title,
    required this.uploader,
    required this.durationSec,
    required this.thumbnailUrl,
  });

  final String videoId;
  final String title;
  final String? uploader;
  final int? durationSec;
  final String? thumbnailUrl;

  String get url => canonicalVideoUrl(videoId);

  factory SearchResult.fromYtDlpEntry(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString();
    final rawThumb = json['thumbnail'] as String?;
    final thumbnails = json['thumbnails'];
    String? thumbnail = rawThumb;
    if (thumbnail == null && thumbnails is List && thumbnails.isNotEmpty) {
      final last = thumbnails.last;
      if (last is Map && last['url'] is String) {
        thumbnail = last['url'] as String;
      }
    }
    return SearchResult(
      videoId: id,
      title: (json['title'] ?? id).toString(),
      uploader: (json['uploader'] ?? json['channel']) as String?,
      durationSec: _asInt(json['duration']),
      thumbnailUrl: thumbnail ??
          (isValidVideoId(id) ? youtubeThumbnailUrl(id) : null),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': videoId,
        'title': title,
        'uploader': uploader,
        'duration': durationSec,
        'thumbnail': thumbnailUrl,
      };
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
