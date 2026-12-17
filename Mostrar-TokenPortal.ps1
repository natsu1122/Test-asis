<#
.SYNOPSIS
  Copia al portapapeles el token de acceso al portal (no lo imprime). -Mostrar lo imprime. -Rotar genera uno nuevo.
#>
param([switch]$Mostrar, [switch]$Rotar)

. (Join-Path $PSScriptRoot 'Comun.ps1')
$Raiz = Get-RaizInstalacion
$ruta = Join-Path $Raiz 'secretos\portal-token.dpapi'
$cfg  = Join-Path $Raiz 'home\config.toml'

if ($Rotar) {
    $c = Read-Host 'Esto invalida todas las sesiones abiertas del portal. Escribe ROTAR para continuar'
    if ($c -ne 'ROTAR') { Write-Host 'Cancelado.'; return }
    $estabaActivo = @(Get-ProcesoRustFox $Raiz).Count -gt 0
    if ($estabaActivo) { [void](Stop-RustFoxLimpio $Raiz) }
    $nuevo = New-TokenAleatorio 32
    $hash = Get-Sha256Hex $nuevo
    $txt = Get-Content $cfg -Raw -Encoding UTF8
    if ($txt -notmatch '(?m)^token_sha256\s*=\s*"[0-9a-fA-F]{64}"') { throw 'No se encontró token_sha256 en config.toml.' }
    Copy-Item $cfg "$cfg.bak" -Force
    $txt = [regex]::Replace($txt, '(?m)^token_sha256\s*=\s*"[0-9a-fA-F]{64}"', ('token_sha256 = "' + $hash + '"'))
    Write-ArchivoUtf8SinBom $cfg $txt
    Save-TokenPortal $ruta $nuevo
    Write-Host 'Token rotado.' -ForegroundColor Green
    if ($estabaActivo) { & (Join-Path $PSScriptRoot 'Iniciar.ps1') }
}

$t = Get-TokenPortal $ruta
if (-not $t) { throw "No hay token guardado en $ruta" }
if ($Mostrar) { Write-Host $t }
else {
    Set-Clipboard -Value $t
    Write-Host 'Token copiado al portapapeles. Pégalo en http://127.0.0.1:8090 (el portapapeles se limpiará en 60 s).' -ForegroundColor Green
    Start-Sleep -Seconds 60
    try { if ((Get-Clipboard -Raw).Trim() -eq $t) { Set-Clipboard -Value ' ' } } catch { }
}
