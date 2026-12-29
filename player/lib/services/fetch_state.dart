import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/json_io.dart';
import '../core/time.dart';
import '../core/youtube_url.dart';
import '../models/device_state.dart';

/// 端末内の取得状態（spec §8.1-3）。
///
/// 同期フォルダの外（アプリデータ領域）に置くローカル状態で、同期されない:
/// - `fetchTargets`: `.stignore` の例外に入れている曲（取得済み・取得対象）
/// - `manualPending`: 手動取得待ちの曲
/// - `pendingDeletes`: 保存取消後、除外の反映確認待ちのローカル削除予約
class FetchStateStore {
  FetchStateStore(this.directory, {this.deleteGrace = const Duration(seconds: 90)});

  final Directory directory;
  final Duration deleteGrace;

  Set<String> _fetchTargets = <String>{};
  Set<String> _manualPending = <String>{};
  Map<String, String> _pendingDeletes = {};
  Map<String, String> _lastOps = {};
  String? _folder;
  bool _loaded = false;

  File get _file => File(
        '${directory.path}${Platform.pathSeparator}fetch_state.json',
      );

  Set<String> get fetchTargets => Set.unmodifiable(_fetchTargets);
  Set<String> get manualPending => Set.unmodifiable(_manualPending);
  Map<String, String> get pendingDeletes => Map.unmodifiable(_pendingDeletes);

  Future<void> load({String? syncFolder}) async {
    final folder = syncFolder == null ? null : p.normalize(syncFolder);
    if (_loaded && folder == _folder) {
      return;
    }
    _loaded = true;
    _folder = folder;
    _fetchTargets.clear();
    _manualPending.clear();
    _pendingDeletes.clear();
    _lastOps.clear();
    final json = tryReadJsonObject(_file);
    if (json == null ||
        (json['sync_folder'] != null && json['sync_folder'] != folder)) {
      return;
    }
    _fetchTargets = _readStringSet(json['fetch_targets']);
    _manualPending = _readStringSet(json['manual_pending']);
    // 旧版の削除予約には同期フォルダの記録がなく、削除先を特定できない。
    if (json['sync_folder'] != folder) return;
    final lastOps = json['last_ops'];
    if (lastOps is Map<String, dynamic> &&
        lastOps.values.every((v) => v is String)) {
      _lastOps = Map<String, String>.from(lastOps);
    } else {
      return;
    }
    final rawDeletes = json['pending_deletes'];
    if (rawDeletes is Map) {
      _pendingDeletes = {
        for (final entry in rawDeletes.entries)
          if (entry.key is String &&
              isValidVideoId(entry.key) &&
              parseIso8601(entry.value) != null)
            entry.key as String: entry.value as String,
      };
    }
  }

  Future<void> _persist() async {
    await directory.create(recursive: true);
    await atomicWriteString(
      _file,
      encodeJson({
        'sync_folder': _folder,
        'last_ops': _lastOps,
        'fetch_targets': _fetchTargets.toList()..sort(),
        'manual_pending': _manualPending.toList()..sort(),
        'pending_deletes': _pendingDeletes,
        'updated_at': isoNow(),
      }),
    );
  }

  static Set<String> _readStringSet(Object? raw) {
    if (raw is! List) {
      return <String>{};
    }
    return {
      for (final entry in raw)
        if (entry is String && isValidVideoId(entry)) entry,
    };
  }

  Future<void> addFetchTarget(String videoId) async {
    final added = _fetchTargets.add(videoId);
    final cancelled = _pendingDeletes.remove(videoId) != null;
    if (_manualPending.remove(videoId) || added || cancelled) {
      await _persist();
    }
  }

  /// 履歴は追記専用。最後に見た操作が消えていれば、古い取消を採用しない。
  bool hasKnownHistory(List<DeviceState> states) {
    final byDevice = {for (final state in states) state.deviceId: state};
    return _lastOps.entries.every((entry) {
      final ops = byDevice[entry.key]?.operations;
      final index = int.tryParse(entry.value.split(':').first);
      return ops != null &&
          index != null &&
          index >= 0 &&
          index < ops.length &&
          '$index:${ops[index].opId}' == entry.value;
    });
  }

  Future<void> rememberHistory(List<DeviceState> states) async {
    final lastOps = {
      for (final state in states)
        if (state.operations.isNotEmpty)
          state.deviceId:
              '${state.operations.length - 1}:${state.operations.last.opId}',
    };
    if (!mapEquals(lastOps, _lastOps)) {
      _lastOps = lastOps;
      await _persist();
    }
  }

  Future<void> removeFetchTarget(String videoId) async {
    var changed = _fetchTargets.remove(videoId);
    changed = _manualPending.remove(videoId) || changed;
    if (changed) {
      await _persist();
    }
  }

  Future<void> markManualPending(String videoId) async {
    if (!_fetchTargets.contains(videoId) && _manualPending.add(videoId)) {
      await _persist();
    }
  }

  Future<void> clearManualPending(String videoId) async {
    if (_manualPending.remove(videoId)) {
      await _persist();
    }
  }

  /// 除外規則の書き込み成功後にだけ予約する。
  Future<void> scheduleDelete(String videoId) async {
    _fetchTargets.remove(videoId);
    _manualPending.remove(videoId);
    _pendingDeletes[videoId] = DateTime.now().toUtc().toIso8601String();
    await _persist();
  }

  /// 確認やファイル削除が失敗しても予約を失わない。
  List<String> dueDeletes({DateTime? now}) {
    final current = now ?? DateTime.now();
    final due = <String>[];
    for (final entry in _pendingDeletes.entries) {
      final scheduled = parseIso8601(entry.value);
      if (scheduled != null && current.difference(scheduled) >= deleteGrace) {
        due.add(entry.key);
      }
    }
    return due;
  }

  Future<void> finishDelete(String videoId) async {
    if (_pendingDeletes.remove(videoId) != null) await _persist();
  }
}
