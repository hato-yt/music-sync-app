import 'dart:convert';
import 'dart:io';

import 'exceptions.dart';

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

/// Atomic write following spec §7.1: write `<name>.tmp`, then rename.
///
/// The temporary file is inside the same directory so the rename stays on one
/// filesystem. `.tmp` is excluded by the managed .stignore block.
Future<void> atomicWriteBytes(File destination, List<int> bytes) async {
  await destination.parent.create(recursive: true);
  final temporary = File('${destination.path}.tmp');
  try {
    await temporary.writeAsBytes(bytes, flush: true);
    await _replace(temporary, destination);
  } on Object {
    try {
      if (await temporary.exists()) {
        await temporary.delete();
      }
    } on Object {
      // Ignore cleanup failures; the next write will overwrite the temp file.
    }
    rethrow;
  }
}

Future<void> atomicWriteString(File destination, String contents) =>
    atomicWriteBytes(destination, utf8.encode(contents));

Future<void> _replace(File source, File destination) async {
  try {
    await source.rename(destination.path);
  } on FileSystemException {
    // Some Windows filesystems refuse rename-over-existing.
    if (await destination.exists()) {
      await destination.delete();
    }
    await source.rename(destination.path);
  }
}

/// Copies a (potentially large) file atomically: copy to .tmp, then rename.
Future<void> atomicCopyFile(File source, File destination) async {
  await destination.parent.create(recursive: true);
  final temporary = File('${destination.path}.tmp');
  try {
    await source.copy(temporary.path);
    await _replace(temporary, destination);
  } on Object {
    try {
      if (await temporary.exists()) {
        await temporary.delete();
      }
    } on Object {
      // Ignore cleanup failures.
    }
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
