// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:window_manager/legacy.dart' as wm;

import 'player_service.dart';

/// Windows integration: closing the window stops playback and exits the
/// process. Multiple launches are rejected by the runner-side single-instance
/// guard (windows/runner/main.cpp).
class WindowsIntegration with wm.WindowListener {
  WindowsIntegration(this._player);

  final PlayerService _player;
  bool _quitting = false;

  Future<void> init() async {
    if (!Platform.isWindows) {
      return;
    }
    await wm.windowManager.ensureInitialized();
    await wm.windowManager.waitUntilReadyToShow(
      const wm.WindowOptions(
        size: Size(1120, 760),
        minimumSize: Size(820, 560),
        center: true,
        title: 'MusicSync',
      ),
      () async {
        await wm.windowManager.show();
        await wm.windowManager.focus();
      },
    );
    // 閉じるボタンで即終了せず、まず再生を止めてから破棄する。
    await wm.windowManager.setPreventClose(true);
    wm.windowManager.addListener(this);
  }

  @override
  void onWindowClose() {
    unawaited(quit());
  }

  /// 再生を停止してプロセスを終了する。
  Future<void> quit() async {
    if (_quitting) {
      return;
    }
    _quitting = true;
    try {
      await _player.stop();
    } on Object {
      // 終了を妨げない。
    }
    await wm.windowManager.destroy();
  }
}
