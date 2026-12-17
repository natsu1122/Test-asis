@echo off
setlocal
title RustFox + LFM3 - Instalador
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Instalar.ps1" %*
echo.
pause
endlocal
