import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../core/app_config.dart';
import '../core/exceptions.dart';
import '../core/json_io.dart';
import '../models/playlist.dart';
import '../models/search_result.dart';
import '../models/track.dart';
import '../services/download_service.dart';
import '../services/fetch_state.dart';
import '../services/playback_state.dart';
import '../services/player_service.dart';
import '../services/search_service.dart';
import '../services/syncthing_verifier.dart';
import '../sync/stignore.dart';
import '../sync/sync_repository.dart';
import '../services/windows_integration.dart';

class AppState extends ChangeNotifier {
  /// [isKeeper] / [fetchState] はテスト等で実行プラットフォームと異なる条件で
  /// 動かす場合の注入用。未指定なら実行環境から判定・生成する。
  AppState(
    this._configStore, {
    bool? isKeeper,
    FetchStateStore? fetchState,
    this._verifier = const SyncthingVerifier(),
  })  : _isKeeperOverride = isKeeper,
        _fetchStateOverride = fetchState;

  final ConfigStore _configStore;
  final bool? _isKeeperOverride;
  final FetchStateStore? _fetchStateOverride;
  final SyncthingVerifier _verifier;
  final PlayerService player = PlayerService();
  final math.Random _random = math.Random();
  bool _playbackRestoredOnce = false;

  AppConfig? _config;
  SyncRepository? _repository;
  SearchService? _searchService;
  DownloadService? _downloadService;
  WindowsIntegration? _windowsIntegration;
  FetchStateStore? _fetchState;
  LibrarySnapshot? _snapshot;

  /// 起動中セッションの基準（spec §8.3）。null は未確定。
  Set<String>? _baselineOpIds;
  Timer? _refreshTimer;
  bool _polling = false;
  StreamSubscription<List<SharedMediaFile>>? _shareSubscription;

  bool _loading = true;
  bool _downloading = false;
  String? _error;
  DownloadProgress? _downloadProgress;
  String? _pendingSharedUrl;
  final List<String> _logs = [];

  AppConfig? get config => _config;
  SyncRepository? get repository => _repository;
  LibrarySnapshot? get snapshot => _snapshot;
  bool get loading => _loading;
  bool get downloading => _downloading;
  DownloadProgress? get downloadProgress => _downloadProgress;
  String? get error => _error;
  String? get pendingSharedUrl => _pendingSharedUrl;
  List<String> get logs => List.unmodifiable(_logs);
  String get configPath => _configStore.file.path;

  Future<void> init() async {
    await player.init();
    player.attachStateStore(PlaybackStateStore(_configStore.directory));
    try {
      final config = await _configStore.load();
      if (config != null) {
        _config = config;
        if (config.isComplete) {
          await withFileLock(_configStore.file, () => _activateConfig(config));
          await _restorePlaybackOnce();
        }
      }
    } on Object catch (error) {
      _error = error.toString();
    }
    _loading = false;
    if (Platform.isWindows) {
      _windowsIntegration = WindowsIntegration(player);
      try {
        await _windowsIntegration!.init();
      } on Object catch (error) {
        _addLog('Windows連携の初期化に失敗: $error');
      }
    }
    if (Platform.isAndroid) {
      unawaited(_initSharing());
    }
    notifyListeners();
  }

  Future<void> _activateConfig(AppConfig config) async {
    _snapshot = null;
    _repository = SyncRepository(config);
    _searchService = SearchService(config);
    _downloadService = DownloadService(
      repository: _repository!,
      config: config,
    );
    _fetchState = _fetchStateOverride ?? FetchStateStore(_configStore.directory);
    await _fetchState!.load(syncFolder: config.syncFolder);
    _baselineOpIds = null;
    await _repository!.ensureStructure();
    _startRefreshTimer();
    await _refresh(silent: true);
  }

  Future<void> _restorePlaybackOnce() async {
    if (_playbackRestoredOnce) {
      return;
    }
    _playbackRestoredOnce = true;
    final repository = _repository;
    if (repository == null) {
      return;
    }
    try {
      final restored = await player.restorePlaybackState(
        syncFolder: repository.root.path,
        audioPathOf: (videoId) => repository.audioFile(videoId).path,
      );
      if (restored) {
        _addLog('前回の再生状態を復元しました（再生ボタンで再開）');
      }
    } on Object catch (error) {
      _addLog('再生状態の復元に失敗: $error');
    }
  }

  Future<void> saveConfig(AppConfig config) =>
      withFileLock(_configStore.file, () => _saveConfig(config));

  Future<void> _saveConfig(AppConfig config) async {
    config.validate();
    final folder = Directory(config.syncFolder);
    if (!await folder.exists()) {
      throw ConfigException('同期フォルダが見つかりません: ${config.syncFolder}');
    }
    await _configStore.save(config);
    _config = config;
    await _activateConfig(config);
    _addLog('設定を保存しました');
    notifyListeners();
  }

  void _startRefreshTimer() {
    _refreshTimer?.cancel();
    final seconds = _config?.pollIntervalSec ?? 5;
    _refreshTimer = Timer.periodic(Duration(seconds: seconds), (_) async {
      if (_polling) return;
      _polling = true;
      try {
        await refresh(silent: true);
      } finally {
        _polling = false;
      }
    });
  }

  // 自動再読込とタップで古い取得状態を書き戻さないよう、端末設定ごとに直列化する。
  Future<void> refresh({bool silent = false}) =>
      withFileLock(_configStore.file, () => _refresh(silent: silent));

  Future<void> _refresh({required bool silent}) async {
    final repository = _repository;
    if (repository == null) {
      return;
    }
    if (!silent) {
      _loading = true;
      notifyListeners();
    }
    try {
      final snapshot = await repository.loadSnapshot();
      final previous = _snapshot;
      _snapshot = snapshot;
      await _applyFetchRules(repository, snapshot, previous);
      _error = null;
      for (final warning in snapshot.warnings) {
        _addLog(warning);
      }
    } on Object catch (error) {
      _error = error.toString();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// 音声を保管するPCでは true。
  late final bool _isKeeper = _isKeeperOverride ?? !Platform.isAndroid;

  /// 端末内の取得状態と共有保存状態を突き合わせる（spec §8.3/§8.4）。
  Future<void> _applyFetchRules(
    SyncRepository repository,
    LibrarySnapshot snapshot,
    LibrarySnapshot? previous,
  ) async {
    if (_isKeeper) {
      // PC は音声マスターの保管役: 音声を既定除外せず、保存取消でも削除しない。
      await repository.regenerateStignore(const [], isKeeper: true);
      return;
    }
    final fetch = _fetchState;
    if (fetch == null) {
      return;
    }

    final complete =
        snapshot.historyComplete && fetch.hasKnownHistory(snapshot.states);
    if (!complete) {
      // 他端末の履歴が欠けると、過去の取消だけが見えることがある。
      if (snapshot.historyComplete) {
        snapshot.warnings.add('以前の保存履歴が見つからないため、音声の削除を保留しました');
      }
      for (final id in {...fetch.fetchTargets, ...fetch.manualPending}) {
        if (previous?.sharedSaved[id] != false) snapshot.sharedSaved[id] = true;
      }
      return;
    }
    await fetch.rememberHistory(snapshot.states);
    for (final id in fetch.pendingDeletes.keys) {
      if (snapshot.sharedSaved[id] == true) await fetch.addFetchTarget(id);
    }

    // 基準確定、または基準後に届いた保存操作の自動取得。
    final baseline = _baselineOpIds;
    if (baseline == null) {
      _baselineOpIds = {...snapshot.opIds};
      for (final entry in snapshot.sharedSaved.entries) {
        if (entry.value &&
            !snapshot.localAudioIds.contains(entry.key) &&
            !fetch.fetchTargets.contains(entry.key) &&
            !fetch.pendingDeletes.containsKey(entry.key)) {
          // 起動時に既に見えている保存済み曲は手動取得待ち（spec §8.3）。
          await fetch.markManualPending(entry.key);
        }
      }
    } else {
      final newSaves = <String>{};
      for (final state in snapshot.states) {
        for (final op in state.operations) {
          if (op.saved && !baseline.contains(op.opId)) {
            newSaves.add(op.trackId);
          }
        }
      }
      for (final videoId in newSaves) {
        if (snapshot.sharedSaved[videoId] == true &&
            !snapshot.localAudioIds.contains(videoId) &&
            !fetch.pendingDeletes.containsKey(videoId)) {
          // 基準確定後に受け取った保存操作だけ自動取得する。
          await fetch.addFetchTarget(videoId);
          _addLog('保存操作を受け取りました。取得します: $videoId');
        }
      }
      baseline.addAll(snapshot.opIds);
    }

    // 音声が届いた手動取得待ちを解消する。
    for (final videoId in fetch.manualPending.toList()) {
      if (snapshot.localAudioIds.contains(videoId)) {
        await fetch.clearManualPending(videoId);
      }
    }

    final targets = fetch.fetchTargets;
    final cancelled = {
      ...targets,
      ...fetch.manualPending,
    }.where((id) => snapshot.sharedSaved[id] == false).toSet();
    // 書き込みや読み戻しに失敗した場合は予約せず、次回も更新を試みる。
    await repository.regenerateStignore(
      targets.difference(cancelled),
      isKeeper: false,
    );
    for (final id in cancelled) {
      if (snapshot.localAudioIds.contains(id)) {
        await fetch.scheduleDelete(id);
      } else {
        await fetch.removeFetchTarget(id);
      }
    }
    await _deleteConfirmedCopies(repository, snapshot, fetch);
  }

  Future<void> _deleteConfirmedCopies(
    SyncRepository repository,
    LibrarySnapshot snapshot,
    FetchStateStore fetch,
  ) async {
    final sizes = <String, int>{};
    final modified = <String, DateTime>{};
    for (final id in fetch.dueDeletes()) {
      if (snapshot.sharedSaved[id] != false) continue;
      final file = repository.audioFile(id);
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.notFound) {
        await fetch.finishDelete(id);
      } else if (stat.type == FileSystemEntityType.file) {
        sizes[id] = stat.size;
        modified[id] = stat.modified;
      }
    }
    if (sizes.isEmpty) return;
    final confirmed = await _verifier.confirmed(repository.config, sizes);
    if (confirmed.isEmpty) return;

    // Syncthing の応答を待つ間の再保存・同期・手動編集も確認する。
    final history = await repository.readHistory(snapshot.warnings);
    if (!history.complete || !fetch.hasKnownHistory(history.states)) return;
    final latest = SyncRepository.sharedSavedState(history.states);
    for (final id in confirmed) {
      if (!sizes.containsKey(id) || latest[id] != false) continue;
      final file = repository.audioFile(id);
      final stat = file.statSync();
      if (stat.type != FileSystemEntityType.file ||
          stat.size != sizes[id] ||
          stat.modified != modified[id] ||
          !excludesAudio(
            repository.stignoreFile.readAsStringSync(),
            id,
            fetch.fetchTargets,
          )) {
        continue;
      }
      file.deleteSync();
      snapshot.localAudioIds.remove(id);
      await fetch.finishDelete(id);
      _addLog('同期除外と他端末のコピーを確認し、この端末の音声を削除しました: $id');
    }
  }

  /// 共有保存状態（全端末の最新操作。spec §8.1-1）。
  bool isSharedSaved(String videoId) =>
      _snapshot?.sharedSaved[videoId] == true;

  /// この端末の audio/ に音声があるか。
  bool hasLocalAudio(String videoId) =>
      _snapshot?.localAudioIds.contains(videoId) ?? false;

  /// この端末の取得対象（.stignore 例外）に入っているか。
  bool isFetched(String videoId) =>
      _fetchState?.fetchTargets.contains(videoId) ?? false;

  /// 手動取得待ちか（spec §8.3）。
  bool isManualPending(String videoId) =>
      _fetchState?.manualPending.contains(videoId) ?? false;

  bool isDeletePending(String videoId) =>
      !_isKeeper && _fetchState?.pendingDeletes.containsKey(videoId) == true;

  Future<String> toggleSaved(Track track) =>
      withFileLock(_configStore.file, () => _toggleSaved(track));

  Future<String> _toggleSaved(Track track) async {
    final repository = _repository;
    if (repository == null) {
      throw SyncException('同期フォルダが設定されていません');
    }
    final currentlySaved = isSharedSaved(track.videoId);
    await repository.setSaved(track.videoId, !currentlySaved);
    if (!currentlySaved) {
      if (!_isKeeper) {
        await _fetchState?.addFetchTarget(track.videoId);
      }
      await _refresh(silent: true);
      return hasLocalAudio(track.videoId)
          ? '保存しました'
          : '保存しました。Syncthingの同期を待っています';
    }
    if (!_isKeeper) {
      final hadAudio = hasLocalAudio(track.videoId);
      await _refresh(silent: true);
      return hadAudio ? '保存を外しました。同期除外と他端末のコピーを確認するまで音声を残します' : '保存を外しました';
    }
    await _refresh(silent: true);
    return '保存を外しました（音声マスターのため音声ファイルは保持します）';
  }

  Future<String> saveTrack(Track track) =>
      withFileLock(_configStore.file, () => _saveTrack(track));

  Future<String> _saveTrack(Track track) async {
    final repository = _repository;
    if (repository == null) {
      throw SyncException('同期フォルダが設定されていません');
    }
    if (!isSharedSaved(track.videoId)) {
      await repository.setSaved(track.videoId, true);
      if (!_isKeeper) {
        await _fetchState?.addFetchTarget(track.videoId);
      }
      await _refresh(silent: true);
    }
    return hasLocalAudio(track.videoId)
        ? '保存済みです'
        : '保存しました。Syncthingの同期を待っています';
  }

  /// 手動取得待ちの曲をこの端末で取得する（共有保存意思は変えない。spec §8.3）。
  Future<String> fetchPendingTrack(Track track) =>
      withFileLock(_configStore.file, () => _fetchPendingTrack(track));

  Future<String> _fetchPendingTrack(Track track) async {
    final repository = _repository;
    if (repository == null) {
      throw SyncException('同期フォルダが設定されていません');
    }
    if (_isKeeper) {
      return 'PCでは保存済み曲の音声は同期で自動的に届きます';
    }
    await _fetchState?.addFetchTarget(track.videoId);
    await _refresh(silent: true);
    return hasLocalAudio(track.videoId)
        ? 'すでに音声があります'
        : 'この端末での取得を待っています（Syncthingの同期中）';
  }

  Future<void> playTrack(Track track) async {
    final repository = _repository;
    final snapshot = _snapshot;
    if (repository == null || snapshot == null) {
      throw SyncException('ライブラリが読み込まれていません');
    }
    final playable = <Track>[];
    for (final candidate in snapshot.tracks) {
      if (await repository.audioExists(candidate.videoId)) {
        playable.add(candidate);
      }
    }
    final index = playable.indexWhere((item) => item.videoId == track.videoId);
    if (index < 0) {
      throw SyncException('この端末に音声ファイルがありません');
    }
    await player.playTracks(
      playable,
      index,
      syncFolder: repository.root.path,
    );
  }

  /// プレイリスト内で再生可能な曲を上から下の順に返す。
  Future<List<Track>> _playlistPlayable(
    Playlist playlist,
    SyncRepository repository,
  ) async {
    final snapshot = _snapshot;
    if (snapshot == null) {
      throw SyncException('ライブラリが読み込まれていません');
    }
    final byId = snapshot.tracksById;
    final playable = <Track>[];
    for (final id in playlist.trackIds) {
      final track = byId[id];
      if (track != null && await repository.audioExists(id)) {
        playable.add(track);
      }
    }
    return playable;
  }

  /// プレイリストを再生する。shuffle が true ならシャッフルONで開始曲もランダム。
  /// [from] を指定すればその曲を起点に再生する（シャッフルONなら先頭に固定）。
  Future<void> playPlaylist(
    Playlist playlist, {
    bool shuffle = false,
    Track? from,
  }) async {
    final repository = _repository;
    if (repository == null) {
      throw SyncException('ライブラリが読み込まれていません');
    }
    final playable = await _playlistPlayable(playlist, repository);
    if (playable.isEmpty) {
      throw SyncException('このプレイリストには再生できる曲がありません');
    }
    final int initialIndex;
    if (from != null) {
      initialIndex = playable.indexWhere((track) => track.videoId == from.videoId);
      if (initialIndex < 0) {
        throw SyncException('この端末に音声ファイルがありません');
      }
    } else {
      // ランダム再生では開始曲もランダムに選ぶ
      initialIndex = shuffle ? _random.nextInt(playable.length) : 0;
    }
    await player.playTracks(
      playable,
      initialIndex,
      syncFolder: repository.root.path,
      shuffle: shuffle ? true : null,
    );
  }

  /// プレイリスト詳細上部のシャッフル切替。
  /// 再生中キューがこのプレイリストならシャッフルをトグルし、
  /// それ以外（別キュー再生中・未再生）ならこのプレイリストをランダム再生で開始する。
  Future<void> togglePlaylistShuffle(Playlist playlist) async {
    final repository = _repository;
    if (repository == null) {
      throw SyncException('ライブラリが読み込まれていません');
    }
    final playable = await _playlistPlayable(playlist, repository);
    if (playable.isEmpty) {
      throw SyncException('このプレイリストには再生できる曲がありません');
    }
    final playableIds = playable.map((track) => track.videoId).toSet();
    final queueIds = player.queue.map((track) => track.videoId).toSet();
    if (setEquals(playableIds, queueIds)) {
      await player.toggleShuffle();
      return;
    }
    await playPlaylist(playlist, shuffle: true);
  }

  /// 保存済みの全曲をランダム順で再生する（開始曲もランダム）。
  Future<void> playLibraryRandom() async {
    final repository = _repository;
    final snapshot = _snapshot;
    if (repository == null || snapshot == null) {
      throw SyncException('ライブラリが読み込まれていません');
    }
    final playable = <Track>[];
    for (final candidate in snapshot.tracks) {
      if (await repository.audioExists(candidate.videoId)) {
        playable.add(candidate);
      }
    }
    if (playable.isEmpty) {
      throw SyncException('再生できる保存済みの曲がありません');
    }
    await player.playTracks(
      playable,
      _random.nextInt(playable.length),
      syncFolder: repository.root.path,
      shuffle: true,
    );
  }

  Future<EnqueueResult> enqueueToPc(String url) async {
    final repository = _repository;
    if (repository == null) {
      throw SyncException('同期フォルダが設定されていません');
    }
    final result = await repository.enqueueTrack(url);
    await refresh(silent: true);
    return result;
  }

  Future<DownloadOutcome> downloadOnDevice(String url) async {
    final downloader = _downloadService;
    if (downloader == null) {
      throw DownloadException('同期フォルダが設定されていません');
    }
    _downloading = true;
    _downloadProgress = const DownloadProgress(
      stage: 'start',
      message: '開始しています',
    );
    notifyListeners();
    try {
      final outcome = await downloader.downloadOnDevice(
        url,
        onProgress: (progress) {
          _downloadProgress = progress;
          notifyListeners();
        },
      );
      _addLog(outcome.message);
      await refresh(silent: true);
      return outcome;
    } on Object catch (error) {
      _addLog('単体ダウンロード失敗: $error');
      await refresh(silent: true);
      rethrow;
    } finally {
      _downloading = false;
      _downloadProgress = null;
      notifyListeners();
    }
  }

  Future<List<SearchResult>> search(String query) {
    final service = _searchService;
    if (service == null) {
      throw SearchException('設定が完了していません');
    }
    return service.search(query);
  }

  Future<Playlist> createPlaylist(String name, {String? description}) async {
    final repository = _repository;
    if (repository == null) {
      throw SyncException('同期フォルダが設定されていません');
    }
    final playlist = await repository.createPlaylist(
      name: name,
      description: description,
    );
    await refresh(silent: true);
    return playlist;
  }

  Future<T> _editPlaylist<T>(
    Future<T> Function(SyncRepository repository) edit,
  ) async {
    final repository = _repository;
    if (repository == null) {
      throw SyncException('同期フォルダが設定されていません');
    }
    try {
      return await edit(repository);
    } finally {
      // 競合して編集を中止した場合も、次の操作には最新の内容を使う。
      await refresh(silent: true);
    }
  }

  Future<Playlist> renamePlaylist(Playlist playlist, String name) =>
      _editPlaylist((repo) => repo.updatePlaylist(playlist, name: name));

  Future<void> deletePlaylist(Playlist playlist) => _editPlaylist(
    (repo) => repo.deletePlaylist(playlist.playlistId, expected: playlist),
  );

  Future<int> addTrackToPlaylist(Playlist playlist, String videoId) =>
      addTracksToPlaylist(playlist, [videoId]);

  Future<int> addTracksToPlaylist(
    Playlist playlist,
    Iterable<String> videoIds,
  ) {
    return _editPlaylist((repo) async {
      final additions = videoIds.toSet();
      await repo.updatePlaylist(
        playlist,
        editTracks: (ids) {
          additions.removeAll(ids);
          ids.addAll(additions);
        },
      );
      return additions.length;
    });
  }

  Future<void> removeTrackFromPlaylist(Playlist playlist, String videoId) {
    return _editPlaylist((repo) async {
      await repo.updatePlaylist(
        playlist,
        editTracks: (ids) => ids.remove(videoId),
      );
    });
  }

  Future<void> reorderPlaylist(
    Playlist playlist,
    int oldIndex,
    int newIndex,
  ) async {
    final ids = playlist.trackIds;
    if (oldIndex < 0 || oldIndex >= ids.length) {
      return;
    }
    final target = (newIndex > oldIndex ? newIndex - 1 : newIndex).clamp(
      0,
      ids.length - 1,
    );
    if (target == oldIndex) {
      return;
    }
    // 同期による曲の増減で行番号が変わっても、移動する曲と移動先を取り違えない。
    final moved = ids[oldIndex];
    final anchor = ids[target];
    await _editPlaylist((repo) async {
      await repo.updatePlaylist(
        playlist,
        editTracks: (latest) {
          if (!latest.remove(moved) || !latest.contains(anchor)) {
            throw SyncException('曲が削除されたため、曲順の変更を中止しました');
          }
          final index = latest.indexOf(anchor);
          latest.insert(target > oldIndex ? index + 1 : index, moved);
        },
      );
    });
  }

  Future<void> _initSharing() async {
    try {
      final initial = await ReceiveSharingIntent.instance.getInitialMedia();
      _handleShared(initial);
      _shareSubscription = ReceiveSharingIntent.instance
          .getMediaStream()
          .listen(_handleShared);
    } on Object catch (error) {
      _addLog('共有メニューの初期化に失敗: $error');
    }
  }

  void _handleShared(List<SharedMediaFile> files) {
    for (final file in files) {
      final text = file.path.trim();
      final match = RegExp(
        r'https?://(?:www\.)?(?:youtube\.com|youtu\.be)\S+',
      ).firstMatch(text);
      if (match != null) {
        _pendingSharedUrl = match.group(0);
        notifyListeners();
        unawaited(ReceiveSharingIntent.instance.reset());
        return;
      }
    }
  }

  String? consumeSharedUrl() {
    final value = _pendingSharedUrl;
    _pendingSharedUrl = null;
    notifyListeners();
    return value;
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  void _addLog(String message) {
    _logs.add(message);
    while (_logs.length > 100) {
      _logs.removeAt(0);
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _shareSubscription?.cancel();
    player.dispose();
    super.dispose();
  }
}
