import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import 'common.dart';

class NowPlayingBar extends StatelessWidget {
  const NowPlayingBar({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    return ListenableBuilder(
      listenable: state.player,
      builder: (context, _) {
        final player = state.player;
        final track = player.currentTrack;
        if (track == null) {
          return const SizedBox.shrink();
        }
        final duration = player.duration;
        final position = player.position;
        final maxMs = duration?.inMilliseconds.toDouble() ?? 0;
        final positionMs =
            position.inMilliseconds.toDouble().clamp(0, maxMs).toDouble();
        return Material(
          elevation: 8,
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    TrackThumb(track: track, size: 44),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            track.artist ?? 'アーティスト不明',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: player.isShuffleEnabled
                          ? 'シャッフル解除'
                          : 'シャッフル',
                      onPressed: player.toggleShuffle,
                      icon: Icon(
                        Icons.shuffle,
                        color: player.isShuffleEnabled
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                    ),
                    IconButton(
                      tooltip: '前の曲',
                      onPressed: player.hasPrevious ? player.previous : null,
                      icon: const Icon(Icons.skip_previous),
                    ),
                    IconButton(
                      tooltip: player.isPlaying ? '一時停止' : '再生',
                      onPressed: player.togglePlayPause,
                      icon: Icon(
                        player.isPlaying
                            ? Icons.pause_circle_filled
                            : Icons.play_circle_filled,
                        size: 32,
                      ),
                    ),
                    IconButton(
                      tooltip: '次の曲',
                      onPressed: player.hasNext ? player.next : null,
                      icon: const Icon(Icons.skip_next),
                    ),
                    IconButton(
                      tooltip: player.isLoopOne
                          ? 'リピート: 1曲'
                          : player.isLoopAll
                              ? 'リピート: 全曲'
                              : 'リピート オフ',
                      onPressed: player.cycleLoopMode,
                      icon: Icon(
                        player.isLoopOne ? Icons.repeat_one : Icons.repeat,
                        color: player.isLoopAll || player.isLoopOne
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                    ),
                    Text(
                      '${formatMilliseconds(position)} / ${formatMilliseconds(duration)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: player.volume > 0 ? 'ミュート' : 'ミュート解除',
                      onPressed: player.toggleMute,
                      icon: Icon(
                        player.volume <= 0
                            ? Icons.volume_off
                            : player.volume < 0.5
                                ? Icons.volume_down
                                : Icons.volume_up,
                      ),
                    ),
                    SizedBox(
                      width: 100,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 2,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 12,
                          ),
                        ),
                        child: Slider(
                          value: player.volume.clamp(0.0, 1.0).toDouble(),
                          onChanged: (value) => player.setVolume(value),
                        ),
                      ),
                    ),
                  ],
                ),
                if (maxMs > 0)
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 2,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape:
                          const RoundSliderOverlayShape(overlayRadius: 12),
                    ),
                    child: Slider(
                      value: positionMs,
                      max: maxMs,
                      onChanged: (value) =>
                          player.seek(Duration(milliseconds: value.round())),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
