import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_info.dart';
import 'exceptions.dart';
import 'json_io.dart';

class AppConfig {
  const AppConfig({
    required this.syncFolder,
    required this.deviceId,
    required this.deviceName,
    this.ytdlpPath,
    this.syncthingApiKey,
    this.pollIntervalSec = 5,
  });

  final String syncFolder;
  final String deviceId;
  final String deviceName;

  /// Desktop only. Path to a yt-dlp executable used for in-app search.
  /// Downloading is always delegated to the PC helper / Android engine.
  final String? ytdlpPath;

  /// 端末内の Syncthing に同期除外を問い合わせるときだけ使う。
  final String? syncthingApiKey;

  final int pollIntervalSec;

  bool get isComplete =>
      syncFolder.trim().isNotEmpty &&
      deviceId.trim().isNotEmpty &&
      deviceName.trim().isNotEmpty;

  factory AppConfig.fromJson(Map<String, dynamic> json) {
    final rawYtdlpPath = (json['ytdlp_path'] as String?)?.trim();
    return AppConfig(
      syncFolder: (json['sync_folder'] ?? '').toString(),
      deviceId: (json['device_id'] ?? '').toString(),
      deviceName: (json['device_name'] ?? '').toString(),
      syncthingApiKey: (json['syncthing_api_key'] as String?)?.trim(),
      ytdlpPath:
          rawYtdlpPath == null || rawYtdlpPath.isEmpty ? null : rawYtdlpPath,
      pollIntervalSec: _asInt(json['poll_interval_sec']) ?? 5,
    );
  }

  Map<String, dynamic> toJson() => {
    'sync_folder': syncFolder,
    'device_id': deviceId,
    'device_name': deviceName,
    if (syncthingApiKey?.isNotEmpty == true)
      'syncthing_api_key': syncthingApiKey,
    'ytdlp_path': ytdlpPath,
    'poll_interval_sec': pollIntervalSec,
  };

  AppConfig copyWith({
    String? syncFolder,
    String? deviceId,
    String? deviceName,
    String? ytdlpPath,
    bool clearYtdlpPath = false,
    int? pollIntervalSec,
  }) {
    return AppConfig(
      syncFolder: syncFolder ?? this.syncFolder,
      deviceId: deviceId ?? this.deviceId,
      deviceName: deviceName ?? this.deviceName,
      syncthingApiKey: syncthingApiKey,
      ytdlpPath: clearYtdlpPath ? null : (ytdlpPath ?? this.ytdlpPath),
      pollIntervalSec: pollIntervalSec ?? this.pollIntervalSec,
    );
  }

  void validate() {
    final name = deviceName;
    if (name.isEmpty || name.length > 64 || name != name.trim()) {
      throw ConfigException('デバイス表示名は1〜64文字・前後の空白なしで入力してください');
    }
    final id = deviceId.trim();
    if (id.isEmpty || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id)) {
      throw ConfigException(
        'デバイスID（SyncthingデバイスID）を英数字・ハイフンで入力してください',
      );
    }
    if (syncFolder.trim().isEmpty) {
      throw ConfigException('同期フォルダのパスを入力してください');
    }
    if (pollIntervalSec < 2 || pollIntervalSec > 300) {
      throw ConfigException('再読込間隔は2〜300秒で入力してください');
    }
  }
}

class ConfigStore {
  ConfigStore._(this.directory);

  final Directory directory;

  File get file => File(p.join(directory.path, kConfigFileName));

  static Future<ConfigStore> create() async {
    final base = await getApplicationSupportDirectory();
    final store = ConfigStore._(base);
    await base.create(recursive: true);
    return store;
  }

  /// For tests: use an explicit directory.
  factory ConfigStore.forDirectory(Directory directory) =>
      ConfigStore._(directory);

  Future<AppConfig?> load() async {
    if (!await file.exists()) {
      return null;
    }
    final json = tryReadJsonObject(file);
    if (json == null) {
      throw ConfigException('設定ファイルを読み取れません: ${file.path}');
    }
    return AppConfig.fromJson(json);
  }

  Future<void> save(AppConfig config) async {
    config.validate();
    await atomicWriteString(file, encodeJson(config.toJson()));
  }
}

int? _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value);
  }
  return null;
}
