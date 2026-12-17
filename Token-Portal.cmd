@echo off
setlocal
title RustFox - Token del portal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Mostrar-TokenPortal.ps1" %*
echo.
pause
endlocal
