<#
.SYNOPSIS
  Conecta el asistente con Gmail (enviar), Google Calendar y Google Tasks mediante el servidor MCP "workspace-mcp".
.DESCRIPTION
  Opcional; ejecútalo después de Instalar.cmd. Necesita un cliente OAuth propio creado en Google Cloud Console
  (gratuito). El Client Secret se guarda cifrado con DPAPI y NO se escribe en config.toml.
  Gmail: solo envío y borradores (no se lee tu bandeja, para reducir el riesgo de inyección de instrucciones).
#>
param([switch]$Quitar)

. (Join-Path $PSScriptRoot 'Comun.ps1')
$Raiz = Get-RaizInstalacion
$cfgPath = Join-Path $Raiz 'home\config.toml'
$gFile = Join-Path $Raiz 'secretos\google-oauth.dpapi'
[void](Initialize-Log (Join-Path $Raiz 'logs') 'google')

$Herramientas = @('crear_evento', 'ver_eventos', 'crear_tarea', 'ver_tareas', 'enviar_correo')
$Antiguas = @('send_gmail_message', 'manage_event', 'get_events', 'manage_task', 'list_tasks', 'draft_gmail_message', 'list_calendars', 'list_task_lists', 'get_task')
$Nombres = @($Herramientas | ForEach-Object { "mcp_google_$_" })

function Find-Uvx {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
    $c = Get-Command uvx -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    foreach ($r in @((Join-Path $env:USERPROFILE '.local\bin\uvx.exe'), (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\uvx.exe'))) { if (Test-Path $r) { return $r } }
    return $null
}

try {
    if (-not (Test-Path $cfgPath)) { Stop-Con 'No hay instalación. Ejecuta Instalar.cmd primero.' }
    $estabaActivo = @(Get-ProcesoRustFox $Raiz).Count -gt 0

    if ($Quitar) {
        if ($estabaActivo) { [void](Stop-RustFoxLimpio $Raiz) }
        Copy-Item $cfgPath "$cfgPath.pre-google.bak" -Force
        $t = (Get-Content $cfgPath -Raw -Encoding UTF8)
        $t = [regex]::Replace($t, '(?ms)\r?\n?\[\[mcp_servers\]\]\r?\nname = "google".*?(?=\r?\n\[\[|\r?\n\[(?!mcp_servers\.env)|\z)', '')
        $t = [regex]::Replace($t, '(?ms)\r?\n?\[mcp_servers\.env\]\r?\nOAUTHLIB_INSECURE_TRANSPORT.*?(?=\r?\n\[|\z)', '')
        foreach ($n in (@($Nombres) + @($Antiguas | ForEach-Object { "mcp_google_$_" }))) { $t = $t.Replace("    `"$n`",`r`n", '').Replace("    `"$n`",`n", '') }
        Write-ArchivoUtf8SinBom $cfgPath $t
        if (Test-Path $gFile) { Remove-Item $gFile -Force }
        Ok 'Integración con Google quitada de la configuración. Las credenciales de Google guardadas por el servidor (carpeta .google_workspace_mcp de tu perfil) no se tocan; revócalas en https://myaccount.google.com/permissions si quieres.'
        if ($estabaActivo) { & (Join-Path $PSScriptRoot 'Iniciar.ps1') }
        return
    }

    Paso 'Google: comprobando requisitos'
    $cfgActual = Get-Content $cfgPath -Raw -Encoding UTF8
    if ($cfgActual -match '(?m)^name = "google"') { Stop-Con 'La integración con Google ya está configurada. Usa -Quitar para retirarla.' }

    $uvx = Find-Uvx
    if (-not $uvx) {
        Warn "No se encontró 'uv' (uvx), necesario para ejecutar el servidor de Google."
        $w = Get-Command winget -ErrorAction SilentlyContinue
        if ($w) {
            $r = Read-Host '  ¿Instalar uv con winget (astral-sh.uv)? (S/N)'
            if ($r -match '^[sSyY]') {
                & winget install --id astral-sh.uv -e --silent --accept-package-agreements --accept-source-agreements
                $uvx = Find-Uvx
            }
        }
        if (-not $uvx) { Stop-Con 'Instala uv manualmente (https://docs.astral.sh/uv/getting-started/installation/) y vuelve a ejecutar este script.' }
    }
    Ok "uvx: $uvx"

    Write-Host ''
    Write-Host '  Necesitas un cliente OAuth de Google (una sola vez, gratis):' -ForegroundColor White
    Write-Host '   1. https://console.cloud.google.com/ -> crea un proyecto.'
    Write-Host '   2. APIs y servicios -> Biblioteca: habilita Gmail API, Google Calendar API y Google Tasks API.'
    Write-Host '   3. Pantalla de consentimiento OAuth: tipo Externo; añade tu Gmail como usuario de prueba.'
    Write-Host '   4. Credenciales -> Crear credenciales -> ID de cliente de OAuth -> tipo "Aplicación de escritorio".'
    Write-Host '   5. Copia el ID de cliente y el secreto de cliente.'
    Write-Host '  Estos datos se quedan en tu PC; no los envíes a ninguna IA.' -ForegroundColor Yellow
    Write-Host ''
    $cid = (Read-Host '  ID de cliente (termina en .apps.googleusercontent.com)').Trim()
    if ($cid -notmatch '^[\w-]+\.apps\.googleusercontent\.com$') { Stop-Con 'El ID de cliente no tiene el formato esperado.' }
    $ss = Read-Host '  Secreto de cliente (no se mostrará)' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($ss)
    try { $sec = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr).Trim() } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    if ($sec.Length -lt 10) { Stop-Con 'El secreto de cliente parece vacío o inválido.' }
    $mail = (Read-Host '  Tu dirección de Gmail').Trim()
    if ($mail -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') { Stop-Con 'Dirección de correo no válida.' }

    $json = (@{ id = $cid; secret = $sec } | ConvertTo-Json -Compress)
    Save-TokenPortal $gFile $json
    $sec = $null; $json = $null
    Ok 'Credenciales OAuth guardadas cifradas (DPAPI).'

    if ($estabaActivo) { [void](Stop-RustFoxLimpio $Raiz); Start-Sleep -Seconds 1 }
    Copy-Item $cfgPath "$cfgPath.pre-google.bak" -Force

    $t = $cfgActual
    $m = [regex]::Match($t, '(?ms)^tools = \[(.*?)^\]')
    if (-not $m.Success) { Stop-Con 'No se encontró la lista tools del bot en config.toml; no se modificó nada.' }
    $cuerpo = $m.Groups[1].Value
    if ($cuerpo.TrimEnd() -notmatch ',\s*$' -and $cuerpo.Trim().Length -gt 0) { $cuerpo = $cuerpo.TrimEnd() + ",`n" }
    foreach ($n in $Nombres) { $cuerpo += "    `"$n`",`n" }
    $t = $t.Substring(0, $m.Groups[1].Index) + $cuerpo + $t.Substring($m.Groups[1].Index + $m.Groups[1].Length)

    $srvPy = Join-Path $Raiz 'servidor\google_simple.py'
    if (-not (Test-Path $srvPy)) { Stop-Con "Falta $srvPy. Copia la carpeta 'servidor' del paquete a $Raiz." }
    $mtz = [regex]::Match($t, '(?m)^timezone = "([^"]+)"')
    $tz = if ($mtz.Success) { $mtz.Groups[1].Value } else { 'America/La_Paz' }
    $bloque = @"

[[mcp_servers]]
name = "google"
enabled = true
command = '$uvx'
args = ["--from", "workspace-mcp", "python", '$srvPy']

[mcp_servers.env]
OAUTHLIB_INSECURE_TRANSPORT = "1"
USER_GOOGLE_EMAIL = "$mail"
ASISTENTE_TZ = "$tz"
"@
    $t = $t.TrimEnd() + "`n" + $bloque + "`n"
    Write-ArchivoUtf8SinBom $cfgPath ($t -replace "`r`n", "`n")
    Ok 'config.toml actualizado (copia previa: config.toml.pre-google.bak).'

    Write-Host ''
    Write-Host '  SIGUIENTE PASO: ejecuta Autorizar-Google.cmd para abrir la ventana de acceso de Google.' -ForegroundColor Cyan
    Write-Host '  Herramientas: crear_evento, ver_eventos, crear_tarea, ver_tareas, enviar_correo (puente simple, esquemas pequenos).' -ForegroundColor White
    Write-Host '  NO se habilita la lectura de tu bandeja. El envío NO pide aprobación: RustFox no la ofrece.' -ForegroundColor Yellow
    Write-Host '  Estas 5 herramientas extra ocupan contexto del modelo de 1.7B (8K); no añadas más.' -ForegroundColor Yellow

    Paso 'Reiniciando RustFox'
    & (Join-Path $PSScriptRoot 'Iniciar.ps1')
    Start-Sleep -Seconds 5
    $errLog = Join-Path $Raiz 'logs\rustfox-stderr.log'
    if (Test-Path $errLog) {
        $l = @(Get-Content $errLog -Tail 80 | Where-Object { $_ -match '(?i)mcp|google' })
        if ($l.Count -gt 0) { Write-Host '  Mensajes recientes sobre MCP/Google:'; $l | Select-Object -Last 6 | ForEach-Object { Write-Host ('   ' + (Hide-Secretos $_)) } }
    }
    Write-Host ''
    Write-Host '  Primer uso: pídele al asistente algo como "lista mis tareas de Google".' -ForegroundColor Cyan
    Write-Host '  Google pedirá autorizar el acceso en el navegador la primera vez (enlace de autorización).'
    Write-Host '  Si el asistente no te muestra el enlace, revisa logs\rustfox-stderr.log y Diagnostico.ps1.'
} catch {
    Write-Host "  $(Hide-Secretos $_.Exception.Message)" -ForegroundColor Red
    exit 1
}
