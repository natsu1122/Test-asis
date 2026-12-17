<#
.SYNOPSIS
  Deja el asistente con el perfil mínimo de herramientas (memoria, recordatorios y, si está conectado, Google).
.DESCRIPTION
  Un modelo de 1.7B con 8K de contexto se satura con muchas herramientas (cada una añade ~800 caracteres al prompt).
  Reemplaza la lista tools del bot, con copia previa de config.toml, y reinicia RustFox.
#>
. (Join-Path $PSScriptRoot 'Comun.ps1')
$Raiz = Get-RaizInstalacion
$cfgPath = Join-Path $Raiz 'home\config.toml'
[void](Initialize-Log (Join-Path $Raiz 'logs') 'herramientas')
try {
    if (-not (Test-Path $cfgPath)) { Stop-Con 'No hay instalación.' }
    $lista = @('remember', 'recall', 'search_memory', 'schedule_task', 'list_scheduled_tasks', 'cancel_scheduled_task')
    $t = Get-Content $cfgPath -Raw -Encoding UTF8
    if ($t -match '(?m)^name = "google"') {
        $lista += @('crear_evento', 'ver_eventos', 'crear_tarea', 'ver_tareas', 'enviar_correo') | ForEach-Object { "mcp_google_$_" }
    }
    $google = ($t -match '(?m)^name = "google"')
    if ($google) {
        $srvPy = Join-Path $Raiz 'servidor\google_simple.py'
        if (-not (Test-Path $srvPy)) { Stop-Con "Falta $srvPy. Copia la carpeta 'servidor' del paquete a $Raiz y vuelve a ejecutar." }
        $mtz = [regex]::Match($t, '(?m)^timezone = "([^"]+)"')
        $tz = if ($mtz.Success) { $mtz.Groups[1].Value } else { 'America/La_Paz' }
        $nuevoArgs = 'args = ["--from", "workspace-mcp", "python", ''' + $srvPy + ''']'
        $t = [regex]::Replace($t, '(?m)^args = \[[^\r\n]*(workspace-mcp|google_simple)[^\r\n]*\]', { param($mm) $nuevoArgs })
        if ($t -notmatch '(?m)^ASISTENTE_TZ') {
            $t = [regex]::Replace($t, '(?m)^(USER_GOOGLE_EMAIL = "[^"]*")', { param($mm) $mm.Groups[1].Value + "`n" + 'ASISTENTE_TZ = "' + $tz + '"' })
        }
    }
    # Skills: solo las utiles para un asistente (memoria). No se borra nada: las skills originales siguen en home\skills.
    $skDir = Join-Path $Raiz 'skills-asistente'
    if (-not (Test-Path $skDir)) { New-Item -ItemType Directory -Path $skDir -Force | Out-Null }
    $origen = Join-Path $Raiz 'home\skills\memory-manager'
    if ((Test-Path $origen) -and -not (Test-Path (Join-Path $skDir 'memory-manager'))) { Copy-Item $origen (Join-Path $skDir 'memory-manager') -Recurse -Force }
    $lineaDir = "directory = '" + $skDir + "'"
    if ($t -match '(?m)^\[skills\]') {
        if ($t -match '(?m)^directory = ') { $t = [regex]::Replace($t, '(?m)^directory = [^\r\n]*', { param($mm) $lineaDir }) }
        else { $t = [regex]::Replace($t, '(?m)^\[skills\][^\r\n]*', { param($mm) "[skills]`n" + $lineaDir }, 'None') }
    } else { $t = $t.TrimEnd() + "`n`n[skills]`n" + $lineaDir + "`n" }
    $m = [regex]::Match($t, '(?ms)^tools = \[.*?^\]')
    if (-not $m.Success) { Stop-Con 'No se encontró la lista tools en config.toml; no se modificó nada.' }
    $activo = @(Get-ProcesoRustFox $Raiz).Count -gt 0
    if ($activo) { [void](Stop-RustFoxLimpio $Raiz); Start-Sleep -Seconds 1 }
    Copy-Item $cfgPath "$cfgPath.pre-herramientas.bak" -Force
    $arr = "tools = [`n" + (($lista | ForEach-Object { "    `"$_`"," }) -join "`n") + "`n]"
    $t = $t.Substring(0, $m.Index) + $arr + $t.Substring($m.Index + $m.Length)
    Write-ArchivoUtf8SinBom $cfgPath ($t -replace "`r`n", "`n")
    Ok ("Herramientas del asistente: {0} ({1})" -f $lista.Count, ($lista -join ', '))
    if ($activo) { & (Join-Path $PSScriptRoot 'Iniciar.ps1') }
    else { Info 'RustFox estaba detenido; inícialo con Start-RustFox.cmd.' }
} catch { Write-Host "  $(Hide-Secretos $_.Exception.Message)" -ForegroundColor Red; exit 1 }
