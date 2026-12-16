# フェーズ6 実地テスト報告書 — 操作履歴モデル（spec v0.9）

作成日: 2026-12-16（第1弾: 移行検証）／ 2026-12-16 第2弾（フェーズ6本実施）
対象: 保存状態モデル改訂に伴う実装移行と、WSL内で実施可能な全範囲の実地テスト。
正本は `spec.md`（v0.9）。実機（Android/Windows）が必要な項目のみ残課題。

---

## 1. 移行内容（第1弾・変更なし）

| 項目 | 変更前 (v0.8) | 変更後 (v0.9) |
|---|---|---|
| state形式 | `saved_tracks` ID配列（和集合） | `operations`（op_id/track_id/saved/updated_at、全端末の最新操作=共有保存状態） |
| 保存解除時の音声 | 和集合チェック→ローカル削除 | **PCは保管役として削除しない**。Androidは例外除去→猶予(既定90秒)→ローカル削除 |
| .stignore | 全端末: 例外→tmp→`/audio/**` | **PC: `(?d)*.tmp`のみ**／Android: 例外→tmp→`/audio/**` |
| 自動取得 | 各端末の自己保存分のみ | アプリ起動中セッションで基準確定後に受けた保存操作のみ。他は手動取得待ち |
| 端末内取得状態 | なし | 同期フォルダ外の `fetch_state.json`（fetch_targets / manual_pending / pending_deletes） |
| ビットレート | 記載なし（実装はPC 192k/Androidリマックス） | 正式仕様化。「160kbps固定」は撤回 |
| Web UIプレイヤー | `pc-helper/player.py` | **削除**（Flutter版へ完全置換） |

## 2. ST2実測（実Syncthing 2ノード・v2.2.0・第2弾でL8追加）

環境: `/tmp/opencode/phase6/{sync-a(PC役・保管),sync-b(Android役)}`。ディスカバリ・リレー無効、
シンプルな履歴 keep 5。構築スクリプト: `/tmp/opencode/st/setup_nodes.py`。
実行: `flutter test test/live_sync_test.dart --dart-define=LIVE_SYNC=true`

| # | テスト | 結果 |
|---|---|---|
| L1 | Bでの保存タップ（操作追記+例外追加）→Aの音源がBへ自動取得。Aから見た共有保存状態も保存済み | **PASS** |
| L2 | Bから投入したqueueリクエストがAへ伝播 | **PASS** |
| L3 | Bで作成したプレイリストがAへ伝播 | **PASS** |
| L4 | **監査ケース2**: アプリ未起動時にAで保存→Bにstateは届くが例外なしのため音声は届かない（手動取得待ち相当）→例外追加で取得 | **PASS**（保存操作伝播後8秒経過しても音声不達、例外追加で到達） |
| L5 | **監査ケース3**: Bからの取消がAの共有保存状態を未保存へ。**A（保管役）の音声は残る** | **PASS** |
| L6 | **監査ケース4**: アプリ未起動時に新曲（tracks+audio）をAへ追加→Bにはtracksのみ届き音声は先に届かない | **PASS** |
| L7 | **監査ケース5**: Bで例外除去→猶予(10秒)→ローカル削除。**Aの保管コピーへ削除が伝播しない** | **PASS** |
| L8 | **監査ケース5続き**: 取消→ローカル削除→**再保存でPC保管コピーから再取得できる** | **PASS**（旧和集合モデルの「孤児失速」—誰も追跡しない音声が再保存で永久に届かない問題—が保管役モデルで構造的に解消されたことを実証） |

監査ケース1（接続中スマホへの自動取得）は L1 が対応。

## 3. インプロセステスト（第2弾で追加・AppState取得ルール）

第1弾ではテスト環境の制約（dart:io Platform の差し替え不可、just_audio の
platform channel）により検証できなかった **§8.3/§8.4 のアプリ層ロジック** を、
以下のリファクタのうえ直接検証した:

- `PlayerService.player` を遅延生成化（init しないテストでは AudioPlayer が生成されない）
- `AppState` に `isKeeper` / `fetchState` の注入ポイントを追加

新規 `test/fetch_rules_test.dart`（3件、全合格）:

| テスト | 検証内容 | 結果 |
|---|---|---|
| 基準確定 | 基準前に見えていた保存済み曲→**手動取得待ち**（.stignoreに入らない）。基準後に届いた保存操作→**自動取得**（例外へ追加）。手動取得待ちタップ→stateに追記せず取得のみ行う | **PASS** |
| 保存取消（Android） | 取消操作が共有保存状態へ伝播→例外除去→**猶予中は音声が残る**→猶予経過後の再読込でローカル削除 | **PASS** |
| 保存取消（PC保管役） | 取消でも音声を保持。PCの管理ブロックには `/audio/**` を置かない | **PASS** |

**テスト全体: 単体49件全合格・`flutter analyze` 指摘0**（第1弾46件から+3）。

## 4. 実運用フォルダの旧形式state移行確認（実データ・安全コピー方式）

実運用同期フォルダ（パスは省略）の `state/` を読み取り、**コピーに対して**
本番と同じ移行経路（`SyncRepository.readOwnState` の旧形式検出→operations書換）を通した:

- 対象: 実端末分 1ファイル（旧形式 `saved_tracks` 7曲）。`_example.json`（旧形式のまま残存）は予約ファイルのため対象外・無影響
- 結果: **全7曲が `legacy-N-<video_id>` の `saved: true` 操作へ読み替え**、
  キー順序は spec §4.3 どおり、`device_name` は保存値を維持、旧 `saved_tracks` キーは書換後に残らない
- 移行後の `sharedSavedState` は7曲すべて保存済みとして算出される
- **実フォルダ本体は無変更**（検証はすべてコピー上で実施）

つまり実機の初回起動でアプリが自動移行するが、その結果は上記のとおり破壊なく完了する見込み。
実フォルダでの初回起動確認は実機テスト（U1）に含める。

## 5. PCヘルパー回帰確認

- `helper.py --check`: **OK**（yt-dlp 2026.11.23・リリースから約23日、同期フォルダ・ffmpeg・config 全て正常）
- helper.py が利用する `common.py` の共通関数（アトミック書き込み・request_id生成・競合掃除等）は
  本移行で全て署名不変。state関連の変更（normalize_operations / shared_saved_state / append_operation /
  regenerate_stignore の is_keeper引数）は helper.py から非参照のため影響なし

## 6. 個人用ビルド（旧フェーズ7）の進捗

### ABI分割APKビルド: **完了**

`flutter build apk --release --split-per-abi`（JDK17 / Android SDK platform 37.1 /
build-tools 36.0.0 / Gradle 9.5 / AGP 9.3.1・メモリ制限は既存の `-Xmx3G` 設定を使用）:

| APK | 容量 | 用途 |
|---|---|---|
| `app-arm64-v8a-release.apk` | **63.8MB** | **Pixel 6a 向け** |
| `app-armeabi-v7a-release.apk` | 56.7MB | 旧32bit端末向け |
| `app-x86_64-release.apk` | 67.0MB | エミュレータ向け |

- 従来の単一fat APK 176.3MB → **Pixel 6a 分は 63.8MB へ縮小**（新モデル移行反映済みコード）
- 保管: ローカルの `apk-output/`（リポジトリには入れない。SHA256SUMS.txt 同梱）
- ビルドログに `libpython.zip.so` / `libffmpeg.zip.so` に対する llvm-strip の警告が出るが、
  ytdlp_flutter のzip形式SOに対する非致命的なもので**ビルドは成功**（実機での動作確認はU1で行う）

## 7. 未検証項目（実機・ユーザー操作が必要）

| # | 項目 | 必要条件 |
|---|---|---|
| U1 | Android実機（APK起動・バックグラウンド再生・共有インテント・ytdlp_flutter単体DL・**初回起動時の実フォルダstate移行**） | ビルド成果物の `app-arm64-v8a-release.apk` を実機へインストール（adb は platform-tools に同梱（Android SDK の `platform-tools/adb`）。手順は `phase4-realdevice-verify.md`） |
| U2 | Windows実機ビルド・SMTCメディアキー・トレイ常駐 | Windows側 Visual Studio + `flutter build windows`（WSLからは不可） |
| U3 | Chrome拡張の実ブラウザ回帰 | Windows側Chrome（実装変更なしだが回帰確認推奨） |

## 8. 動作特性の注記（spec注記の裏付け）

- **除外中のファイル削除は伝播しない**（=保管コピー保護）。逆に**除外中の端末のローカルコピーは削除イベントを受け取れない**ため、テスト環境の掃除は対象端末側で直接行う必要があった
- **除外反映の猶予は有効**: L7/L8で例外除去→10秒待ち→削除の順で非伝播を確認。アプリ実装は `pending_deletes` に予約時刻を記録し、既定90秒の猶予後に `sharedSaved != true` を再確認してから削除する（二重確認）
- **音声だけが先に流れない構造**（L6）: 例外を入れない限り `audio/**` は届かない

## 9. 判断記録（2026-12-16・ユーザー確定分）

- 状態モデル: **新モデル（操作履歴+PC保管役）へ移行** — 12-11のS3「現状維持」を撤回
- JSON形式: **現行v0.8スキーマを正本**とし、共有リポジトリ側docsをv0.9準拠へ書き直し
- ビットレート: **現行維持**（PC 192k/Androidリマックス）。スターターspecの160kbps規定は撤回
- Web UIプレイヤー（player.py）: **完全削除**
- 共同開発と配布の方針: 利用者向けビルド済み成果物の配布は廃止。フェーズ7は**個人用ビルドの整備**へ改名
- テスト容易化のため `PlayerService.player` の遅延生成化と `AppState` への
  `isKeeper`/`fetchState` 注入ポイントを追加（実挙動は不変）
