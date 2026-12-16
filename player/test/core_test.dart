import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/core/app_info.dart';
import 'package:music_sync_player/core/json_io.dart';
import 'package:music_sync_player/core/time.dart';
import 'package:music_sync_player/core/youtube_url.dart';
import 'package:music_sync_player/models/track.dart';
import 'package:music_sync_player/sync/ids.dart';
import 'package:music_sync_player/sync/stignore.dart';
import 'package:music_sync_player/sync/track_merge.dart';

const _idA = 'aaaaaaaaaa1';
const _idB = 'bbbbbbbbbb2';

void main() {
  group('JSON serialization', () {
    test('uses two-space indentation and one trailing newline', () {
      final text = encodeJson({'b': 1, 'a': 'あ'});
      expect(text, '{\n  "b": 1,\n  "a": "あ"\n}\n');
      expect(text.endsWith('\n'), isTrue);
      expect(text.contains('\r'), isFalse);
    });
  });

  group('time', () {
    test('formats ISO8601 with a timezone offset', () {
      final text = formatIso8601(DateTime(2026, 12, 4, 18, 5, 6));
      expect(
        RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}$')
            .hasMatch(text),
        isTrue,
      );
    });
  });

  group('YouTube URL', () {
    test('normalizes supported URL forms', () {
      expect(extractVideoId('dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
      expect(
        extractVideoId('https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=1'),
        'dQw4w9WgXcQ',
      );
      expect(extractVideoId('https://youtu.be/dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
      expect(
        extractVideoId('https://www.youtube.com/shorts/dQw4w9WgXcQ'),
        'dQw4w9WgXcQ',
      );
      expect(canonicalizeVideoUrl('https://youtu.be/dQw4w9WgXcQ'),
          'https://www.youtube.com/watch?v=dQw4w9WgXcQ');
      expect(extractVideoId('not a url'), isNull);
    });
  });

  group('id generation', () {
    test('uses the device prefix, milliseconds and 4 hex chars', () async {
      final dir = await Directory.systemTemp.createTemp('musicsync-id-');
      addTearDown(() => dir.delete(recursive: true));
      final id = await generateUniqueId(dir, 'KQ7XG2D-RTF7YB2');
      expect(
        RegExp(r'^KQ7XG2D-\d+-\b[0-9a-f]{4}\b$').hasMatch(id),
        isTrue,
        reason: id,
      );
    });
  });

  group('.stignore managed block', () {
    test('sorts exceptions and appends the fixed trailer on a new file', () {
      final text = buildStignore(
        existing: null,
        isKeeper: false,
        fetchVideoIds: [_idB, _idA],
      );
      expect(text, startsWith(kManagedBeginMarker));
      expect(
        text.indexOf('!/audio/$_idA.m4a'),
        lessThan(text.indexOf('!/audio/$_idB.m4a')),
      );
      expect(text.indexOf('!/audio/$_idB.m4a'),
          lessThan(text.indexOf('(?d)*.tmp')));
      expect(text.indexOf('(?d)*.tmp'), lessThan(text.indexOf('/audio/**')));
      expect(text, contains(kManagedEndMarker));
      expect(text, contains(kManagedTrailer));
    });

    test('keeper (PC) block has no exceptions and no audio exclusion', () {
      final text = buildStignore(
        existing: null,
        isKeeper: true,
      );
      expect(text, startsWith(kManagedBeginMarker));
      expect(parseManagedBlockSavedIds(text), isEmpty);
      expect(RegExp(r'^/audio/\*\*$', multiLine: true).hasMatch(text), isFalse);
      expect(text, contains('(?d)*.tmp'));
      expect(text, contains(kManagedTrailer));
    });

    test('replaces only the managed block and keeps manual additions', () {
      const existing = '''
// manual before
// BEGIN AppName MANAGED
!/audio/old.m4a
(?d)*.tmp
/audio/**
// END AppName MANAGED
// my own rule
manual.txt
''';
      final text = buildStignore(
        existing: existing,
        isKeeper: false,
        fetchVideoIds: ['dQw4w9WgXcQ'],
      );
      expect(text, contains('// manual before'));
      expect(text, contains('// my own rule\nmanual.txt'));
      expect(text, isNot(contains('!/audio/old.m4a')));
      expect(text, contains('!/audio/dQw4w9WgXcQ.m4a'));
      expect(parseManagedBlockSavedIds(text), {'dQw4w9WgXcQ'});
    });

    test('is idempotent for the same fetch set', () {
      final first = buildStignore(
        existing: null,
        isKeeper: false,
        fetchVideoIds: ['aaaaaaaaaaa'],
      );
      final second = buildStignore(
        existing: first,
        isKeeper: false,
        fetchVideoIds: ['aaaaaaaaaaa'],
      );
      expect(second, first);
    });
  });

  group('track merge', () {
    test('keeps first added_by/added_at and only fills null fields', () {
      final now = isoNow();
      final newData = <String, dynamic>{
        'video_id': 'dQw4w9WgXcQ',
        'title': 'new title',
        'artist': 'new artist',
        'album': 'new album',
        'album_artist': null,
        'track_number': null,
        'year': null,
        'genre': null,
        'duration_sec': 213,
        'source_url': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        'thumbnail_url': 'https://example.com/new.jpg',
        'audio_file': 'audio/dQw4w9WgXcQ.m4a',
        'musicbrainz': null,
        'metadata_source': 'youtube',
        'added_by': 'new-device',
        'added_at': now,
        'updated_at': now,
        'status': 'ready',
        'error': null,
        'future_field': 'new',
      };
      final existing = <String, dynamic>{
        'video_id': 'dQw4w9WgXcQ',
        'title': 'old title',
        'artist': null,
        'album': null,
        'album_artist': null,
        'track_number': null,
        'year': null,
        'genre': null,
        'duration_sec': 200,
        'source_url': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        'thumbnail_url': 'https://example.com/old.jpg',
        'audio_file': 'audio/dQw4w9WgXcQ.m4a',
        'musicbrainz': null,
        'metadata_source': 'youtube',
        'added_by': 'first-device',
        'added_at': '2026-01-01T00:00:00+09:00',
        'updated_at': '2026-01-01T00:00:00+09:00',
        'status': 'failed',
        'error': 'old error',
        'existing_unknown': 42,
      };
      final merged = mergeTrackData(newData, existing);
      expect(merged['added_by'], 'first-device');
      expect(merged['added_at'], '2026-01-01T00:00:00+09:00');
      expect(merged['title'], 'old title');
      expect(merged['artist'], 'new artist');
      expect(merged['thumbnail_url'], 'https://example.com/old.jpg');
      expect(merged['status'], 'ready');
      expect(merged['error'], isNull);
      expect(merged['existing_unknown'], 42);
      expect(merged.containsKey('future_field'), isFalse);
    });
  });

  group('Track validation', () {
    test('accepts the spec example shape', () {
      final track = Track.fromJson({
        'video_id': 'dQw4w9WgXcQ',
        'title': 'Never Gonna Give You Up',
        'artist': 'Rick Astley',
        'duration_sec': 213,
        'source_url': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        'audio_file': 'audio/dQw4w9WgXcQ.m4a',
        'added_by': 'PC-Desktop',
        'added_at': '2026-11-30T18:00:00+09:00',
        'status': 'ready',
      });
      expect(track.isValid, isTrue);
    });
  });
}
