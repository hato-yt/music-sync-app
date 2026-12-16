# AppName Chrome拡張機能（フェーズ3）

YouTubeの動画ページで拡張機能を開き、**「PCへ取り込む」** ボタンを押すと、Chrome拡張機能 → Native Messaging → PCヘルパー（WSL側）の経路で DL→M4A変換→MusicBrainz照合→同期フォルダ書き込み が実行されます。

- 個人利用限定（spec.md §1）
- 対象は `youtube.com/watch` / `youtu.be/<id>` / `youtube.com/shorts/<id>` の**単曲**のみ。プレイリスト一括は対象外

## 1. セットアップ手順

### 1.1 拡張機能をChromeに読み込む

1. Chromeで `chrome://extensions` を開く
2. 右上の **「デベロッパーモード」** をON
3. **「パッケージ化されていない拡張機能を読み込む」** → この `extension` フォルダを選択

### 1.2 拡張機能のIDを確認する

`chrome://extensions` の拡張機能カードにある **「ID:」** の文字列（英小文字32桁）が拡張機能のIDです。

このプロジェクトでは `manifest.json` に `key` を埋め込み済みのため、**IDはどの環境・どのパスで読み込んでも `oomkgdchflllpggkadhkimjfgcpmnfpl` に固定されます**（keyは`dev-extension-key.pem`から生成した公開鍵）。

### 1.3 Native Messaging ホストを登録する

1. エクスプローラーで `helper\native-messaging\` を開く
2. **`register-host.bat`** をダブルクリック実行（引数なしでOK。IDが `oomkgdchflllpggkadhkimjfgcpmnfpl` 以外の場合は `register-host.bat <実際のID>` のように引数で渡す）
3. 完了メッセージが出ればOK。Chromeの再起動は通常不要です

登録内容は `HKCU\Software\Google\Chrome\NativeMessagingHosts\com.appname.helper`（レジストリ値 → `native-messaging\com.appname.helper.json`）。**HKCU配下のみなので管理者権限は不要**です。

解除は `helper\native-messaging\unregister-host.bat` を実行します。

### 1.4 動作確認

1. YouTubeの任意の動画ページを開く
2. ツールバーの拡張機能アイコン（パズルのピース → AppName）をクリック
3. **「PCへ取り込む」** を押す → 進捗（段階とパーセント）が表示され、完了後に同期フォルダの `tracks/` `audio/` `thumbs/` に3ファイルが揃う
4. 同じ動画で再度押すと「既にあります」とスキップされる（spec §6.2）

## 2. 拡張機能のIDに関する注意（開発者モード）

**Native Messaging は `allowed_origins` で拡張機能IDをチェックします。IDが合わないと接続は「拒否（forbidden）」になります。**

- 通常、開発者モード（パッケージ化されていない読み込み）のIDは **読み込みパスから決まり、パスが変わればIDも変わります**。しかし本拡張機能は `manifest.json` に `key` を埋めてあるため、**IDは常に `oomkgdchflllpggkadhkimjfgcpmnfpl` で固定**され、この問題は起きません
- 以下の場合はIDが変わるため、`register-host.bat <新しいID>` を再実行してください:
  - `manifest.json` の `key` を削除・差し替えた（`dev-extension-key.pem` を失ってkeyを再生成した場合を含む）
  - `key` の無い独自コピーを読み込んだ
- IDの確認場所: `chrome://extensions` → 拡張機能カードの「ID:」（詳細画面にも表示されます）
- ID不一致で接続拒否になった場合、ポップアップには「ヘルパーへのアクセスが拒否されました…」と表示されます

## 3. 前提（PC側）

- WSL（Ubuntu）でフェーズ2と同じPython環境（依存: yt-dlp / musicbrainzngs / requests）が使えること
- `helper\config.json` が設定済みであること（ヘルパーを一度CLI実行していれば作成済み）
- ランチャー `run-helper.bat` はWSL側のPythonパスを `native-messaging\helper-python.txt` から読み込みます。このファイルは `register-host.bat` が既定値（`/home/user/venvs/music-sync-app/bin/python`）で自動生成します。**WSL側のPythonが別パスの場合は `helper-python.txt` を編集してください**（ファイルが無い場合は素の `python3` にフォールバックします）
- 初回クリック時はWSLの起動を伴うため数秒待つことがあります
- `python3 helper/helper.py --check`（WSL側）で依存・設定の事前確認ができます

## 4. 仕様上の制限

- **処理中はポップアップを閉じないでください。** ポップアップを閉じるとNative Messagingのポートが切断され、ヘルパー処理が中断されます（進捗表示も消えます）
- ポップアップを開いたままなら二重クリックは無効化されますが、**ポップアップを開き直して別動画を連続投入するとヘルパーが並列起動します**（1つずつ実行を推奨。重複DL防止の最終関門はspec §6.2のDL前判定です）
- 「キューに追加のみ」ボタンはフォールバック（§5）で、`queue/<request_id>.json` にリクエストを残します。処理は `helper\native-messaging\start-queue-watch.bat`（`helper.py --queue-watch`）で行います

## 5. フォールバック（キュー）について

ヘルパーと直接通信せずリクエストだけを残す方式として、**「ヘルパーの軽量モードで queue 書き込みだけを行う」** を実装しています:

- 拡張機能 → `{type: "enqueue", url}` → ヘルパーは `queue/<request_id>.json`（spec §4.4 形式・§5.3のrequest_id・§4.4-1の重複確認込み）を書き込み、即座に `{type: "queued", request_id}` を返します
- 同一URL（または同一video_id）の `requested` / `processing` が既にある場合は新規作成せず `{type: "duplicate", request_id}` を返します
- キューの処理側（ヘルパーのキュー監視モード、§4.4-2〜4の引受・10分ルール・done/failed更新・7日後削除）は**フェーズ4で実装済み**です。`start-queue-watch.bat` を起動しておくと投入されたリクエストを自動処理します

## 6. トラブルシュート

| 症状 | 対処 |
|---|---|
| 「ヘルパーが登録されていません」 | `register-host.bat` を未実行。実行しても直らない場合は `chrome://extensions` のIDと登録バッチのIDを突き合わせる |
| 「アクセスが拒否されました」 | 拡張機能IDが `allowed_origins` と不一致。`register-host.bat <ID>` を再実行 |
| 「起動した途中で終了しました」 | コマンドプロンプトで `helper\native-messaging\run-helper.bat` を手動実行してエラーを確認（依存不足ならWSL側で `pip install yt-dlp musicbrainzngs requests`）。`helper-python.txt` のPythonパスも確認 |
| 進捗が出ない／急に切れる | 処理中にポップアップを閉じていないか。初回はWSL起動に数秒かかる |
| 登録状況の確認 | `reg query HKCU\Software\Google\Chrome\NativeMessagingHosts\com.appname.helper`（表示されたパスのJSONにIDが入っている） |
