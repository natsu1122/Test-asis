@echo off
setlocal
title RustFox - Diagnostico
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Diagnostico.ps1" %*
echo.
pause
endlocal
