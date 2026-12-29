import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'exceptions.dart';
import 'time.dart';

const JsonEncoder _encoder = JsonEncoder.withIndent('  ');

/// Serializes a JSON object using the spec's common rules:
/// UTF-8, LF, two-space indentation, one trailing newline.
String encodeJson(Map<String, dynamic> data) => '${_encoder.convert(data)}\n';

List<int> encodeJsonBytes(Map<String, dynamic> data) =>
    utf8.encode(encodeJson(data));

Map<String, dynamic> decodeJsonObject(String text, String source) {
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException catch (error) {
    throw SyncException('$source のJSONを読み取れません: ${error.message}');
  }
  if (decoded is! Map<String, dynamic>) {
    throw SyncException('$source のJSONがオブジェクトではありません');
  }
  return decoded;
}

Map<String, dynamic>? tryReadJsonObject(File file) {
  try {
    if (!file.existsSync()) {
      return null;
    }
    return decodeJsonObject(file.readAsStringSync(), file.path);
  } on Object {
    return null;
  }
}

final _fileLocks = <String, Future<void>>{};

/// 同じ isolate 内で、同じファイルの読み込みから書き戻しまでを直列化します。
/// action 内から同じパスに対して再度呼び出すと待ち続けます。
Future<T> withFileLock<T>(File file, Future<T> Function() action) async {
  final path = p.normalize(file.absolute.path);
  final key = Platform.isWindows ? path.toLowerCase() : path;
  final previous = _fileLocks[key];
  final done = Completer<void>();
  _fileLocks[key] = done.future;
  try {
    if (previous != null) {
      await previous;
    }
    return await action();
  } finally {
    if (identical(_fileLocks[key], done.future)) {
      _fileLocks.remove(key);
    }
    done.complete();
  }
}

Future<void> atomicWriteBytes(File destination, List<int> bytes) =>
    _atomicReplace(destination, (tmp) => tmp.writeAsBytes(bytes, flush: true));

Future<void> atomicWriteString(
  File destination,
  String contents, {
  void Function()? beforeReplace,
}) => _atomicReplace(
  destination,
  (tmp) => tmp.writeAsString(contents, encoding: utf8, flush: true),
  beforeReplace: beforeReplace,
);

Future<void> atomicCopyFile(File source, File destination) =>
    _atomicReplace(destination, (tmp) => source.copy(tmp.path));

/// 一時ファイルは書き込みごとに分け、置換できなければ元のファイルを残します。
Future<void> _atomicReplace(
  File destination,
  Future<File> Function(File) write, {
  void Function()? beforeReplace,
}) async {
  await destination.parent.create(recursive: true);
  final temporary = File('${destination.path}.${randomHex(16)}.tmp');
  await temporary.create(exclusive: true);
  try {
    await write(temporary);
    // 検査と置換の間に同じ isolate の別の書き込みを挟まない。
    // Windows で同期ソフトなどが一時的に開いている場合も、元を消さず再確認する。
    for (var attempt = 0; ; attempt++) {
      beforeReplace?.call();
      try {
        temporary.renameSync(destination.path);
        break;
      } on FileSystemException catch (error) {
        if (!Platform.isWindows ||
            attempt >= 4 ||
            !const {5, 32, 33}.contains(error.osError?.errorCode)) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 10 << attempt));
      }
    }
  } on Object {
    await deleteIfExists(temporary);
    rethrow;
  }
}

Future<void> deleteIfExists(File file) async {
  try {
    if (await file.exists()) {
      await file.delete();
    }
  } on FileSystemException {
    // Best-effort cleanup.
  }
}
