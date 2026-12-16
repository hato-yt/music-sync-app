import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'core/app_config.dart';
import 'state/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.example.music_sync_player.audio',
      androidNotificationChannelName: 'MusicSync playback',
      androidNotificationOngoing: true,
    );
  }
  final configStore = await ConfigStore.create();
  runApp(
    ChangeNotifierProvider<AppState>(
      create: (_) => AppState(configStore)..init(),
      child: const MusicSyncApp(),
    ),
  );
}
