# フェーズ7 報告書 — Android実機テスト(U1)とクラッシュ2件・メディアコントロール表示の修正

作成日: 2026-12-16
対象: フェーズ6残課題 U1（Android実機テスト）の実施で判明した下記3問題の診断・修正・実機検証。

1. 検索を実行するとアプリが即クラッシュ
2. 設定の「内蔵yt-dlpを更新」を実行するとアプリが即クラッシュ
3. Androidのメディアコントロール（通知・ロック画面・クイック設定・ヘッドセットボタン）に再生情報が表示されない

環境: Pixel 6a (bluejay) / Android 16 (API 36) / adbはワイヤレスデバッグ(ペア設定コード)で接続。
ツールチェーンはフェーズ5・6と同様にWSLの一時作業ディレクトリ配下へ再構築（Flutter 3.50.2 Linux / Temurin JDK17 / Android SDK platform 37.1・build-tools 36.0.0 / platform-tools 37.0.3）。

---

## 1. クラッシュの根本原因（adb logcatで確定）

`adb logcat -b crash` のスタックトレースと前回ビルドの `build/app/outputs/mapping/release/mapping.txt` でレイトレースした結果:

| 難読化名 | 実クラス |
|---|---|
| kd0 | `MainActivity$$ExternalSyntheticLambda1`（検索executor内のラムダ） |
| xe1 | `com.yausername.youtubedl_android.YoutubeDL` |
| qf1 | `org.apache.commons.compress.archivers.zip.ZipFile` |
| pu | `org.apache.commons.compress.archivers.zip.ExtraFieldUtils` |
| e5 | `org.apache.commons.compress.archivers.zip.AsiExtraField` |

```
FATAL EXCEPTION: pool-4-thread-1
java.lang.ExceptionInInitializerError
Caused by: java.lang.RuntimeException: class e5 is not a concrete class
    at pu.<clinit>  (ExtraFieldUtilsの静的初期化)
```

### 原因の連鎖

1. **AGP 9系は `buildTypes.release` に明示指定がないと R8 縮小/難読化がデフォルトで有効**（フェーズ6ビルド時、知らずに有効になっていた。スタックに `r8-map-id-…` が残っていたことで確定）。
2. youtubedl-android (`io.github.junkfood02:0.18.1`) は **consumer keep ルールを一切同梱していない**ため、R8の最適化が commons-compress の `ExtraFieldUtils.<clinit>`（zip拡張フィールドの静的レジストリ）を破壊（登録クラス `AsiExtraField` が具象クラスと判定されなくなる）。
3. 検索・yt-dlp更新・端末内DLのいずれも最初に通る `YoutubeDL.init()`（同梱Python/FFmpegのzip展開）で `ZipFile` が触られ `<clinit>` が失敗 → `ExceptionInInitializerError` は **Error系であり `catch (Exception)` をすり抜ける** → プールスレッドが未捕捉のまま死にプロセス全体が即終了。「ボタンを押してすぐ落ちる」観測と完全一致。

なお、DLが「進むように見えた」のは キュー経由(PCに任せる) の操作で、エンジン初期化を通らない経路だったため。

## 2. メディアコントロール非表示の原因

実装（`JustAudioBackground.init` / `AudioServiceActivity` / `MediaItem`タグ / Manifestのservice+receiver）は全て揃っていたが、**Android 13以降必須の `POST_NOTIFICATIONS` ランタイム許可を一度もリクエストしていなかった**。実機で `dumpsys notification` の `importance=NONE` と `granted=false` を確認（権限未許可では MediaStyle通知もロック画面も抑制される。参考: Android 13の通知権限変更）。

## 3. 修正内容

| ファイル | 修正 |
|---|---|
| `player/android/app/build.gradle.kts` | release に `isMinifyEnabled = false` + `isShrinkResources = false` を明示。**AGPデフォルト変更への恒久対策** |
| `player/android/app/proguard-rules.pro`（新規） | youtubedl-android / commons-compress / jackson / commons-io のkeepルール。minify無効時は不活性だが、将来再有効化した際の防護 |
| `player/android/.../MainActivity.kt` | `catch (Exception)` → **`catch (Throwable)`**（Error系もDartへエラーとして返す）、`result` 二重応答防止(AtomicBoolean)、logcatタグ `MusicSyncYtdlp`、durationを `optDouble` 化（小数点以下も維持） |
| `player/lib/services/search_service.dart` | Android検索に5分タイムアウト（初回エンジン展開の長時間化に備えUIを必ず復帰させる） |
| `player/lib/ui/search_page.dart` | 検索中カード表示。Android初回は「内蔵エンジンを準備しています。初回のみ数分かかる場合があります…」 |
| `player/lib/ui/settings_page.dart` | 更新フローから冗長な `Ytdlp.init()` を削除（プラグインのupdateが内部でensureInitするため二重更新だった）+ 5分タイムアウト。**「メディアコントロール」カード追加**（通知権限の確認ボタン、拒否時は `openAppSettings()` へ誘導 — サイドロードアプリは権限ダイアログがOSに抑制される場合があるため） |
| `player/lib/services/player_service.dart` | 初回再生時に `Permission.notification.request()` を一度だけ実行 |
| `player/lib/services/download_service.dart` | ジャケット取得失敗で曲を失うことを廃止（警告表示してサムネ無しで続行）。track JSON の `thumbnail_url` によりUI表示は保たれる |

検証: `flutter analyze` 指摘0 / `flutter test` 49件全緑。
ビルド後のDEXに `r8-map-id` が無いこと・`com.yausername.youtubedl_android.YoutubeDL` クラス名が可読であることを確認（R8無効化の反映確認）。

## 4. 実機検証結果（ユーザー操作・全項目確認済み）

| # | 項目 | 結果 |
|---|---|---|
| V1 | 検索（初回エンジン準備→結果表示） | **PASS** |
| V2 | 設定「内蔵yt-dlpを更新」完了表示 | **PASS** |
| V3 | URL追加→端末内DL→ライブラリ反映 | **PASS** |
| V4 | 再生開始時の通知権限ダイアログ→許可後、通知・ロック画面・クイック設定に曲名/アートワーク/コントロール表示、ヘッドセットボタン操作 | **PASS** |

adb裏付け: `POST_NOTIFICATIONS: granted=true (USER_SET)` / `dumpsys media_session` に `com.example.music_sync_player` のアクティブセッション / **修正版インストール後のクラッシュバッファ空**（テスト中クラッシュ0）。

## 5. 配布物

ローカルの `apk-output/` の3APK（arm64-v8a 68.6MB / armeabi-v7a 61.5MB / x86_64 71.8MB）を修正済みソースのビルドで更新、`SHA256SUMS.txt` 再生成。旧ハッシュはフェーズ6のものと置換。

## 6. 残課題・既知の制限

| # | 項目 | 対応 |
|---|---|---|
| R1 | 通知・ヘッドセットの前曲/次曲が `PlayerService.next()/previous()`（シャッフル折返しの並べ替え処理）を通らず、プレイヤー素通しの seekToNext/seekToPrevious になる。シャッフルONでキュー末尾の「次」が折返さない | 影響軽微（自動再生の曲末処理は折返す）。必要になったらカスタムAudioHandler化 |
| R2 | Windows版バイナリは今回のDart変更（全てAndroid分岐）を含まない旧ビルドのまま | 動作影響なし。次回のWindowsビルド時に自然に解消 |
| R3 | 一時ディレクトリのツールチェーンはWSL再起動で消滅するため、次回ビルド時に再取得が必要 | `local.properties` はWSLビルド用のLinuxパス（一時SDKの `flutter`・`android-sdk`）を指している。Windows側Android Studioで開く際は `flutter.sdk` をWindowsのFlutter SDKパスへ戻すこと |
| R4 | 初回エンジン準備中にアプリをバックグラウンドへ回すとOS凍結で長引く可能性 | 検証中に発生せず。継続観察 |
