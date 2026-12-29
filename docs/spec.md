# 音楽同期アプリ 仕様書 v0.9（Syncthing版）

アプリ名は未決定のため、本書およびコード・ドキュメント中の名称はすべて仮称 **AppName** とする（後から一括置換可能）。

## 1. 概要・前提

- YouTube音源をPC・スマホ間で共有し、オフラインで再生できる個人用システム
- 同期基盤は **Syncthing**（専用サーバー・クラウド不使用）
- **個人利用限定**。ストア公開・一般配布はしない
- 音源の保管は Syncthing の同期フォルダのみ。他者への送信・公開リンク発行等の共有機能は実装しない
- 同期フォルダのパス・デバイス名・デバイスID等の設定値はコードに埋め込まず、**環境ごとの設定ファイル**で指定する（§11）
- **認証情報は同期フォルダに置かない。コードにも直書きしない**（§11）
- 音源・同期フォルダの中身・自分のデバイスID・設定値はリポジトリとビルド成果物に含めない

### フェーズ区分

| フェーズ | 範囲 |
|---|---|
| **フェーズ1（本書の確定対象）** | 同期フォルダ構成、tracks / playlists / state / queue のJSON形式、識別子規則、曲ファイル命名、重複DLの扱い、.stignore 管理ルール、競合時の扱い |
| フェーズ2以降 | PCヘルパー、Chrome拡張、プレイヤー、Androidアプリの実装（本書では構成概要のみ） |

## 2. システム構成（概要）

| コンポーネント | 役割 | 実装時期 |
|---|---|---|
| PCヘルパー | PC常駐。キュー処理、yt-dlp によるDL・M4A変換、MusicBrainz照合、tracks / audio への書き込み | フェーズ2 |
| Chrome拡張 | YouTube視聴中に queue へDLリクエスト投入 | フェーズ2 |
| プレイヤー | 同期フォルダの曲を再生。保存・取消（タップ）操作、端末内の取得状態管理 | フェーズ2 |
| Androidアプリ | 単体DL（内蔵 yt-dlp によるDL・変換・MusicBrainz照合・同期フォルダ書き込みまで完結）、プレイヤー、保存管理、.stignore 管理 | フェーズ2 |
| 同期フォルダ | 全端末の共有データ基盤（本仕様の本体） | フェーズ1 |

PCヘルパーと Androidアプリはどちらも「DL処理＋同期フォルダ書き込み」を行う。**書き込み元がどちらでも、形式・書き込み手順・競合時の扱いは同一**とする（§6・§7）。

Syncthing の導入手順（PC本体・Android Syncthing-Fork・デバイスIDペアリング・雛形の共有フォルダ化・シンプルな履歴の有効化）は `syncthing-setup.md` を参照。設定操作は利用者が行うものとし、AppName 側からデバイス設定を変更しない。

## 3. 同期フォルダ構成

雛形 `sync-folder-starter/` の内容がそのまま共有フォルダの中身になる。

```
music-sync/                      … 共有フォルダ（フォルダ名・パスは環境ごとに任意）
├── .stfolder/                   … Syncthing が自動作成するフォルダマーカー（削除禁止・同期対象外）
├── .stignore                    … 選択的ダウンロード設定（§9・端末ごとに独立・同期対象外）
├── .stVersions/                 … ファイルバージョン履歴（シンプルな履歴有効時・同期対象外）
├── README.md                    … このフォルダの説明（人間向け）
├── tracks/
│   └── <video_id>.json          … 曲メタデータ（1曲1ファイル）§4.1
├── playlists/
│   └── <playlist_id>.json       … プレイリスト（1プレイリスト1ファイル）§4.2
├── state/
│   └── <device_id>.json         … 端末ごとの保存・取消の操作履歴（1端末1ファイル）§4.3
├── queue/
│   └── <request_id>.json        … DLリクエスト（1リクエスト1ファイル）§4.4
├── audio/
│   └── <video_id>.m4a           … 音源ファイル §6
└── thumbs/
    └── <video_id>.jpg           … ジャケット画像ファイル §6.1
```

- `_`（アンダースコア）で始まるファイル・ディレクトリは予約（例示・メモ用）。**AppName はこれらを読み書きしない**
- `.stfolder` / `.stignore` / `.stVersions` は Syncthing 管理ファイルであり、端末間で同期されない
- `thumbs/` は音源と 1:1 で対になるジャケット画像。MusicBrainz 照合に成功した場合は Cover Art Archive の画像を、未照合・取得失敗の場合は YouTube のサムネイル画像を保存する（§6.1）

## 4. JSON形式

### 4.0 共通規約（全JSONファイル）

- 文字コード UTF-8（BOMなし）、改行 LF、2スペースインデント、末尾に改行1つ
- 日時は ISO 8601（タイムゾーンオフセット付き。例: `2026-11-30T18:00:00+09:00`、UTCの場合は `Z`）
- キーの並び順は本仕様の表の順序で固定（Syncthingのバージョン履歴で差分を見やすくするため）
- 任意フィールドはキーごと省略可。`null` は「取得を試みたが不明」という意味で、省略（=まだ試みていない）と区別する
- 未知のフィールドが現れた場合はエラーとせず無視して読み込む（前方互換）
- 書き込み手順（アトミック書き込み等）は §7 に従い、書き込み元（PCヘルパー／Androidアプリ）で差を付けない

### 4.1 tracks/<video_id>.json — 曲メタデータ

例（`tracks/dQw4w9WgXcQ.json`）:

```json
{
  "video_id": "dQw4w9WgXcQ",
  "title": "Never Gonna Give You Up",
  "artist": "Rick Astley",
  "album": "Whenever You Need Somebody",
  "album_artist": "Rick Astley",
  "track_number": 1,
  "year": 1987,
  "genre": null,
  "duration_sec": 213,
  "source_url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
  "thumbnail_url": "https://i.ytimg.com/vi/dQw4w9WgXcQ/default.jpg",
  "audio_file": "audio/dQw4w9WgXcQ.m4a",
  "musicbrainz": {
    "recording_id": "31a5f86e-6710-4b29-b01c-1d43e1e4e5c9",
    "release_id": null
  },
  "metadata_source": "musicbrainz",
  "added_by": "PC-Desktop",
  "added_at": "2026-11-30T18:00:00+09:00",
  "updated_at": "2026-11-30T18:05:00+09:00",
  "status": "ready",
  "error": null
}
```

| フィールド | 必須/任意 | 型・値 | バリデーション |
|---|---|---|---|
| `video_id` | 必須 | string | YouTube動画ID形式 `^[A-Za-z0-9_-]{11}$`。**ファイル名の `<video_id>` と一致すること** |
| `title` | 必須 | string | 空文字列不可 |
| `artist` | 必須 | string または `null` | `null` は照合失敗（「アーティスト不明」扱い）。空文字列は不可（`null` を使う） |
| `album` | 任意 | string または `null` | 空文字列不可 |
| `album_artist` | 任意 | string または `null` | 空文字列不可 |
| `track_number` | 任意 | integer | 1〜999 |
| `year` | 任意 | integer | 1900〜2100 |
| `genre` | 任意 | string または `null` | 空文字列不可 |
| `duration_sec` | 必須 | integer | 1以上（曲の長さ秒数） |
| `source_url` | 必須 | string | `https://www.youtube.com/watch?v=<video_id>` に正規化した正規URL |
| `thumbnail_url` | 任意 | string | https URL |
| `audio_file` | 必須 | string | **常に `audio/<video_id>.m4a`**（§6） |
| `musicbrainz` | 任意 | object または `null` | MusicBrainz照合結果 |
| `musicbrainz.recording_id` | 任意 | string または `null` | MusicBrainz ID（UUID形式） |
| `musicbrainz.release_id` | 任意 | string または `null` | MusicBrainz ID（UUID形式） |
| `metadata_source` | 任意 | string enum | `musicbrainz`（曲名・アーティスト名の正規化に MusicBrainz 照合結果を採用）または `youtube`（照合できず YouTube の情報をそのまま採用）。曲の追加時に書き込み元が必ず設定する |
| `added_by` | 必須 | string | 曲を最初に追加した端末の表示名（§5.1）。64文字以内 |
| `added_at` | 必須 | string (ISO 8601) | 最初の追加日時。再追加・再DLでも**書き換えない** |
| `updated_at` | 任意 | string (ISO 8601) | 最終更新日時。`added_at` 以降 |
| `status` | 必須 | string enum | `queued` / `downloading` / `ready` / `failed`（遷移は下記） |
| `error` | 任意 | string または `null` | `status` が `failed` のときのみ非null |

**status 遷移**: `queued` → `downloading` → `ready`、`downloading` → `failed`、`failed` → `queued`（再試行）。それ以外の遷移（`ready` への巻き戻し等）は禁止。

**整合性条件**:
- `status` が `ready` のとき、`audio/<video_id>.m4a` が存在するはず（検証時に欠けていれば警告とし再取得候補にする。自動での `status` 書き換えはしない）
- `status` が `ready` のとき、`thumbs/<video_id>.jpg` も存在するはず（検証時に欠けていれば同様に再取得候補とする）
- `added_at` ≤ `updated_at`（両方存在する場合）

### 4.2 playlists/<playlist_id>.json — プレイリスト

例（`playlists/PL1234567890abcdef.json`）:

```json
{
  "playlist_id": "PL1234567890abcdef",
  "name": "お気に入り",
  "description": null,
  "source_url": "https://www.youtube.com/playlist?list=PL1234567890abcdef",
  "track_ids": ["dQw4w9WgXcQ", "9bZkp7q19f0"],
  "created_by": "PC-Desktop",
  "created_at": "2026-11-30T18:00:00+09:00",
  "updated_at": "2026-11-30T19:00:00+09:00",
  "updated_by": "Android-Phone"
}
```

| フィールド | 必須/任意 | 型・値 | バリデーション |
|---|---|---|---|
| `playlist_id` | 必須 | string | YouTubeプレイリストID（`PL` 等）または §5.4 のローカル生成ID。**ファイル名の `<playlist_id>` と一致すること** |
| `name` | 必須 | string | 空文字列不可 |
| `description` | 任意 | string または `null` | 空文字列不可 |
| `source_url` | 任意 | string または `null` | YouTube由来プレイリストの場合の正規URL |
| `track_ids` | 必須 | string[] | 曲順を表す `video_id` の配列。**要素の重複禁止**（書き込み時に排重）。空配列可 |
| `created_by` | 必須 | string | 作成端末の表示名（§5.1） |
| `created_at` | 必須 | string (ISO 8601) | 作成日時 |
| `updated_at` | 必須 | string (ISO 8601) | 最終更新日時（§10 競合解決の基準） |
| `updated_by` | 必須 | string | 最終更新端末の表示名 |

**整合性条件**:
- `track_ids` の各要素は `video_id` 形式（§4.1）に一致すること
- `track_ids` が未DLの曲（tracks/ にファイルが無い）を含むことは**許容**（先行登録）。プレイヤーは存在する曲のみ再生可能として扱う
- `created_at` ≤ `updated_at`

編集時は最新のファイルを読み直し、追加・削除・移動の対象を曲IDで指定する。別端末で変更された名前や曲順、未知の項目を保持する。同じ項目の変更が競合した場合、移動対象が消えた場合、書き込み直前の再確認で内容が変わっていた場合は、操作を中止して再読込する。削除済みのプレイリストを古い画面から作り直さない。

### 4.3 state/<device_id>.json — 端末ごとの保存・取消の操作履歴

例（`state/KQ7XG2D-RTF7YB2-LMXK3QZ-AB7CD34-EF5GH67-IJ2KLM5-NOPQRS4.json`）:

```json
{
  "device_id": "KQ7XG2D-RTF7YB2-LMXK3QZ-AB7CD34-EF5GH67-IJ2KLM5-NOPQRS4",
  "device_name": "Android-Phone",
  "operations": [
    {
      "op_id": "KQ7XG2D-1769456789012-3fa9",
      "track_id": "dQw4w9WgXcQ",
      "saved": true,
      "updated_at": "2026-11-30T18:30:00+09:00"
    }
  ],
  "app": "AppName",
  "app_version": "0.1.0",
  "updated_at": "2026-11-30T18:30:00+09:00"
}
```

| フィールド | 必須/任意 | 型・値 | バリデーション |
|---|---|---|---|
| `device_id` | 必須 | string | SyncthingデバイスID（§5.2）。**ファイル名の `<device_id>` と一致すること** |
| `device_name` | 必須 | string | その端末の表示名（§5.1）。`added_by` 等と同一の値 |
| `operations` | 必須 | object[] | その端末が行った保存・取消の操作履歴（昇順＝古い順に追記される） |
| `operations[].op_id` | 必須 | string | §5.4 の生成規則。**履歴内で一意**。一度決めたら書き換えない |
| `operations[].track_id` | 必須 | string | `video_id` 形式（§4.1 と同じ `^[A-Za-z0-9_-]{11}$`） |
| `operations[].saved` | 必須 | boolean | `true`=保存、`false`=取消 |
| `operations[].updated_at` | 必須 | string (ISO 8601) | 操作日時 |
| `app` | 任意 | string | 書き込みアプリ名。`"AppName"` 固定 |
| `app_version` | 任意 | string | 書き込みアプリのバージョン |
| `updated_at` | 必須 | string (ISO 8601) | ファイル全体の最終更新日時 |

**運用ルール（形式と一体の仕様）**:
- **各端末は自分の `<device_id>.json` のみ書き込む**。他端末分は読み取り専用（1ファイル1書き手により、state の競合は構造的に発生しない）
- `operations` への追記はユーザーのタップ操作（§8）のみ。アプリが自動で追記しない
- **共有保存状態 = 曲ごとに全端末の最新の操作（`updated_at` 最大のもの）を正とする**。保存も取消も、操作した端末と同じ値を全端末のプレイヤーが表示する。これにより、保存した端末とは別の端末からでも取消を伝播できる
- 最新操作の判定で `updated_at` が同一時刻の場合は、`saved` が一致しないときのみ `op_id` の辞書順で後の方を正とする（実務上ほぼ発生しない。端末時計のずれによる順序逆転は個人利用の2台構成で許容し、必要になれば論理時計を追加する）
- **旧形式（`saved_tracks`: string[]）からの移行**: 各 `video_id` を `saved: true` の操作として読み替える。初回起動時にアプリが移行処理を行う（§8.5）

### 4.4 queue/<request_id>.json — DLリクエスト

例（`queue/KQ7XG2D-1769456789012-3fa9.json`）:

```json
{
  "request_id": "KQ7XG2D-1769456789012-3fa9",
  "type": "track",
  "source_url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
  "target_id": "dQw4w9WgXcQ",
  "requested_by": "Android-Phone",
  "requested_at": "2026-11-30T18:20:00+09:00",
  "status": "requested",
  "processed_by": null,
  "processed_at": null,
  "error": null,
  "retry_count": 0
}
```

| フィールド | 必須/任意 | 型・値 | バリデーション |
|---|---|---|---|
| `request_id` | 必須 | string | §5.3 の生成規則。**ファイル名の `<request_id>` と一致すること** |
| `type` | 必須 | string enum | `track`（単曲）または `playlist`（プレイリスト一括） |
| `source_url` | 必須 | string | 処理対象の正規URL（動画 or プレイリスト） |
| `target_id` | 任意 | string または `null` | 判別済みなら `video_id` または `playlist_id` |
| `requested_by` | 必須 | string | リクエスト投入元の表示名（§5.1） |
| `requested_at` | 必須 | string (ISO 8601) | 投入日時 |
| `status` | 必須 | string enum | `requested` / `processing` / `done` / `failed` |
| `processed_by` | 任意 | string または `null` | 処理した端末の表示名 |
| `processed_at` | 任意 | string (ISO 8601) または `null` | 処理完了・失敗日時 |
| `error` | 任意 | string または `null` | `status` が `failed` のときのみ非null |
| `retry_count` | 任意 | integer | 0以上。再試行時にインクリメント |

**処理フロー（全書き込み元共通）**:

1. **投入**: リクエスト元が `status=requested` で書き込む。ただし**投入前に重複確認**を行う: 同一 `source_url`（または同一 `target_id`）の `requested` / `processing` のリクエストが既にあれば新規作成しない（重複DL・重複ファイル防止の第一関門）
2. **引受**: 処理アプリ（PCヘルパー／Androidアプリいずれでも可）が `status=processing`・`processed_by=自分の表示名` に更新。**引受から10分以上経過した `processing` は失敗扱いとして他アプリが再引受してよい**（停波・ダウン時の滞留対策）
3. **完了**: DL・変換・照合・tracks / audio 書き込み（§6・§7）後、`status=done`・`processed_at` を更新。`type=playlist` の場合は playlists / tracks への書き込みも行う
4. **失敗**: `status=failed`・`error` に理由を記録
5. **整理**: `done` / `failed` のファイルは `processed_at` から7日経過後、どのアプリが見ても削除してよい

## 5. 識別子規則

### 5.1 書き手表示名（`added_by` / `requested_by` / `created_by` / `updated_by` / `device_name`）

- **各端末のローカル設定ファイル（§11）に定義したデバイス表示名**を使用する
- GitHub版の「GitHubユーザー名」は廃止。Syncthing版では単一の共通識別子として表示名を用い、tracks / playlists / state / queue のすべての書き手フィールドで同じ値を使う
- 運用上は **Syncthing のデバイス名と同一にする**ことを推奨（対応関係が追いやすいため）
- 制約: 空でない・64文字以内・前後の空白なし。**自分の所有する端末間で重複しないよう利用者が管理する**（個人利用を想定しており、一意性の機械的保証は不要）
- コードへの埋め込み禁止（§11）。`state/<device_id>.json` の `device_name` と突き合わせることで、デバイスID→表示名の対応は同期フォルダ内で自己文書化される

### 5.2 device_id（state のファイル名・`device_id` フィールド）

- **Syncthing デバイスID をそのまま使用**する（例: `KQ7XG2D-RTF7YB2-…`、ハイフン区切り55文字）
- 一意性が Syncthing 側で保証されるため、命名規則の追加は不要
- 構成文字（A-Z・数字・ハイフン）は Windows / Android ともファイル名として安全

### 5.3 request_id の生成規則

```
request_id = <デバイスID先頭7文字>-<UNIX時間ミリ秒>-<乱数16進4桁>
例: KQ7XG2D-1769456789012-3fa9
```

- 生成時に同名ファイル（`queue/<request_id>.json`）が存在しないことを確認し、存在する場合は乱数を引き直す
- `request_id` はリクエスト投入時に一度決めたら以後書き換えない

### 5.4 ローカル生成ID（自作プレイリストの `playlist_id`・操作履歴の `op_id`）

- YouTube由来でないプレイリストID、および state の `op_id` は §5.3 と同じ生成規則で生成する（用途が違うだけで一意性の要件は同一）
- `op_id` は `operations` 内での一意性が追加要件。§5.3 と同じく生成時に重複を確認し、存在する場合は乱数を引き直す

### 5.5 予約ファイル

- `_` で始まるファイル・ディレクトリは例示・メモ用の予約（例: `tracks/_example.json`）。AppName は読み書きしない（§3）

## 6. 曲ファイルの命名と重複DLの扱い

### 6.1 命名規則

- 音源は **`audio/<video_id>.m4a` のみ**。アーティスト名・曲名をファイル名に含めない（OS間の禁止文字・リネーム競合・全角問題を回避し、video_id との1:1対応を保証するため）
- 形式: M4Aコンテナ / AAC。取得できたメタデータ（タイトル・アーティスト等）をファイルに埋め込む
- 変換は経路ごとに次のとおりとする（**2026-12-15に検討した「AAC 160kbps固定」は2026-12-16に撤回**。実装・実測済みの現行設定を正式仕様とする）:
  - **PCヘルパー**: yt-dlp で bestaudio を取得し、ffmpeg で AAC **192kbps** に変換（再エンコード）
  - **Android単体DL** (ytdlp_flutter): bestaudio を m4a へ**リマックス**（音声ビットレートは YouTube 側に従う。ビットレート固定の再エンコードは行わない）
- ジャケット画像は **`thumbs/<video_id>.jpg` のみ**（音源と同様に video_id 固定命名）。MusicBrainz 照合時に Cover Art Archive から取得を試み、未照合・取得失敗の場合は YouTube のサムネイル（i.ytimg.com の .jpg）を保存する。両方失敗した場合は DL 失敗として扱う
- `status=ready` を書き込む前に audio・thumbs ファイルの存在を確認すること

### 6.2 重複DLの判定（DL前に必ず確認）

| 条件 | 扱い |
|---|---|
| `tracks/<video_id>.json` が存在し `status=ready` かつ `audio/<video_id>.m4a` が存在 | **DLをスキップ**（キューの重複確認 §4.4-1 により、そもそもリクエスト自体が作られない） |
| `status` が `queued` / `failed`、または `ready` だが audio ファイル欠落 | 再DL可（リトライ）。`added_by` / `added_at` は初回の値を維持したまま §6.3 の規則で更新 |

### 6.3 同一曲の再追加・再処理時の扱い

- **既存の `tracks/<video_id>.json` を作り直さない**（冪等）:
  - `added_by` / `added_at` は初回の値のまま固定
  - メタデータは **`null` / 未設定のフィールドのみ補填**。非nullの既存値を MusicBrainz 等の後発情報で上書きしない（最初に取得した情報を正とする）
  - 上書きしてよいのは `status`（§4.1 の遷移に従う）・`updated_at`・`error` のみ
- プレイリストへの再追加は `track_ids` への参照追加のみで、音源・メタデータには影響しない

## 7. 書き込み手順（PCヘルパー・Androidアプリ共通）

DL結果を tracks / state 等へ書き込む一連の手順。**書き込み元がPCヘルパーでも Androidアプリでも完全に同一**とし、形式・競合時の扱いに差を付けない。

### 7.1 アトミック書き込み（すべてのJSON・.stignore に適用）

1. JSON を §4.0 の規約（UTF-8・LF・2スペース・キー順固定）でシリアライズする
2. 同じディレクトリに一時ファイルを作成して内容を書き込む。Flutter版は処理ごとに `<ファイル名>.<乱数>.tmp` を作り、PCヘルパーは `<ファイル名>.tmp` を使う
3. リネームで対象ファイルを置き換える。失敗したら元ファイルを残し、自分の一時ファイルだけを片付ける

Flutter版では同じ端末の保存履歴の初回作成・移行・追記と、同じプレイリストの編集を、それぞれファイル単位で読み込みから置換まで直列化する。

※ `.tmp` は同期されないよう `.stignore` で常に除外する（§9）。

### 7.2 DL完了時の書き込み手順（書き込み元共通）

1. `audio/<video_id>.m4a` を生成（アトミック書き込み: 一時ファイル→リネーム）
2. `thumbs/<video_id>.jpg` を生成（アトミック書き込み）
3. `tracks/<video_id>.json` を §6.3 の規則で書き込み（§7.1）
4. 処理した `queue/<request_id>.json` を `status=done` に更新（§7.1）
5. `type=playlist` の場合は `playlists/<playlist_id>.json` も書き込み（曲は §4.2 の形式）

### 7.3 スマホ単体DL（Androidアプリ内蔵 yt-dlp）の書き込み手順

Androidアプリが単体でDLする場合も、上記 §7.2 と同一の手順をたどる:

1. ユーザー操作（プレイヤーの保存/追加ボタン等）でキューを投入（§4.4-1、§5.3）— この時点で `requested_by` は Androidアプリの表示名
2. Androidアプリ自身が引受（`processing`）し、内蔵 yt-dlp で DL・M4A変換・MusicBrainz照合を実施
3. tracks / audio / queue を §7.2 と同じ形式・同じアトミック書き込みで同期フォルダへ書き込む
4. 保存操作だった場合は §8 の保存手順（state・.stignore 更新）も実行

PCヘルパーが同じリクエストを処理する場合との違いは `processed_by` の値のみで、**ファイル形式・競合時の扱いに差はない**（同時処理は §4.4-2 の引受ルールと10分ルールで排他される）。

## 8. 保存状態と取得ルール

本章は2026-12-16に採用した「操作履歴モデル」（`state-model-audit-2026-12-07.md` の推奨案）に基づく。旧来の「端末ごとの保存ID一覧（`saved_tracks`）の和集合」モデルへは戻さない。

### 8.1 基本（3層の分離）

保存の意思・音声の保管・端末内の取得は、次の3層に分けて管理する:

1. **共有保存状態（同期フォルダ）**: `state/<device_id>.json` の操作履歴（§4.3）。曲ごとに全端末の最新操作を正とし、**全端末のプレイヤーが同じ保存状態を表示する**。保存・取消とも、行った端末の表示名と時刻が全端末へ伝播する
2. **音声マスター（PC）**: **PCを音声マスターの保管役とする**。PCは保存取消によっても `audio/` のファイルを削除せず、再取得用マスターとして保持する。PCプレイヤーの表示は共有保存状態に従う（取消済み曲は未保存表示だが、ファイル自体は残る）
3. **端末内の取得状態（同期フォルダの外）**: 各端末が「音声を取得済みか・手動取得待ちか・`.stignore` の例外にいれているか」を**同期されないローカル状態**として保持する。少なくとも「確認済みの操作（op_id の集合または確認位置）」「手動取得待ちの曲ID」「`.stignore` 例外に入れている曲ID」の3点をアプリデータ領域等（同期フォルダ外）に保存する

- **保存・取消はユーザーのタップで手動決定**。AppName が自動で `operations` に追記することはない
- 共有保存状態が「保存済み」でも、その端末が音声を取得していなければ「手動取得待ち」として表示する（§8.3）

### 8.2 保存操作（タップ）時の手順

1. 自デバイスの `state/<device_id>.json` の `operations` へ `{op_id, track_id, saved: true, updated_at}` を追記（§7.1 のアトミック書き込み）
2. 取得は端末ごとに次のとおり:
   - **PC**: 音声は既定除外していないため（§9.2）、通常の Syncthing 同期の一部として自動で届く
   - **Android**: `.stignore` の管理ブロックへ `!/audio/<video_id>.m4a` を反映（§9）し、Syncthing が取得する（接続中なら自動、オフラインなら接続後）
3. 取得完了後、端末内の取得状態（取得済み・例外入り）を更新する

### 8.3 自動取得の範囲（Android）

- **自動取得（例外行の自動追加）は「アプリ起動中の同期セッションで、基準確定後に受け取った保存操作」だけに限定する**:
  - アプリ起動時・再接続時に「基準時点（その時点で見えている全 state の内容）」を確定する
  - 基準確定の**後に**接続中の同期で届いた他端末の保存操作（`saved: true`）は、音声がなければ自動で取得対象（`.stignore` 例外）に追加する
- **基準時点で既に見えている保存済み曲**（起動前・オフライン中・アプリ未起動時に Syncthing 経由で届いた分を含む）で音声を持たないものは、**手動取得待ち**として表示し、自動では落とさない
- **常駐監視によるアプリ未起動時の自動取得は実装しない**（Syncthingだけが接続していてアプリが閉じている間に届いた保存操作は、次回起動時に手動取得待ちになる）
- **手動取得待ちをタップした場合は、共有保存意思を変えず、その端末の取得だけを行う**（`.stignore` 例外へ追加。state への操作追記は行わない）
- 新端末の参加時: state ファイルが同期された後も、既存の保存済み曲はすべて基準時点で見えている状態になるため**手動取得待ち**とする。以後の保存操作だけが自動取得対象になる

### 8.4 保存解除（タップ）

1. 自デバイスの `state/<device_id>.json` へ `saved: false` の操作を追記（§7.1）。取消は保存した端末と別の端末からでも行え、全端末の表示が未保存へ揃う
2. **PC**: `audio/` ファイルは削除しない（音声マスターの保管役）。表示のみ未保存へ変わる。`.stignore` の例外行も持たないため管理ブロックは実質 `(?d)*.tmp` のみ（§9.2）
3. **Android** では明示的な取消が最新の操作である場合に限り、`.stignore` の当該 `!/audio/...` 行を外す。読めない履歴がある場合や、端末ごとに記録した直前の操作が履歴から欠けた場合は、除外の変更と音声の削除を保留する。
   - 除外設定の書き込みを確認してから90秒以上経過したら、この端末のSyncthingに問い合わせる。[ファイル情報](https://docs.syncthing.net/rest/db-file-get.html)で `local.ignored` が真であり、同じサイズのファイルが別端末で利用可能と確認できた場合だけ、保存履歴と除外規則を再確認してローカルコピーを削除する。
   - APIキーが未設定、Syncthingが停止中、相手端末がオフラインなどで確認できない場合は音声を保持する。再保存時は予約を取り消し、同期対象に戻す。同期フォルダを特定できない旧版の削除予約は引き継がない。
   - 誤って削除が伝播した場合も、シンプルな履歴（`syncthing-setup.md`）が有効なら `.stVersions/` から、あるいは PC の保管コピーから復元できる

**旧モデルでの実測注記（2026-12-11フェーズ5・参考）**: 和集合モデルで実測した「アプリ経由の保存解除では、`.stignore` 例外を外してからローカル削除するため削除イベントは他端末へ伝播しない」は本モデルでも同様に成立する前提の順序である。旧モデル特有の問題（stale state による自己コピー喪失・孤児ファイルの再保存失速）は、操作履歴モデル＋PC保管役により原理的に解消される。

### 8.5 旧形式（`saved_tracks`）からの移行

- アプリは state 読み込み時に `saved_tracks`（string[]）を検出したら、**各 `video_id` を `saved: true` の操作として読み替える**
- 自デバイスの state ファイルが旧形式の場合、次回の書き込み時に `operations` 形式へ変換して書き込む（`op_id` は §5.4 で新規採番、`updated_at` はファイルの `updated_at` を流用）
- 他端末の旧形式 state は読み替えて扱い、書き換えない（相手端末のアプリが自身で移行する）

## 9. .stignore 管理ルール（選択的ダウンロード）

### 9.1 前提

- `.stignore` は Syncthing では**同期されない端末ローカルのファイル**。そのため端末間での書き換え競合は構造的に発生しない（想定するのは「同一端末内で AppName と手動編集が交錯する」ケースのみ）
- 各端末では、書き込むアプリは1つだけ（PC = PCヘルパー、Android = Androidアプリ）を想定する
- **`.stignore` のコメント構文は `//` のみ**（`#` はコメントにならない。`#include` 等の予約のため）。雛形・アプリ出力とも `//` を使う
- パターンは**先頭から順に評価され、最初にマッチしたものが有効**（Syncthing 仕様）。よって例外（`!`）行を先に、包括除外行を最後に置く
- **PC と Android で管理ブロックの内容が異なる**（§8.1 の役割分担による）:
  - **Android**: 音声を既定で除外し、取得対象だけを例外にする（アプリ未起動時に新曲が追加されても音声だけが先に同期されないようにするため）
  - **PC**: 音声マスターの保管役のため、**音声全体を既定除外しない**（`/audio/**` を置かない）

### 9.2 管理ブロック

**Android側**（雛形 `sync-folder-starter/.stignore.example` と同一形式）:

```
// BEGIN AppName MANAGED
!/audio/<取得対象video_id>.m4a    … 端末内の取得状態から列挙（video_id 昇順）
（追加の例外行…）
(?d)*.tmp
/audio/**
// END AppName MANAGED
// ↓ここより下は手動追記可（AppName は触らない）
```

**PC側**（音声を既定除外しない）:

```
// BEGIN AppName MANAGED
(?d)*.tmp
// END AppName MANAGED
// ↓ここより下は手動追記可（AppName は触らない）
```

- アプリが書き換えるのは **`// BEGIN AppName MANAGED` 〜 `// END AppName MANAGED` のブロック内部のみ**。ブロックの外（手動追記領域）は絶対に触らない
- ブロックの中身は **Androidでは端末内の取得状態（`.stignore` 例外に入れている曲ID。§8.1-3）から毎回全再生成**する（差分編集しない）。これにより、どのタイミングで再生成しても同じ結果に収束する。PCは `(?d)*.tmp` 固定
- 行構成（Android）:
  1. `!/audio/<video_id>.m4a` — 取得対象の曲を**除外解除**（同期対象にする）
  2. `(?d)*.tmp` — §7.1 の一時ファイルを除外（ディレクトリ削除の妨げになった場合に削除を許可）
  3. `/audio/**` — **上記以外の audio 配下をすべて除外**（未取得の曲が他端末から届かない）

### 9.3 取得対象の増減への追随（Android）

- 保存タップ（§8.2）・自動取得（§8.3）・手動取得待ちのタップ → 該当曲の `!/audio/...` 行が追加される → Syncthing が自動で取得
- 保存解除（§8.4）→ 該当行が削除される → 除外の反映を確認してからローカルコピーを削除する

### 9.4 同一端末内での書き換え競合

- すべての書き込みは §7.1 のアトミック書き込みで行うため、読み出し側が途中状態を見ることはない
- 仮に手動編集とアプリの書き換えが同時に起き、後勝ちでアプリ側の内容になった場合でも、管理ブロックは端末内の取得状態から全再生成されるため一貫性は次の書き換えで必ず回復する。手動追記領域はブロックの外なので失われない
- 手動で管理ブロックを編集した場合、次のアプリ書き換えで失われる（仕様。ブロック内はアプリ所有）

## 10. 競合コピーの取り込みルール

2つの端末が同時に同じファイルを変更すると、Syncthing は古い方を `<ファイル名>.sync-conflict-YYYYMMDD-HHMMSS-<デバイスID7桁>.<拡張子>` として残す（競合コピーも通常ファイルとして全端末へ同期される）。

AppName は起動時および同期イベント後に各JSONディレクトリで `*.sync-conflict-*` を走査し、次の規則で解消する:

1. **新しい方を正とする**: 競合コピーと正規ファイルの**JSON内の `updated_at` を比較**し、新しい方の内容を正規ファイル名で書き込む（§7.1）
   - tracks の比較基準も `updated_at`（§4.1）。同一時刻の場合は `status` が `ready` の方、それも同一なら要素数（`track_ids` 等）が多い方、それも同一なら書き手表示名の辞書順で後の方（実務上ほぼ発生しない）
2. **負けた側・競合コピーは削除する**（シンプルな履歴が有効なら Syncthing が `.stVersions/` へ退避するので、失われる情報はない）
   - **運用条件（2026-12-11確定）: 競合コピーの削除運用は「両端末でシンプルな履歴を有効化（保持5推奨）」を前提とする**。これにより取り込みに負けた内容も必ず `.stVersions/` に残り、手動復元が可能になる
3. 削除は通常のファイル削除として同期されるため、他端末に残った競合コピーも同様の規則で各端末のアプリが掃除する（どの端末が掃除しても結果は同じ）

対象別の補足:

| 対象 | 競合の発生条件 | 取り込み |
|---|---|---|
| playlists | 2端末で同時にプレイリスト編集 | **新しい方を正**（本ルールの主対象） |
| tracks | 同一曲をPC・Androidが同時処理 | 新しい方を正。同時処理自体は §4.4 の引受ルールで通常発生しない |
| state | 発生しない | §4.3 の1ファイル1書き手により構造的に防止 |
| queue | 2アプリが同時に status 更新 | 新しい方を正（`processed_at` の新しい方）。引受の排他により通常発生しない |

## 11. 設定の外部化

- 環境依存の値はすべて**同期フォルダ外のローカル設定ファイル**（例: アプリデータディレクトリ内の `config.json`）に置く。**コードに埋め込まない**:

```json
{
  "sync_folder": "D:/Syncthing/music-sync",
  "device_id": "KQ7XG2D-RTF7YB2-…",
  "device_name": "PC-Desktop"
}
```

- `sync_folder`（共有フォルダのパス）・`device_id`・`device_name`（= §5.1 の書き手表示名）は環境ごとに設定する
- **リポジトリ・ビルド成果物に自分の設定値・デバイスID・音源・同期フォルダの中身を含めない**。友人（共同開発者）は自分の環境で `config.json` を作成するだけで使えるようにする
- 認証情報が必要になった場合（例: yt-dlp 用の cookie）は、**同期フォルダに置かない**。OSの資格情報ストア、または同期フォルダ外のローカルファイルに保存し、コードには直書きしない

## 12. 変更履歴

| バージョン | 内容 |
|---|---|
| v0.9 | 2026-12-16決定の「操作履歴モデル」を採用（`state-model-audit-2026-12-07.md` の推奨案。旧和集合モデルへは戻さない）。§4.3 state を `saved_tracks` 配列から保存・取消の操作履歴（`operations`: op_id / track_id / saved / updated_at）へ全面変更し、§5.4 に op_id を追加。§8 を「共有保存状態＋PC音声マスター保管役＋端末内の取得状態（同期フォルダ外）」の3層へ改稿し、自動取得をアプリ起動中の同期セッションで基準確定後に受けた保存操作のみへ限定、他は手動取得待ちとした。§9 の .stignore を Android側（既定除外＋例外）/ PC側（音声を既定除外しない）に分離。§6.1 で音声形式を明文化（PC AAC 192k / Android リマックス。「160kbps固定」は撤回）。§8.5 に旧形式からの移行規則を追加。共同開発と配布の方針を整理（利用者向けビルド済み成果物の配布は廃止、フェーズ7は個人用ビルドの整備へ改名） |
| v0.8 | フェーズ5（実地テストと例外処理）の判断を反映。§8.4 に保存解除まわりの実測注記（アプリ経由削除の非伝播・stale state 時の自己コピー喪失・孤児ファイル）を追加。§10-2 に競合コピー削除の運用条件（シンプルな履歴の有効化）を明記。実装側: 端末内DLの自動保存を廃止し保存は手動タップのみへ（§8.1どおり）、再生キュー・再生位置の再起動復元、失敗キューの自動再試行（track限定・上限3回・120秒待機）、yt-dlp更新誘導（`--check` 経過日数表示・README更新手順）を追加（2026-12-11、判断記録は `phase5-report.md`） |
| v0.7 | フェーズ4（キュー監視・Flutterプレイヤー）に対応。PCヘルパーにキュー監視モード（`--queue-watch` / `--queue-once`：§4.4-2〜4の引受・10分ルール・done/failed更新・7日後削除、§10の競合掃除を常駐実行）と起動用 `start-queue-watch.bat` を追加。Flutter版プレイヤー（Windows+Android）を追加し、§8・§9・§10の保存・.stignore・競合解決をDart側にも実装。直接DL経路は queue 経由に統一せず存続（2026-12-11決定） |
| v0.6 | フェーズ3（Chrome拡張・Native Messaging）に対応。Chrome拡張からPCヘルパーへの直接DL経路（`{type:"download"}`）と、queue投入のみのフォールバック経路（`{type:"enqueue"}`、§4.4・§5.3準拠）を追加。PCヘルパーにホストモード（`--native-messaging`）と依存診断（`--check`）を追加。直接DL経路はフェーズ2のCLI処理と同一手順のため queue ファイルを作らない（§4.4 の投入→引受→完了フローを完結させるキュー監視モードは**フェーズ4前半へ先送り**、2026-11-30 決定） |
| v0.5 | §8.1 に「DL元端末での保存操作」の運用ルールを明記（PCプレイヤーの保存タップで DL 元が音源を共有開始する。フェーズ2後半の設計決定）。PCプレイヤー（Web UI 版）の実装に対応 |
| v0.4 | §3・§6.1 に `thumbs/<video_id>.jpg`（ジャケット画像。Cover Art Archive 優先、未照合・失敗時は YouTube サムネイル）を追加。§4.1 tracks に `metadata_source` フィールド（MusicBrainz 照合に成功したか、YouTube 情報をそのまま採用したかの記録）を追加。§7.2 の書き込み手順に thumbs ステップを挿入。フェーズ2（PCヘルパー最小実装）に対応 |
| v0.3 | **Syncthing版への全面移行**。GitHub連携版（旧 `phase1-prompt.md` / `sync-repo-starter/`）は廃止。`added_by` 等の識別子をGitHubユーザー名から端末の表示名（§5.1）へ変更。雛形を `sync-folder-starter/` に一本化。tracks / playlists / state / queue のJSON形式、曲ファイル命名・重複DL扱い、書き込み手順、保存セットと伝播、`.stignore` 管理ルール、競合取り込みルール、設定の外部化を確定 |
| v0.2以前（GitHub連携版・廃止） | 同期基盤をGitHubリポジトリとしていた版。v0.3で全コンポーネントを廃止 |
