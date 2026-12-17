@echo off
setlocal
title RustFox - Actualizar
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Actualizar.ps1" %*
echo.
pause
endlocal
