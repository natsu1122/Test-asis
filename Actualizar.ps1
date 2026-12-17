<#
.SYNOPSIS
  Actualiza el binario de RustFox sin tocar memoria, configuración ni credenciales.
.DESCRIPTION
  Descarga la última versión de GitHub Releases, muestra su SHA-256 y espera tu confirmación explícita.
  Antes de reemplazar nada hace copia de seguridad del binario y de config.toml + base de datos.
  Si la nueva versión no arranca, restaura automáticamente la anterior.
.PARAMETER Version
  Versión concreta (por ejemplo 1.0.11). Por defecto, la última publicada.
#>
param([string]$Version = '')

. (Join-Path $PSScriptRoot 'Comun.ps1')
$Raiz = Get-RaizInstalacion
$BinDir = Join-Path $Raiz 'bin'; $ExePath = Join-Path $BinDir 'rustfox.exe'
[void](Initialize-Log (Join-Path $Raiz 'logs') 'actualizacion')

try {
    if (-not (Test-Path $ExePath)) { Stop-Con 'No hay instalación. Ejecuta Instalar.cmd.' }
    $actual = ((& $ExePath --version 2>&1 | Out-String).Trim() -split '\s+')[-1]
    Info "Versión instalada: $actual"

    if (-not $Version) {
        $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/chinkan/RustFox/releases/latest' -Headers @{ 'User-Agent' = 'RustFoxLFM3-Actualizar' } -TimeoutSec 30
        $Version = ([string]$rel.tag_name).TrimStart('v')
    }
    Info "Versión objetivo: $Version"
    if ($Version -eq $actual) { Ok 'Ya tienes esa versión.'; return }

    $url = "https://github.com/chinkan/RustFox/releases/download/v$Version/rustfox-v$Version-x86_64-pc-windows-msvc.zip"
    $tmp = Join-Path $env:TEMP ("rustfox-upd-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        $zip = Join-Path $tmp 'r.zip'
        Info "Descargando $url"
        Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing -TimeoutSec 600
        $h = Get-ArchivoSha256 $zip
        Write-Host "  SHA-256 del ZIP descargado: $h"
        Write-Host '  GitHub no publica sumas oficiales para estos ZIP: compárala con otra fuente de confianza si puedes.' -ForegroundColor Yellow
        Write-Host '  Los binarios de Windows de RustFox no están firmados (SmartScreen puede avisar).' -ForegroundColor Yellow
        $c = Read-Host "  Escribe ACTUALIZAR para instalar la versión $Version"
        if ($c -ne 'ACTUALIZAR') { Write-Host 'Cancelado. No se cambió nada.'; return }

        Expand-Archive -Path $zip -DestinationPath (Join-Path $tmp 'x') -Force
        $nuevo = Join-Path $tmp 'x\rustfox.exe'
        if (-not (Test-Path $nuevo)) { Stop-Con 'El ZIP no contiene rustfox.exe.' }

        # Copias de seguridad
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $bk = Join-Path $Raiz "backups\$stamp"
        New-Item -ItemType Directory -Path $bk -Force | Out-Null
        $estabaActivo = @(Get-ProcesoRustFox $Raiz).Count -gt 0
        if ($estabaActivo) { [void](Stop-RustFoxLimpio $Raiz); Start-Sleep -Seconds 1 }
        Copy-Item $ExePath (Join-Path $bk 'rustfox.exe.anterior') -Force
        Copy-Item (Join-Path $Raiz 'home\config.toml') (Join-Path $bk 'config.toml') -Force
        foreach ($f in 'rustfox.db', 'rustfox.db-wal', 'rustfox.db-shm') {
            $fp = Join-Path $Raiz "home\$f"; if (Test-Path $fp) { Copy-Item $fp (Join-Path $bk $f) -Force }
        }
        Ok "Copia de seguridad en $bk"

        Copy-Item $nuevo $ExePath -Force
        Unblock-File -Path $ExePath -ErrorAction SilentlyContinue
        $p = Start-RustFoxOculto $Raiz
        $arranco = $false
        for ($i = 0; $i -lt 60; $i++) { Start-Sleep -Seconds 1; if ($p.HasExited) { break }; if (Test-PuertoPortal 8090) { $arranco = $true; break } }
        if ($arranco) { Ok "RustFox $Version en marcha. Tu memoria y configuración se conservaron." }
        else {
            Fail 'La nueva versión no arrancó. Restaurando la anterior...'
            [void](Stop-RustFoxLimpio $Raiz)
            Copy-Item (Join-Path $bk 'rustfox.exe.anterior') $ExePath -Force
            Copy-Item (Join-Path $bk 'config.toml') (Join-Path $Raiz 'home\config.toml') -Force
            [void](Start-RustFoxOculto $Raiz)
            Stop-Con 'Se restauró la versión anterior. Revisa los registros.'
        }
    } finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
} catch {
    Write-Host "  $(Hide-Secretos $_.Exception.Message)" -ForegroundColor Red
    exit 1
}
