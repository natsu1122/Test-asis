@echo off
setlocal
title RustFox - Detener
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Iniciar.ps1" -Detener
timeout /t 3 >nul
endlocal
