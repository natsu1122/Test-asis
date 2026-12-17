@echo off
setlocal
title RustFox - Ajustar herramientas
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Ajustar-Herramientas.ps1" %*
echo.
pause
endlocal
