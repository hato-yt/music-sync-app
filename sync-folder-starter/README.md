# music-sync（Syncthing同期フォルダ・雛形）

個人利用専用の音楽同期フォルダ。JSON形式・運用ルールの正本は `music-sync-app/spec.md`（v0.9 Syncthing版）とする。
GitHub版の `sync-repo-starter/`（library.json / queue.json / playlists.json / state.json の1ファイル集約型）は **廃止**。この雛形が置き換えです。

## 前提

- PCに Syncthing 本体、Androidに Syncthing-Fork を入れ、デバイスIDでペアリング済みであること
- このフォルダの中身をそのまま Syncthing の共有フォルダ（例：`music-sync`）にする
- GitHub・PAT・API連携は使わない。アクセス制御はデバイスIDのペアリングのみ
- 同期は両端末がオンラインのときだけ進む。PCの電源が切れている間は同期しない

## 構成

```
tracks/<video_id>.json   … 曲メタデータ（1曲＝1ファイル。書くのはその曲を追加した端末だけ）
audio/<video_id>.m4a     … 音声ファイル
thumbs/<video_id>.jpg    … ジャケット／サムネイル
playlists/<playlist_id>.json … プレイリスト定義（1プレイリスト＝1ファイル）
state/<device_id>.json   … その端末だけが書く保存・取消の操作履歴（1端末＝1ファイル）
queue/<request_id>.json  … DLリクエスト（1件＝1ファイル。処理した端末は status=done/failed を記録し、7日経過後に削除してよい）
.stignore.example        … 選択的ダウンロード用の除外パターン例（本体の .stignore はアプリが管理する）
```

目録を1ファイルにまとめないのは、Syncthingの競合コピーを避けるため（1ファイル＝1書き手に寄せる）。`_`（アンダースコア）で始まるファイル・ディレクトリは例示・メモ用の予約であり、アプリは読み書きしない（正本spec §5.5）。

## JSON形式

### tracks/`<video_id>`.json — 1曲の例（ファイル名：`tracks/dQw4w9WgXcQ.json`）
```json
{
  "video_id": "dQw4w9WgXcQ",
  "title": "曲名",
  "artist": "アーティスト名",
  "album": "アルバム名",
  "duration_sec": 212,
  "source_url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
  "audio_file": "audio/dQw4w9WgXcQ.m4a",
  "metadata_source": "musicbrainz",
  "added_by": "device-name",
  "added_at": "2026-11-30T16:00:00+09:00",
  "status": "ready"
}
```
- `video_id` はYouTubeのvideo_id（ファイル名と一致）。`duration_sec` は秒。音声は `.m4a` で統一する
- `added_by` は追加した人の識別子（同期フォルダ外のローカル設定に定義したデバイス表示名）
- `metadata_source` は `musicbrainz`（照合成功）または `youtube`（未照合・YouTubeの情報をそのまま採用）。詳細なバリデーションは正本spec §4.1

### playlists/`<playlist_id>`.json — 1件の例（ファイル名：`playlists/pl-001.json`）
```json
{
  "id": "pl-001",
  "name": "お気に入り",
  "track_ids": ["dQw4w9WgXcQ"]
}
```
- 複数端末から編集されうるため、競合コピーが生えた場合はアプリ側で新しい方を正として取り込む（spec.md参照）

### state/`<device_id>`.json — 1端末の例（ファイル名：`state/<自分のdevice_id>.json`）
```json
{
  "device_id": "phone",
  "operations": [
    {
      "op_id": "phone-000123",
      "track_id": "dQw4w9WgXcQ",
      "saved": true,
      "updated_at": "2026-12-16T14:04:50+09:00"
    }
  ]
}
```
- `state/<device_id>.json` はその端末だけが書く保存・取消の操作履歴。曲ごとに全端末の最新操作を共有保存状態とするため、別端末からでも保存取消を伝播できる。旧形式のID配列は移行時に `saved: true` の操作として読み替える
- 保存するかどうかの意思決定はタップ（手動）。自動取得はアプリ起動中の同期セッションで基準確定後に受け取った保存操作だけに限定し、オフライン中やアプリ未起動時に増えた保存分は手動取得待ちとして表示する
- PCを音声マスターの保管役とする。保存取消でもPC側の音声ファイルは削除せず、スマホ側の取得コピーだけを削除する

### queue/`<request_id>`.json — 1件の例（ファイル名：`queue/KQ7XG2D-1769456789012-3fa9.json`）
```json
{
  "request_id": "KQ7XG2D-1769456789012-3fa9",
  "type": "track",
  "source_url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
  "target_id": "dQw4w9WgXcQ",
  "requested_by": "device-name",
  "requested_at": "2026-11-30T16:00:00+09:00",
  "status": "requested",
  "processed_by": null,
  "processed_at": null,
  "error": null,
  "retry_count": 0
}
```
- `request_id` は `<デバイスID先頭7文字>-<UNIX時間ミリ秒>-<乱数16進4桁>` で一意にする（正本spec §5.3）
- 処理した端末（PCヘルパー／Androidアプリいずれでも可）は `status=processing` で引受け、完了・失敗を `done` / `failed` として記録する。`done` / `failed` は `processed_at` から7日経過後に削除してよい（正本spec §4.4）

## 選択的ダウンロード（`.stignore` について）

- スマホ側の `.stignore` は取得対象の例外行を先に置き、その後に `/audio/**` を既定除外する。取得対象になった曲だけ例外へ追加してダウンロードする。PC側は音声マスターの保管役のため、音声全体を既定除外しない（正本spec §9.2）
- この雛形には `.stignore` 本体を入れていない（アプリが管理するため）。パターン例だけ `.stignore.example` に置いてある
- 手で `.stignore` を編集するとアプリの管理と衝突するので、管理ブロック（`// BEGIN/END AppName MANAGED`）内は触らないこと

## 注意

- 容量の上限は端末のストレージのみ（GitHub版の5GB・約1,000曲の天井はない）
- 音源の控えは端末同士にしかないため、両端末のデータを失うと復旧できない。気になる場合はNAS等を同期参加端末に1台足すこと
- Syncthingのファイルバージョン管理（シンプルな履歴）を有効にし、誤削除に備えること
- 音源の保管場所はこの同期フォルダのみ。アプリに共有・配布機能は持たせない
- 同期フォルダのパスやデバイス名などの設定はプログラムに埋め込まず、環境ごとに設定できるようにする（音源・同期フォルダの中身・自分のデバイスIDや設定値はリポジトリに含めない）
- 認証情報（トークン等）はこのフォルダに置かない。コードにも直書きしない
