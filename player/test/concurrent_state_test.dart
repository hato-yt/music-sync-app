import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/core/app_config.dart';
import 'package:music_sync_player/core/exceptions.dart';
import 'package:music_sync_player/core/json_io.dart';
import 'package:music_sync_player/sync/sync_repository.dart';

void main() {
  const first = 'history0001';
  const second = 'history0002';
  late Directory root;
  late SyncRepository repo;
  late SyncRepository other;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('musicsync-history-');
    final config = AppConfig(
      syncFolder: root.path,
      deviceId: 'AAAAAAA-BBBBBBB-CCCCCCC-DDDDDDD',
      deviceName: 'TestPC',
    );
    repo = SyncRepository(config);
    other = SyncRepository(config.copyWith(syncFolder: '${root.path}/.'));
    await repo.ensureStructure();
  });

  tearDown(() => root.delete(recursive: true));

  test('初回作成と複数の保存が重なっても全操作が呼び出し順に残る', () async {
    final ids = [for (var i = 0; i < 20; i++) 'history${1000 + i}'];
    await Future.wait([
      repo.readOwnState(createIfMissing: true),
      for (final (i, id) in ids.indexed)
        (i.isEven ? repo : other).setSaved(id, true),
      other.setSaved(ids.first, false),
    ]);

    final state = await repo.readOwnState();
    expect(state.operations.map((op) => op.trackId), [...ids, ids.first]);
    expect(state.operations.map((op) => op.opId).toSet(), hasLength(21));
    final snapshot = await repo.loadSnapshot();
    expect(snapshot.sharedSaved[ids.first], isFalse);
    expect(snapshot.sharedSaved.values.where((saved) => saved), hasLength(19));
  });

  test('旧形式の読み込みと保存が重なっても移行後の履歴を上書きしない', () async {
    await repo.ownStateFile().writeAsString(
      encodeJson({
        'device_id': repo.config.deviceId,
        'device_name': repo.config.deviceName,
        'saved_tracks': [first],
        'updated_at': '2026-01-01T00:00:00Z',
      }),
    );
    final states = await Future.wait([
      repo.readOwnState(),
      other.setSaved(second, true),
      repo.readOwnState(),
    ]);
    expect(states.last.operations.map((op) => op.trackId), [first, second]);
    expect(
      tryReadJsonObject(repo.ownStateFile()),
      isNot(contains('saved_tracks')),
    );
  });

  test('不正な履歴は書き換えず、修復後に再び保存できる', () async {
    await repo.setSaved(first, true);
    final file = repo.ownStateFile();
    final valid = await file.readAsString();
    final broken = valid.replaceFirst('"saved": true', '"saved": "true"');
    await file.writeAsString(broken);
    await expectLater(
      repo.setSaved(second, true),
      throwsA(isA<SyncException>()),
    );
    expect(await file.readAsString(), broken);
    await file.writeAsString(valid);
    await other.setSaved(second, true);
    expect((await repo.readOwnState()).operations, hasLength(2));
  });

  test('置換直前に一時ファイルが消えても元の履歴を削除しない', () async {
    await repo.setSaved(first, true);
    final file = repo.ownStateFile();
    final original = await file.readAsString();
    await expectLater(
      atomicWriteString(
        file,
        '{}',
        beforeReplace: () {
          repo.stateDir
              .listSync()
              .singleWhere((entry) => entry.path.endsWith('.tmp'))
              .deleteSync();
        },
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await file.readAsString(), original);
  });

  test('同じ書き込み先でも別の処理の一時ファイルに触れない', () async {
    final file = repo.ownStateFile();
    final pending = File('${file.path}.tmp');
    await pending.writeAsString('pending');
    await repo.setSaved(first, true);
    await Future.wait([
      for (var i = 0; i < 8; i++) atomicWriteString(file, encodeJson({'n': i})),
    ]);
    expect(tryReadJsonObject(file)?['n'], inInclusiveRange(0, 7));
    expect(await pending.readAsString(), 'pending');
    expect(repo.stateDir.listSync(), hasLength(2));
  });
}
