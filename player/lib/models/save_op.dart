import '../core/time.dart';

/// state/`<device_id>`.json の保存・取消操作（spec §4.3）。
class SaveOp {
  const SaveOp({
    required this.opId,
    required this.trackId,
    required this.saved,
    required this.updatedAt,
    this.extra = const {},
  });

  final String opId;
  final String trackId;
  final bool saved;
  final String updatedAt;
  final Map<String, dynamic> extra;

  static const Set<String> _keys = {
    'op_id',
    'track_id',
    'saved',
    'updated_at',
  };

  factory SaveOp.fromJson(Map<String, dynamic> json) {
    final extra = <String, dynamic>{
      for (final entry in json.entries)
        if (!_keys.contains(entry.key)) entry.key: entry.value,
    };
    return SaveOp(
      opId: (json['op_id'] ?? '').toString(),
      trackId: (json['track_id'] ?? '').toString(),
      saved: json['saved'] as bool,
      updatedAt: (json['updated_at'] ?? '').toString(),
      extra: extra,
    );
  }

  bool get isValid =>
      opId.isNotEmpty &&
      trackId.length == 11 &&
      RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(trackId) &&
      updatedAt.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'op_id': opId,
        'track_id': trackId,
        'saved': saved,
        'updated_at': updatedAt,
        ...extra,
      };

  int compareTime(SaveOp other) {
    final left = parseIso8601(updatedAt);
    final right = parseIso8601(other.updatedAt);
    if (left != null && right != null) {
      final byTime = left.compareTo(right);
      if (byTime != 0) {
        return byTime;
      }
    } else {
      final byText = updatedAt.compareTo(other.updatedAt);
      if (byText != 0) {
        return byText;
      }
    }
    // 同一時刻は op_id の辞書順で後の方を正とする（spec §4.3）。
    return opId.compareTo(other.opId);
  }
}
