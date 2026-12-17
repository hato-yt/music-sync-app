import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/app_config.dart';
import '../core/exceptions.dart';
import '../core/youtube_url.dart';
import '../models/search_result.dart';

class SearchService {
  SearchService(this._config);

  final AppConfig _config;

  static const MethodChannel _androidChannel =
      MethodChannel('music_sync/ytdlp');

  Future<List<SearchResult>> search(String query, {int limit = 10}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const [];
    }
    final entries = Platform.isAndroid
        ? await _searchAndroid(trimmed, limit)
        : await _searchDesktop(trimmed, limit);
    final results = <SearchResult>[];
    final seen = <String>{};
    for (final entry in entries) {
      final result = SearchResult.fromYtDlpEntry(entry);
      if (!isValidVideoId(result.videoId) || !seen.add(result.videoId)) {
        continue;
      }
      results.add(result);
    }
    return results;
  }

  Future<List<Map<String, dynamic>>> _searchAndroid(
    String query,
    int limit,
  ) async {
    try {
      final raw = await _androidChannel.invokeMethod<List<dynamic>>(
        'search',
        {'query': query, 'limit': limit},
      ).timeout(
        // 初回は内蔵エンジン(Python/FFmpeg)の展開に数分かかる場合がある。
        // タイムアウト後もネイティブ側は処理を続けるため、再検索時に
        // 同じエンジンで処理される。
        const Duration(minutes: 5),
        onTimeout: () => throw SearchException(
          '検索がタイムアウトしました。初回はエンジン準備に時間がかかります。しばらく待ってから再試行してください',
        ),
      );
      if (raw == null) {
        return const [];
      }
      return [
        for (final entry in raw)
          if (entry is Map) entry.cast<String, dynamic>(),
      ];
    } on PlatformException catch (error) {
      throw SearchException(
        'Android内蔵yt-dlpで検索できませんでした: ${error.message ?? error.code}',
      );
    } on TimeoutException {
      throw SearchException(
        '検索がタイムアウトしました。初回はエンジン準備に時間がかかります。しばらく待ってから再試行してください',
      );
    } on MissingPluginException {
      throw SearchException('Android検索プラグインが読み込まれていません');
    }
  }

  Future<List<Map<String, dynamic>>> _searchDesktop(
    String query,
    int limit,
  ) async {
    final executable = _config.ytdlpPath ?? 'yt-dlp';
    final arguments = <String>[
      '--dump-single-json',
      '--flat-playlist',
      '--no-warnings',
      '--no-progress',
      '--socket-timeout',
      '30',
      'ytsearch$limit:$query',
    ];
    ProcessResult result;
    try {
      result = await Process.run(
        executable,
        arguments,
        runInShell: Platform.isWindows,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 75));
    } on TimeoutException {
      throw SearchException('yt-dlp の検索がタイムアウトしました');
    } on ProcessException {
      throw SearchException(
        'yt-dlp が見つかりません。設定の「yt-dlpのパス」に実行ファイルを指定してください',
      );
    }
    if (result.exitCode != 0) {
      final detail = (result.stderr as String).trim();
      throw SearchException(
        'yt-dlp の検索に失敗しました${detail.isEmpty ? '' : ': $detail'}',
      );
    }
    final text = (result.stdout as String).trim();
    if (text.isEmpty) {
      return const [];
    }
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw SearchException('yt-dlp の検索結果をJSONとして解釈できませんでした');
    }
    if (decoded is! Map) {
      return const [];
    }
    final entries = decoded['entries'];
    if (entries is! List) {
      return const [];
    }
    return [
      for (final entry in entries)
        if (entry is Map) entry.cast<String, dynamic>(),
    ];
  }
}
