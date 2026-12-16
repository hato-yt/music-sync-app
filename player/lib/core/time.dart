import 'dart:math';

String _two(int value) => value.toString().padLeft(2, '0');

/// Formats a DateTime as ISO 8601 with an explicit timezone offset.
///
/// Dart's [DateTime.toIso8601String] omits the offset for local times, so the
/// app formats it explicitly to follow spec §4.0 (e.g.
/// `2026-11-30T18:00:00+09:00`).
String formatIso8601(DateTime dateTime) {
  final local = dateTime.isUtc ? dateTime.toLocal() : dateTime;
  final offset = local.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final hours = _two(offset.inHours.abs());
  final minutes = _two(offset.inMinutes.abs() % 60);
  return '${local.year.toString().padLeft(4, '0')}-'
      '${_two(local.month)}-${_two(local.day)}'
      'T${_two(local.hour)}:${_two(local.minute)}:${_two(local.second)}'
      '$sign$hours:$minutes';
}

String isoNow() => formatIso8601(DateTime.now());

DateTime? parseIso8601(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    return null;
  }
  return DateTime.tryParse(value.trim());
}

/// Compares two JSON objects by a timestamp field. Missing/unparseable values
/// sort first (older). This keeps conflict resolution deterministic.
int compareTimestamp(
  Map<String, dynamic> a,
  Map<String, dynamic> b,
  String key,
) {
  final left = parseIso8601(a[key]);
  final right = parseIso8601(b[key]);
  if (left == null && right == null) {
    return 0;
  }
  if (left == null) {
    return -1;
  }
  if (right == null) {
    return 1;
  }
  return left.compareTo(right);
}

String randomHex(int length) {
  final random = Random.secure();
  final buffer = StringBuffer();
  for (var i = 0; i < length; i++) {
    buffer.write(random.nextInt(16).toRadixString(16));
  }
  return buffer.toString();
}

DateTime? latestTimestamp(Iterable<Map<String, dynamic>> values, String key) {
  DateTime? latest;
  for (final value in values) {
    final parsed = parseIso8601(value[key]);
    if (parsed != null && (latest == null || parsed.isAfter(latest))) {
      latest = parsed;
    }
  }
  return latest;
}
