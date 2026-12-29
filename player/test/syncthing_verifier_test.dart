import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/core/app_config.dart';
import 'package:music_sync_player/services/syncthing_verifier.dart';

void main() {
  const id = 'testbytes01';
  const path = 'audio/$id.m4a';
  const config = AppConfig(
    syncFolder: '/library',
    deviceId: 'PHONE',
    deviceName: 'Phone',
    syncthingApiKey: 'test-only',
  );
  late HttpServer server;
  late SyncthingVerifier verifier;
  late Map<String, Object?> responses;
  late Map<String, Object?> file;
  late List<String> requests;
  late int status;

  setUp(() async {
    status = 200;
    requests = [];
    file = {
      'local': {
        'name': path,
        'ignored': true,
        'invalid': true,
        'deleted': false,
        'size': 0,
      },
      'global': {
        'name': path,
        'type': 'FILE_INFO_TYPE_FILE',
        'ignored': false,
        'deleted': false,
        'invalid': false,
        'size': 8192,
      },
      'availability': [
        {'id': 'PC', 'fromTemporary': false},
      ],
    };
    responses = {
      '/rest/system/status': {'myID': 'PHONE'},
      '/rest/config/folders': [
        {'id': 'folder', 'path': config.syncFolder, 'paused': false},
      ],
      '/rest/db/file': file,
    };
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    verifier = SyncthingVerifier(port: server.port);
    server.listen((request) async {
      requests.add(request.uri.path);
      expect(request.method, 'GET');
      expect(request.headers.value('X-API-Key'), config.syncthingApiKey);
      expect(request.uri.toString(), isNot(contains(config.syncthingApiKey!)));
      if (request.uri.path == '/rest/db/file') {
        expect(request.uri.queryParameters, {'folder': 'folder', 'file': path});
      }
      request.response.statusCode = status;
      if (status == 302) {
        request.response.headers.set('Location', '/redirected');
      }
      request.response.write(jsonEncode(responses[request.uri.path]));
      await request.response.close();
    });
  });

  tearDown(() => server.close(force: true));

  Future<Set<String>> check() => verifier.confirmed(config, {id: 8192});

  test('ローカルで除外され、他端末に同じサイズのコピーがある場合のみ許可する', () async {
    expect(await check(), {id});
    final local = file['local'] as Map;
    local['ignored'] = false;
    expect(await check(), isEmpty);
    local['ignored'] = true;
    for (final peers in [
      [],
      [
        {'id': 'PHONE', 'fromTemporary': false},
      ],
      [
        {'id': 'PC', 'fromTemporary': true},
      ],
      [
        {'id': 'PC'},
      ],
    ]) {
      file['availability'] = peers;
      expect(await check(), isEmpty);
    }
  });

  test('別の曲、異なるサイズ、削除済みや欠損したデータは除外確認に使わない', () async {
    final global = file['global'] as Map;
    for (final change in [
      {'name': 'audio/other.m4a'},
      {'size': 8191},
      {'deleted': true},
      {'invalid': true},
    ]) {
      file['global'] = {...global, ...change};
      expect(await check(), isEmpty);
    }
    file['global'] = null;
    expect(await check(), isEmpty);
  });

  test('端末やフォルダの不一致、同期停止中の場合はファイル照会をしない', () async {
    for (final folder in [
      {'id': 'folder', 'path': '/other', 'paused': false},
      {'id': 'folder', 'path': '/library', 'paused': true},
    ]) {
      responses['/rest/config/folders'] = [folder];
      expect(await check(), isEmpty);
    }
    responses['/rest/system/status'] = {'myID': 'OTHER'};
    expect(await check(), isEmpty);
    expect(requests, isNot(contains('/rest/db/file')));
  });

  test('接続先からの転送要求や認証エラーでは削除せず、転送先にもアクセスしない', () async {
    status = 302;
    expect(await check(), isEmpty);
    status = 403;
    expect(await check(), isEmpty);
    expect(requests, ['/rest/system/status', '/rest/system/status']);
  });
}
