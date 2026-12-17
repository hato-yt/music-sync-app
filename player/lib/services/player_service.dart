import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_media_session/flutter_media_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../core/app_info.dart';
import '../core/json_io.dart';
import '../core/time.dart';
import '../models/track.dart';
import 'playback_state.dart' as playback;
import 'shuffle_order.dart';

class PlayerService extends ChangeNotifier {
  PlayerService();

  /// 実機では init() 初回アクセス時に生成する。テスト環境（init しない
  /// AppState 単体テスト等）では生成されないよう遅延生成にしている。
  /// media_kit must be registered before AudioPlayer is constructed.
  late final AudioPlayer player = _createPlayer();

  /// media_kit must be registered before AudioPlayer is constructed.
  static AudioPlayer _createPlayer() {
    if (Platform.isWindows) {
      JustAudioMediaKit.ensureInitialized(linux: false, windows: true);
    }
    return AudioPlayer();
  }
  FlutterMediaSession? _mediaSession;
  List<Track> _queue = const [];
  List<Track> _baseQueue = const [];
  String _syncFolder = '';
  String? _lastError;
  bool _initialized = false;
  bool _notificationPermissionRequested = false;
  bool _shuffle = false;
  LoopMode _loopMode = LoopMode.off;
  bool _reloadingQueue = false;
  playback.PlaybackStateStore? _stateStore;
  Timer? _persistTimer;
  File? _volumeFile;
  double _volumeBeforeMute = 1.0;
  Timer? _volumePersistTimer;
  DateTime _lastWindowsSessionUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  String? _lastSessionTrackId;
  PlaybackStatus? _lastSessionStatus;

  List<Track> get queue => List.unmodifiable(_queue);
  String? get lastError => _lastError;
  bool get isPlaying => player.playing;
  Duration get position => player.position;
  Duration? get duration => player.duration;
  double get volume => player.volume;
  /// シャッフルON中は最後の曲から次のループへ進めるため、ネイティブの判定に加えて折り返しを許可する。
  bool get hasNext =>
      player.hasNext ||
      (_shuffle && _loopMode != LoopMode.one && _queue.length > 1);
  bool get hasPrevious => player.hasPrevious || (_shuffle && _queue.length > 1);
  bool get isShuffleEnabled => _shuffle;
  bool get isLoopAll => _loopMode == LoopMode.all;
  bool get isLoopOne => _loopMode == LoopMode.one;

  Track? get currentTrack {
    final index = player.currentIndex;
    if (index == null || index < 0 || index >= _queue.length) {
      return null;
    }
    return _queue[index];
  }

  Future<void> init() async {
    if (_initialized) {
      return;
    }
    _initialized = true;
    if (Platform.isWindows) {
      _mediaSession = FlutterMediaSession();
      try {
        await _mediaSession!.activate();
        await _mediaSession!.setAppId(
          'com.example.music_sync_player',
          displayName: kAppName,
        );
      } on Object {
        _mediaSession = null;
      }
      _mediaSession?.setActionHandler(
        onPlay: () => unawaited(player.play()),
        onPause: () => unawaited(player.pause()),
        onSeekTo: (position) => unawaited(player.seek(position)),
        onSkipToNext: () => unawaited(next()),
        onSkipToPrevious: () => unawaited(previous()),
        onStop: () => unawaited(stop()),
      );
    }

    _persistTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_persistPlaybackState()),
    );
    player.playerStateStream.listen((_) {
      _notify();
      _updateWindowsSession(force: true);
    });
    player.currentIndexStream.listen((_) {
      _notify();
      _updateWindowsSession(force: true);
    });
    player.positionStream.listen((_) {
      _notify();
      _updateWindowsSession();
    });
    player.durationStream.listen((_) {
      _notify();
      _updateWindowsSession(force: true);
    });
    player.volumeStream.listen((_) => _notify());
    player.sequenceStateStream.listen((_) => _notify());
    player.loopModeStream.listen((_) {
      _notify();
      _updateWindowsSession(force: true);
    });
    player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) {
        unawaited(_onPlaybackCompleted());
      }
    });
    player.errorStream.listen((error) {
      _lastError = error.message;
      _notify();
    });
  }

  Future<void> playTracks(
    List<Track> tracks,
    int initialIndex, {
    required String syncFolder,
    bool autoplay = true,
    Duration? initialPosition,
    bool? shuffle,
  }) async {
    await init();
    unawaited(_ensureNotificationPermissionOnce());
    _syncFolder = syncFolder;
    if (tracks.isEmpty) {
      return;
    }
    if (shuffle != null) {
      _shuffle = shuffle;
    }
    final index = initialIndex.clamp(0, tracks.length - 1);
    _queue = List<Track>.from(tracks);
    final (playable, sources) = await _buildPlayableSources(_queue, syncFolder);
    if (sources.isEmpty) {
      throw StateError('再生できる保存済みの音声ファイルがありません');
    }
    _lastError = null;
    // playable の並びは sources と一致するため、キューを実再生可能な曲に揃える
    // 自然順(_baseQueue)はシャッフルOFF時に「上から下」で流すための基準にする
    _queue = playable;
    _baseQueue = List<Track>.from(playable);
    var loadIndex = index.clamp(0, sources.length - 1);
    var loadSources = sources;
    if (_shuffle) {
      // シャッフルONでは指定曲を先頭に残りをランダムに並べた順で読み込む
      final order = shuffledOrder(_queue.length, firstIndex: loadIndex);
      _queue = [for (final i in order) playable[i]];
      loadSources = [for (final i in order) sources[i]];
      loadIndex = 0;
    }
    await player.setAudioSources(
      loadSources,
      initialIndex: loadIndex,
      initialPosition: initialPosition ?? Duration.zero,
    );
    await _syncLoopMode();
    unawaited(_persistPlaybackState());
    if (autoplay) {
      unawaited(player.play());
    }
  }

  /// Android 13以降でメディアコントロール(通知・ロック画面・クイック設定)を表示
  /// するには通知権限が必要。初回再生時に一度だけシステムダイアログを出す。
  /// 拒否された場合も再生は続行し、設定画面から再度許可できる。
  Future<void> _ensureNotificationPermissionOnce() async {
    if (!Platform.isAndroid || _notificationPermissionRequested) {
      return;
    }
    _notificationPermissionRequested = true;
    try {
      await Permission.notification.request();
    } on Object {
      // 権限要求の失敗は再生を止めない。
    }
  }

  /// 曲リストから再生可能な（音声ファイルが存在する）曲とそのソース一覧を構築する。
  /// 戻り値の両リストは同じ順序で対応する。
  Future<(List<Track>, List<AudioSource>)> _buildPlayableSources(
    List<Track> tracks,
    String syncFolder,
  ) async {
    final playable = <Track>[];
    final sources = <AudioSource>[];
    for (final track in tracks) {
      final audio = File(p.join(syncFolder, 'audio', '${track.videoId}.m4a'));
      final thumb = File(p.join(syncFolder, 'thumbs', '${track.videoId}.jpg'));
      if (!await audio.exists()) {
        continue;
      }
      playable.add(track);
      sources.add(
        AudioSource.uri(
          Uri.file(audio.path),
          tag: MediaItem(
            id: track.videoId,
            title: track.title,
            artist: track.artist ?? 'アーティスト不明',
            album: track.album,
            artUri: await thumb.exists() ? Uri.file(thumb.path) : null,
          ),
        ),
      );
    }
    return (playable, sources);
  }

  /// アプリ再起動後の復元: 保存済みの再生キュー・再生位置を読み込み、
  /// 音声ファイルがまだ存在する曲だけを再構成する。再生は開始しない。
  Future<bool> restorePlaybackState({
    required String syncFolder,
    required String Function(String videoId) audioPathOf,
  }) async {
    final store = _stateStore;
    if (store == null) {
      return false;
    }
    final playback.PlaybackState? state;
    try {
      state = await store.load();
    } on Object {
      return false;
    }
    if (state == null) {
      return false;
    }
    final playable = <Track>[];
    var restoredIndex = 0;
    for (var i = 0; i < state.tracks.length; i++) {
      final stored = state.tracks[i];
      if (!File(audioPathOf(stored.videoId)).existsSync()) {
        continue;
      }
      // 元の現在曲（またはそれ以前の最後の生存曲）を再開位置にする
      if (i <= state.index) {
        restoredIndex = playable.length;
      }
      playable.add(_storedToTrack(stored, syncFolder));
    }
    if (playable.isEmpty) {
      await store.clear();
      return false;
    }
    // シャッフル・リピート設定を先に反映してからキューを構成する
    _shuffle = state.shuffle;
    _loopMode = _loopModeFromName(state.loop);
    try {
      await playTracks(
        playable,
        restoredIndex,
        syncFolder: syncFolder,
        autoplay: false,
        initialPosition: Duration(milliseconds: state.positionMs),
      );
    } on Object {
      return false;
    }
    return true;
  }

  Track _storedToTrack(playback.StoredTrack stored, String syncFolder) {
    return Track(
      videoId: stored.videoId,
      title: stored.title,
      artist: stored.artist.isEmpty ? null : stored.artist,
      album: stored.album.isEmpty ? null : stored.album,
      albumArtist: null,
      trackNumber: null,
      year: null,
      genre: null,
      durationSec: 0,
      sourceUrl: 'https://www.youtube.com/watch?v=${stored.videoId}',
      thumbnailUrl: null,
      audioFile: 'audio/${stored.videoId}.m4a',
      musicbrainz: null,
      metadataSource: null,
      addedBy: '',
      addedAt: '',
      updatedAt: null,
      status: 'ready',
      error: null,
    );
  }

  void attachStateStore(playback.PlaybackStateStore store) {
    _stateStore = store;
    _volumeFile = File(p.join(store.directory.path, 'volume.json'));
    unawaited(_restorePersistedVolume());
  }

  /// 前回終了時の音量を復元する。保存値がない場合は既定の 1.0 のまま。
  Future<void> _restorePersistedVolume() async {
    final file = _volumeFile;
    if (file == null) {
      return;
    }
    final json = tryReadJsonObject(file);
    final raw = json?['volume'];
    if (raw is! num) {
      return;
    }
    final volume = raw.toDouble().clamp(0.0, 1.0).toDouble();
    if (volume > 0) {
      _volumeBeforeMute = volume;
    }
    try {
      await player.setVolume(volume);
    } on Object {
      // 保存値の適用に失敗しても再生機能には影響させない。
    }
  }

  /// 音量を 0.0〜1.0 で設定する。スライダーの連続操作を想定し、
  /// 永続化は debounce して書き込む。
  Future<void> setVolume(double value) async {
    final volume = value.clamp(0.0, 1.0).toDouble();
    if (volume > 0) {
      _volumeBeforeMute = volume;
    }
    await player.setVolume(volume);
    _notify();
    _scheduleVolumePersist();
  }

  /// ミュート切り替え。ミュート中でなければ直前の音量に戻す。
  Future<void> toggleMute() async {
    if (player.volume > 0) {
      _volumeBeforeMute = player.volume;
      await player.setVolume(0.0);
    } else {
      await player.setVolume(_volumeBeforeMute > 0 ? _volumeBeforeMute : 1.0);
    }
    _notify();
    _scheduleVolumePersist();
  }

  void _scheduleVolumePersist() {
    _volumePersistTimer?.cancel();
    _volumePersistTimer = Timer(
      const Duration(milliseconds: 500),
      () => unawaited(_persistVolume()),
    );
  }

  Future<void> _persistVolume() async {
    final file = _volumeFile;
    if (file == null) {
      return;
    }
    try {
      await atomicWriteString(file, encodeJson({'volume': player.volume}));
    } on Object {
      // 永続化の失敗は再生を止めない。
    }
  }

  Future<void> _persistPlaybackState() async {
    final store = _stateStore;
    if (store == null || _baseQueue.isEmpty) {
      return;
    }
    // 自然順(_baseQueue)とその中での現在位置を保存する。
    // シャッフルONでも保存されるのは自然順のため、復元やシャッフル解除で
    // プレイリストの上から下の並びに戻せる。
    final currentVideoId = currentTrack?.videoId;
    if (currentVideoId == null) {
      return;
    }
    final baseIndex = _baseQueue.indexWhere(
      (track) => track.videoId == currentVideoId,
    );
    if (baseIndex < 0) {
      return;
    }
    final tracks = <playback.StoredTrack>[
      for (final track in _baseQueue)
        playback.StoredTrack(
          videoId: track.videoId,
          title: track.title,
          artist: track.artist ?? '',
          album: track.album ?? '',
        ),
    ];
    try {
      await store.save(playback.PlaybackState(
        tracks: tracks,
        index: baseIndex,
        positionMs: player.position.inMilliseconds,
        savedAt: isoNow(),
        loop: _loopModeName(_loopMode),
        shuffle: _shuffle,
      ));
    } on Object {
      // 永続化の失敗は再生を止めない。
    }
  }

  String _loopModeName(LoopMode mode) {
    switch (mode) {
      case LoopMode.off:
        return 'none';
      case LoopMode.all:
        return 'all';
      case LoopMode.one:
        return 'one';
    }
  }

  LoopMode _loopModeFromName(String name) {
    return switch (name) {
      'all' => LoopMode.all,
      'one' => LoopMode.one,
      _ => LoopMode.off,
    };
  }

  Future<void> togglePlayPause() async {
    if (player.playing) {
      await player.pause();
    } else {
      if (player.processingState == ProcessingState.completed) {
        await player.seek(Duration.zero);
      }
      await player.play();
    }
  }

  Future<void> next() async {
    if (_shuffle &&
        _loopMode != LoopMode.one &&
        _queue.length > 1 &&
        (player.currentIndex ?? -1) >= _queue.length - 1) {
      // 最後の曲では新しいランダム順で次のループを開始する
      await _reloadQueueShuffled(
        avoidVideoId: currentTrack?.videoId,
        autoplay: player.playing,
      );
      return;
    }
    if (player.hasNext) {
      await player.seekToNext();
    }
  }

  Future<void> previous() async {
    if (_shuffle &&
        _queue.length > 1 &&
        (player.currentIndex ?? 1) <= 0) {
      // 先頭の曲では現在の並びの最後に戻る
      await player.seek(Duration.zero, index: _queue.length - 1);
      return;
    }
    if (player.hasPrevious) {
      await player.seekToPrevious();
    }
  }

  Future<void> toggleShuffle() async {
    _shuffle = !_shuffle;
    if (_queue.isNotEmpty) {
      final position = player.processingState == ProcessingState.completed
          ? Duration.zero
          : player.position;
      if (_shuffle) {
        // 現在の曲を先頭に残りをシャッフルした順へ並べ替える（再生位置は維持）
        await _reloadQueueShuffled(
          firstVideoId: currentTrack?.videoId,
          initialPosition: position,
          autoplay: player.playing,
        );
      } else {
        // シャッフル解除時は自然順（上から下）へ戻し、現在曲の位置から続き再生する
        await _reloadQueueNatural(
          initialPosition: position,
          autoplay: player.playing,
        );
      }
    } else {
      await _syncLoopMode();
    }
    _notify();
    _updateWindowsSession(force: true);
  }

  /// シャッフルONではネイティブのループを無効化し、ループ境界を自前で制御する。
  /// リピート1曲はシャッフル中でもネイティブ側に任せる。
  LoopMode get _effectiveLoopMode =>
      _shuffle && _loopMode != LoopMode.one ? LoopMode.off : _loopMode;

  Future<void> _syncLoopMode() async {
    try {
      await player.setLoopMode(_effectiveLoopMode);
    } on Object {
      // ループ反映の失敗は再生を止めない。
    }
  }

  /// 全曲1周したとき新しいランダム順で次のループに入る。
  Future<void> _onPlaybackCompleted() async {
    if (!_shuffle || _loopMode == LoopMode.one || _queue.length <= 1) {
      return;
    }
    await _reloadQueueShuffled(
      avoidVideoId: currentTrack?.videoId,
      autoplay: true,
    );
  }

  /// 現在のキューをシャッフル順に並べ替えて読み込み直す。
  /// [firstVideoId] が指定されればその曲を先頭に固定する（再生位置は初期位置扱い）。
  /// [avoidVideoId] が指定されれば先頭がその曲にならないようにする。
  Future<void> _reloadQueueShuffled({
    String? firstVideoId,
    String? avoidVideoId,
    Duration? initialPosition,
    required bool autoplay,
  }) async {
    if (_queue.isEmpty || _reloadingQueue) {
      return;
    }
    final (playable, sources) = await _buildPlayableSources(
      _baseQueue,
      _syncFolder,
    );
    if (sources.isEmpty) {
      return;
    }
    var firstIndex = firstVideoId == null
        ? null
        : playable.indexWhere((track) => track.videoId == firstVideoId);
    var position = initialPosition;
    if (firstIndex == null || firstIndex < 0) {
      // 先頭に固定する曲がキュー内にない場合は位置を引き継げない
      firstIndex = null;
      position = null;
    }
    var avoidIndex = avoidVideoId == null
        ? null
        : playable.indexWhere((track) => track.videoId == avoidVideoId);
    if (avoidIndex != null && avoidIndex < 0) {
      avoidIndex = null;
    }
    final order = shuffledOrder(
      playable.length,
      firstIndex: firstIndex,
      avoidFirstIndex: avoidIndex,
    );
    await _loadOrderedSources(
      playable,
      sources,
      order,
      loadIndex: 0,
      position: position,
      autoplay: autoplay,
    );
  }

  /// 現在のキューを自然順（上から下）で読み込み直し、現在曲の位置から続き再生する。
  Future<void> _reloadQueueNatural({
    Duration? initialPosition,
    required bool autoplay,
  }) async {
    if (_queue.isEmpty || _reloadingQueue) {
      return;
    }
    final (playable, sources) = await _buildPlayableSources(
      _baseQueue,
      _syncFolder,
    );
    if (sources.isEmpty) {
      return;
    }
    var loadIndex = 0;
    var position = initialPosition;
    final currentVideoId = currentTrack?.videoId;
    if (currentVideoId != null) {
      final index = playable.indexWhere(
        (track) => track.videoId == currentVideoId,
      );
      if (index >= 0) {
        loadIndex = index;
      } else {
        // 現在曲が再生可能リストから外れた場合は先頭からにする
        position = null;
      }
    }
    await _loadOrderedSources(
      playable,
      sources,
      List<int>.generate(playable.length, (i) => i),
      loadIndex: loadIndex,
      position: position,
      autoplay: autoplay,
    );
  }

  /// 並べ替えたキューをプレイヤーへ読み込み、内部状態を更新する共通処理。
  Future<void> _loadOrderedSources(
    List<Track> playable,
    List<AudioSource> sources,
    List<int> order, {
    required int loadIndex,
    Duration? position,
    required bool autoplay,
  }) async {
    _baseQueue = List<Track>.from(playable);
    _queue = [for (final i in order) playable[i]];
    final loadSources = [for (final i in order) sources[i]];
    _reloadingQueue = true;
    try {
      await player.setAudioSources(
        loadSources,
        initialIndex: loadIndex,
        initialPosition: position ?? Duration.zero,
      );
      await _syncLoopMode();
    } finally {
      _reloadingQueue = false;
    }
    _lastError = null;
    unawaited(_persistPlaybackState());
    if (autoplay) {
      unawaited(player.play());
    }
    _notify();
  }

  Future<void> cycleLoopMode() async {
    switch (_loopMode) {
      case LoopMode.off:
        _loopMode = LoopMode.all;
      case LoopMode.all:
        _loopMode = LoopMode.one;
      case LoopMode.one:
        _loopMode = LoopMode.off;
    }
    await _syncLoopMode();
    _notify();
    _updateWindowsSession(force: true);
  }

  Future<void> seek(Duration position) => player.seek(position);

  Future<void> stop() async {
    await player.stop();
  }

  void _notify() {
    if (!hasListeners) {
      return;
    }
    notifyListeners();
  }

  void _updateWindowsSession({bool force = false}) {
    final session = _mediaSession;
    if (!Platform.isWindows || session == null) {
      return;
    }
    final track = currentTrack;
    final status = _mapStatus(player.playerState);
    final now = DateTime.now();
    if (!force &&
        track?.videoId == _lastSessionTrackId &&
        status == _lastSessionStatus &&
        now.difference(_lastWindowsSessionUpdate) <
            const Duration(seconds: 2)) {
      return;
    }
    _lastWindowsSessionUpdate = now;
    _lastSessionTrackId = track?.videoId;
    _lastSessionStatus = status;

    if (track != null) {
      final thumb = File(p.join(_syncFolder, 'thumbs', '${track.videoId}.jpg'));
      unawaited(
        FlutterMediaSessionPlatform.instance.updateMetadata(
          MediaMetadata(
            title: track.title,
            artist: track.artist ?? 'アーティスト不明',
            album: track.album,
            artworkUri: thumb.existsSync() ? thumb.path : null,
            duration: player.duration,
          ),
        ),
      );
    }
    unawaited(
      FlutterMediaSessionPlatform.instance.updatePlaybackState(
        PlaybackState(
          status: status,
          position: player.position,
          speed: player.speed,
          bufferedPosition: player.bufferedPosition,
          // シャッフルONでリピートオフでも実際にはループが続くため all として報告する
          repeatMode: switch (_loopMode) {
            LoopMode.one => MediaRepeatMode.one,
            LoopMode.all => MediaRepeatMode.all,
            LoopMode.off =>
              _shuffle ? MediaRepeatMode.all : MediaRepeatMode.none,
          },
          shuffleModeEnabled: _shuffle,
        ),
      ),
    );
    unawaited(
      FlutterMediaSessionPlatform.instance.updateAvailableActions({
        MediaAction.play,
        MediaAction.pause,
        MediaAction.seekTo,
        MediaAction.stop,
        if (hasNext) MediaAction.skipToNext,
        if (hasPrevious) MediaAction.skipToPrevious,
      }),
    );
  }

  PlaybackStatus _mapStatus(PlayerState state) {
    switch (state.processingState) {
      case ProcessingState.idle:
        return PlaybackStatus.idle;
      case ProcessingState.loading:
      case ProcessingState.buffering:
        return PlaybackStatus.buffering;
      case ProcessingState.completed:
        return PlaybackStatus.ended;
      case ProcessingState.ready:
        return state.playing ? PlaybackStatus.playing : PlaybackStatus.paused;
    }
  }

  @override
  void dispose() {
    _persistTimer?.cancel();
    if (_volumePersistTimer?.isActive ?? false) {
      _volumePersistTimer!.cancel();
      unawaited(_persistVolume());
    }
    if (_queue.isNotEmpty) {
      // 最後の状態をできる限り保存してから破棄する
      _persistPlaybackStateSync();
    }
    unawaited(_mediaSession?.deactivate());
    if (_initialized) {
      unawaited(player.dispose());
    }
    super.dispose();
  }

  void _persistPlaybackStateSync() {
    final store = _stateStore;
    if (store == null) {
      return;
    }
    final currentVideoId = currentTrack?.videoId;
    if (currentVideoId == null || _baseQueue.isEmpty) {
      return;
    }
    final baseIndex = _baseQueue.indexWhere(
      (track) => track.videoId == currentVideoId,
    );
    if (baseIndex < 0) {
      return;
    }
    unawaited(store.save(playback.PlaybackState(
      tracks: [
        for (final track in _baseQueue)
          playback.StoredTrack(
            videoId: track.videoId,
            title: track.title,
            artist: track.artist ?? '',
            album: track.album ?? '',
          ),
      ],
      index: baseIndex,
      positionMs: player.position.inMilliseconds,
      savedAt: isoNow(),
      loop: _loopModeName(_loopMode),
      shuffle: _shuffle,
    )));
  }
}
