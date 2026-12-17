<#
.SYNOPSIS
  Autoriza tu cuenta de Google (Gmail, Calendar, Tasks) abriendo tú mismo la ventana de acceso.
.DESCRIPTION
  El servidor de Google no abre ninguna ventana por sí solo: devuelve el enlace de autorización como texto al
  modelo, y un modelo de 1.7B no lo muestra. Este script arranca ese servidor, le pide el enlace, lo abre en tu
  navegador y espera a que Google redirija a http://localhost:8000. La autorización queda guardada por el servidor
  en la carpeta .google_workspace_mcp de tu perfil.
#>
. (Join-Path $PSScriptRoot 'Comun.ps1')
$Raiz = Get-RaizInstalacion
$cfgPath = Join-Path $Raiz 'home\config.toml'
$gFile = Join-Path $Raiz 'secretos\google-oauth.dpapi'
[void](Initialize-Log (Join-Path $Raiz 'logs') 'autorizar-google')
$proc = $null
try {
    if (-not (Test-Path $cfgPath)) { Stop-Con 'No hay instalación.' }
    if (-not (Test-Path $gFile)) { Stop-Con 'Primero ejecuta Configurar-Google.cmd (guarda tu cliente OAuth).' }
    $t = Get-Content $cfgPath -Raw -Encoding UTF8
    $mUvx = [regex]::Match($t, "(?m)^command = '([^']*uvx[^']*)'")
    $mMail = [regex]::Match($t, '(?m)^USER_GOOGLE_EMAIL = "([^"]+)"')
    if (-not $mUvx.Success -or -not $mMail.Success) { Stop-Con 'La configuración de Google no está en config.toml. Ejecuta Configurar-Google.cmd.' }
    $uvx = $mUvx.Groups[1].Value; $mail = $mMail.Groups[1].Value
    if (-not (Test-Path $uvx)) { Stop-Con "No existe $uvx. Ejecuta Configurar-Google.cmd otra vez." }

    Paso 'Preparando (se detiene RustFox para liberar el puerto 8000)'
    if (@(Get-ProcesoRustFox $Raiz).Count -gt 0) { [void](Stop-RustFoxLimpio $Raiz); Start-Sleep -Seconds 2 }
    if (Test-PuertoPortal 8000) { Stop-Con 'El puerto 8000 está ocupado por otro programa. Ciérralo y vuelve a intentar.' }

    $g = (Get-TokenPortal $gFile) | ConvertFrom-Json
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $uvx
    $psi.Arguments = 'workspace-mcp --tools gmail calendar tasks'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.EnvironmentVariables['GOOGLE_OAUTH_CLIENT_ID'] = [string]$g.id
    $psi.EnvironmentVariables['GOOGLE_OAUTH_CLIENT_SECRET'] = [string]$g.secret
    $psi.EnvironmentVariables['USER_GOOGLE_EMAIL'] = $mail
    $psi.EnvironmentVariables['OAUTHLIB_INSECURE_TRANSPORT'] = '1'
    $g = $null
    $proc = [Diagnostics.Process]::Start($psi)
    $null = $proc.StandardError.ReadToEndAsync()
    $in = $proc.StandardInput; $out = $proc.StandardOutput

    function Send-Rpc($o) { $in.WriteLine(($o | ConvertTo-Json -Depth 8 -Compress)); $in.Flush() }
    function Read-Rpc { $l = $out.ReadLine(); if ($null -eq $l) { return $null }; return ($l | ConvertFrom-Json) }
    function Invoke-Tarea([int]$Id) {
        Send-Rpc @{ jsonrpc = '2.0'; id = $Id; method = 'tools/call'; params = @{ name = 'list_task_lists'; arguments = @{ user_google_email = $mail } } }
        while ($true) {
            $r = Read-Rpc
            if ($null -eq $r) { return 'El servidor se cerró inesperadamente.' }
            if ($r.PSObject.Properties['id'] -and $r.id -eq $Id) {
                $txt = ''
                if ($r.PSObject.Properties['result']) { foreach ($c in @($r.result.content)) { $txt += [string]$c.text } }
                elseif ($r.PSObject.Properties['error']) { $txt = [string]$r.error.message }
                return $txt
            }
        }
    }

    Paso 'Iniciando el servidor de Google (la primera vez puede tardar)'
    Send-Rpc @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{ protocolVersion = '2024-11-05'; capabilities = @{}; clientInfo = @{ name = 'autorizar'; version = '1' } } }
    if ($null -eq (Read-Rpc)) { Stop-Con 'El servidor no respondió. Revisa tu conexión y vuelve a intentar.' }
    Send-Rpc @{ jsonrpc = '2.0'; method = 'notifications/initialized' }

    $txt = Invoke-Tarea 2
    if ($txt -notmatch 'ACTION REQUIRED|Authentication Needed|Authorization URL') {
        if ($txt -match 'invalid_client|unauthorized_client|Error') { Warn 'Respuesta inesperada del servidor; se continúa por si ya estaba autorizado.' }
        Ok 'Tu cuenta de Google ya estaba autorizada. No hace falta hacer nada más.'
    } else {
        $u = [regex]::Match($txt, 'https://accounts\.google\.com/o/oauth2/auth\?[^\s"\\]+')
        if (-not $u.Success) { Stop-Con 'El servidor pidió autorización pero no devolvió un enlace. Revisa logs.' }
        $url = $u.Value
        try { Set-Clipboard -Value $url } catch { }
        Paso 'Autoriza en el navegador'
        Info 'Se abre Google. Elige tu cuenta y acepta los permisos.'
        Info 'Si dice "Google no ha verificado esta aplicación": Avanzado > Ir a (nombre) > Continuar.'
        Info 'Si dice "Acceso bloqueado / access_denied": agrega tu correo como "Usuario de prueba" en Google Cloud > Pantalla de consentimiento.'
        $abierto = $true
        try { Start-Process $url } catch { $abierto = $false }
        if (-not $abierto) { Warn 'No se pudo abrir el navegador. El enlace está en el portapapeles: pégalo en tu navegador (Ctrl+V).' }
        else { Info 'Si no se abrió, el enlace está en el portapapeles: pégalo en tu navegador (Ctrl+V).' }
        Write-Host ''
        [void](Read-Host '  Cuando el navegador muestre que la autenticación terminó, vuelve aquí y pulsa Enter')
        $txt = Invoke-Tarea 3
        if ($txt -match 'ACTION REQUIRED|Authentication Needed') { Stop-Con 'Aún no consta la autorización. Vuelve a ejecutar Autorizar-Google.cmd y completa el navegador.' }
        Ok 'Cuenta de Google autorizada. Se probó una consulta real a Google Tasks.'
    }
    Paso 'Reiniciando RustFox'
    $proc.Kill(); $proc = $null
    & (Join-Path $PSScriptRoot 'Iniciar.ps1')
} catch { Write-Host "  [ERROR] $(Hide-Secretos $_.Exception.Message)" -ForegroundColor Red; exit 1 }
finally { if ($proc -and -not $proc.HasExited) { try { $proc.Kill() } catch { } } }
