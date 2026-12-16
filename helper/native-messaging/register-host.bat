@echo off
setlocal EnableExtensions
set "HOST_NAME=com.appname.helper"
set "DEFAULT_EXTENSION_ID=oomkgdchflllpggkadhkimjfgcpmnfpl"
set "DEFAULT_PY=/home/user/venvs/music-sync-app/bin/python"

if "%~1"=="" (set "EXT_ID=%DEFAULT_EXTENSION_ID%") else (set "EXT_ID=%~1")

echo === Native Messaging ホストの登録（Chrome） ===
echo 拡張機能ID: %EXT_ID%

set "NM_DIR=%~dp0"

if not exist "%NM_DIR%helper-python.txt" (
  (echo %DEFAULT_PY%)>"%NM_DIR%helper-python.txt"
  echo helper-python.txt を作成しました: %DEFAULT_PY%
  echo WSL側のPythonが別パスの場合は helper-python.txt を編集してください
)

echo 依存・設定の確認中...
call "%NM_DIR%run-helper.bat" --check
if errorlevel 1 (
  echo 警告: 確認が失敗しました。上の出力を確認してください。登録は続行します。
) else (
  echo 確認OK
)

powershell -NoProfile -Command "$ErrorActionPreference='Stop'; $id=$env:EXT_ID; $dir=$env:NM_DIR; if($id -notmatch '^[a-p]{32}$'){ Write-Host ('拡張機能IDが不正です（英小文字32桁 a-p）: '+$id); exit 1 }; $launcher=$dir+'run-helper.bat'; $launcherJson=$launcher.Replace('\','\\'); $t=[IO.File]::ReadAllText($dir+'manifest-template.json'); $t=$t.Replace('___HOST_LAUNCHER_PATH___',$launcherJson).Replace('___EXTENSION_ID___',$id); [IO.File]::WriteAllText($dir+'com.appname.helper.json',$t,(New-Object Text.UTF8Encoding($false))); Write-Host ('作成しました: '+$dir+'com.appname.helper.json')"
if errorlevel 1 (
  echo エラー: マニフェストの生成に失敗しました
  exit /b 1
)

reg add "HKCU\Software\Google\Chrome\NativeMessagingHosts\%HOST_NAME%" /ve /t REG_SZ /d "%NM_DIR%com.appname.helper.json" /f >nul
if errorlevel 1 (
  echo エラー: レジストリ登録に失敗しました
  exit /b 1
)

echo 登録しました: HKCU\Software\Google\Chrome\NativeMessagingHosts\%HOST_NAME%
echo 次の手順:
echo   1. chrome://extensions で拡張機能のIDが %EXT_ID% と一致しているか確認
echo   2. YouTubeの動画ページで拡張機能を開き「PCへ取り込む」を押す
