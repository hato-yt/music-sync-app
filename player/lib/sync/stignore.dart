import '../core/app_info.dart';

const String kManagedTrailer =
    '// ↓ここより下は手動追記できます（$kManagedBlockName はこの領域を変更しません）\n';

/// 管理ブロックを構築する（spec §9.2）。
///
/// - Android（保管役でない端末）: 取得対象の例外行 → `(?d)*.tmp` → `/audio/**`
/// - PC（音声マスターの保管役）: `(?d)*.tmp` のみ（音声は既定除外しない）
String renderManagedBlock({
  required bool isKeeper,
  Iterable<String> fetchVideoIds = const [],
}) {
  if (isKeeper) {
    return '$kManagedBeginMarker\n(?d)*.tmp\n$kManagedEndMarker';
  }
  final ids = fetchVideoIds.toSet().toList()..sort();
  final lines = <String>[
    for (final id in ids) '!/audio/$id.m4a',
    '(?d)*.tmp',
    '/audio/**',
  ];
  return '$kManagedBeginMarker\n${lines.join('\n')}\n$kManagedEndMarker';
}

/// Replaces only the managed block, leaving comments and manual additions
/// outside of it untouched.
String replaceManagedBlock(String existing, String block) {
  final begin = existing.indexOf(kManagedBeginMarker);
  final end = existing.indexOf(kManagedEndMarker);
  if (begin >= 0 && end >= begin) {
    final afterEnd = end + kManagedEndMarker.length;
    return '${existing.substring(0, begin)}$block${existing.substring(afterEnd)}';
  }
  if (existing.isEmpty) {
    return '$block\n$kManagedTrailer';
  }
  return '$block\n\n$existing';
}

/// Returns the text that should be written for the current fetch state.
/// When no .stignore exists yet, the manual-edit trailer is appended.
String buildStignore({
  required String? existing,
  required bool isKeeper,
  Iterable<String> fetchVideoIds = const [],
}) {
  final block =
      renderManagedBlock(isKeeper: isKeeper, fetchVideoIds: fetchVideoIds);
  if (existing == null || existing.isEmpty) {
    return '$block\n$kManagedTrailer';
  }
  return replaceManagedBlock(existing, block);
}

/// Extracts exception ids from an existing managed block (used for diagnostics
/// and to keep writes idempotent without rewriting when nothing changed).
Set<String> parseManagedBlockSavedIds(String text) {
  final begin = text.indexOf(kManagedBeginMarker);
  final end = text.indexOf(kManagedEndMarker);
  if (begin < 0 || end < begin) {
    return <String>{};
  }
  final block = text.substring(begin, end);
  final pattern = RegExp(r'^!/audio/([A-Za-z0-9_-]{11})\.m4a$', multiLine: true);
  return {
    for (final match in pattern.allMatches(block)) match.group(1)!,
  };
}

bool stignoreMatchesFetchIds(
  String? text, {
  required bool isKeeper,
  required Set<String> fetchIds,
}) {
  if (text == null) {
    return false;
  }
  if (!text.contains(kManagedBeginMarker) ||
      !text.contains(kManagedEndMarker)) {
    return false;
  }
  if (isKeeper) {
    // 保管役のブロックに例外行・音声除外が残っていないこと。
    final parsed = parseManagedBlockSavedIds(text);
    return parsed.isEmpty && !RegExp(r'^/audio/\*\*$', multiLine: true)
        .hasMatch(text);
  }
  final current = parseManagedBlockSavedIds(text);
  return current.length == fetchIds.length && current.containsAll(fetchIds);
}
