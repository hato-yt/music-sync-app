// ignore_for_file: prefer_initializing_formals

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ytdlp_flutter/ytdlp_flutter.dart';

import '../core/app_config.dart';
import '../core/exceptions.dart';
import '../core/json_io.dart';
import '../core/time.dart';
import '../core/youtube_url.dart';
import '../models/queue_request.dart';
import '../models/track.dart';
import '../sync/sync_repository.dart';
import '../sync/track_merge.dart';
import 'cover_art.dart';
import 'musicbrainz.dart';

class DownloadProgress {
  const DownloadProgress({
    required this.stage,
    required this.message,
    this.fraction,
  });

  final String stage;
  final String message;
  final double? fraction;
}

class DownloadOutcome {
  const DownloadOutcome({
    required this.videoId,
    required this.track,
    required this.duplicate,
    required this.message,
  });

  final String videoId;
  final Track track;
  final bool duplicate;
  final String message;
}

class DownloadService {
  DownloadService({
    required SyncRepository repository,
    required AppConfig config,
    MusicBrainzClient? musicBrainz,
    CoverArtService? coverArt,
  })  : _repository = repository,
        _config = config,
        _musicBrainz = musicBrainz ?? MusicBrainzClient(),
        _coverArt = coverArt ?? CoverArtService();

  final SyncRepository _repository;
  final AppConfig _config;
  final MusicBrainzClient _musicBrainz;
  final CoverArtService _coverArt;

  Future<DownloadOutcome> downloadOnDevice(
    String rawUrl, {
    void Function(DownloadProgress progress)? onProgress,
  }) async {
    if (!Platform.isAndroid) {
      throw DownloadException('単体ダウンロードはAndroid端末でのみ利用できます');
    }
    final videoId = extractVideoId(rawUrl);
    if (videoId == null) {
      throw DownloadException(
        'YouTubeの動画URL（watch?v=… / youtu.be/… / shorts/…）を指定してください',
      );
    }
    final sourceUrl = canonicalVideoUrl(videoId);
    await _repository.ensureStructure();

    final existingRaw = await _repository.readRawTrack(videoId);
    final audioExists = await _repository.audioExists(videoId);
    if (existingRaw != null) {
      final existing = Track.fromJson(existingRaw);
      if (existing.isReady && audioExists) {
        onProgress?.call(
          const DownloadProgress(stage: 'duplicate', message: '既にダウンロード済みです'),
        );
        final open = await _repository.findOpenRequest(
          videoId: videoId,
          sourceUrl: sourceUrl,
        );
        if (open != null && open.status == 'requested') {
          await _repository.claimRequest(open);
          await _repository.finishRequest(open, success: true);
        }
        return DownloadOutcome(
          videoId: videoId,
          track: existing,
          duplicate: true,
          message: '同じ曲が既にあります（ダウンロードしませんでした）',
        );
      }
    }

    var request = await _repository.findOpenRequest(
      videoId: videoId,
      sourceUrl: sourceUrl,
    );
    if (request == null) {
      final enqueued = await _repository.enqueueTrack(sourceUrl);
      request = enqueued.request;
    } else if (request.status == 'processing' &&
        request.processedBy != _config.deviceName &&
        !_isStaleProcessing(request)) {
      throw DownloadException(
        'この曲は他の端末が処理中です（10分以上経過すると再取得できます）',
      );
    }
    await _repository.claimRequest(request);

    final workDirectory =
        await Directory.systemTemp.createTemp('musicsync-android-dl-');
    final writtenFiles = <File>[];
    var trackWritten = false;
    try {
      onProgress?.call(
        const DownloadProgress(stage: 'init', message: 'yt-dlpを準備中'),
      );
      await Ytdlp.init();

      onProgress?.call(
        const DownloadProgress(stage: 'info', message: '動画情報を取得中'),
      );
      final info = await Ytdlp.getVideoInfo(sourceUrl);
      if (info.id.isNotEmpty && info.id != videoId) {
        throw DownloadException('取得した動画IDがURLと一致しません');
      }
      final duration = info.durationSeconds?.round() ?? 0;
      if (duration < 1) {
        throw DownloadException('動画の長さを取得できませんでした');
      }
      final title = info.title.trim();
      if (title.isEmpty) {
        throw DownloadException('動画タイトルを取得できませんでした');
      }
      final channel = info.uploader;

      onProgress?.call(
        const DownloadProgress(
          stage: 'musicbrainz',
          message: 'MusicBrainz照合中',
        ),
      );
      final match = await _musicBrainz.match(
        rawTitle: title,
        channel: channel,
        durationSec: duration,
      );
      onProgress?.call(
        DownloadProgress(
          stage: 'musicbrainz',
          message: match == null
              ? '照合できなかったためYouTubeの情報を採用します'
              : '照合成功: ${match.title} / ${match.artist ?? 'アーティスト不明'}',
        ),
      );

      onProgress?.call(
        const DownloadProgress(stage: 'coverart', message: 'ジャケット取得中'),
      );
      final cover = await _coverArt.fetch(
        videoId: videoId,
        releaseId: match?.releaseId,
        releaseGroupId: match?.releaseGroupId,
      );
      if (cover == null) {
        // ジャケット取得失敗で曲自体を失うのは過剰なため、サムネ無しで続行する。
        // track JSON の thumbnail_url にはYouTubeサムネが入るためUI表示は保たれる。
        onProgress?.call(
          const DownloadProgress(
            stage: 'coverart',
            message: 'ジャケット画像を取得できず（なしで続行します）',
          ),
        );
      }

      onProgress?.call(
        const DownloadProgress(
          stage: 'download',
          message: '音声をダウンロード中',
          fraction: 0,
        ),
      );
      final downloadedPath = await Ytdlp.downloadAudio(
        url: sourceUrl,
        outputDir: workDirectory.path,
        taskId: 'musicsync-$videoId-${DateTime.now().millisecondsSinceEpoch}',
        format: 'bestaudio/best',
        audioFormat: 'm4a',
        onProgress: (progress) {
          onProgress?.call(
            DownloadProgress(
              stage: 'download',
              message: '音声をダウンロード中',
              fraction: progress.fraction,
            ),
          );
        },
      );
      final downloaded = File(downloadedPath);
      if (!await downloaded.exists() || await downloaded.length() == 0) {
        throw DownloadException('ダウンロードした音声ファイルが空です');
      }
      if (p.extension(downloaded.path).toLowerCase() != '.m4a') {
        throw DownloadException('m4aへの変換結果を確認できませんでした');
      }

      final now = isoNow();
      final trackData = _buildTrackData(
        videoId: videoId,
        info: info,
        duration: duration,
        match: match,
        now: now,
      );
      final merged = mergeTrackData(trackData, existingRaw);
      final mergedTrack = Track.fromJson(merged);

      onProgress?.call(
        const DownloadProgress(stage: 'write', message: '同期フォルダへ書き込み中'),
      );
      final audioFile = _repository.audioFile(videoId);
      final thumbFile = _repository.thumbFile(videoId);
      final audioExisted = await audioFile.exists();
      final thumbExisted = await thumbFile.exists();
      if (!audioExisted) {
        writtenFiles.add(audioFile);
      }
      if (cover != null && !thumbExisted) {
        writtenFiles.add(thumbFile);
      }
      await atomicCopyFile(downloaded, audioFile);
      if (cover != null) {
        await atomicWriteBytes(thumbFile, cover.bytes);
      }
      if (!await audioFile.exists() || await audioFile.length() == 0) {
        throw DownloadException('audioファイルの書き込みを確認できませんでした');
      }
      if (cover != null && !await thumbFile.exists()) {
        throw DownloadException('thumbsファイルの書き込みを確認できませんでした');
      }
      await atomicWriteString(
        _repository.trackFile(videoId),
        encodeJson(merged),
      );
      trackWritten = true;

      // 保存（保存セットへの追加）は行わない。spec §8.1: 保存はユーザーの
      // 保存タップのみ。端末内DLで音源はローカルに置かれ、保存タップで
      // .stignore 例外が付き他端末へ共有が始まる。
      await _repository.finishRequest(request, success: true);
      onProgress?.call(
        const DownloadProgress(stage: 'done', message: '完了しました'),
      );
      return DownloadOutcome(
        videoId: videoId,
        track: mergedTrack,
        duplicate: false,
        message: 'ダウンロードしました（保存するには一覧で「保存」をタップしてください）',
      );
    } on Object catch (error) {
      if (!trackWritten) {
        for (final file in writtenFiles) {
          await deleteIfExists(file);
        }
      }
      try {
        await _repository.finishRequest(
          request,
          success: false,
          error: error.toString(),
        );
      } on Object {
        // The next watcher run can retry cleanup/reporting.
      }
      if (error is DownloadException) {
        rethrow;
      }
      throw DownloadException('ダウンロードに失敗しました: $error');
    } finally {
      try {
        await workDirectory.delete(recursive: true);
      } on Object {
        // Best effort temp cleanup.
      }
    }
  }

  Map<String, dynamic> _buildTrackData({
    required String videoId,
    required VideoInfo info,
    required int duration,
    required MusicBrainzMatch? match,
    required String now,
  }) {
    final artistGuess = MusicBrainzClient.cleanChannel(info.uploader);
    final thumbnailUrl =
        info.thumbnailUrl ?? youtubeThumbnailUrl(videoId, size: 'hqdefault');
    final String title;
    final String? artist;
    final String? album;
    final String? albumArtist;
    final int? trackNumber;
    final int? year;
    final Object? musicbrainz;
    final String metadataSource;
    if (match != null) {
      title = match.title;
      artist = match.artist;
      album = match.album;
      albumArtist = match.albumArtist;
      trackNumber = match.trackNumber;
      year = match.year;
      musicbrainz = {
        'recording_id': match.recordingId,
        'release_id': match.releaseId,
      };
      metadataSource = 'musicbrainz';
    } else {
      title = info.title;
      artist = artistGuess;
      album = null;
      albumArtist = null;
      trackNumber = null;
      year = null;
      musicbrainz = null;
      metadataSource = 'youtube';
    }
    return {
      'video_id': videoId,
      'title': title,
      'artist': artist,
      'album': album,
      'album_artist': albumArtist,
      'track_number': trackNumber,
      'year': year,
      'genre': null,
      'duration_sec': duration,
      'source_url': canonicalVideoUrl(videoId),
      'thumbnail_url': thumbnailUrl,
      'audio_file': 'audio/$videoId.m4a',
      'musicbrainz': musicbrainz,
      'metadata_source': metadataSource,
      'added_by': _config.deviceName,
      'added_at': now,
      'updated_at': now,
      'status': 'ready',
      'error': null,
    };
  }

  bool _isStaleProcessing(QueueRequest request) {
    final started =
        parseIso8601(request.processedAt) ?? parseIso8601(request.requestedAt);
    if (started == null) {
      return true;
    }
    return DateTime.now().difference(started) >= const Duration(minutes: 10);
  }
}
