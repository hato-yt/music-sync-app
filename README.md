# Music Sync App（仮名）

YouTubeで見つけた曲を個人利用の範囲でダウンロードし、Syncthingで自分のPCとAndroid端末の間だけに同期して再生するアプリです。

## 構成

- `player/`：Flutter製プレイヤー（Windows・Android共通コード）
- `helper/`：Python製PCヘルパー（yt-dlp、ffmpeg、MusicBrainz照合、キュー監視、Native Messagingホスト）
- `extension/`：Chrome拡張機能（Manifest V3・ID固定済み）
- `sync-folder-starter/`：Syncthing同期フォルダの雛形（`_` 始まりは例示・アプリは無視）
- `docs/spec.md`：仕様書（v0.9 Syncthing版）。**実装判断はこの文書を正とする**
- `docs/phase*-prompt.md`：各フェーズの実装指示
- `docs/phase*-summary.md` / `docs/phase*-report.md`：実装まとめ・実測記録（フェーズ6＝新保存モデル移行の実測は `docs/phase6-report.md`）
- `docs/syncthing-setup.md`：Syncthing導入手順
- `docs/state-model-audit-2026-12-07.md`：保存状態モデルの監査（v0.9移行の根拠）

## 開発方針

- 同期基盤はSyncthing。音源は他社サーバーやGitHubへ置かない
- 音声形式はm4a（AAC）。PCヘルパーはAAC 192kbpsへ再エンコード、Android単体DLはbestaudioをリマックス（「160kbps固定」は2026-12-16に撤回）
- 保存状態は保存・取消の操作履歴（`operations`）で共有する。**PCを音声マスターの保管役**とし、保存取消でもPC側の音声は削除しない（spec §8）
- 自動取得はアプリ起動中の同期セッションで受け取った保存操作だけに限定し、オフライン中・未起動時の増分は手動取得待ちにする（spec §8.3）
- 共有・配布機能は実装しない（`added_by` の表示は「誰が追加したか」の記録であり、共有機能ではない）

## セットアップ（共同開発者向け）

1. `docs/syncthing-setup.md` に従い、PCとAndroidでSyncthingをペアリングし、`sync-folder-starter/` の中身を共有フォルダにする（**PC側では `.stignore` から `/audio/**` の1行を削除して使う**。PCは保管役のため音声を既定除外しない）
2. `helper/`: `config.example.json` を `config.json` にコピーして自分の環境の値を書き込む。依存は `pip install -r helper/requirements.txt`（yt-dlp・requests）。ffmpegは `helper/bin/ffmpeg` に置くかPATHに通す（リポジトリには同梱しない）。初回は `python helper.py --check` で診断
3. `extension/`: Chromeの開発者モードで読み込む。拡張機能IDは `manifest.json` の `key` で `oomkgdchflllpggkadhkimjfgcpmnfpl` に固定。Native Messaging の登録は `helper/native-messaging/register-host.bat`（手順は `extension/README.md`）
4. `player/`: `flutter pub get` → `flutter run`（Windows）/ `flutter build apk --release --split-per-abi`（Android・Pixel 6aは `arm64-v8a` 版）

## ロードマップ

| フェーズ | 範囲 | 状態 |
|---|---|---|
| 1 | 同期フォルダ雛形・JSON形式確定 | 完了 |
| 2 | PCヘルパー最小実装 | 完了 |
| 3 | Chrome拡張（Native Messaging） | 完了 |
| 4 | クロスプラットフォームプレイヤー（Flutter・単体DL含む） | 完了（Windows実機ビルドは未検証） |
| 5 | （廃番: Phase 4へ統合） | — |
| 6 | 実地テスト・例外処理 | WSL ST2で新モデル検証済み（`docs/phase6-report.md`）。実機（Android/Windows）検証が残課題 |
| 7 | 個人用ビルドの整備（実機検証・ABI分割APK・Windows exe・セットアップ手順書） | 未実施 |

## ビルド成果物の扱い

- ビルド成果物はGitへコミットしない。APK・AAB・EXE等は `.gitignore` で除外
- 音源・同期フォルダの中身・SyncthingデバイスID・認証情報・個人設定はリポジトリに含めない。友人は自分の端末同士でSyncthingをペアリングし、`config.json` を自分の環境で作成するだけで使える

## リポジトリへ入れないもの

- ダウンロードした音声ファイル
- 同期フォルダの実データ
- SyncthingのデバイスID、`config.json`（例示の `config.example.json` のみ置く）
- パスワード、トークン、APIキー、拡張機能の署名鍵（`dev-extension-key.pem`）
- ffmpeg等の巨大バイナリ（導入手順で各自調達）
- ビルド生成物（`build/`、`.dart_tool/`、`windows-release/`、`*.apk` 等）
