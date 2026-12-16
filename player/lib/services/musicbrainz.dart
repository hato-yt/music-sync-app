import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/app_info.dart';

class MusicBrainzMatch {
  const MusicBrainzMatch({
    required this.title,
    required this.artist,
    required this.album,
    required this.albumArtist,
    required this.trackNumber,
    required this.year,
    required this.recordingId,
    required this.releaseId,
    required this.releaseGroupId,
  });

  final String title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final int? trackNumber;
  final int? year;
  final String? recordingId;
  final String? releaseId;
  final String? releaseGroupId;
}

class MusicBrainzClient {
  MusicBrainzClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static DateTime? _lastRequest;

  static final RegExp _bracketPattern =
      RegExp(r'[（(\[【][^（）()\[\]【】]*[）)\]】]');
  static final RegExp _noisePattern = RegExp(
    r'official|video|mv|pv|music|lyric|clip|hd|4k|short|full|フル|ver\.|remaster|audio|visual',
    caseSensitive: false,
  );
  static final RegExp _topicPattern =
      RegExp(r'\s*[-–]\s*Topic\s*$', caseSensitive: false);

  Future<MusicBrainzMatch?> match({
    required String rawTitle,
    required String? channel,
    required int durationSec,
  }) async {
    final artistGuess = cleanChannel(channel);
    final baseTitle = stripBracketNoise(rawTitle);
    final queryTitle = splitArtistTitle(baseTitle, artistGuess) ?? baseTitle;
    final parameters = <String, String>{
      'query': _buildQuery(queryTitle, artistGuess),
      'fmt': 'json',
      'limit': '25',
    };
    final json = await _getJson('recording', parameters);
    final recordings = json?['recordings'];
    if (recordings is! List) {
      return null;
    }

    final candidates = <_Candidate>[];
    for (final entry in recordings) {
      if (entry is! Map) {
        continue;
      }
      final recording = entry.cast<String, dynamic>();
      final title = (recording['title'] ?? '').toString();
      if (!_titlePass(queryTitle, title)) {
        continue;
      }
      final artist = _firstArtistName(recording['artist-credit']);
      if (!_artistPass(artistGuess, artist)) {
        continue;
      }
      final lengthMs = _asInt(recording['length']);
      if (lengthMs == null || lengthMs <= 0) {
        continue;
      }
      final difference = (lengthMs / 1000.0 - durationSec).abs();
      if (difference > 15) {
        continue;
      }
      candidates.add(
        _Candidate(
          difference: difference,
          score: _asInt(recording['score']) ?? 0,
          data: recording,
        ),
      );
    }
    if (candidates.isEmpty) {
      return null;
    }
    candidates.sort((a, b) {
      final byDifference = a.difference.compareTo(b.difference);
      if (byDifference != 0) {
        return byDifference;
      }
      return b.score.compareTo(a.score);
    });

    final recording = candidates.first.data;
    final releases = recording['releases'];
    final release = _pickRelease(releases);
    var album = release == null ? null : (release['title'] as String?);
    String? albumArtist;
    int? trackNumber;
    int? year;
    String? releaseId;
    String? releaseGroupId;

    if (release != null) {
      releaseId = release['id'] as String?;
      final group = release['release-group'];
      if (group is Map) {
        releaseGroupId = group['id'] as String?;
      }
      final date = (release['date'] ?? '').toString();
      final parsedYear = int.tryParse(date.length >= 4 ? date.substring(0, 4) : '');
      if (parsedYear != null && parsedYear >= 1900 && parsedYear <= 2100) {
        year = parsedYear;
      }
      final enriched = await _enrichRelease(
        releaseId: releaseId,
        recordingId: recording['id'] as String?,
      );
      if (enriched != null) {
        album = enriched.album ?? album;
        albumArtist = enriched.albumArtist;
        trackNumber = enriched.trackNumber;
        year = enriched.year ?? year;
        releaseGroupId = enriched.releaseGroupId ?? releaseGroupId;
      }
    }

    return MusicBrainzMatch(
      title: (recording['title'] ?? rawTitle).toString(),
      artist: _firstArtistName(recording['artist-credit']),
      album: album,
      albumArtist: albumArtist,
      trackNumber: trackNumber,
      year: year,
      recordingId: recording['id'] as String?,
      releaseId: releaseId,
      releaseGroupId: releaseGroupId,
    );
  }

  Future<_ReleaseEnrichment?> _enrichRelease({
    required String? releaseId,
    required String? recordingId,
  }) async {
    if (releaseId == null || recordingId == null) {
      return null;
    }
    final json = await _getJson(
      'release/$releaseId',
      {'inc': 'artist-credits+release-groups+recordings', 'fmt': 'json'},
    );
    final release = json?['release'];
    if (release is! Map) {
      return null;
    }
    final data = release.cast<String, dynamic>();
    String? albumArtist;
    final credits = data['artist-credit'];
    if (credits is List) {
      for (final credit in credits) {
        if (credit is Map && credit['name'] is String) {
          albumArtist = credit['name'] as String;
          break;
        }
      }
    }
    int? year;
    final date = (data['date'] ?? '').toString();
    final parsedYear =
        int.tryParse(date.length >= 4 ? date.substring(0, 4) : '');
    if (parsedYear != null && parsedYear >= 1900 && parsedYear <= 2100) {
      year = parsedYear;
    }
    String? releaseGroupId;
    final group = data['release-group'];
    if (group is Map) {
      releaseGroupId = group['id'] as String?;
    }
    int? trackNumber;
    final media = data['media'];
    if (media is List) {
      outer:
      for (final medium in media) {
        if (medium is! Map) {
          continue;
        }
        final tracks = medium['tracks'];
        if (tracks is! List) {
          continue;
        }
        for (final track in tracks) {
          if (track is! Map) {
            continue;
          }
          final recording = track['recording'];
          if (recording is Map && recording['id'] == recordingId) {
            final position = _asInt(track['position']);
            if (position != null && position >= 1 && position <= 999) {
              trackNumber = position;
            }
            break outer;
          }
        }
      }
    }
    return _ReleaseEnrichment(
      album: data['title'] as String?,
      albumArtist: albumArtist,
      trackNumber: trackNumber,
      year: year,
      releaseGroupId: releaseGroupId,
    );
  }

  Future<Map<String, dynamic>?> _getJson(
    String path,
    Map<String, String> parameters,
  ) async {
    await _rateLimit();
    final uri = Uri.https('musicbrainz.org', '/ws/2/$path', parameters);
    try {
      final response = await _client.get(
        uri,
        headers: {
          'User-Agent': '$kAppName/$kAppVersion (personal music-sync tool)',
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        return null;
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return decoded is Map ? decoded.cast<String, dynamic>() : null;
    } on Object {
      return null;
    }
  }

  static Future<void> _rateLimit() async {
    final last = _lastRequest;
    if (last != null) {
      final wait = const Duration(milliseconds: 1100) -
          DateTime.now().difference(last);
      if (wait > Duration.zero) {
        await Future<void>.delayed(wait);
      }
    }
    _lastRequest = DateTime.now();
  }

  static String _buildQuery(String title, String? artist) {
    String escape(String value) =>
        value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    final buffer = StringBuffer('recording:"${escape(title)}"');
    if (artist != null && artist.isNotEmpty) {
      buffer.write(' AND artist:"${escape(artist)}"');
    }
    return buffer.toString();
  }

  static Map<String, dynamic>? _pickRelease(Object? releases) {
    if (releases is! List) {
      return null;
    }
    final entries = releases
        .whereType<Map>()
        .map((entry) => entry.cast<String, dynamic>())
        .where((entry) => entry['id'] != null)
        .toList();
    if (entries.isEmpty) {
      return null;
    }
    entries.sort((a, b) {
      final aOfficial =
          (a['status'] ?? '').toString().toLowerCase() == 'official' ? 0 : 1;
      final bOfficial =
          (b['status'] ?? '').toString().toLowerCase() == 'official' ? 0 : 1;
      if (aOfficial != bOfficial) {
        return aOfficial.compareTo(bOfficial);
      }
      final aDate = (a['date'] ?? '9999').toString();
      final bDate = (b['date'] ?? '9999').toString();
      return aDate.compareTo(bDate);
    });
    return entries.first;
  }

  static String? cleanChannel(String? channel) {
    if (channel == null) {
      return null;
    }
    final cleaned = channel.replaceAll(_topicPattern, '').trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  static String stripBracketNoise(String title) {
    final cleaned = title.replaceAllMapped(_bracketPattern, (match) {
      return _noisePattern.hasMatch(match.group(0)!) ? '' : match.group(0)!;
    });
    return cleaned.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  static String? splitArtistTitle(String title, String? artistGuess) {
    if (artistGuess == null || artistGuess.isEmpty) {
      return null;
    }
    for (final separator in const [' - ', ' − ', ' – ', ' — ']) {
      if (!title.contains(separator)) {
        continue;
      }
      final parts = title.split(separator);
      if (parts.length < 2) {
        continue;
      }
      final left = parts.first;
      final right = parts.sublist(1).join(separator);
      if (left.trim().isEmpty || right.trim().isEmpty) {
        continue;
      }
      final normalizedLeft = _normalize(left);
      final normalizedArtist = _normalize(artistGuess);
      if (normalizedLeft == normalizedArtist ||
          normalizedLeft.contains(normalizedArtist) ||
          normalizedArtist.contains(normalizedLeft)) {
        return right.trim();
      }
    }
    return null;
  }

  static String? _firstArtistName(Object? credit) {
    if (credit is! List) {
      return null;
    }
    for (final entry in credit) {
      if (entry is Map) {
        final name = entry['name'];
        if (name is String && name.isNotEmpty) {
          return name;
        }
        final artist = entry['artist'];
        if (artist is Map && artist['name'] is String) {
          return artist['name'] as String;
        }
      }
    }
    return null;
  }

  static bool _titlePass(String query, String candidate) {
    final a = _normalize(query);
    final b = _normalize(candidate);
    if (a.isEmpty || b.isEmpty) {
      return false;
    }
    if (a == b || a.contains(b) || b.contains(a)) {
      return true;
    }
    return _lcsLength(a, b) / (a.length < b.length ? a.length : b.length) >=
        0.5;
  }

  static bool _artistPass(String? guess, String? candidate) {
    if (guess == null || candidate == null) {
      return true;
    }
    final g = _normalize(guess);
    final c = _normalize(candidate);
    return g == c || g.contains(c) || c.contains(g);
  }

  static String _normalize(String value) =>
      value.replaceAll(RegExp(r'[^\w]+', unicode: true), '').toLowerCase();

  static int _lcsLength(String a, String b) {
    if (a.isEmpty || b.isEmpty) {
      return 0;
    }
    var previous = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      final current = List<int>.filled(b.length + 1, 0);
      for (var j = 1; j <= b.length; j++) {
        current[j] = a[i - 1] == b[j - 1]
            ? previous[j - 1] + 1
            : (previous[j] > current[j - 1] ? previous[j] : current[j - 1]);
      }
      previous = current;
    }
    return previous[b.length];
  }
}

class _Candidate {
  const _Candidate({
    required this.difference,
    required this.score,
    required this.data,
  });

  final double difference;
  final int score;
  final Map<String, dynamic> data;
}

class _ReleaseEnrichment {
  const _ReleaseEnrichment({
    required this.album,
    required this.albumArtist,
    required this.trackNumber,
    required this.year,
    required this.releaseGroupId,
  });

  final String? album;
  final String? albumArtist;
  final int? trackNumber;
  final int? year;
  final String? releaseGroupId;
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
