@echo off
setlocal
title RustFox - Autorizar Google
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Autorizar-Google.ps1" %*
echo.
pause
endlocal
