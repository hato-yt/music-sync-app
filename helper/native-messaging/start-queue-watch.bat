@echo off
rem Queue watch mode: keeps running in this window and processes queue/*.json.
rem Stop with Ctrl+C. See helper-python.txt to change the WSL-side python path.
setlocal
set "HELPER_PY=python3"
if exist "%~dp0helper-python.txt" set /p HELPER_PY=<"%~dp0helper-python.txt"
for %%i in ("%~dp0..") do set "HELPER_DIR=%%~fi"
wsl.exe --cd "%HELPER_DIR%" --exec %HELPER_PY% helper.py --queue-watch
endlocal
