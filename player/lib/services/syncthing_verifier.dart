import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/app_config.dart';

/// この端末で除外済みで、別端末に完全なコピーがあるファイルだけを返す。
class SyncthingVerifier {
  const SyncthingVerifier({this.port = 8384});

  final int port;

  Future<Set<String>> confirmed(
    AppConfig config,
    Map<String, int> sizes,
  ) async {
    final key = config.syncthingApiKey;
    if (key == null || key.isEmpty || sizes.isEmpty) return {};
    final client = HttpClient()..findProxy = (_) => 'DIRECT';

    Future<Object?> get(String path, [Map<String, String>? parameters]) async {
      final uri = Uri.http('127.0.0.1:$port', '/rest/$path', parameters);
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.headers.set('X-API-Key', key);
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return null;
      }
      return jsonDecode(await response.transform(utf8.decoder).join());
    }

    final result = <String>{};
    Future<Set<String>> check() async {
      final status = await get('system/status');
      if (status is! Map || status['myID'] != config.deviceId) return {};
      final folders = await get('config/folders');
      if (folders is! List) return {};
      final matches = folders.whereType<Map>().where(
        (folder) =>
            folder['path'] is String &&
            p.equals(folder['path'] as String, config.syncFolder),
      );
      if (matches.length != 1 || matches.single['paused'] != false) return {};
      final folder = matches.single['id'];
      if (folder is! String || folder.isEmpty) return {};

      for (final entry in sizes.entries) {
        final path = 'audio/${entry.key}.m4a';
        final info = await get('db/file', {'folder': folder, 'file': path});
        if (info is! Map) continue;
        final local = info['local'];
        final global = info['global'];
        final peers = info['availability'];
        // 除外中は local.size が 0、local.invalid が true になる。
        if (local is Map &&
            local['ignored'] == true &&
            local['deleted'] == false &&
            _matchesPath(local['name'], path) &&
            global is Map &&
            _matchesPath(global['name'], path) &&
            global['deleted'] == false &&
            global['invalid'] == false &&
            global['ignored'] == false &&
            global['type'] == 'FILE_INFO_TYPE_FILE' &&
            entry.value > 0 &&
            global['size'] == entry.value &&
            peers is List &&
            peers.whereType<Map>().any(
              (peer) =>
                  peer['fromTemporary'] == false &&
                  peer['id'] is String &&
                  peer['id'] != '' &&
                  peer['id'] != config.deviceId,
            )) {
          result.add(entry.key);
        }
      }
      return result;
    }

    try {
      return await check().timeout(const Duration(seconds: 3));
    } on TimeoutException {
      // 件数が多い場合は応答があった分だけ進める。
      return Set.of(result);
    } on Exception {
      // 停止中・通信失敗・不明な応答では予約を残し、再読込時に再確認する。
      return {};
    } finally {
      client.close(force: true);
    }
  }

  bool _matchesPath(Object? name, String expected) =>
      name is String && name.replaceAll('\\', '/') == expected;
}
