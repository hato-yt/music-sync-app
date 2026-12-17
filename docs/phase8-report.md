# フェーズ8 報告書 — 実運用テスト完了・Windows新ビルド・運用条件整備

作成日: 2026-12-17
対象: 再開メモ残タスク（①共有反映・②実機テスト残項目・⑤Syncthing運用条件・③Windowsビルド・④Chrome拡張回帰）+ 実運用で発見した問題の診断・復旧。

環境: 実機 Pixel 6a / Android 16 / adbワイヤレスデバッグ。Windows 11 + Visual Studio Community 2026 + Flutter 3.50.2 stable（Windows SDK）。WSL側は一時作業ディレクトリへFlutter Linux・platform-tools再構築。

---

## 1. ①共有リポジトリ反映 — 完了

- 8コードファイル転記（build.gradle.kts・proguard-rules.pro・MainActivity.kt・download/player/search_service・search/settings_page）
- `docs/phase7-report.md` 新規（個人パス伏字）
- 共有側 `flutter pub get` + `flutter analyze`: **指摘0**。`diff -rq` 残差はローカル環境ファイルのみ

## 2. ②実機テスト残項目（phase6 U1）— 全PASS

| 項目 | 結果 | 証拠 |
|---|---|---|
| U1-a 共有インテント | **PASS** | コールド起動・バックグラウンドwarm・foreground warmの3経路で「曲の追加方法」シート+URL自動表示（uiautomatorダンプ） |
| U1-b バックグラウンド再生 | **PASS** | 画面消灯・ロック・HOME切替中も `AudioTrack state:started`・media session PLAYING維持、バックグラウンド自動次曲進行、音声ユーザー確認 |
| U1-c 実フォルダstate移行 | **PASS** | スマホ自身のstateは新形式移行済み。PC旧形式は「読み替えるのみ・書き換えない」設計通り。保存済み=音源=tracks完全整合・喪失なし |
| U1-d PC⇔スマホ同期伝播 | **PASS**（修正1件） | state/queue/tracks/thumbs双方向を同日の実ログで確認 |

### U1-dで発見した問題: PCの`.stignore`が旧モデル版のまま

- 症状: スマホ端末内DL 2曲（`OHAjc-ayhus`・`a8dgNdJVluc`）の音声がPC（音声マスター保管役）へ未伝播
- 原因: PCの`.stignore`管理ブロックが旧形式（`/audio/**`除外+旧10曲例外）のまま（旧Windowsバイナリの生成物）。spec v0.9 §9.2ではPC側は音声を既定除外しない
- 修正（バックアップ後に実施）: `common.py regenerate_stignore(is_keeper=True)` → Syncthing再スキャン → 両曲synced、PC⇔スマホ音声完全一致を確認

## 3. ⑤Syncthing運用条件 — 両端末整備完了

- PC: Web GUIでシンプルな履歴を設定 → config.xml `type=simple, keep=5` を読み取り確認
- スマホ: Syncthing-Forkでシンプル/保持5を設定
- §10-2の競合コピー削除運用の前提条件が両端末で成立

## 4. v0.8旧バイナリ欠陥の実例（報告「保存取消→同期待ち→再DL不可」）

- 旧Windowsバイナリ（フェーズ5時点のコード=v0.8和集合モデル）で保存解除 → 和集合のため表示は保存済みのままPCローカル音声が削除され「保存済み・同期待ち」の行き止まり。phase5-report R1/R2（自己コピー喪失・孤児失速）の実運用での再現例
- 実痕跡: ヘルパーNM直接DLで追加直後の2曲が旧バイナリの解除テストでPC音声を削除された状態（スマホ未伝播のため音源がどちらにも無い）+ 未処理キュー1件
- **復旧**: NM経由で正規のキュー再投入 → ヘルパー再DL → 両端末へ音声復旧:
  - `LN-MBKDlZP8`: 一度403 Forbiddenで失敗 → **失敗キュー自動再試行（120秒後・track限定・上限3回）で成功**
  - `Mdog2a0F2wg`: 即時成功
  - 残存キューはDL前判定（既存ready+audio存在）でスキップ→done
- 副次回収: **10分ルール**（processing滞留の再引受）が前日から滞留していたスマホ発リクエスト（`ESx_hy1n7HA`）を回収→DL完了。新アプリで同曲を保存（新形式op追記）
- v0.9操作履歴モデル+PC保管役で構造解消済み（phase6 L8実証どおり。新バイナリ導入で再発しない）

## 5. ③Windows実機ビルド・検証 — 完了

### ビルド環境の重要発見: 開発ドライブがexFAT

- `flutter build windows` のプラグインシンボリックリンク作成（pubキャッシュ→プロジェクト）が `ERROR_INVALID_FUNCTION` で失敗
- 原因: **プロジェクト配置ドライブがexFATでシンボリックリンクを保存できない**（FSレベル制限。開発者モード・管理者昇格でも解決しない）
- 回避策（実績済み）: **NTFSドライブへプロジェクトを一時コピーしてビルドし、成果物のみ戻す**:
  1. player一式をNTFS側の一時ディレクトリへコピー（除外: build/.dart_tool/.gradle/.idea/windows-release/ephemeral/*.iml/local.properties）
  2. NTFS側で `flutter build windows --release`（**153秒で成功**。NTFS側では非管理者でもmklink可を事前検証）
  3. `build\windows\x64\runner\Release\` を `windows-release\` へ反映（**旧ビルド（v0.8コード）は廃棄・使用禁止**）
- 旧バイナリ起動中はファイルロックで置換できないため、graceful close→置換→新起動の順で実施

### 検証結果（W1〜W7）

| # | 項目 | 結果 | 補足 |
|---|---|---|---|
| W1 | ライブラリ表示 | **PASS** | ユーザー確認（16曲・16保存済み） |
| W2 | PC自身のstate移行 | **PASS** | PCのstateファイルが旧`saved_tracks`→`operations`（15件 `legacy-N-<id>` 操作・旧キー消滅・updated_at流用）へ初回起動で自動移行。移行後もスマホ側保存表示不变 |
| W3 | .stignore keeper恒久化 | **PASS** | 旧バイナリに巻き戻された管理ブロックを新アプリ起動の `_applyFetchRules` が自動修復（`(?d)*.tmp`のみ）。以後の起動でも毎回再生成 |
| W4 | SMTCメディアキー | **PASS** | ユーザー確認（音量フライアウト・メディアキー） |
| W5 | 2重起動/閉じたら終了 | **PASS** | 自動検証: 2重起動→プロセス数1（既存ウィンドウ前面化）・WM_CLOSE→即終了。トレイ常駐は実装に無い（閉じたら停止+終了+シングルインスタンスガードが仕様） |
| W6 | 保存/解除（保管役） | **PASS** | 保存: 実操作で新形式op追記確認。解除→再保存: ユーザー確認（**解除でもPC音声は保持**=v0.8との決定的差異） |
| W7 | 再起動復元 | **PASS** | ユーザー確認 |

phase7 R2（Windows旧ビルド）は本ビルドで解消。

## 6. ④Chrome拡張・NM・キュー経路回帰 — 完了

### ヘルパー側（WSLから自動検証）

- NMプロトコル: `ping`→`pong(version 0.3.0)`。長さ前置JSON形式・UTF-8で正常応答
- `enqueue`×2 → `queued`（request_id生成はヘルパー設定のdevice_id接頭辞どおり）
- `--queue-once` / `--queue-watch`: 引受・進捗・done/failed更新・7日削除・10分再引受・失敗自動再試行・DL前判定スキップ・`*.sync-conflict-*`掃除、全て仕様どおり
- 実運用キュー全done（残る`requested`は`_example.json`予約ファイルのみ）

### ブラウザ側（ユーザー実施）

- `chrome://extensions` で拡張有効・ID固定を確認
- 実YouTube動画→「PCへ取り込む」→進捗→完了→3ファイル生成・ライブラリ反映: **PASS**
- 重複排除: **動作PASS・表記の注記あり** — 「duplicate」表示は**待機中（requested/processing）キューとの重複時のみ**（`nm_handle_enqueue`）。DL済み曲の再追加はヘルパーのDL前判定による「既にあります」スキップ+ライブラリ重複なし
- 注意事項: NMホスト登録は実運用の`pc-helper`（config.json保有）を指す現状が正しい。**このリポジトリの`helper`にはconfig.jsonが無いためregister-host.batを本リポジトリ側で実行しない**

## 7. データ最終状態（2026-12-17時点）

- 16曲・**全16曲保存済み**（PC ops 16=legacy15+ユーザー保存1、スマホops 6、最新操作の和）
- 音声: PC⇔スマホ**完全一致**（16ファイル・サイズ一致を検証）
- state: PC=operations形式（旧形式消滅）・スマホ=operations形式。`.stignore`: PC=keeper形式・スマホ=Android形式（例外16）
- キュー: 全done（`_example.json`除く）

## 8. 残課題・既知の制限

| # | 項目 | 対応 |
|---|---|---|
| R1 | 通知/ヘッドセットの前曲・次曲がシャッフル折返し処理を通らない | カスタムAudioHandler化（phase7-report R1から継続） |
| R4 | 初回エンジン準備中にバックグラウンドへ回すとOS凍結で長引く可能性 | 継続観察（phase7-report R4から継続） |
| N1 | **開発ドライブがexFATのため、Windows再ビルドは毎回NTFSドライブへのステージング手順が必要** | 恒久対策としてプロジェクト配置のNTFSドライブへの移動を検討 |
| N2 | PCの「保存済み・同期待ち」行は音源紛失時の再取得導線がキュー再投入しかない | 新モデルはkeeperが音声を失わない限り非発生。改善が必要なら「同期待ち行からキュー再投入へ誘導」UIを検討 |
| N3 | Syncthingが日本語インタフェース名を含むアドレスのパースでWRNを出す | 接続はLAN TCPで成立しており実害なし |
| N4 | 一曲のみアプリ初回描画時に「取得待ち（同期中）」→再読込で正常化した事例 | FUSE可視性の一過性と推定。継続観察 |

## 9. 成果物

- `player/windows-release/` — 新Windowsビルド（v0.9モデル・phase7修正込み。旧ビルド廃棄）
- PC `.stignore` 修正前バックアップ（ローカル保管）
- 共有リポジトリ: phase7修正反映 + 本報告書
- 個人側: 再開メモ（次回のNTFSステージング再ビルド手順を含む）
