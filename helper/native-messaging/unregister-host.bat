@echo off
setlocal
set "HOST_NAME=com.appname.helper"

reg query "HKCU\Software\Google\Chrome\NativeMessagingHosts\%HOST_NAME%" >nul 2>&1
if errorlevel 1 (
  echo 登録が見つかりません: HKCU\Software\Google\Chrome\NativeMessagingHosts\%HOST_NAME%
  exit /b 0
)

reg delete "HKCU\Software\Google\Chrome\NativeMessagingHosts\%HOST_NAME%" /f >nul
if errorlevel 1 (
  echo エラー: レジストリの削除に失敗しました
  exit /b 1
)

echo 登録を解除しました: HKCU\Software\Google\Chrome\NativeMessagingHosts\%HOST_NAME%
echo 生成ファイルは残ります: com.appname.helper.json / helper-python.txt / run-helper.bat
echo 必要ならエクスプローラーで手動削除してください
