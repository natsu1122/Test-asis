@echo off
setlocal
title RustFox - Conectar Google
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Configurar-Google.ps1" %*
echo.
pause
endlocal
