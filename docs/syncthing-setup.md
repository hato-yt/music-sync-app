# Syncthing 導入手順書（AppName v0.3）

前提: 本書の操作はすべて利用者が行う。AppName（アプリ側）からデバイスの設定変更・コマンド実行は行わない。

## 1. PC（Windows）へ Syncthing 本体を導入

### 方法A: winget（推奨）

PowerShell / Windows Terminal で:

```
winget install --id BillStewart.SyncthingWindowsSetup -e
```

- Syncthing Windows Setup: 本体を公式リリースから自動ダウンロードし、ログオン時の自動起動をスケジュール登録するインストーラー

### 方法B: 手動インストール

- Syncthing Windows Setup: https://github.com/Bill-Stewart/SyncthingWindowsSetup/releases/latest
- または公式ベース配布（zipを展開して `syncthing.exe` を起動）: https://syncthing.net/downloads/

### 導入後の確認

1. ブラウザで Web GUI を開く: `http://127.0.0.1:8384`
2. 「操作 → ID を表示」で**デバイスID**（7桁×7組の英数字）を確認できる（QRコード表示あり）
3. ログオン時に自動起動する（方法Aの既定）。手動起動でも可

## 2. Android へ Syncthing-Fork を導入

1. F-Droid クライアントを導入（未導入なら https://f-droid.org から APK を取得してインストール）
2. F-Droid で **Syncthing-Fork**（パッケージ名 `com.github.catfriend1.syncthingfork`）を検索してインストール
   - ※公式の Syncthing-Android は配信終了しているため、フォーク版（F-Droid）を使う
3. 必須設定:
   - **バッテリー最適化の除外**: Android設定 → アプリ → Syncthing-Fork → 電池 → 「無制限／最適化しない」（これをしないとバックグラウンド同期が止まる）
   - ファイル／メディア権限を許可
   - 通知権限を許可

## 3. デバイスIDでのペアリング

1. PC: Web GUI「操作 → ID を表示」でデバイスID（QR）を表示
2. Android: 「デバイス」タブ → 「＋」 → QRコードをスキャン（またはIDを手入力） → 名前を付けて保存
3. PC側で相手を追加: Web GUI 右下「デバイスを追加」に Android のデバイスIDを入力して保存
   - Syncthing-Fork 側に「新しいデバイスを追加しますか？」通知が出るので、片側追加＋承認でも成立する
4. 両端末の「デバイス」一覧にお互いが表示され「接続済み」になればOK（同一Wi-Fiだと速い）

## 4. sync-folder-starter を共有フォルダにする

1. PC に共有フォルダ用ディレクトリを作成（例: `D:\Syncthing\music-sync`）
2. `sync-folder-starter/` の**中身**をそのディレクトリへコピー
3. PC の Web GUI で「フォルダを追加」:
   - フォルダラベル: `music-sync`（任意の名前）
   - フォルダのパス: `D:\Syncthing\music-sync`
   - 種類: **送受信（Send & Receive）**
   - 共有先: Android のデバイスにチェック
4. Android 側で「フォルダを共有しますか？」通知 → 「追加」:
   - 保存先パスを選択（例: 内部ストレージ `music-sync`）
   - 種類: **送受信（Send & Receive）**
   - フォルダIDは提案されたものをそのまま使用
5. 両端末でフォルダが「最新の状態（Up to Date）」になれば同期完了

## 5. ファイルバージョン管理（シンプルな履歴）の有効化

- PC（Web GUI）: フォルダ → 編集 → 「ファイルバージョン管理」→ **シンプルなファイルバージョン管理** を選び、保持バージョン数 = `5`
- Android（Syncthing-Fork）: フォルダ → 編集 → バージョン管理 → 同じく **シンプル**、保持 = `5`
- 旧バージョンは各端末の `.stVersions/` に保存される。競合取り込み（spec.md §10）や誤削除からの復元に使われるため、**最低限PC側での有効化を推奨**

## 6. .stignore の設定（選択的ダウンロード）

- `.stignore` は同期されないため、**各端末で個別に作る**
- 共有フォルダ直下の `.stignore.example` を `.stignore` にリネーム（またはコピー）する
- **PC側では `/audio/**` の1行を削除してから使うこと**（PCは音声マスターの保管役のため音声を既定除外しない。spec.md §9.2）。Android側は初期状態で `/audio/**` が全除外となる（取得対象が無いため正しい動作）
- アプリ実装後は AppName が管理ブロックを自動生成・更新する（spec.md §9）

### Androidで保存を外した曲の音声を自動削除する場合

Android端末のSyncthingのWeb GUIで「操作」「設定」「GUI」の順に開き、この端末のAPIキーをMusicSyncの設定欄「この端末のSyncthing APIキー」に入力します。キーは同期フォルダ外のアプリ専用設定に保存します。PCのキーは使いません。

MusicSyncは端末内の `http://127.0.0.1:8384` にのみ問い合わせます。保存を外してから90秒以上経過し、Syncthingが除外を反映し、他端末のコピーを確認できた時点でAndroidの音声を削除します。キーを空欄にした場合や確認できない場合も、保存取消は共有され、端末の音声は残ります。再保存すると削除予約は取り消されます。

## 7. 確認チェックリスト

- [ ] 両端末の「デバイス」にお互いが表示され、接続できる
- [ ] music-sync フォルダが両端末で「最新の状態」
- [ ] 各端末に `.stignore` がある（.stignore.example をコピーしたもの）
- [ ] シンプルな履歴が有効（最低限PC側）
- [ ] `.stfolder/` が存在する（消すと Syncthing がフォルダを「存在しない」と判断して停止する）

## 8. トラブル時

| 症状 | 対処 |
|---|---|
| 同期が進まない | 両端末が同一LAN / グローバル発見・リレーが有効か。ファイアウォールで TCP 22000・UDP 21027 を許可 |
| Androidで同期が勝手に止まる | バッテリー最適化の除外を確認（§2-3） |
| `*.sync-conflict-*` ファイルが発生 | アプリ実装後は自動取り込み（spec.md §10）。手動で確認する場合は「新しい方を正」 |
