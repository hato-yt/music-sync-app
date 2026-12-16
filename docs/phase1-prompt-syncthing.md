# フェーズ1用 OpenCodeプロンプト（Syncthing版・コピペ用）

※ 保存状態モデルに関する歴史的注意: 本プロンプト作成時は「端末ごとの保存ID一覧の和集合」を想定していたが、**2026-12-16に操作履歴モデル（op_id/track_id/saved/updated_at、PC音声マスター保管役）へ改訂された**（`state-model-audit-2026-12-07.md`・正本spec v0.9 §4.3/§8 を参照）。以降の読み替えはそちらを正とすること。

仕様書は `~/workspace/music-sync-app/spec.md`（v0.3 Syncthing版）。雛形は `sync-folder-starter/` にある。
GitHub版の `phase1-prompt.md` と `sync-repo-starter/` は v0.3 で廃止されたので使わないこと。

```
仕様書 spec.md（v0.3）を正として、音楽同期アプリのフェーズ1を実装してください。


同期フォルダの雛形と tracks / playlists / state / queue のJSON形式確定のみ。
PCヘルパー・Chrome拡張・プレイヤー・Androidアプリの実装はまだ行わない。


1. sync-folder-starter/ の内容を確認し、spec.md の「同期フォルダ構成」「JSON形式」と
矛盾がないか検証する。矛盾があれば spec.md を修正するのではなく、指摘して止めること。
2. Syncthingの導入手順を出す（PC：Syncthing本体、Android：Syncthing-Forkのインストール、
デバイスIDでのペアリング、この雛形を共有フォルダにすること、ファイルバージョン管理
（シンプルな履歴）の有効化）。ペアリング等の操作自体は私が行うので、デバイスへの
設定変更やコマンド実行はしないこと。
3. tracks/<video_id>.json / playlists/<playlist_id>.json / state/<device_id>.json /
queue/<request_id>.json の各形式について、必須フィールド・任意フィールド・
バリデーション条件を spec.md に追記する形で提案する。既存の雛形ファイルの形式を
変える場合は、変更前後を明示すること。
   - added_by はGitHub版の「GitHubユーザー名」から、Syncthing版の識別子（デバイス名／
     設定した表示名）に変わる。何を使うかもここで決めること。
   - request_id の生成規則（一意になること）もここで決めること。
   - state/<device_id>.json については、保存状態の伝播ルール（保存はタップで手動決定、
     伝播ダウンロードは接続時のみ自動、オフラインの間に増えた分は手動）と、全体の
     保存セットが全端末分の和集合であることも形式と合わせて確認すること。
4. 曲ファイルの命名（audio/<video_id>.m4a）と、重複DL・同一曲の再追加時の扱いを決めて spec.md に追記する。
5. スマホ単体DL（Androidアプリ内蔵の yt-dlp でDL・変換・MusicBrainz照合・同期フォルダへの
書き込みまで完結）が tracks / state に書き込む際の手順も、フェーズ1の形式確定に含めること。
書き込み元がPCヘルパーでもAndroidアプリでも、形式と競合時の扱いが同じになるようにする。
6. 選択的ダウンロードの .stignore 管理ルールを決めること。保存セット外の曲を除外する
パターンの書き方、保存セットに入ったときの除外解除、両アプリが同時に書き換えた場合の
競合時の扱いを、spec.md に追記する形で提案する。雛形の .stignore.example と矛盾しないこと。
7. playlists の競合コピーが生えた場合の取り込みルール（新しい方を正とする）を、形式確定に含めること。


- 個人利用のみ。ストア公開・配布はしない。音源の保管はSyncthingの同期フォルダのみとし、共有機能（他者への送信・公開リンク発行等）は実装しない。
- 同期フォルダのパスやデバイス名などの設定はプログラムに埋め込まず、環境ごとに設定できること（完成後にシステムだけをビルド済みで友人と共有するため。音源・同期フォルダの中身・自分のデバイスIDや設定値は配布物に含めない）。
- 認証情報は同期フォルダに置かない。コードにも直書きしない。
- アプリ名は未決定のため、コード内の名称は仮名（AppName）で置き、後から置換できること。
```

## 手順（ユーザー側）
1. PCにSyncthing、AndroidにSyncthing-Forkを入れ、デバイスIDでペアリングする
2. `sync-folder-starter/` の中身をそのまま共有フォルダ（例：`music-sync`）にする
3. 上のプロンプトを OpenCode に貼る

## 旧GitHub版との対応（参考）
- `library.json`（1ファイル集約）→ `tracks/<video_id>.json`（1曲＝1ファイル）に分割
- `queue.json` → `queue/<request_id>.json`（1件＝1ファイル）
- `playlists.json` → `playlists/<playlist_id>.json`（1プレイリスト＝1ファイル）
- `state.json`（共有1ファイル）→ `state/<device_id>.json`（1端末＝1ファイル、和集合が保存セット）
