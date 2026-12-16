import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/app_info.dart';
import '../core/youtube_url.dart';

class CoverResult {
  const CoverResult({
    required this.bytes,
    required this.source,
    required this.remoteUrl,
  });

  final Uint8List bytes;
  final String source;
  final String remoteUrl;
}

class CoverArtService {
  CoverArtService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<CoverResult?> fetch({
    required String videoId,
    String? releaseId,
    String? releaseGroupId,
  }) async {
    final candidates = <String>[];
    if (releaseId != null) {
      candidates.add('https://coverartarchive.org/release/$releaseId/front-500');
      candidates.add('https://coverartarchive.org/release/$releaseId/front');
    }
    if (releaseGroupId != null) {
      candidates.add(
        'https://coverartarchive.org/release-group/$releaseGroupId/front-500',
      );
      candidates.add(
        'https://coverartarchive.org/release-group/$releaseGroupId/front',
      );
    }
    for (final url in candidates) {
      final bytes = await _fetchImage(url);
      if (bytes != null) {
        return CoverResult(
          bytes: bytes,
          source: 'coverartarchive',
          remoteUrl: url,
        );
      }
    }
    for (final size in const [
      'maxresdefault',
      'sddefault',
      'hqdefault',
      'mqdefault',
      'default',
    ]) {
      final url = youtubeThumbnailUrl(videoId, size: size);
      final bytes = await _fetchImage(url);
      if (bytes != null) {
        return CoverResult(bytes: bytes, source: 'youtube', remoteUrl: url);
      }
    }
    return null;
  }

  Future<Uint8List?> _fetchImage(String url) async {
    try {
      final response = await _client.get(
        Uri.parse(url),
        headers: {'User-Agent': '$kAppName/$kAppVersion'},
      ).timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        return null;
      }
      final contentType = response.headers['content-type'] ?? '';
      if (!contentType.startsWith('image/')) {
        return null;
      }
      if (response.bodyBytes.length <= 2000) {
        return null;
      }
      return response.bodyBytes;
    } on Object {
      return null;
    }
  }
}
