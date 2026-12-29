import '../core/time.dart';
import '../core/youtube_url.dart';
import 'save_op.dart';

/// state/`<device_id>`.json（spec §4.3）。
///
/// 旧形式（`saved_tracks`: string[]）は読み込み時に `saved: true` の操作として
/// 読み替える（spec §8.5 の移行規則）。
class DeviceState {
  const DeviceState({
    required this.deviceId,
    required this.deviceName,
    required this.operations,
    required this.updatedAt,
    this.app,
    this.appVersion,
    this.extra = const {},
  });

  final String deviceId;
  final String deviceName;
  final List<SaveOp> operations;
  final String? app;
  final String? appVersion;
  final String updatedAt;
  final Map<String, dynamic> extra;

  /// 不完全な履歴から古い取消を採用したり、欠けた履歴を書き戻したりしない。
  static bool isWellFormed(Map<String, dynamic> json) {
    bool nonEmpty(Object? value) => value is String && value.trim().isNotEmpty;
    bool timestamp(Object? value) => parseIso8601(value)?.isUtc == true;
    if (!nonEmpty(json['device_id']) ||
        !nonEmpty(json['device_name']) ||
        !timestamp(json['updated_at']) ||
        json['app'] is! String? ||
        json['app_version'] is! String?) {
      return false;
    }
    if (!json.containsKey('operations')) {
      final legacy = json['saved_tracks'];
      return legacy is List &&
          legacy.every((id) => id is String && isValidVideoId(id));
    }
    final ops = json['operations'];
    if (ops is! List) return false;
    final ids = <String>{};
    for (final op in ops) {
      if (op is! Map<String, dynamic> ||
          !nonEmpty(op['op_id']) ||
          !ids.add(op['op_id'] as String) ||
          op['track_id'] is! String ||
          !isValidVideoId(op['track_id'] as String) ||
          op['saved'] is! bool ||
          !timestamp(op['updated_at'])) {
        return false;
      }
    }
    return true;
  }

  factory DeviceState.fromJson(Map<String, dynamic> json) {
    final updatedAt = (json['updated_at'] ?? '').toString();
    final operations = <SaveOp>[];
    final rawOps = json['operations'];
    if (rawOps is List) {
      for (final entry in rawOps) {
        if (entry is Map) {
          final op = SaveOp.fromJson(entry.cast<String, dynamic>());
          if (op.isValid) {
            operations.add(op);
          }
        }
      }
    }
    if (operationsWasMigrated(json)) {
      // 旧形式からの移行読み替え（spec §8.5）。
      final rawSaved = json['saved_tracks'];
      if (rawSaved is List) {
        var index = 0;
        for (final entry in rawSaved) {
          if (entry is String && entry.isNotEmpty) {
            operations.add(SaveOp(
              opId: 'legacy-$index-$entry',
              trackId: entry,
              saved: true,
              updatedAt:
                  updatedAt.isEmpty ? '1970-01-01T00:00:00Z' : updatedAt,
            ));
            index++;
          }
        }
      }
    }
    return DeviceState(
      deviceId: (json['device_id'] ?? '').toString(),
      deviceName: (json['device_name'] ?? '').toString(),
      operations: operations,
      app: json['app'] as String?,
      appVersion: json['app_version'] as String?,
      updatedAt: updatedAt,
      extra: _stateExtra(json, legacy: operationsWasMigrated(json)),
    );
  }

  static bool operationsWasMigrated(Map<String, dynamic> json) =>
      json['operations'] is! List && json['saved_tracks'] is List;

  static const Set<String> _keys = {
    'device_id',
    'device_name',
    'operations',
    'app',
    'app_version',
    'updated_at',
  };

  Map<String, dynamic> toJson() => {
        'device_id': deviceId,
        'device_name': deviceName,
        'operations': [for (final op in operations) op.toJson()],
        'app': app,
        'app_version': appVersion,
        'updated_at': updatedAt,
        ...extra,
      };

  DeviceState copyWith({
    String? deviceName,
    List<SaveOp>? operations,
    String? app,
    String? appVersion,
    String? updatedAt,
  }) =>
      DeviceState(
        deviceId: deviceId,
        deviceName: deviceName ?? this.deviceName,
        operations: operations ?? List<SaveOp>.from(this.operations),
        app: app ?? this.app,
        appVersion: appVersion ?? this.appVersion,
        updatedAt: updatedAt ?? this.updatedAt,
        extra: extra,
      );
}

Map<String, dynamic> _stateExtra(
  Map<String, dynamic> json, {
  required bool legacy,
}) {
  // 旧形式の saved_tracks は移行済みのため書き戻さない。
  final keys = {...DeviceState._keys, if (legacy) 'saved_tracks'};
  return {
    for (final entry in json.entries)
      if (!keys.contains(entry.key)) entry.key: entry.value,
  };
}
