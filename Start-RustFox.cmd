@echo off
setlocal
title RustFox - Iniciar
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Iniciar.ps1" %*
if errorlevel 1 (
  echo.
  echo Hubo un error. Revisa la carpeta logs o ejecuta Diagnostico.ps1.
  pause
) else (
  timeout /t 4 >nul
)
endlocal
