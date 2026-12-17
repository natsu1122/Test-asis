# Funciones compartidas por los scripts de RustFox-LFM3. Compatible con PowerShell 5.1.
# No se ejecuta solo: lo cargan Instalar.ps1, Diagnostico.ps1, Actualizar.ps1, etc.

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

# ── Versión de RustFox fijada y verificada ───────────────────────────────
$script:RustFoxVersion = '1.0.10'
$script:RustFoxZipUrl  = 'https://github.com/chinkan/RustFox/releases/download/v1.0.10/rustfox-v1.0.10-x86_64-pc-windows-msvc.zip'
# SHA-256 calculado al descargar el ZIP oficial durante la preparación de este paquete
# (GitHub no publica sumas de verificación para esta versión). Ver INFORME.md.
$script:RustFoxZipSha256 = 'e8c505db0f0ed532dab6d74c5d12418cb16b61e90cfbee379f1f6ee160cecf7e'
$script:RustFoxExeSha256 = '5818868bf4fc400815d295fc5ec870750f2d6ec9ff2a3aada993344df42374a3'

# ── Modelos Ollama ───────────────────────────────────────────────────────
$script:ModeloBase      = 'lfm3:1.7b'
$script:ModeloPerfil    = 'lfm3-rustfox'
$script:ModeloEmbedding = 'nomic-embed-text'
$script:OllamaUrl       = 'http://127.0.0.1:11434'

# ── Rutas ────────────────────────────────────────────────────────────────
function Get-RaizInstalacion {
    if ($env:RUSTFOX_LFM3_DIR) { return $env:RUSTFOX_LFM3_DIR }
    return (Join-Path $env:LOCALAPPDATA 'RustFoxLFM3')
}

$script:LogActual = $null

function Initialize-Log([string]$Directorio, [string]$Prefijo) {
    if (-not (Test-Path $Directorio)) { New-Item -ItemType Directory -Path $Directorio -Force | Out-Null }
    $script:LogActual = Join-Path $Directorio ("{0}-{1}.log" -f $Prefijo, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    return $script:LogActual
}

# Nunca debe llegar un token a pantalla ni a un log.
function Hide-Secretos([string]$Texto) {
    if ([string]::IsNullOrEmpty($Texto)) { return $Texto }
    $t = [regex]::Replace($Texto, '\d{6,}:[A-Za-z0-9_-]{30,}', '[TOKEN-TELEGRAM-OCULTO]')
    $t = [regex]::Replace($t, '(bot)\d{6,}:[A-Za-z0-9_-]+', '$1[TOKEN-OCULTO]')
    $t = [regex]::Replace($t, '\b[0-9a-fA-F]{64}\b', '[HEX64-OCULTO]')
    return $t
}

function Write-Log([string]$Nivel, [string]$Mensaje) {
    if ($script:LogActual) {
        $linea = "{0} [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Nivel, (Hide-Secretos $Mensaje)
        Add-Content -Path $script:LogActual -Value $linea -Encoding UTF8
    }
}
function Info([string]$m) { Write-Host "  $m";               Write-Log 'INFO'  $m }
function Ok([string]$m)   { Write-Host "  [OK] $m" -ForegroundColor Green;  Write-Log 'OK'    $m }
function Warn([string]$m) { Write-Host "  [AVISO] $m" -ForegroundColor Yellow; Write-Log 'AVISO' $m }
function Fail([string]$m) { Write-Host "  [ERROR] $(Hide-Secretos $m)" -ForegroundColor Red; Write-Log 'ERROR' $m }
function Paso([string]$m) { Write-Host ""; Write-Host "== $m" -ForegroundColor Cyan; Write-Log 'PASO' $m }

function Stop-Con([string]$Mensaje) {
    Fail $Mensaje
    if ($script:LogActual) { Write-Host "  Registro conservado en: $script:LogActual" -ForegroundColor Yellow }
    throw $Mensaje
}

# ── Ollama ───────────────────────────────────────────────────────────────
function Find-OllamaExe {
    $cmd = Get-Command ollama -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidatos = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Ollama\ollama.exe'),
        (Join-Path $env:ProgramFiles 'Ollama\ollama.exe')
    )
    foreach ($c in $candidatos) { if (Test-Path $c) { return $c } }
    return $null
}

function Get-OllamaApiVersion {
    try { return (Invoke-RestMethod -Uri "$script:OllamaUrl/api/version" -TimeoutSec 5).version } catch { return $null }
}

function Start-OllamaSiNecesario([string]$Exe) {
    if (Get-OllamaApiVersion) { return $true }
    Info 'Ollama no responde; intentando iniciarlo en segundo plano...'
    Start-Process -FilePath $Exe -ArgumentList 'serve' -WindowStyle Hidden | Out-Null
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Seconds 1
        if (Get-OllamaApiVersion) { return $true }
    }
    return $false
}

function Get-OllamaModelos {
    try { return @((Invoke-RestMethod -Uri "$script:OllamaUrl/api/tags" -TimeoutSec 10).models | ForEach-Object { $_.name }) } catch { return @() }
}

function Test-ModeloInstalado([string]$Nombre) {
    $lista = Get-OllamaModelos
    foreach ($m in $lista) {
        if ($m -eq $Nombre -or $m -eq "${Nombre}:latest" -or $m.StartsWith("$Nombre")) { return $true }
    }
    return $false
}

# Llamada de chat compatible con OpenAI (la misma ruta que usa RustFox).
function Invoke-ChatOllama([object[]]$Mensajes, [object[]]$Herramientas = $null, [int]$TimeoutSec = 300, [string]$Modelo = $script:ModeloPerfil) {
    $cuerpo = @{ model = $Modelo; messages = $Mensajes; stream = $false; max_tokens = 400 }
    if ($Herramientas) { $cuerpo.tools = $Herramientas }
    $json = $cuerpo | ConvertTo-Json -Depth 12 -Compress
    $bytes = [Text.Encoding]::UTF8.GetBytes($json)
    return Invoke-RestMethod -Uri "$script:OllamaUrl/v1/chat/completions" -Method Post -ContentType 'application/json; charset=utf-8' -Body $bytes -TimeoutSec $TimeoutSec
}

# ── Seguridad / secretos ─────────────────────────────────────────────────
function New-TokenAleatorio([int]$Bytes = 32) {
    $buf = New-Object byte[] $Bytes
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($buf) } finally { $rng.Dispose() }
    return (($buf | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Get-Sha256Hex([string]$Texto) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return (($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Texto)) | ForEach-Object { $_.ToString('x2') }) -join '') } finally { $sha.Dispose() }
}

function Get-ArchivoSha256([string]$Ruta) {
    return (Get-FileHash -Algorithm SHA256 -Path $Ruta).Hash.ToLowerInvariant()
}

# El token del portal se guarda cifrado con DPAPI (solo tu usuario de Windows puede descifrarlo).
function Save-TokenPortal([string]$Ruta, [string]$Token) {
    $ss = ConvertTo-SecureString -String $Token -AsPlainText -Force
    $enc = ConvertFrom-SecureString -SecureString $ss
    [IO.File]::WriteAllText($Ruta, $enc, (New-Object Text.UTF8Encoding($false)))
}

function Get-TokenPortal([string]$Ruta) {
    if (-not (Test-Path $Ruta)) { return $null }
    $ss = ConvertTo-SecureString -String ((Get-Content -Path $Ruta -Raw).Trim())
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($ss)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

# %LOCALAPPDATA% ya es privado para tu usuario (hereda permisos de tu perfil). NO se modifican permisos
# (una versión anterior quitaba la herencia con icacls y podía bloquear el acceso). Solo se registran en el log.
function Protect-Directorio([string]$Ruta) {
    try { Write-Log 'INFO' ("Permisos de ${Ruta}: " + ((& icacls.exe $Ruta 2>&1) -join ' | ')) } catch { }
}

function Test-EsAdministrador {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Comprueba que el usuario actual pueda escribir en la carpeta; si no, intenta restablecer los permisos heredados.
function Test-LecturaArchivos([string]$Ruta) {
    $ok = $true
    foreach ($f in @(Get-ChildItem -Path $Ruta -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        try { $fs = [IO.File]::Open($f.FullName, 'Open', 'Read', 'ReadWrite'); $fs.Dispose() } catch { $ok = $false; Write-Log 'AVISO' "Sin acceso de lectura: $($f.FullName)" }
    }
    return $ok
}

function Test-EscrituraCarpeta([string]$Ruta) {
    $prueba = Join-Path $Ruta ('.acceso-' + [guid]::NewGuid().ToString('N'))
    try { Set-Content -Path $prueba -Value 'x' -ErrorAction Stop; Remove-Item $prueba -Force; return $true } catch { return $false }
}

# Comprueba escritura en la carpeta y lectura de TODOS los archivos existentes; si falla, restablece permisos heredados.
function Repair-AccesoCarpeta([string]$Ruta) {
    if (-not (Test-Path $Ruta)) { return $true }
    if ((Test-EscrituraCarpeta $Ruta) -and (Test-LecturaArchivos $Ruta)) { return $true }
    Warn "Permisos dañados en $Ruta (de un intento anterior). Restableciendo permisos heredados (icacls /reset)..."
    & icacls.exe $Ruta /reset /T /C /Q 2>&1 | Out-Null
    if ((Test-EscrituraCarpeta $Ruta) -and (Test-LecturaArchivos $Ruta)) { Ok 'Permisos restablecidos.'; return $true }
    return $false
}

function Write-ArchivoUtf8SinBom([string]$Ruta, [string]$Contenido) {
    [IO.File]::WriteAllText($Ruta, $Contenido, (New-Object Text.UTF8Encoding($false)))
}

# ── Telegram ─────────────────────────────────────────────────────────────
function Test-FormatoTokenTelegram([string]$Token) { return ($Token -match '^\d{6,}:[A-Za-z0-9_-]{30,}$') }

# El token va en la URL por diseño de la API de Telegram; los errores se limpian antes de mostrarse.
function Invoke-Telegram([string]$Token, [string]$Metodo, [hashtable]$Cuerpo = @{}, [int]$TimeoutSec = 40) {
    $uri = "https://api.telegram.org/bot$Token/$Metodo"
    try {
        $json = $Cuerpo | ConvertTo-Json -Depth 6 -Compress
        $r = Invoke-RestMethod -Uri $uri -Method Post -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec $TimeoutSec
        return $r
    } catch {
        throw (Hide-Secretos $_.Exception.Message)
    }
}

# ── Proceso RustFox ──────────────────────────────────────────────────────
function Get-ProcesoRustFox([string]$Raiz) {
    $exe = Join-Path $Raiz 'bin\rustfox.exe'
    return @(Get-Process -Name 'rustfox' -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe } catch { $false }
    })
}

function Test-PuertoPortal([int]$Puerto = 8090) {
    try {
        $r = Invoke-WebRequest -Uri "http://127.0.0.1:$Puerto/api/auth/me" -UseBasicParsing -TimeoutSec 5
        return $true
    } catch {
        # 401 también significa que el servidor responde.
        if ($_.Exception.Response) { return $true }
        return $false
    }
}

function Get-EscuchaPortal([int]$Puerto = 8090) {
    try { return @(Get-NetTCPConnection -State Listen -LocalPort $Puerto -ErrorAction Stop) } catch { return @() }
}

function Start-RustFoxOculto([string]$Raiz) {
    $exe = Join-Path $Raiz 'bin\rustfox.exe'
    $homeDir = Join-Path $Raiz 'home'
    $logs = Join-Path $Raiz 'logs'
    if (-not (Test-Path $exe)) { Stop-Con "No existe $exe. Ejecuta Instalar.cmd primero." }
    if (@(Get-ProcesoRustFox $Raiz).Count -gt 0) { return @(Get-ProcesoRustFox $Raiz)[0] }
    if (-not (Test-Path $logs)) { New-Item -ItemType Directory -Path $logs -Force | Out-Null }
    $env:RUSTFOX_HOME = $homeDir
    $gf = Join-Path $Raiz 'secretos\google-oauth.dpapi'
    if (Test-Path $gf) {
        try { $g = (Get-TokenPortal $gf) | ConvertFrom-Json; $env:GOOGLE_OAUTH_CLIENT_ID = $g.id; $env:GOOGLE_OAUTH_CLIENT_SECRET = $g.secret; $g = $null }
        catch { Write-Log 'AVISO' 'No se pudo leer google-oauth.dpapi' }
    }
    $cfg = Join-Path $homeDir 'config.toml'
    $p = Start-Process -FilePath $exe -ArgumentList @('--config', "`"$cfg`"") -WorkingDirectory $homeDir -WindowStyle Hidden `
        -RedirectStandardOutput (Join-Path $logs 'rustfox-stdout.log') -RedirectStandardError (Join-Path $logs 'rustfox-stderr.log') -PassThru
    return $p
}

function Stop-RustFoxLimpio([string]$Raiz) {
    $procs = @(Get-ProcesoRustFox $Raiz)
    foreach ($p in $procs) {
        try { [void]$p.CloseMainWindow() } catch { }
    }
    Start-Sleep -Milliseconds 800
    foreach ($p in (Get-ProcesoRustFox $Raiz)) {
        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch { }
    }
    return $procs.Count
}

# RustFox sella el token de Telegram en el Administrador de credenciales y borra el texto plano de
# config.toml, pero deja una copia config.toml.bak con el token original. Se elimina aquí.
function Remove-RespaldoConToken([string]$Raiz) {
    $bak = Join-Path $Raiz 'home\config.toml.bak'
    if (-not (Test-Path $bak)) { return $false }
    $txt = Get-Content -Path $bak -Raw -ErrorAction SilentlyContinue
    $tiene = $txt -and ($txt -match '\d{6,}:[A-Za-z0-9_-]{30,}')
    $txt = $null
    if ($tiene) { Remove-Item -Path $bak -Force; return $true }
    return $false
}

# Lectura segura de propiedades opcionales (el modo estricto falla si no existen).
function Get-Prop($Objeto, [string]$Nombre) {
    if ($null -eq $Objeto) { return $null }
    $p = $Objeto.PSObject.Properties[$Nombre]
    if ($p) { return $p.Value }
    return $null
}
