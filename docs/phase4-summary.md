# フェーズ4 開発まとめ（キュー監視・Flutterプレイヤー）

作成日: 2026-12-11
対象: 音楽同期アプリ（仮称 **AppName**）フェーズ4「queue の監視処理」と「Flutter版プレイヤー」。正本は `spec.md`（v0.7）。

## 1. フェーズ4で確定したもの

| 事項 | 内容 | 参照 |
|---|---|---|
| キュー監視モード | `helper.py --queue-watch [秒]`（常駐・既定5秒間隔）と `--queue-once`（1回だけ）。起動毎に ①`*.sync-conflict-*` の掃除（§10）→ ②queue の引受→DL→done/failed更新（§4.4-2〜4・§7.2）→ ③done/failed の7日削除（§4.4-5）を繰り返す | `../helper/helper.py` |
| 引受の排他 | `status=requested` または **10分超過の `processing`** を引受（processing＋processed_by=自分）。引受はファイル書き換え（§7.1のアトミック書き込み）で宣言 | spec §4.4-2 |
| 失敗時の扱い | `status=failed`＋error＋`retry_count` インクリメント。DL処理は `process()`（§7.2・§6.2の重複判定込み）をそのまま使用。`added_by` は queue の `requested_by` を引継ぎ | helper.py `process_queue_once` |
| 監視の起動方法 | `native-messaging/start-queue-watch.bat`（ASCII-only・CRLF・`%~dp0` からWSL側venv Pythonを起動。run-helper.batと同一経路）。Ctrl+C でgraceful停止 | `../helper/native-messaging/` |
| Flutterプレイヤー | `player/`（Flutter 3.50.2 stable・Windows+Android両対応）。ライブラリ・プレイリスト・検索・保存タップ（state＋.stignore再生成）・queue投入・Android端末内DL（ytdlp_flutter）・Windowsトレイ常駐・Android共有インテント受取。**フェーズ2のWeb UI版（pc-helper/player.py）の後継** | `../player/` |

## 2. 決定事項（2026-12-11、本フェーズで確定）

- **直接DL経路（拡張の `{type:"download"}`）は queue 経由に統一しない**。NM接続中のリアルタイム進捗表示が直接経路の価値であり、queue ファイルを作らないまま存続させる（§4.4 の投入→引受→完了フローはキュー監視モードで完結）
- `type=playlist` のキューは**最小実装では未対応**（`failed`＋理由記録で安全に拒否）。プレイリスト一括DLはフェーズ5以降で検討
- キー順序固定・アトミック書き込みは queue ファイルにも適用（§4.0・§7.1）

## 3. 動作検証済みの範囲

WSL側・一時同期フォルダ（`/tmp/opencode/phase4-test-sync`）で実施（2026-12-11、実同期フォルダは無汚染・config.json復元済み）:

- **引受→失敗**: 不正な動画ID → `failed`＋error＋`retry_count:1`＋`processed_by` 記録
- **10分ルール**: 他端末の `processing`（15分前のmtime）→ 再引受して処理
- **7日ルール**: `done`（8日前の `processed_at`）→ 削除。3分前の `done` は残存
- **重複スキップ**: ready済み曲の再リクエスト → §6.2 によりDL自体をスキップし `done`
- **予約・破損**: `_` 始まりのファイルは無視・破損JSONはスキップ（エラー停止しない）
- **実DLエンドツーエンド**: queue投入（`requested`）→ 引受 → MusicBrainz照合成功（Rick Astley）→ DL→M4A変換 → tracks/audio/thumbs 3点セット＋queue `done` を確認
- **連続監視**: `--queue-watch 3` 起動中の追加投入を次サイクルで処理・競合コピーを掃除（§10）・Ctrl+C（SIGINT）でgraceful停止
- **Flutter**: `flutter test` 19項目合格・`flutter analyze` 指摘0・AndroidリリースAPKビルド済み（`build/app/outputs/flutter-apk/app-release.apk`）

## 4. 技術的要点（ハマりどころ）

1. **前回セッション（2026-12-05）はメモリ不足で中断した**。Gradle（Androidビルド）は `-Xmx3G`＋Kotlinデーモン `1536m` に制限済み（`player/android/gradle.properties`）。以後のビルドは**APKビルドとflutter testを同時に走らせない**こと
2. **Flutter SDKを `/tmp` に置くと再起動で消える**（前回 `/tmp/opencode/flutter` が消滅し、再検証にSDK再取得が必要になった）。永続利用なら `~/flutter` 等への恒置を推奨。本検証は 3.50.2 stable を再展開して実施
3. **非対話シェルの `&` バックグラウンド起動では SIGINT が無視化される**（POSIX仕様。Ctrl+C相当の停止検証は `timeout -s INT` か対話ターミナルで行うこと。アプリ側の例外処理自体は正常）
4. 引受済みの queue が `helper.py` 側で残っている間（WSL停止時等）は、10分ルールにより他端末（フェーズ5のAndroid）が再引受できる。**処理者の複数起動は排他されるが、同一ヘルパーの二重起動はチェックしていない**（個人運用で1本前提）
5. Windowsデスクトップビルドは**WSL側では不可能**（Visual Studio必須）。Windows連携コード（tray_manager等）はAPI仕様に基づく実装で、Windowsでのコンパイル・実行は未検証。Windows側で `flutter build windows` による確認が残課題
6. Flutterプロジェクトは `hooks.user_defines.cnativeapi.skip_platforms: [linux, android]` により、Linux開発機でも `flutter test` が動くように配慮済み

## 5. フェーズ5（Androidアプリ）への引き継ぎ

- `player/` のAndroid実装（ytdlp_flutterによる単体DL・保存管理・queue処理）がフェーズ5の母体。**Android自身がキュー処理者になれる**かは `process_queue_once` と同等の引受・10分ルールをDart側（`sync/sync_repository.dart` 周辺）に移植する形で実現する
- 残課題: ①Windowsビルドの実機検証（Visual Studio環境） ②`type=playlist` のキュー対応 ③APKを実機にインストールしての動作確認（Syncthing-Forkとの共存含む）
- キュー処理フローは PCヘルパーとAndroidで共通化前提（§7）。Dart実装（`sync/`）とPython実装（`common.py`）のロジック対応は既にテストで担保されている側（stignore再生成・競合解決・track merge）
