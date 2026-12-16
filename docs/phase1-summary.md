# フェーズ1 開発まとめ（v0.3 Syncthing版）

作成日: 2026-11-30
対象: 音楽同期アプリ（仮称 **AppName**）。フェーズ2以降の開発をスムーズにするための引き継ぎドキュメント。

## 1. フェーズ1で確定したもの

フェーズ1は「同期フォルダの雛形と tracks / playlists / state / queue のJSON形式確定」のみ（アプリ実装なし）。正本は `spec.md`（v0.3）。本書は要約と開発上の要点のみを記し、詳細は spec.md の該当節を参照すること。

### 1.1 確定事項とspec.mdの参照先

| 事項 | 確定内容（要約） | 参照 |
|---|---|---|
| 同期フォルダ構成 | `music-sync/` に tracks / playlists / state / queue / audio の5領域。`_` 始まりは予約（例示用、アプリ無視） | §3 |
| tracks/<video_id>.json | 曲メタデータ。必須: video_id / title / artist(null可) / duration_sec / source_url / audio_file / added_by / added_at / status。status遷移は queued→downloading→ready / failed→queued のみ | §4.1 |
| playlists/<playlist_id>.json | track_ids は曲順・重複禁止・未DL曲の先行登録は許容。updated_at は競合解決の基準 | §4.2 |
| state/<device_id>.json | 端末ごとの保存セット。**自デバイス分のみ書き込む（1ファイル1書き手）**。全体の保存セット＝全端末の和集合 | §4.3 |
| queue/<request_id>.json | DLリクエスト。投入時の重複確認、引受（processing）＋**10分ルール**、done/failed は7日後に削除可 | §4.4 |
| added_by 等の識別子 | 各端末のローカル設定に定義した**デバイス表示名**（Syncthingのデバイス名と同一運用を推奨）。コード埋込禁止 | §5.1 |
| device_id | **SyncthingデバイスIDをそのままstateのファイル名に使用**（一意性はSyncthing保証） | §5.2 |
| request_id | `<デバイスID先頭7桁>-<UNIXミリ秒>-<乱数hex4>`。同名衝突時は乱数引き直し。ローカル生成プレイリストIDも同規則 | §5.3/5.4 |
| 音源命名 | `audio/<video_id>.m4a` 固定。重複DLはDL前判定でスキップ。再処理時は**null/未設定フィールドのみ補填**、added_by/added_at は初回固定 | §6 |
| 書き込み手順 | **アトミック書き込み（.tmp→リネーム）**。PCヘルパーもAndroidアプリも完全同一の手順 | §7 |
| 保存と伝播 | 保存はタップ手動のみ／伝播DLは接続時のみ自動／オフライン中の増分は手動。**保存解除時は和集合チェックしてから削除**（Syncthingの削除伝播対策） | §8 |
| .stignore 管理 | `// BEGIN/END AppName MANAGED` ブロックを state から**全再生成**。例外行→`(?d)*.tmp`→`/audio/**` の順 | §9 |
| 競合取り込み | `*.sync-conflict-*` を検出したら**JSON内 updated_at の新しい方を正**とし負け側を削除 | §10 |
| 設定の外部化 | sync_folder / device_id / device_name は同期フォルダ外の config.json。配布物に自分の設定値・音源を含めない | §11 |

### 1.2 設計上の意図（後で迷ったら再読）

- **state を1ファイル1書き手にした理由**: 競合を構造的に消すため。全端末が他端末のstateを参照できる（和集合の算出）のに、書き込むのは自分の分だけ
- **音源ファイル名を video_id 固定にした理由**: OS間の禁止文字・全角問題・リネーム競合を排除し、tracks JSON との1:1対応を保証
- **.stignore の管理ブロックを「全再生成」にした理由**: 差分編集だとタイミングで結果が変わるが、state からの全再生成ならどの端末・どのタイミングでも同じ結果に収束する
- **メタデータ「最初に取得した情報を正」にした理由**: MusicBrainz照合結果が処理ごとに変わると端末間で無限に上書きし合うため。冪等性を優先
- **シンプルな履歴（バージョン管理）を推奨する理由**: 競合取り込みで負けた側・誤削除が `.stVersions/` に退避され、最後の安全網になるため

## 2. 成果物一覧

```
music-sync-app\
├── spec.md                      仕様書 v0.3（正本）
├── docs\
│   ├── syncthing-setup.md       Syncthing導入手順書
│   └── phase1-summary.md        本書
└── sync-folder-starter\         共有フォルダの雛形（実運用フォルダとは別に保持）
    ├── README.md
    ├── .stignore.example
    ├── audio\README.md
    └── tracks / playlists / state / queue\_example.json
```

**パス注意**: 開発環境によっては opencode 関連のディレクトリ名と紛らわしい配置パスになり得るため、パス指定時は注意。

## 3. 現在の環境状態（2026-11-30時点）

| 項目 | 状態 |
|---|---|
| PC Syncthing | 導入済み（Syncthing Windows Setup、スケジュールタスク「Start Syncthing at logon」で自動起動、GUI: `127.0.0.1:8384`） |
| 共有フォルダ | （実運用のパス・フォルダIDは省略。送受信） |
| PC側 .stignore | **作成済み**（.stignore.example からコピー。初期内容: 管理ブロックのみ） |
| Android Syncthing-Fork | 導入済み（デバイス名: Android-Phone）、フォルダ同期は**100%完了・全7ファイル受信済み** |
| Android側 .stignore | **未作成**（Web GUI→フォルダ編集→無視パターンに管理ブロックを貼り付ければ完成） |
| シンプルな履歴 | **有効化未確認**（両端末とも。設定推奨: 保持5） |
| ペアリング | 完了（LAN内で接続確認済み） |

## 4. 開発中に判明した技術的要点（ハマりどころ）

実装時に沼りやすいポイント。spec.md に書かれていない運用知見も含む。

1. **`.stignore` のコメントは `//` のみ**。`#` はコメントにならずパターン扱い（`#include` が予約語のため）
2. **.stignore は先頭から評価・最初にマッチしたもの有効**（Syncthing仕様）。よって例外行 `!/audio/xxx.m4a` を先に、包括除外 `/audio/**` を最後に置く。順序を間違えると全部除外される
3. `.stignore` / `.stfolder` / `.stVersions/` は**同期されない端末ローカル**。設定は端末ごとに必要
4. 競合ファイルの命名は `<ファイル名>.sync-conflict-YYYYMMDD-HHMMSS-<デバイスID7桁>.<拡張子>`。**通常ファイルとして全端末へ伝播する**ため、どの端末が掃除しても同じ結果になる（§10の根拠）
5. **Syncthingの削除は伝播する**。audioファイルのローカル削除は他端末の保存済み音源を消しうる → 保存解除は必ず和集合チェックを先に行う（§8.4）
6. 純正のAndroidファイルアプリ（Files by Google等）は**ドットファイルを非表示**かつドット名ファイルの作成もできない。スマホ側のファイル確認は Syncthing-Fork の Web GUI（ローカル状態の項目数）で代替
7. **Syncthing REST API が開発に使える**: `GET /rest/db/completion?device=<ID>&folder=<ID>` で対向端末の同期完了率、`/rest/system/connections` で接続状態を取得可能。APIキーは `%LOCALAPPDATA%\Syncthing\config.xml` の `<apikey>`。PCヘルパー実装時の「他端末の接続・同期診断」に活用予定
8. WSL側から直接 `127.0.0.1:8384` は叩けない（WSL2の別ネットワーク）。`powershell.exe` 経由なら到達可（本開発での診断方法）。WSL側に adb は未導入
9. Syncthing Windows Setup の winget ID: `BillStewart.SyncthingWindowsSetup`。Syncthing-Fork は F-Droid のみ（パッケージ `com.github.catfriend1.syncthingfork`、公式 Syncthing-Android は配信終了）

## 5. フェーズ2への引き継ぎ

### 5.1 実装対象と従うべき章

| コンポーネント | 主な責務 | 特に従う章 |
|---|---|---|
| 共通ライブラリ（まず最初に作る） | JSONバリデーション・アトミック書き込み・ID生成・.stignoreブロック再生成・和集合算出・競合取り込み | §4 / §7 / §9 / §10 |
| PCヘルパー | キュー監視→引受→yt-dlp DL・M4A変換→MusicBrainz照合→tracks/audio書き込み | §6 / §7.2 |
| Chrome拡張 | YouTube視聴中に queue へリクエスト投入（重複確認込み） | §4.4 / §5.3 |
| プレイヤー | ライブラリ表示・再生・保存タップ→state/.stignore更新 | §8.2 / §8.3 |
| Androidアプリ | 単体DL完結（内蔵yt-dlp）・プレイヤー・保存管理 | §7.3 / §8 |

**共通ライブラリを先に作る理由**: 書き込み元がPCヘルパーでもAndroidアプリでも形式・競合の扱いを同一にするのが本仕様の柱（§7）。先に共通ロジックを固めれば両アプリでバグの重複実装を防げる。言語はフェーズ2開始時に決定（AndroidとPCで共有できる構成を検討）。

### 5.2 実装前に確認すること

- アプリ名が決まっていれば **AppName の一括置換**（spec.md / 雛形README / .stignore.example の `// BEGIN AppName MANAGED` マーカーを含む全ファイル）
- 認証情報（yt-dlp用cookie等）は同期フォルダ外・コード直書き禁止（§11）
- config.json は同期フォルダ外に置き、配布物に含めない（§11）

### 5.3 残作業チェックリスト（設定側）

- [ ] Android側 `.stignore` 作成（Web GUI の無視パターンに管理ブロックを貼り付け）
- [ ] 両端末でシンプルな履歴を有効化（保持5）
- [ ] 動作確認: PCで `.stignore.example` を改変→スマホに伝播しないこと（同期対象外の確認）

## 6. 関連ドキュメント

- 仕様書（正本）: `spec.md`
- Syncthing導入手順: `syncthing-setup.md`
- v0.2以前（GitHub連携版）は廃止。`phase1-prompt.md` / `sync-repo-starter/` は使用しない
