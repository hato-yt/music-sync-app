final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');
final RegExp _urlVideoPattern = RegExp(
  r'(?:[?&]v=|youtu\.be/|/shorts/|/embed/|/live/)([A-Za-z0-9_-]{11})',
);

bool isValidVideoId(String value) => _videoIdPattern.hasMatch(value);

String? extractVideoId(String input) {
  final text = input.trim();
  if (isValidVideoId(text)) {
    return text;
  }
  final match = _urlVideoPattern.firstMatch(text);
  return match?.group(1);
}

String canonicalVideoUrl(String videoId) =>
    'https://www.youtube.com/watch?v=$videoId';

String? canonicalizeVideoUrl(String input) {
  final videoId = extractVideoId(input);
  return videoId == null ? null : canonicalVideoUrl(videoId);
}

String youtubeThumbnailUrl(String videoId, {String size = 'mqdefault'}) =>
    'https://i.ytimg.com/vi/$videoId/$size.jpg';

bool isYouTubeUrl(String input) {
  final text = input.toLowerCase();
  return text.contains('youtube.com') || text.contains('youtu.be');
}
