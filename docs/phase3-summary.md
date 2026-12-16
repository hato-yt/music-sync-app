# フェーズ3 開発まとめ（Chrome拡張・Native Messaging）

作成日: 2026-11-30
対象: 音楽同期アプリ（仮称 **AppName**）フェーズ3「Chrome拡張機能からヘルパーを呼べるようにする」。正本は `spec.md`（v0.6）。

## 1. フェーズ3で確定したもの

| 事項 | 内容 | 参照 |
|---|---|---|
| ヘルパーのホストモード | `helper.py --native-messaging`。4バイト長ヘッダ＋JSONの標準入出力フレーミング。`--check`（依存診断）も追加。CLI（URL引数）モードはフェーズ2から無変更 | `../helper/helper.py` |
| NMプロトコル | 拡張→`{type:"download"|"enqueue"|"ping", url}`。ヘルパー→`{type:"progress",stage,percent,message}`（フェーズ2のJSON Linesと同内容）を逐次、最後に `{type:"done",video_id}` / `{type:"error",message}`。enqueueは `{type:"queued"|"duplicate",request_id}` | `../extension/README.md` |
| 拡張機能 | Manifest V3・popup方式。watchページ（youtube.com/watch・youtu.be・shorts）でのみボタン有効。進捗バー＋二重クリック防止＋接続エラーの理由別表示 | `../extension/` |
| 拡張IDの固定 | manifest.json に `key` を埋め込み、IDを `oomkgdchflllpggkadhkimjfgcpmnfpl` に固定（開発者モードでパスが変わってもID不変。秘密鍵は `dev-extension-key.pem`） | README §2 |
| 登録物 | `native-messaging/` に manifest-template.json・run-helper.bat・register-host.bat・unregister-host.bat。HKCU配下のみで管理者権限不要。フェーズ7の配布物としても使用 | README §1 |
| 起動経路 | Chrome → run-helper.bat → `wsl.exe --cd <Windowsパス>` → WSL側venv Python → helper.py。venvパスは `helper-python.txt` で調整 | README §3 |
| フォールバック（キュー） | **ヘルパーの軽量モードで queue 書き込みのみ**（プロンプト例示の方式を採用）。拡張の「キューに追加のみ」ボタン→`queue/<request_id>.json` | spec §4.4・§5.3 |

## 2. 決定事項（2026-11-30、ユーザー承認）

- **キュー監視（queue の引受→処理→done/failed更新→7日後削除）はフェーズ3のスコープ外とし、フェーズ4前半で実装する**。専用フェーズへの切り出しはフェーズ4計画時に再検討
- 直接DL経路（`{type:"download"}`）はフェーズ2のCLI処理と同一手順のため **queue ファイルを作らない**（フェーズ3プロンプトの定義どおり）。§4.4 の投入→引受→完了フローを完結させるのはキュー監視実装時。その際「直接DL経路も queue 経由に統一するか」を合わせて検討する

## 3. 動作検証済みの範囲

WSL側から実施し、Chrome上の操作もユーザー確認済み（2026-11-30、全工程完了）:

- CLI回帰: 実フォルダで既存曲→重複スキップ・JSON Lines出力・exit 0
- NMプロトコル（WSL直）: ping/enqueue/download/重複/不正type/不正URL すべて
- **Windows全経路**（cmd.exe→run-helper.bat→wsl.exe→venv）: 未知の曲をDLし、`tracks/<id>.json`（MusicBrainz照合成功例を含む）・`audio/<id>.m4a`・`thumbs/<id>.jpg` の3ファイル＋queue JSONが仕様形式で生成されることを確認
- register-host.bat を実行し、レジストリ登録まで完了済み（解除は unregister-host.bat）

テストは config.json を一時フォルダに差し替えて実施（実同期フォルダは無汚染・復元済み）。

## 4. 技術的要点（ハマりどころ）

1. **`chcp 65001`×UTF-8バッチは危険**: cmd.exeがバッチファイルを途中から誤って再読み込みし、行が途中で切れてコマンドとして実行される（実測）。→ batは**CP932＋CRLFで保存し chcp を使わない**。配布物は日本語Windows前提
2. **`wsl.exe --cd <Windowsパス>`は日本語パスも正しく変換する**。bat内に日本語パスを直書きせず `%~dp0` から実行時に算出すれば、bat本体をASCII-onlyにできる（run-helper.bat が該当）
3. **NMマニフェストの `path` はJSON内でバックスロッシュをエスケープ**する必要あり（register-host.bat内のPowerShellで `\\` 置換を実施）
4. **開発者モードの拡張IDは通常「パス由来」で変わる**が、manifestの `key` で固定できる。keyを失う・消すとIDが変わる→allowed_origins不一致→「forbidden」
5. ポップアップを閉じるとポート切断で**DL処理は中断**される。ポップアップ開き直しての別曲投入はヘルパーが並列起動される（1本ずつ推奨、最終防護はspec §6.2のDL前判定）
6. ffmpegバンドル（ELF）がWindowsネイティブPython環境で誤採択されないよう、`find_ffmpeg` にMZ/ELFヘッダ判定を追加した
7. ホストモード中は `sys.stdout` を `sys.stderr` へ退避し、NMチャンネルを汚染から保護している

## 5. フェーズ4への引き継ぎ

- **キュー監視モード**（決定済み・フェーズ4前半）: spec §4.4-2〜4 の引受（processing＋processed_by＋10分ルール）→DL処理（§7.2）→done/failed更新→7日後削除。Androidアプリ（フェーズ5）もキュー処理者になれるため、処理フローは共通化前提で設計する
- 検討: 直接DL経路を queue 経由に統一するか
- 動作確認（完了）: 拡張を開発者モードで読み込み、実際のYouTube動画ページで「PCへ取り込む」→進捗表示→完了→同期フォルダに3ファイルが揃う一連をユーザー確認済み（2026-11-30）
