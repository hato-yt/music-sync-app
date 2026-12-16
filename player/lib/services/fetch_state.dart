import 'dart:io';

import '../core/json_io.dart';
import '../core/time.dart';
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
  bool _loaded = false;

  File get _file => File(
        '${directory.path}${Platform.pathSeparator}fetch_state.json',
      );

  Set<String> get fetchTargets => Set.unmodifiable(_fetchTargets);
  Set<String> get manualPending => Set.unmodifiable(_manualPending);
  Map<String, String> get pendingDeletes => Map.unmodifiable(_pendingDeletes);

  Future<void> load() async {
    if (_loaded) {
      return;
    }
    _loaded = true;
    final json = tryReadJsonObject(_file);
    if (json == null) {
      return;
    }
    _fetchTargets = _readStringSet(json['fetch_targets']);
    _manualPending = _readStringSet(json['manual_pending']);
    final rawDeletes = json['pending_deletes'];
    if (rawDeletes is Map) {
      _pendingDeletes = {
        for (final entry in rawDeletes.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
      };
    }
  }

  Future<void> _persist() async {
    await directory.create(recursive: true);
    await atomicWriteString(
      _file,
      encodeJson({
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
        if (entry is String && entry.isNotEmpty) entry,
    };
  }

  Future<void> addFetchTarget(String videoId) async {
    if (_fetchTargets.add(videoId)) {
      _manualPending.remove(videoId);
      await _persist();
    } else if (_manualPending.remove(videoId)) {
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

  /// 保存取消時のローカル削除を予約する（除外反映の確認猶予）。
  Future<void> scheduleDelete(String videoId) async {
    _pendingDeletes[videoId] = isoNow();
    await _persist();
  }

  /// 反映確認の猶予を過ぎた削除予約を返し、store から取り除く。
  Future<List<String>> takeDueDeletes({DateTime? now}) async {
    final current = now ?? DateTime.now();
    final due = <String>[];
    for (final entry in _pendingDeletes.entries) {
      final scheduled = parseIso8601(entry.value);
      if (scheduled == null ||
          current.difference(scheduled) >= deleteGrace) {
        due.add(entry.key);
      }
    }
    if (due.isNotEmpty) {
      for (final videoId in due) {
        _pendingDeletes.remove(videoId);
      }
      await _persist();
    }
    return due;
  }
}
