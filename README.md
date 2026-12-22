# Music Sync App（仮名）

YouTubeで見つけた曲を個人利用の範囲でダウンロードし、SyncthingでPCとAndroid端末の間だけに同期して再生するアプリです。

## 構成

- `player/`：Flutter製プレイヤー（Windows・Android共通）
- `helper/`：Python製PCヘルパー（yt-dlp・ffmpeg・MusicBrainz照合など）
- `extension/`：Chrome拡張機能（Manifest V3）
- `sync-folder-starter/`：Syncthing同期フォルダの雛形
- `docs/spec.md`：仕様書（実装判断はこれを正とする）
- `docs/syncthing-setup.md`：Syncthing導入手順

## セットアップ

各ディレクトリの `README.md` と `docs/syncthing-setup.md` を参照してください。

## 注意

音源・同期フォルダの実データ・`config.json`・認証情報・ビルド成果物はリポジトリに含めません。
