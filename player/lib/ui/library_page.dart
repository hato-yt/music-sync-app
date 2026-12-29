import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/playlist.dart';
import '../models/track.dart';
import '../state/app_state.dart';
import 'add_url_actions.dart';
import 'common.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final snapshot = state.snapshot;
    if (snapshot == null) {
      return Center(
        child: state.loading
            ? const CircularProgressIndicator()
            : const Text('ライブラリを読み込めませんでした'),
      );
    }
    final query = _filter.text.trim().toLowerCase();
    final tracks = snapshot.tracks.where((track) {
      if (query.isEmpty) {
        return true;
      }
      return track.title.toLowerCase().contains(query) ||
          (track.artist ?? '').toLowerCase().contains(query) ||
          track.addedBy.toLowerCase().contains(query);
    }).toList();

    return RefreshIndicator(
      onRefresh: () => state.refresh(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
        children: [
          _SummaryCard(
            total: snapshot.tracks.length,
            saved: snapshot.sharedSaved.values.where((value) => value).length,
            localAudio: snapshot.localAudioIds.length,
          ),
          if (snapshot.warnings.isNotEmpty)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(
                leading: const Icon(Icons.warning_amber),
                title: Text('${snapshot.warnings.length}件の警告があります'),
                subtitle: Text(snapshot.warnings.first),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _filter,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: '曲名・アーティスト・追加した人で絞り込み',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'ランダム再生',
                onPressed: () => _playLibraryRandom(context, state),
                icon: const Icon(Icons.shuffle),
              ),
              IconButton(
                tooltip: 'URLから追加',
                onPressed: () => _showUrlDialog(context),
                icon: const Icon(Icons.add_link),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (tracks.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: Text('曲がありません。検索タブから追加できます')),
            )
          else
            for (final track in tracks)
              _TrackTile(
                track: track,
                onTap: () => _handleTap(context, state, track),
                onPlay: () => _play(context, state, track),
                onToggleSaved: () => _toggleSaved(context, state, track),
                onAddToPlaylist: () => _addToPlaylist(context, state, track),
              ),
        ],
      ),
    );
  }

  Future<void> _showUrlDialog(BuildContext context) async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('YouTube URLから追加'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'https://www.youtube.com/watch?v=…',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('次へ'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (url != null && url.isNotEmpty && context.mounted) {
      await showAddUrlActions(context, url);
    }
  }

  bool _hasAudio(AppState state, Track track) =>
      state.repository?.audioFile(track.videoId).existsSync() ?? false;

  Future<void> _handleTap(
    BuildContext context,
    AppState state,
    Track track,
  ) async {
    if (!state.isSharedSaved(track.videoId)) {
      try {
        final message = await state.saveTrack(track);
        if (context.mounted) {
          showMessage(context, message);
        }
      } on Object catch (error) {
        if (context.mounted) {
          showError(context, error);
        }
      }
      return;
    }
    if (!_hasAudio(state, track)) {
      if (state.isManualPending(track.videoId)) {
        try {
          final message = await state.fetchPendingTrack(track);
          if (context.mounted) {
            showMessage(context, message);
          }
        } on Object catch (error) {
          if (context.mounted) {
            showError(context, error);
          }
        }
        return;
      }
      showMessage(context, '保存済みです。音声はSyncthingの同期で届きます');
      return;
    }
    await _play(context, state, track);
  }

  Future<void> _play(
    BuildContext context,
    AppState state,
    Track track,
  ) async {
    try {
      await state.playTrack(track);
    } on Object catch (error) {
      if (context.mounted) {
        showError(context, error);
      }
    }
  }

  Future<void> _playLibraryRandom(
    BuildContext context,
    AppState state,
  ) async {
    try {
      await state.playLibraryRandom();
    } on Object catch (error) {
      if (context.mounted) {
        showError(context, error);
      }
    }
  }

  Future<void> _toggleSaved(
    BuildContext context,
    AppState state,
    Track track,
  ) async {
    try {
      final message = await state.toggleSaved(track);
      if (context.mounted) {
        showMessage(context, message);
      }
    } on Object catch (error) {
      if (context.mounted) {
        showError(context, error);
      }
    }
  }

  Future<void> _addToPlaylist(
    BuildContext context,
    AppState state,
    Track track,
  ) async {
    final playlists = state.snapshot?.playlists ?? const <Playlist>[];
    if (playlists.isEmpty) {
      showMessage(context, 'プレイリストがありません。プレイリストタブで作成してください');
      return;
    }
    final selected = await showDialog<Playlist>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('プレイリストに追加'),
        children: [
          for (final playlist in playlists)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop(playlist),
              child: Text(
                playlist.trackIds.contains(track.videoId)
                    ? '${playlist.name}（追加済み）'
                    : playlist.name,
              ),
            ),
        ],
      ),
    );
    if (selected == null) {
      return;
    }
    try {
      final added = await state.addTrackToPlaylist(selected, track.videoId);
      if (context.mounted) {
        final name =
            state.snapshot?.playlistsById[selected.playlistId]?.name ??
            selected.name;
        showMessage(context, added == 0 ? 'すでに追加されています' : '「$name」に追加しました');
      }
    } on Object catch (error) {
      if (context.mounted) {
        showError(context, error);
      }
    }
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.total,
    required this.saved,
    required this.localAudio,
  });

  final int total;
  final int saved;
  final int localAudio;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _Stat(label: '曲', value: '$total'),
            _Stat(label: '保存済み（全端末共通）', value: '$saved'),
            _Stat(label: 'この端末の音源', value: '$localAudio'),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class _TrackTile extends StatelessWidget {
  const _TrackTile({
    required this.track,
    required this.onTap,
    required this.onPlay,
    required this.onToggleSaved,
    required this.onAddToPlaylist,
  });

  final Track track;
  final VoidCallback onTap;
  final VoidCallback onPlay;
  final VoidCallback onToggleSaved;
  final VoidCallback onAddToPlaylist;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final saved = state.isSharedSaved(track.videoId);
    final hasAudio =
        state.repository?.audioFile(track.videoId).existsSync() ?? false;
    final fetching = state.isFetched(track.videoId);
    final manualPending = state.isManualPending(track.videoId);
    final String statusLabel;
    final Color statusColor;
    if (!saved) {
      statusLabel = state.isDeletePending(track.videoId) && hasAudio
          ? '未保存・この端末の音声は削除を保留中'
          : '未保存';
      statusColor = Theme.of(context).colorScheme.outline;
    } else if (hasAudio) {
      statusLabel = '保存済み・この端末で再生可能';
      statusColor = Theme.of(context).colorScheme.primary;
    } else if (fetching) {
      statusLabel = '保存済み・取得待ち（同期中）';
      statusColor = Theme.of(context).colorScheme.tertiary;
    } else if (manualPending) {
      statusLabel = '保存済み・手動取得待ち（タップでこの端末で取得）';
      statusColor = Theme.of(context).colorScheme.tertiary;
    } else {
      statusLabel = '保存済み・同期待ち';
      statusColor = Theme.of(context).colorScheme.tertiary;
    }

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        leading: TrackThumb(track: track, size: 52),
        title: Text(
          track.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${track.artist ?? 'アーティスト不明'} ・ ${formatDuration(track.durationSec)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              '追加: ${track.addedBy}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              statusLabel,
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: statusColor),
            ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: saved
                  ? (hasAudio
                      ? '再生'
                      : (manualPending ? 'この端末で取得' : '保存済み'))
                  : '保存',
              // 保存済み+音源ありのみ再生。それ以外は保存・取得導線へ。
              onPressed: saved && hasAudio ? onPlay : onTap,
              icon: Icon(
                saved && hasAudio
                    ? Icons.play_circle_outline
                    : (saved && manualPending
                        ? Icons.download_for_offline_outlined
                        : Icons.download_outlined),
              ),
            ),
            PopupMenuButton<String>(
              onSelected: (value) {
                switch (value) {
                  case 'save':
                    onToggleSaved();
                    break;
                  case 'playlist':
                    onAddToPlaylist();
                    break;
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'save',
                  child: Text(saved ? '保存を外す' : '保存する'),
                ),
                const PopupMenuItem(
                  value: 'playlist',
                  child: Text('プレイリストに追加'),
                ),
              ],
            ),
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}
