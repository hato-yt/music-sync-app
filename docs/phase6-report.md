# フェーズ6 移行検証報告書 — 操作履歴モデル（spec v0.9）

作成日: 2026-12-16
対象: 保存状態モデルの改訂（`state-model-audit-2026-12-07.md` の推奨案採用）に伴う
実装移行と、WSL内実Syncthing 2ノード（ST2）による実測。正本は `spec.md`（v0.9）。

---

## 1. 移行内容（2026-12-16実施）

| 項目 | 変更前 (v0.8) | 変更後 (v0.9) |
|---|---|---|
| state形式 | `saved_tracks` ID配列（和集合） | `operations`（op_id/track_id/saved/updated_at、全端末の最新操作=共有保存状態） |
| 保存解除時の音声 | 和集合チェック→ローカル削除 | **PCは保管役として削除しない**。Androidは例外除去→猶予(既定90秒)→ローカル削除 |
| .stignore | 全端末: 例外→tmp→`/audio/**` | **PC: `(?d)*.tmp`のみ**（音声既定除外なし）／Android: 例外→tmp→`/audio/**` |
| 自動取得 | 各端末の自己保存分のみ | アプリ起動中セッションで基準確定後に受けた保存操作のみ。他は手動取得待ち |
| 端末内取得状態 | なし（stateから機械的導出） | 同期フォルダ外の `fetch_state.json`（fetch_targets / manual_pending / pending_deletes） |
| ビットレート | 記載なし（実装はPC 192k/Androidリマックス） | 正式仕様化。「160kbps固定」は撤回（§6.1・履歴に記録） |
| Web UIプレイヤー | `pc-helper/player.py` | **削除**（Flutter版へ完全置換、ユーザー判断） |

実装ファイル:
- Dart: `models/save_op.dart`（新規）, `models/device_state.dart`（operations化+旧形式読替）,
  `services/fetch_state.dart`（新規・端末内取得状態）, `sync/sync_repository.dart`
  （sharedSavedState・setSavedの操作追記化・stignoreのisKeeper分離）, `sync/stignore.dart`
  （PC/Android分離）, `state/app_state.dart`（基準確定・自動取得・手動取得待ち・削除猶予）,
  `ui/library_page.dart`（共有保存状態表示・手動取得待ち導線）
- Python: `pc-helper/common.py`（normalize_operations・shared_saved_state・append_operation・
  regenerate_stignore(is_keeper)・旧形式読替。`helper.py` は state 非参照のため変更なし）

## 2. ST2実測（実Syncthing 2ノード・v2.2.0）

環境: `/tmp/opencode/phase6/{sync-a(PC役・保管),sync-b(Android役)}`。ディスカバリ・リレー無効、
`tcp://127.0.0.1:22001/22002`、GUI 8385/8386、フォルダID `phase6test`、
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

監査ケース1（接続中スマホへの自動取得）は L1 が対応（A保管役の音声がBの例外追加で到達）。
旧モデル監査の「stale和集合による誤削除」「孤児の再保存失速」は構造的に解消（Dart単体テスト
`state_model_test.dart` でも検証）。単体テスト: **46件全合格**・`flutter analyze` 指摘0。

## 3. 実測で確認した動作特性（spec注記の裏付け）

- **除外中のファイル削除は伝播しない**: L7で、Bが `.stignore` から例外を外した後のローカル削除は
  Aへ伝播しない（=保管コピー保護）。逆に言えば、**除外中の端末のローカルコピーは削除イベントを
  受け取れない**ため、テスト環境の掃除は対象端末で直接行う必要があった（L1クリーンアップの修正点）
- **除外反映の猶予は有効**: L7では例外除去→10秒待ち→削除の順で非伝播を確認。アプリ実装は
  `pending_deletes` に予約時刻を記録し、既定90秒の猶予後に `sharedSaved != true` を再確認して
  削除する（二重確認）。猶予中に再保存された場合は削除を中止する
- **音声だけが先に流れない構造**: L6で、Bは曲メタデータ（tracks JSON）のみを受信し、
  `audio/**` 除外により音声は届かなかった

## 4. 未検証項目（実機・Windows環境が必要）

| # | 項目 | 理由 | 必要条件 |
|---|---|---|---|
| U1 | Android実機（APK起動・バックグラウンド再生・共有インテント・ytdlp_flutter単体DL） | WSL側にadb・実機なし | `phase4-realdevice-verify.md` のワイヤレスデバッグ手順 |
| U2 | Windows実機ビルド・SMTCメディアキー・トレイ | Visual Studioツールチェーン必須 | Windows側 `flutter build windows` |
| U3 | 実運用フォルダ（実運用パスは省略）の旧形式state移行 | 実データ破壊を避けるためコード側移行処理のみ実装（readOwnState時にoperations形式へ書き直し）。**初回起動時にアプリが自動移行するが、実データでの確認は未実施** | 実機での初回起動＋stateファイルのバックアップ確認 |
| U4 | Chrome拡張の実ブラウザ操作 | 変更なし（v0.6〜v0.8実績あり）だが回帰確認推奨 | Windows側Chrome |

## 5. 個人用ビルド（旧フェーズ7）への残課題

1. **APKのABI分割ビルド**（`--split-per-abi`・Pixel 6aは`arm64-v8a`）: 現行は単一fat APK。移行反映後の再ビルドで分割に切り替える
2. U1/U2 の実機検証（上記）
3. `pc-helper/config.json` → `config.example.json` 化（Phase D組立時に対応）
4. yt-dlp更新導線は PC `--check`（経過日数表示）のみ。Android側は再ビルド前提のREADME記載（S5判断どおり）

## 6. 判断記録（2026-12-16・ユーザー確定分）

- 状態モデル: **新モデル（操作履歴+PC保管役）へ移行** — 12-11のS3「現状維持」を撤回
- JSON形式: **現行v0.8スキーマを正本**とし、共有リポジトリ側docsをv0.9準拠へ書き直し
- ビットレート: **現行維持**（PC 192k/Androidリマックス）。スターターspecの160kbps規定は撤回
- Web UIプレイヤー（player.py）: **完全削除**
- 実行順序: ギャップ実装を先行 → 共有リポジトリ組立はフェーズDで実施
