<#
.SYNOPSIS
  Genera un informe de diagnóstico (sin secretos) en <instalación>\logs\diagnostico-<fecha>.txt
.PARAMETER ProbarModelo
  Además ejecuta las pruebas completas del modelo (tarda varios minutos en CPU).
#>
param([switch]$ProbarModelo)

. (Join-Path $PSScriptRoot 'Comun.ps1')
$Raiz = Get-RaizInstalacion
$logs = Join-Path $Raiz 'logs'
[void](Initialize-Log $logs 'diagnostico')
$informe = Join-Path $logs ("diagnostico-{0}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$lineas = New-Object System.Collections.ArrayList
function L([string]$t) { [void]$lineas.Add((Hide-Secretos $t)); Write-Host (Hide-Secretos $t) }
function Chk([bool]$ok, [string]$texto) { if ($ok) { L "  [OK]    $texto" } else { L "  [REVISAR] $texto" } }

L "== Diagnóstico RustFox-LFM3  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
L "Instalación: $Raiz"

L ""; L "-- Sistema"
$os = Get-CimInstance Win32_OperatingSystem
$cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
L ("Windows: {0} (build {1}), {2}" -f $os.Caption, $os.BuildNumber, $os.OSArchitecture)
L "CPU: $cpu"
L ("RAM total: {0:N1} GB, libre ahora: {1:N1} GB" -f ($os.TotalVisibleMemorySize / 1MB), ($os.FreePhysicalMemory / 1MB))
$drv = (Get-Item $Raiz -ErrorAction SilentlyContinue)
if ($drv) { L ("Espacio libre en la unidad de la instalación: {0:N1} GB" -f ($drv.PSDrive.Free / 1GB)) }

L ""; L "-- Ollama"
$ex = Find-OllamaExe
Chk ([bool]$ex) "ollama.exe encontrado: $ex"
$apiVer = Get-OllamaApiVersion
Chk ([bool]$apiVer) "API en 127.0.0.1:11434 (versión: $apiVer)"
if ($apiVer) {
    foreach ($m in @($script:ModeloBase, $script:ModeloPerfil, $script:ModeloEmbedding)) { Chk (Test-ModeloInstalado $m) "Modelo instalado: $m" }
    try {
        $ps = Invoke-RestMethod -Uri "$script:OllamaUrl/api/ps" -TimeoutSec 5
        foreach ($m in @($ps.models)) { L ("Cargado en RAM: {0}  ({1:N0} MB RAM, {2:N0} MB VRAM)" -f $m.name, ($m.size / 1MB), ($m.size_vram / 1MB)) }
        if (@($ps.models).Count -eq 0) { L 'Ningún modelo cargado ahora (normal tras inactividad).' }
    } catch { L "No se pudo consultar /api/ps: $($_.Exception.Message)" }
}

L ""; L "-- RustFox"
$exe = Join-Path $Raiz 'bin\rustfox.exe'
Chk (Test-Path $exe) "Binario presente: $exe"
if (Test-Path $exe) {
    $h = Get-ArchivoSha256 $exe
    Chk ($h -eq $script:RustFoxExeSha256) ("SHA-256 coincide con la versión fijada $script:RustFoxVersion (si actualizaste con Actualizar.ps1, es normal que no coincida)")
    L ("Versión: " + (& $exe --version 2>&1 | Out-String).Trim())
}
$procs = @(Get-ProcesoRustFox $Raiz)
Chk ($procs.Count -gt 0) "Proceso en ejecución"
foreach ($p in $procs) { L ("  PID {0}, RAM {1:N0} MB, CPU acumulada {2:N0} s" -f $p.Id, ($p.WorkingSet64 / 1MB), $p.CPU) }
$ol = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'ollama*' })
$mbOl = 0; foreach ($x in $ol) { $mbOl += $x.WorkingSet64 / 1MB }
L ("RAM de procesos Ollama: {0:N0} MB" -f $mbOl)

L ""; L "-- Permisos de la carpeta de instalación"
try { (& icacls.exe $Raiz 2>&1) | ForEach-Object { L ("  " + $_) } } catch { L "  No se pudieron leer." }
L "Ejecutando como administrador: $(Test-EsAdministrador)"

L ""; L "-- Portal"
Chk (Test-PuertoPortal 8090) 'http://127.0.0.1:8090 responde'
$esc = @(Get-EscuchaPortal 8090)
foreach ($e in $esc) { L ("  Escucha en {0}:{1}" -f $e.LocalAddress, $e.LocalPort) }
$exp = @($esc | Where-Object { $_.LocalAddress -ne '127.0.0.1' -and $_.LocalAddress -ne '::1' })
Chk ($exp.Count -eq 0) 'Portal solo en loopback'
Chk (Test-Path (Join-Path $Raiz 'secretos\portal-token.dpapi')) 'Token del portal guardado (cifrado con DPAPI)'

L ""; L "-- Configuración (sin mostrar secretos)"
$cfgPath = Join-Path $Raiz 'home\config.toml'
if (Test-Path $cfgPath) {
    $c = Get-Content $cfgPath -Raw
    Chk ($c -notmatch '\d{6,}:[A-Za-z0-9_-]{30,}') 'Token de Telegram NO está en texto plano en config.toml'
    Chk ($c -match '(?m)^bind\s*=\s*"127\.0\.0\.1"') 'bind = 127.0.0.1'
    Chk ($c -match '(?m)^mode\s*=\s*"sandbox"') 'sandbox.mode = "sandbox" (execute_command rechazado en Windows)'
    Chk ($c -match '(?m)^allowed_user_ids\s*=\s*\[\s*\d+\s*\]') 'Exactamente un ID de Telegram autorizado'
    Chk ($c -match '(?m)^token_sha256\s*=\s*"[0-9a-f]{64}"') 'Portal con token_sha256'
    Chk ($c -notmatch '0\.0\.0\.0') 'Sin 0.0.0.0 en la configuración'
    $c = $null
    $bakp = Join-Path $Raiz 'home\config.toml.bak'
    $bakMal = $false
    if (Test-Path $bakp) { $bt = Get-Content $bakp -Raw; $bakMal = [bool]($bt -match '\d{6,}:[A-Za-z0-9_-]{30,}'); $bt = $null }
    Chk (-not $bakMal) 'No hay copia config.toml.bak con el token en texto plano'
} else { L "  [REVISAR] No existe $cfgPath" }
$db = Join-Path $Raiz 'home\rustfox.db'
if (Test-Path $db) { L ("Base de datos de memoria: {0:N1} MB, modificada {1}" -f ((Get-Item $db).Length / 1MB), (Get-Item $db).LastWriteTime) } else { L 'Base de datos aún no creada.' }

L ""; L "-- Últimas líneas de los registros (secretos ocultos)"
foreach ($f in @('home\logs\rustfox.log', 'logs\rustfox-stderr.log')) {
    $fp = Join-Path $Raiz $f
    if (Test-Path $fp) { L "[$f]"; Get-Content $fp -Tail 25 | ForEach-Object { L ("  " + $_) } }
}

if ($ProbarModelo) { L ""; L "-- Pruebas del modelo"; & (Join-Path $PSScriptRoot 'Probar-Modelo.ps1') }

[IO.File]::WriteAllLines($informe, [string[]]$lineas, (New-Object Text.UTF8Encoding($false)))
Write-Host ""; Write-Host "Informe guardado en: $informe" -ForegroundColor Cyan
