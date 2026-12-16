import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../state/app_state.dart';

String formatDuration(int? seconds) {
  if (seconds == null || seconds < 0) {
    return '--:--';
  }
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final secs = seconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }
  return '$minutes:${secs.toString().padLeft(2, '0')}';
}

String formatMilliseconds(Duration? duration) {
  if (duration == null) {
    return '0:00';
  }
  return formatDuration(duration.inSeconds);
}

void showMessage(BuildContext context, String message) {
  if (!context.mounted) {
    return;
  }
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

void showError(BuildContext context, Object error) {
  showMessage(context, error.toString());
}

class TrackThumb extends StatelessWidget {
  const TrackThumb({
    super.key,
    required this.track,
    this.size = 48,
  });

  final Track track;
  final double size;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final repository = state.repository;
    ImageProvider? provider;
    if (repository != null) {
      final file = repository.thumbFile(track.videoId);
      if (file.existsSync()) {
        provider = FileImage(file);
      }
    }
    provider ??= track.thumbnailUrl == null
        ? null
        : NetworkImage(track.thumbnailUrl!);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: size,
        height: size,
        child: provider == null
            ? _fallback(context)
            : Image(
                image: provider,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _fallback(context),
              ),
      ),
    );
  }

  Widget _fallback(BuildContext context) {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(
        Icons.music_note,
        size: size * 0.55,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

Future<void> runGuarded(
  BuildContext context,
  Future<String> Function() action,
) async {
  try {
    final message = await action();
    if (context.mounted) {
      showMessage(context, message);
    }
  } on Object catch (error) {
    if (context.mounted) {
      showError(context, error);
    }
  }
}

bool fileExists(String path) => File(path).existsSync();
