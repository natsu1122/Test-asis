<#
  Inicia (o detiene con -Detener) RustFox en segundo plano. Lo llaman Start-RustFox.cmd y Stop-RustFox.cmd.
  Una sola ventana, sin consolas adicionales: RustFox corre oculto y escribe en <instalación>\logs.
#>
param([switch]$Detener, [switch]$AbrirNavegador)

. (Join-Path $PSScriptRoot 'Comun.ps1')
$Raiz = Get-RaizInstalacion
[void](Initialize-Log (Join-Path $Raiz 'logs') 'inicio')

try {
    if ($Detener) {
        $n = Stop-RustFoxLimpio $Raiz
        if ($n -gt 0) { Ok "RustFox detenido ($n proceso/s)." } else { Info 'RustFox no estaba en ejecución.' }
        Write-Host '  Ollama se deja en marcha (descarga el modelo de RAM solo tras unos minutos de inactividad).'
        return
    }

    if (-not (Test-Path (Join-Path $Raiz 'home\config.toml'))) { Stop-Con 'No hay instalación. Ejecuta Instalar.cmd primero.' }
    if (@(Get-ProcesoRustFox $Raiz).Count -gt 0) { Ok 'RustFox ya está en ejecución.'; Info 'Portal: http://127.0.0.1:8090'; return }

    $ollama = Find-OllamaExe
    if (-not $ollama) { Stop-Con 'No se encontró Ollama. Instálalo desde https://ollama.com/download' }
    if (-not (Start-OllamaSiNecesario $ollama)) { Stop-Con 'Ollama no responde en 127.0.0.1:11434 ni se pudo iniciar. Abre la aplicación Ollama y reintenta.' }
    if (-not (Test-ModeloInstalado $script:ModeloPerfil)) { Warn "El perfil '$script:ModeloPerfil' no existe en Ollama; ejecuta Instalar.cmd y elige REPARAR." }

    $p = Start-RustFoxOculto $Raiz
    Info "Iniciando RustFox (PID $($p.Id))..."
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Seconds 1
        if ($p.HasExited) { break }
        if (Test-PuertoPortal 8090) {
            [void](Remove-RespaldoConToken $Raiz)
            Ok 'RustFox en marcha. Portal: http://127.0.0.1:8090'
            if ($AbrirNavegador) { Start-Process 'http://127.0.0.1:8090' }
            return
        }
    }
    $err = Join-Path $Raiz 'logs\rustfox-stderr.log'
    if (Test-Path $err) { Get-Content $err -Tail 15 | ForEach-Object { Write-Host ("  " + (Hide-Secretos $_)) } }
    Stop-Con "RustFox no arrancó correctamente. Ejecuta Diagnostico.ps1. Registros: $(Join-Path $Raiz 'logs')"
} catch {
    Write-Host "  $(Hide-Secretos $_.Exception.Message)" -ForegroundColor Red
    exit 1
}
