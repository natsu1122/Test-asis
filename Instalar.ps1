<#
.SYNOPSIS
  Instala RustFox v1.0.10 + LFM3 1.7B (Ollama) como asistente personal local en Windows.
.DESCRIPTION
  Ejecuta Instalar.cmd (recomendado) o este script directamente. Solo te pedirá el token de Telegram
  y que envíes /start a tu bot. No sobrescribe una instalación existente sin tu confirmación.
#>
param(
    [string]$Zona = 'America/La_Paz',   # Zona horaria IANA para las tareas programadas
    [switch]$SaltarPruebasModelo,
    [switch]$Compilar                   # SIN PROBAR: compila desde código fuente si no hay binario utilizable
)

$ErrorActionPreference = 'Stop'
$PaqueteDir = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'Comun.ps1')

$Raiz     = Get-RaizInstalacion
$BinDir   = Join-Path $Raiz 'bin'
$HomeDir  = Join-Path $Raiz 'home'
$LogsDir  = Join-Path $Raiz 'logs'
$SecDir   = Join-Path $Raiz 'secretos'
$CfgPath  = Join-Path $HomeDir 'config.toml'
$ExePath  = Join-Path $BinDir 'rustfox.exe'
$PortalToken = $null
$TokenTelegram = $null
$userId = $null
$portalHash = $null

Write-Host ""
Write-Host "RustFox + LFM3 1.7B  -  instalador para Windows" -ForegroundColor Cyan
Write-Host "Carpeta de instalación: $Raiz"
[void](Initialize-Log $LogsDir 'instalacion')
Write-Host "Registro: $script:LogActual"

try {
    # ───────────────────────────────────────────────────────────────────
    Paso '1/11  Comprobando el sistema'
    if (-not [Environment]::Is64BitOperatingSystem) { Stop-Con 'Se requiere Windows de 64 bits.' }
    if ([Environment]::OSVersion.Version.Major -lt 10) { Stop-Con 'Se requiere Windows 10 u 11.' }
    if ($PSVersionTable.PSVersion.Major -lt 5) { Stop-Con 'Se requiere PowerShell 5.1 o superior.' }
    Ok ("Windows {0}, 64 bits, PowerShell {1}" -f [Environment]::OSVersion.Version, $PSVersionTable.PSVersion)
    if (Test-EsAdministrador) { Warn 'Se ejecuta con privilegios de administrador (tu sesión siempre los tiene, p. ej. UAC desactivado). Se continúa; los permisos de la carpeta se comprueban más adelante.' }
    $ramGb = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)
    Info "RAM instalada: $ramGb GB"
    $unidad = (Get-Item $env:LOCALAPPDATA).PSDrive
    if ($unidad.Free -lt 4GB) { Stop-Con ("Espacio libre insuficiente en {0}: ({1:N1} GB). Se necesitan al menos 4 GB." -f $unidad.Name, ($unidad.Free / 1GB)) }
    Ok ("Espacio libre en {0}: {1:N1} GB" -f $unidad.Name, ($unidad.Free / 1GB))

    $modoReparar = $false
    if (Test-Path $CfgPath) {
        Warn "Ya existe una instalación en $Raiz."
        Write-Host "  Tu configuración, memoria y credenciales NO se tocarán." -ForegroundColor Yellow
        $resp = Read-Host "  Escribe REPARAR para reinstalar solo binario/scripts/modelos conservando tus datos (otra cosa cancela)"
        if ($resp -ne 'REPARAR') { Write-Host "Cancelado. No se modificó nada."; return }
        $modoReparar = $true
        if (@(Get-ProcesoRustFox $Raiz).Count -gt 0) {
            Info 'Deteniendo RustFox en ejecución...'
            [void](Stop-RustFoxLimpio $Raiz)
        }
    }

    # ───────────────────────────────────────────────────────────────────
    Paso '2/11  Comprobando Ollama'
    $ollama = Find-OllamaExe
    if (-not $ollama) {
        Fail 'No se encontró ollama.exe.'
        Write-Host "  Instala Ollama desde https://ollama.com/download y vuelve a ejecutar este instalador." -ForegroundColor Yellow
        Write-Host "  (No lo instalo automáticamente: su instalador es un programa de terceros que requiere tu aprobación.)" -ForegroundColor Yellow
        Stop-Con 'Ollama no está instalado.'
    }
    Ok "ollama.exe: $ollama"
    $verCli = (& $ollama --version 2>&1 | Out-String).Trim()
    Info "Versión (CLI): $(Hide-Secretos $verCli)"
    if (-not (Start-OllamaSiNecesario $ollama)) { Stop-Con 'Ollama no responde en 127.0.0.1:11434 ni se pudo iniciar.' }
    Ok ("API de Ollama activa, versión {0}" -f (Get-OllamaApiVersion))
    Info 'No existe un número de versión mínima documentado para LFM3; la compatibilidad real se comprueba descargando y probando el modelo (pasos 3 a 5).'

    # ───────────────────────────────────────────────────────────────────
    Paso "3/11  Modelos de Ollama ($script:ModeloBase y $script:ModeloEmbedding)"
    foreach ($m in @($script:ModeloBase, $script:ModeloEmbedding)) {
        if (Test-ModeloInstalado $m) { Ok "$m ya está instalado." }
        else {
            Info "Descargando $m (puede tardar según tu conexión)..."
            & $ollama pull $m
            if ($LASTEXITCODE -ne 0) {
                Stop-Con "'ollama pull $m' falló (código $LASTEXITCODE). Si el mensaje indica que se requiere una versión más nueva de Ollama, actualiza Ollama y repite."
            }
            Ok "$m descargado."
        }
    }

    # ───────────────────────────────────────────────────────────────────
    Paso "4/11  Perfil optimizado '$script:ModeloPerfil'"
    $modelfile = Join-Path $PaqueteDir 'config\lfm3-rustfox.Modelfile'
    if (-not (Test-Path $modelfile)) { Stop-Con "Falta $modelfile en el paquete." }
    if (Test-ModeloInstalado $script:ModeloPerfil) { Ok "El perfil '$script:ModeloPerfil' ya existe; se conserva." }
    else {
        & $ollama create $script:ModeloPerfil -f $modelfile
        if ($LASTEXITCODE -ne 0) { Stop-Con "'ollama create' falló (código $LASTEXITCODE)." }
        Ok "Perfil '$script:ModeloPerfil' creado (contexto 8192, CPU, 4 hilos)."
    }

    # ───────────────────────────────────────────────────────────────────
    Paso '5/11  Pruebas reales del modelo'
    if ($SaltarPruebasModelo) { Warn 'Pruebas del modelo omitidas por parámetro.' }
    else {
        Info 'La primera llamada carga el modelo en RAM; con tu CPU puede tardar un minuto.'
        & (Join-Path $PSScriptRoot 'Probar-Modelo.ps1') -Rapido
        $codigo = $LASTEXITCODE
        if ($codigo -eq 2) { Stop-Con 'LFM3 no logró mantener una conversación básica. Revisa el registro y tu versión de Ollama.' }
        if ($codigo -eq 3) {
            Warn 'LFM3 NO produjo llamadas a herramientas válidas en esta prueba.'
            Warn 'RustFox funcionará como chat con memoria, pero el uso de herramientas (archivos, tareas) será poco fiable. Ver INFORME.md, sección Limitaciones.'
            $c = Read-Host '  ¿Continuar igualmente? (S/N)'
            if ($c -notmatch '^[sSyY]') { Stop-Con 'Instalación cancelada por el usuario tras la prueba de herramientas.' }
        }
    }

    # Embeddings: medir dimensión real
    $dims = 768
    try {
        $er = Invoke-RestMethod -Uri "$script:OllamaUrl/v1/embeddings" -Method Post -ContentType 'application/json' `
            -Body (@{ model = $script:ModeloEmbedding; input = 'prueba' } | ConvertTo-Json -Compress) -TimeoutSec 120
        $dims = @($er.data[0].embedding).Count
        Ok "Embeddings funcionan ($script:ModeloEmbedding, $dims dimensiones)."
    } catch { Stop-Con ("Los embeddings fallaron: " + $_.Exception.Message) }

    # ───────────────────────────────────────────────────────────────────
    Paso "6/11  Binario de RustFox $script:RustFoxVersion"
    $accesoOk = $true
    if (-not (Repair-AccesoCarpeta $Raiz)) { $accesoOk = $false }
    if (-not $accesoOk) {
        Stop-Con ("Tu usuario no puede escribir en $Raiz (probablemente por un intento anterior). Abre CMD como administrador y ejecuta:`n" +
            "    takeown /F `"$Raiz`" /R /D S`n    icacls `"$Raiz`" /reset /T /C`n" +
            "  (o borra la carpeta $Raiz si no necesitas nada de ella) y vuelve a ejecutar Instalar.cmd SIN administrador.")
    }
    foreach ($d in @($Raiz, $BinDir, $HomeDir, $LogsDir, $SecDir)) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }
    $exeValido = $false
    if (Test-Path $ExePath) {
        if ((Get-ArchivoSha256 $ExePath) -eq $script:RustFoxExeSha256) { $exeValido = $true; Ok 'rustfox.exe ya instalado y verificado.' }
        else { Warn 'rustfox.exe existente no coincide con la versión fijada; se reemplazará.' }
    }
    if (-not $exeValido) {
        $tmp = Join-Path $env:TEMP ("rustfox-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        try {
            $zip = Join-Path $tmp 'rustfox.zip'
            Info 'Descargando desde GitHub Releases (oficial)...'
            $descargaOk = $true
            try { Invoke-WebRequest -Uri $script:RustFoxZipUrl -OutFile $zip -UseBasicParsing -TimeoutSec 600 } catch { $descargaOk = $false; Warn ("Descarga fallida: " + $_.Exception.Message) }
            if ($descargaOk) {
                $h = Get-ArchivoSha256 $zip
                if ($h -ne $script:RustFoxZipSha256) { Stop-Con "SHA-256 del ZIP no coincide.`n  Esperado: $script:RustFoxZipSha256`n  Obtenido: $h`n  No se instala un binario sin verificar." }
                Ok 'SHA-256 del ZIP verificado.'
                Expand-Archive -Path $zip -DestinationPath (Join-Path $tmp 'x') -Force
                $exeTmp = Join-Path $tmp 'x\rustfox.exe'
                if (-not (Test-Path $exeTmp)) { Stop-Con 'El ZIP no contiene rustfox.exe.' }
                if ((Get-ArchivoSha256 $exeTmp) -ne $script:RustFoxExeSha256) { Stop-Con 'SHA-256 de rustfox.exe no coincide con el esperado.' }
                Copy-Item $exeTmp $ExePath -Force
                Unblock-File -Path $ExePath -ErrorAction SilentlyContinue
                Ok 'rustfox.exe instalado y verificado.'
            } elseif ($Compilar) {
                Warn 'Compilación desde fuente (SIN PROBAR en este paquete). Requiere git, Rust (rustup, MSVC) y Node.js.'
                foreach ($t in 'git', 'cargo', 'npm') { if (-not (Get-Command $t -ErrorAction SilentlyContinue)) { Stop-Con "Falta '$t' para compilar." } }
                $src = Join-Path $tmp 'src'
                & git clone --depth 1 --branch ("v" + $script:RustFoxVersion) https://github.com/chinkan/RustFox.git $src
                if ($LASTEXITCODE -ne 0) { Stop-Con 'git clone falló.' }
                Push-Location (Join-Path $src 'web'); try { & npm ci; if ($LASTEXITCODE -ne 0) { Stop-Con 'npm ci falló.' }; & npm run build; if ($LASTEXITCODE -ne 0) { Stop-Con 'vite build falló.' } } finally { Pop-Location }
                Push-Location $src; try { & cargo build --release --locked; if ($LASTEXITCODE -ne 0) { Stop-Con 'cargo build falló.' } } finally { Pop-Location }
                Copy-Item (Join-Path $src 'target\release\rustfox.exe') $ExePath -Force
                Warn 'Binario compilado localmente: su SHA-256 no coincidirá con el oficial.'
            } else {
                Stop-Con 'No se pudo descargar RustFox. Revisa tu conexión o ejecuta de nuevo con -Compilar.'
            }
        } finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
    }
    $verExe = (& $ExePath --version 2>&1 | Out-String).Trim()
    Info "rustfox --version: $(Hide-Secretos $verExe)"
    if ($verExe -notmatch [regex]::Escape($script:RustFoxVersion) -and -not $Compilar) { Warn 'La versión reportada no coincide con la esperada.' }

    # ───────────────────────────────────────────────────────────────────
    if (-not $modoReparar) {
        Paso '7/11  Telegram'
        Write-Host "  Crea un bot con @BotFather en Telegram y pega aquí su token." -ForegroundColor White
        Write-Host "  El token se escribe SOLO en este equipo; no lo envíes a ninguna IA ni lo compartas." -ForegroundColor White
        $ss = Read-Host '  Token del bot (no se mostrará al escribir)' -AsSecureString
        $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($ss)
        try { $TokenTelegram = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr).Trim() } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
        if (-not (Test-FormatoTokenTelegram $TokenTelegram)) { Stop-Con 'El texto introducido no tiene el formato de un token de BotFather (123456789:AA...).' }
        $me = $null
        try { $me = Invoke-Telegram $TokenTelegram 'getMe' } catch { Stop-Con "Telegram rechazó el token: $_" }
        if (-not $me.ok) { Stop-Con 'Telegram rechazó el token.' }
        $botUser = $me.result.username
        Ok "Token válido. Bot: @$botUser"

        # Asegura que no haya webhook (impide getUpdates) y descarta mensajes viejos.
        try { [void](Invoke-Telegram $TokenTelegram 'deleteWebhook' @{ drop_pending_updates = $true }) } catch { Warn "deleteWebhook: $_" }

        Write-Host ""
        Write-Host "  >>> Abre Telegram, busca @$botUser y envíale  /start  <<<" -ForegroundColor Yellow
        Write-Host "  (esperando hasta 5 minutos)"
        $userId = $null; $nombre = ''; $alias = ''
        $limite = (Get-Date).AddMinutes(5); $offset = 0
        while ((Get-Date) -lt $limite -and -not $userId) {
            try {
                $u = Invoke-Telegram $TokenTelegram 'getUpdates' @{ timeout = 20; offset = $offset; allowed_updates = @('message') } 40
            } catch { Warn "getUpdates: $_"; Start-Sleep -Seconds 3; continue }
            foreach ($upd in @($u.result)) {
                $offset = [int64]$upd.update_id + 1
                $msg = Get-Prop $upd 'message'
                if (-not $msg) { continue }
                $chat = Get-Prop $msg 'chat'
                $from = Get-Prop $msg 'from'
                $texto = [string](Get-Prop $msg 'text')
                if ($chat -and $from -and ([string](Get-Prop $chat 'type')) -eq 'private' -and $texto.Trim() -match '^/start(@\w+)?(\s|$)') {
                    $userId = [int64](Get-Prop $from 'id')
                    $nombre = [string](Get-Prop $from 'first_name')
                    $alias  = [string](Get-Prop $from 'username')
                    break
                }
            }
        }
        if ($offset -gt 0) { try { [void](Invoke-Telegram $TokenTelegram 'getUpdates' @{ offset = $offset; timeout = 0 }) } catch { } }
        if (-not $userId) { Stop-Con 'No se recibió /start en 5 minutos. Vuelve a ejecutar el instalador.' }
        Write-Host ""
        $aliasTxt = ''; if ($alias) { $aliasTxt = "  (@$alias)" }
        Write-Host "  Recibí /start de: $nombre$aliasTxt  ID $userId" -ForegroundColor White
        $conf = Read-Host '  ¿Eres tú? Solo esa cuenta quedará autorizada (S/N)'
        if ($conf -notmatch '^[sSyY]') { Stop-Con 'Cuenta no confirmada. No se autorizó a nadie; vuelve a ejecutar el instalador.' }
        Ok "Autorizado únicamente el ID $userId."

        # ───────────────────────────────────────────────────────────────
        Paso '8/11  Portal web y credenciales'
        $PortalToken = New-TokenAleatorio 32
        $portalHash  = Get-Sha256Hex $PortalToken
        Save-TokenPortal (Join-Path $SecDir 'portal-token.dpapi') $PortalToken
        Ok 'Token del portal generado y guardado cifrado (DPAPI, solo tu usuario de Windows).'

        # ───────────────────────────────────────────────────────────────
        Paso '9/11  Escribiendo la configuración'
        $tpl = Get-Content -Path (Join-Path $PaqueteDir 'config\config.template.toml') -Raw -Encoding UTF8
        $cfg = $tpl.Replace('{{BOT_TOKEN}}', $TokenTelegram).Replace('{{USER_ID}}', [string]$userId).Replace('{{PORTAL_SHA256}}', $portalHash)
        $cfg = $cfg.Replace('{{EMBED_DIMS}}', [string]$dims).Replace('{{HOME_DIR}}', $HomeDir).Replace('{{TIMEZONE}}', $Zona)
        if ($cfg -match '\{\{[A-Z_]+\}\}') { Stop-Con 'Quedaron marcadores sin reemplazar en la configuración.' }
        Write-ArchivoUtf8SinBom $CfgPath $cfg
        $cfg = $null
        Ok "Configuración escrita en $CfgPath"
    } else {
        Info 'Modo REPARAR: se conserva config.toml, memoria y credenciales.'
        $portalHash = $null
    }

    # Scripts de mantenimiento junto a la instalación
    foreach ($f in 'Comun.ps1', 'Diagnostico.ps1', 'Actualizar.ps1', 'Probar-Modelo.ps1', 'Mostrar-TokenPortal.ps1', 'Iniciar.ps1', 'Configurar-Google.ps1', 'Ajustar-Herramientas.ps1', 'Autorizar-Google.ps1') {
        Copy-Item (Join-Path $PSScriptRoot $f) (Join-Path $Raiz $f) -Force
    }
    foreach ($f in 'Start-RustFox.cmd', 'Stop-RustFox.cmd', 'Configurar-Google.cmd', 'Token-Portal.cmd', 'Diagnostico.cmd', 'Actualizar.cmd', 'Ajustar-Herramientas.cmd', 'Autorizar-Google.cmd') { Copy-Item (Join-Path $PaqueteDir $f) (Join-Path $Raiz $f) -Force }
    $srvDir = Join-Path $Raiz 'servidor'
    if (-not (Test-Path $srvDir)) { New-Item -ItemType Directory -Path $srvDir -Force | Out-Null }
    Copy-Item (Join-Path $PaqueteDir 'servidor\google_simple.py') (Join-Path $srvDir 'google_simple.py') -Force
    foreach ($d in @($HomeDir, $SecDir)) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }
    Protect-Directorio $SecDir
    Protect-Directorio $HomeDir

    # ───────────────────────────────────────────────────────────────────
    Paso '10/11  Iniciando RustFox y verificando'
    $p = Start-RustFoxOculto $Raiz
    Info "RustFox iniciado (PID $($p.Id)). Esperando al portal..."
    $listo = $false
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Seconds 1
        if ($p.HasExited) { break }
        if (Test-PuertoPortal 8090) { $listo = $true; break }
    }
    if (-not $listo) {
        $err = Join-Path $LogsDir 'rustfox-stderr.log'
        if (Test-Path $err) { Write-Host "  --- últimas líneas de stderr ---" -ForegroundColor Yellow; Get-Content $err -Tail 20 | ForEach-Object { Write-Host ("  " + (Hide-Secretos $_)) } }
        Protect-Directorio $HomeDir; Protect-Directorio $CfgPath
        Stop-Con "RustFox no abrió el portal. Revisa $LogsDir"
    }
    Ok 'Portal respondiendo en http://127.0.0.1:8090'

    # Solo loopback
    $esc = @(Get-EscuchaPortal 8090)
    $expuesto = @($esc | Where-Object { $_.LocalAddress -ne '127.0.0.1' -and $_.LocalAddress -ne '::1' })
    if ($expuesto.Count -gt 0) { Fail ("El puerto 8090 escucha en: " + (($expuesto | ForEach-Object { $_.LocalAddress }) -join ', ')); [void](Stop-RustFoxLimpio $Raiz); Stop-Con 'Portal expuesto fuera de loopback; RustFox detenido por seguridad.' }
    Ok 'El portal escucha solo en 127.0.0.1 (no expuesto a la red local).'

    # El token de Telegram debe haberse movido al almacén de credenciales
    Start-Sleep -Seconds 2
    $cfgTxt = Get-Content $CfgPath -Raw
    if ($cfgTxt -match '\d{6,}:[A-Za-z0-9_-]{30,}') { Warn 'El token sigue en texto plano en config.toml (RustFox no lo selló). La carpeta está restringida a tu usuario; revisa INFORME.md.' }
    else { Ok 'El token de Telegram fue movido al Administrador de credenciales y borrado de config.toml.' }
    $cfgTxt = $null
    if (Remove-RespaldoConToken $Raiz) { Ok 'Se eliminó config.toml.bak (RustFox lo deja con una copia del token en texto plano).' }

    # Autenticación del portal + chat de extremo a extremo
    if ($PortalToken) {
        $ses = New-Object Microsoft.PowerShell.Commands.WebRequestSession
        try {
            $bad = $false
            try { [void](Invoke-WebRequest -Uri 'http://127.0.0.1:8090/api/auth/login' -Method Post -ContentType 'application/json' -Body '{"token":"incorrecto"}' -UseBasicParsing -TimeoutSec 10) } catch { $bad = $true }
            if ($bad) { Ok 'El portal rechaza tokens incorrectos.' } else { Warn 'El portal aceptó un token incorrecto (inesperado).' }
            $login = Invoke-WebRequest -Uri 'http://127.0.0.1:8090/api/auth/login' -Method Post -ContentType 'application/json' -Body (@{ token = $PortalToken } | ConvertTo-Json -Compress) -UseBasicParsing -WebSession $ses -TimeoutSec 10
            if ($login.StatusCode -eq 200) { Ok 'Autenticación del portal funcional.' }
        } catch { Warn ("Login del portal: " + (Hide-Secretos $_.Exception.Message)) }
        Info 'Prueba de extremo a extremo: mensaje al asistente a través del portal (puede tardar 1-2 min en CPU)...'
        try {
            $resp = Invoke-WebRequest -Uri 'http://127.0.0.1:8090/api/chat' -Method Post -ContentType 'application/json' `
                -Body ([Text.Encoding]::UTF8.GetBytes((@{ text = 'Responde solo con la palabra: listo' } | ConvertTo-Json -Compress))) `
                -UseBasicParsing -WebSession $ses -TimeoutSec 400
            $sse = [string]$resp.Content
            if ($sse -match 'event:\s*error') { Warn ("El asistente devolvió un error: " + (Hide-Secretos ($sse.Substring(0, [Math]::Min(300, $sse.Length))))) }
            elseif ($sse -match 'event:\s*(token|done)') { Ok 'El asistente respondió a través del portal (pipeline RustFox -> Ollama -> LFM3 operativo).' }
            else { Warn 'Respuesta del chat sin eventos reconocibles; revisa los registros.' }
        } catch { Warn ("Chat de prueba: " + (Hide-Secretos $_.Exception.Message)) }
    }

    # Aviso por Telegram (confirma entrega; la prueba real es que le escribas)
    if ($TokenTelegram -and $userId) {
        try { [void](Invoke-Telegram $TokenTelegram 'sendMessage' @{ chat_id = $userId; text = 'RustFox con LFM3 quedó instalado en tu PC. Escríbeme algo para probar.' }); Ok 'Mensaje de aviso enviado a tu Telegram.' }
        catch { Warn "No se pudo enviar el aviso por Telegram: $_" }
    }

    # Uso de RAM
    $rf = @(Get-ProcesoRustFox $Raiz)
    $ol = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'ollama*' })
    $mbRf = 0; foreach ($x in $rf) { $mbRf += $x.WorkingSet64 / 1MB }
    $mbOl = 0; foreach ($x in $ol) { $mbOl += $x.WorkingSet64 / 1MB }
    Info ("RAM en uso ahora: RustFox {0:N0} MB, Ollama {1:N0} MB (total instalado: {2} GB)" -f $mbRf, $mbOl, $ramGb)

    # ───────────────────────────────────────────────────────────────────
    Paso '11/11  Resumen'
    if ($PortalToken) {
        try { Set-Clipboard -Value $PortalToken; Ok 'Token del portal copiado al portapapeles (no se imprime). Pégalo en la página de inicio de sesión.' }
        catch { Warn 'No se pudo copiar al portapapeles. Haz doble clic en Token-Portal.cmd.' }
        $PortalToken = $null
    }
    Write-Host ""
    Write-Host "  Instalación terminada." -ForegroundColor Green
    Write-Host "  Portal:  http://127.0.0.1:8090"
    Write-Host "  Iniciar: $Raiz\Start-RustFox.cmd     Detener: $Raiz\Stop-RustFox.cmd"
    Write-Host "  Token del portal más tarde:  doble clic en $Raiz\Token-Portal.cmd"
    Write-Host "  El inicio automático con Windows NO está configurado."
    Write-Host "  Opcional: conectar Gmail/Calendar/Tasks con  $Raiz\Configurar-Google.cmd"
    Write-Host "  Registro de esta instalación: $script:LogActual"
}
catch {
    Fail ("La instalación se detuvo: " + (Hide-Secretos $_.Exception.Message))
    Write-Host "  Registros conservados en: $LogsDir" -ForegroundColor Yellow
    exit 1
}
finally {
    $TokenTelegram = $null
}
