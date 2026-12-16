# AppName PCヘルパー

PC側の常駐コンポーネント。YouTube音源のダウンロード・M4A変換・MusicBrainz照合を行い、
同期フォルダへ `audio/` `thumbs/` `tracks/` を書き込む。正本は `../docs/spec.md`。

## 1. 事前確認

```bash
~/venvs/music-sync-app/bin/python helper.py --check
```

依存ライブラリ・config.json・同期フォルダ・ffmpeg・yt-dlpの状態を一括確認する。
**yt-dlpの経過日数が90日を超えていたら警告が出る**（下記§5の更新を行うこと）。

## 2. 起動モード

| コマンド | 用途 |
|---|---|
| `python helper.py <YouTube動画URL>` | 1曲だけ直接DL |
| `python helper.py --queue-watch [秒]` | **常駐推奨**。queue/ を監視しリクエストを自動処理（既定5秒間隔） |
| `python helper.py --queue-once` | queue/ を1回だけ処理 |
| `python helper.py --native-messaging` | Chrome拡張との接続モード（通常はバッチ経由で起動される） |
| `python helper.py --check` | 依存・設定の診断 |

Windowsからは `native-messaging\start-queue-watch.bat` でキュー監視を起動できる
（Chrome拡張の「キューに追加」の処理側）。停止は `Ctrl+C`。

キュー監視の挙動（spec §4.4準拠）:

- `requested` を引受（processing / processed_by=自分）
- 引受けたまま10分以上経過した `processing` は失敗扱いで再引受（停波・ダウン対策）
- **失敗したキューは120秒後に自動再試行（trackのみ・最大3回まで）**。超過後は permanent な `failed`
- `done` / `failed` は7日後に自動削除
- DL処理は一時領域で行い、完成後にだけ同期フォルダへアトミック書き込み（部分ファイルは残さない）

## 3. 設定（config.json）

`helper/config.json`（同期フォルダの外に置く。リポジトリに含めない）:

```json
{
  "sync_folder": "D:\\Syncthing\\music-sync",
  "device_id": "（SyncthingデバイスID）",
  "device_name": "（表示名。Syncthingのデバイス名と同一推奨）",
  "ffmpeg_path": null
}
```

`ffmpeg_path` は未設定なら `pc-helper/bin/ffmpeg` → PATH の順に検索される。

## 4. Windows（Native Messaging）との組み合わせ

- Chrome拡張 → `run-helper.bat` → WSL側venv → `helper.py --native-messaging`
- Pythonのパスは `native-messaging/helper-python.txt` で調整
- 登録・解除は `register-host.bat` / `unregister-host.bat`

## 5. yt-dlp の更新手順（重要）

yt-dlpはYouTube側の仕様変更に追随するため**定期的な更新が必要**。バージョン番号が
日付（例: `2026.11.23`）なので、`--check` でどれだけ古いか分かる。

```bash
# WSL側（PCヘルパー・検索で使用）
~/venvs/music-sync-app/bin/pip install -U yt-dlp
```

Android端末内のDL（`ytdlp_flutter` パッケージ）はビルド時にバンドルされるため、
**更新にはパッケージのバージョン更新を含めたAPK再ビルドが必要**。多頻度で壊れたら
PC側だけ先に更新し、Android側は次のビルドで追従させる運用を推奨。

## 6. トラブル時のログ

- キュー監視: 標準エラー出力に `[queue]` 行で経過を出力
- 失敗理由は `queue/<request_id>.json` の `error` フィールドにも記録される
- MusicBrainz照合に失敗してもYouTubeの情報で曲登録は続行する（metadata_source=youtube）
