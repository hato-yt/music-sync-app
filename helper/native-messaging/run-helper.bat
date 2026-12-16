@echo off
setlocal
set "HELPER_PY=python3"
if exist "%~dp0helper-python.txt" set /p HELPER_PY=<"%~dp0helper-python.txt"
for %%i in ("%~dp0..") do set "HELPER_DIR=%%~fi"
if /i "%~1"=="--check" (set "HELPER_ARGS=--check") else (set "HELPER_ARGS=--native-messaging")
wsl.exe --cd "%HELPER_DIR%" --exec %HELPER_PY% helper.py %HELPER_ARGS%
endlocal
