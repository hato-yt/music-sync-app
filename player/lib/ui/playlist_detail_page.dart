// ignore_for_file: deprecated_member_use

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/playlist.dart';
import '../models/track.dart';
import '../state/app_state.dart';
import 'common.dart';
import 'now_playing_bar.dart';

class PlaylistDetailPage extends StatelessWidget {
  const PlaylistDetailPage({super.key, required this.playlistId});

  final String playlistId;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final snapshot = state.snapshot;
    final playlist = snapshot?.playlistsById[playlistId];
    if (snapshot == null || playlist == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('プレイリスト')),
        body: const Center(child: Text('プレイリストが見つかりません（削除された可能性があります）')),
      );
    }
    final tracksById = snapshot.tracksById;
    return Scaffold(
      appBar: AppBar(
        title: Text(playlist.name),
        actions: [
          ListenableBuilder(
            listenable: state.player,
            builder: (context, _) {
              final shuffleEnabled = state.player.isShuffleEnabled;
              return IconButton(
                tooltip: shuffleEnabled ? 'シャッフル解除' : 'シャッフル',
                onPressed: () => _toggleShuffle(context, state, playlist),
                icon: Icon(
                  Icons.shuffle,
                  color: shuffleEnabled
                      ? Theme.of(context).colorScheme.primary
                      : null,
                ),
              );
            },
          ),
          IconButton(
            tooltip: '再生',
            onPressed: () => _play(context, state, playlist),
            icon: const Icon(Icons.play_arrow),
          ),
          PopupMenuButton<String>(
            onSelected: (value) async {
              switch (value) {
                case 'rename':
                  await _rename(context, state, playlist);
                  break;
                case 'delete':
                  await _delete(context, state, playlist);
                  break;
                case 'add':
                  await _addTracks(context, state, playlist);
                  break;
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'add', child: Text('曲を追加')),
              PopupMenuItem(value: 'rename', child: Text('名前を変更')),
              PopupMenuItem(value: 'delete', child: Text('削除')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (playlist.description != null && playlist.description!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(playlist.description!),
              ),
            ),
          if (playlist.trackIds.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '長押しで曲順を変更できます',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          Expanded(
            // ドラッグ中に曲順が同期されたら、古い行番号での移動を取り消す。
            key: ValueKey(playlist.trackIds.join(',')),
            child: playlist.trackIds.isEmpty
                ? const Center(child: Text('曲がありません。メニューから追加できます'))
                : ReorderableListView.builder(
                    key: PageStorageKey(playlist.playlistId),
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 120),
                    itemCount: playlist.trackIds.length,
                    onReorder: (oldIndex, newIndex) => _editTracks(
                      context,
                      () => state.reorderPlaylist(playlist, oldIndex, newIndex),
                    ),
                    itemBuilder: (context, index) {
                      final id = playlist.trackIds[index];
                      final track = tracksById[id];
                      return Card(
                        key: ValueKey(id),
                        child: ListTile(
                          leading: track == null
                              ? const Icon(Icons.help_outline)
                              : TrackThumb(track: track, size: 44),
                          title: Text(
                            track?.title ?? '未ダウンロード（先行登録）',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            track == null
                                ? id
                                : '${track.artist ?? 'アーティスト不明'} ・ 追加: ${track.addedBy}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          // 行タップでその曲からプレイリストの上から下へ再生する
                          onTap: track == null
                              ? () => showMessage(
                                  context,
                                  'この曲はまだダウンロードされていません',
                                )
                              : () => _playTrack(
                                  context,
                                  state,
                                  playlist,
                                  track,
                                ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (track != null)
                                IconButton(
                                  tooltip: '再生',
                                  onPressed: () => _playTrack(
                                    context,
                                    state,
                                    playlist,
                                    track,
                                  ),
                                  icon: const Icon(Icons.play_arrow),
                                ),
                              IconButton(
                                tooltip: '削除',
                                onPressed: () => _editTracks(
                                  context,
                                  () => state.removeTrackFromPlaylist(
                                    playlist,
                                    id,
                                  ),
                                ),
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addTracks(context, state, playlist),
        icon: const Icon(Icons.add),
        label: const Text('曲を追加'),
      ),
      // プレイリスト詳細画面でも再生バーを表示する（曲未再生時はバー側で非表示）
      bottomNavigationBar: const NowPlayingBar(),
    );
  }

  Future<void> _editTracks(
    BuildContext context,
    Future<void> Function() edit,
  ) async {
    try {
      await edit();
    } on Object catch (error) {
      if (context.mounted) {
        showError(context, error);
      }
    }
  }

  Future<void> _play(
    BuildContext context,
    AppState state,
    Playlist playlist,
  ) async {
    try {
      await state.playPlaylist(playlist);
    } on Object catch (error) {
      if (context.mounted) {
        showError(context, error);
      }
    }
  }

  Future<void> _toggleShuffle(
    BuildContext context,
    AppState state,
    Playlist playlist,
  ) async {
    try {
      await state.togglePlaylistShuffle(playlist);
    } on Object catch (error) {
      if (context.mounted) {
        showError(context, error);
      }
    }
  }

  Future<void> _playTrack(
    BuildContext context,
    AppState state,
    Playlist playlist,
    Track track,
  ) async {
    try {
      // 行タップではライブラリ全体ではなく、このプレイリストを上から下へ再生する
      await state.playPlaylist(playlist, from: track);
    } on Object catch (error) {
      if (context.mounted) {
        showError(context, error);
      }
    }
  }

  Future<void> _rename(
    BuildContext context,
    AppState state,
    Playlist playlist,
  ) async {
    final controller = TextEditingController(text: playlist.name);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('名前を変更'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.trim().isEmpty || !context.mounted) {
      return;
    }
    try {
      await state.renamePlaylist(playlist, name);
      if (context.mounted) {
        showMessage(context, '名前を変更しました');
      }
    } on Object catch (error) {
      if (context.mounted) {
        showError(context, error);
      }
    }
  }

  Future<void> _delete(
    BuildContext context,
    AppState state,
    Playlist playlist,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('プレイリストを削除'),
        content: Text('「${playlist.name}」を削除しますか？音源ファイルは削除されません。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('削除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) {
      return;
    }
    try {
      await state.deletePlaylist(playlist);
      if (context.mounted) {
        Navigator.of(context).pop();
        showMessage(context, 'プレイリストを削除しました');
      }
    } on Object catch (error) {
      if (context.mounted) {
        showError(context, error);
      }
    }
  }

  Future<void> _addTracks(
    BuildContext context,
    AppState state,
    Playlist playlist,
  ) async {
    final tracks = state.snapshot?.tracks ?? const <Track>[];
    final available = tracks
        .where((track) => !playlist.trackIds.contains(track.videoId))
        .toList();
    if (available.isEmpty) {
      showMessage(context, '追加できる曲がありません');
      return;
    }
    final selected = <String>{};
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('曲を追加'),
          content: SizedBox(
            width: 520,
            height: 420,
            child: ListView.builder(
              itemCount: available.length,
              itemBuilder: (context, index) {
                final track = available[index];
                return CheckboxListTile(
                  value: selected.contains(track.videoId),
                  title: Text(track.title),
                  subtitle: Text(track.artist ?? 'アーティスト不明'),
                  onChanged: (value) {
                    setDialogState(() {
                      if (value == true) {
                        selected.add(track.videoId);
                      } else {
                        selected.remove(track.videoId);
                      }
                    });
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('キャンセル'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(Set<String>.from(selected)),
              child: const Text('追加'),
            ),
          ],
        ),
      ),
    );
    if (result == null || result.isEmpty || !context.mounted) {
      return;
    }
    try {
      final added = await state.addTracksToPlaylist(playlist, result);
      if (context.mounted) {
        showMessage(context, added == 0 ? 'すでに追加されています' : '$added曲を追加しました');
      }
    } on Object catch (error) {
      if (context.mounted) {
        showError(context, error);
      }
    }
  }
}
