<#
.SYNOPSIS
  Pruebas reales del perfil lfm3-rustfox contra tu Ollama local (misma ruta /v1 que usa RustFox).
.DESCRIPTION
  Conversación, instrucciones, salida estructurada, tool calling, persistencia de contexto y manejo de errores.
  No simula nada: cada prueba hace una llamada real al modelo y evalúa la respuesta.
.PARAMETER Rapido
  Solo conversación y tool calling.
#>
param([switch]$Rapido, [string]$Modelo = 'lfm3-rustfox')

. (Join-Path $PSScriptRoot 'Comun.ps1')
if (-not $script:LogActual) { [void](Initialize-Log (Join-Path (Get-RaizInstalacion) 'logs') 'prueba-modelo') }

$resultados = New-Object System.Collections.ArrayList
function Registrar([string]$Nombre, [string]$Estado, [string]$Detalle) {
    [void]$resultados.Add([pscustomobject]@{ Prueba = $Nombre; Estado = $Estado; Detalle = $Detalle })
    $color = 'Green'; if ($Estado -eq 'FALLO') { $color = 'Red' } elseif ($Estado -eq 'LIMITADO') { $color = 'Yellow' }
    Write-Host ("  [{0}] {1} - {2}" -f $Estado, $Nombre, $Detalle) -ForegroundColor $color
    Write-Log 'PRUEBA' ("{0}: {1} - {2}" -f $Nombre, $Estado, $Detalle)
}

function Get-Contenido($resp) {
    $msg = $resp.choices[0].message
    $c = ''
    if ($msg.PSObject.Properties.Name -contains 'content' -and $msg.content) { $c = [string]$msg.content }
    return $c.Trim()
}
function Get-Corto([string]$t, [int]$n = 70) { $t = ($t -replace '\s+', ' '); if ($t.Length -gt $n) { return $t.Substring(0, $n) + '...' } return $t }

if (-not (Get-OllamaApiVersion)) { Stop-Con 'Ollama no responde en 127.0.0.1:11434.' }
if (-not (Test-ModeloInstalado $Modelo)) { Stop-Con "El modelo '$Modelo' no existe en Ollama. Ejecuta Instalar.cmd." }

Write-Host "Probando '$Modelo' (la primera llamada carga el modelo en RAM y puede tardar)..." -ForegroundColor Cyan

# 1. Conversación
try {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-ChatOllama -Modelo $Modelo -Mensajes @(@{ role = 'user'; content = 'Responde en español en una sola frase: ¿para qué sirve una base de datos?' })
    $sw.Stop()
    $c = Get-Contenido $r
    if ($c.Length -gt 5) { Registrar 'Conversación' 'OK' ("{0:N1}s - {1}" -f $sw.Elapsed.TotalSeconds, (Get-Corto $c)) }
    else { Registrar 'Conversación' 'FALLO' 'La respuesta llegó vacía (¿el modelo devolvió solo razonamiento?).' }
} catch { Registrar 'Conversación' 'FALLO' (Get-Corto $_.Exception.Message 200) }

if (-not $Rapido) {
    # 2. Comprensión de instrucciones
    try {
        $r = Invoke-ChatOllama -Modelo $Modelo -Mensajes @(@{ role = 'user'; content = 'Responde SOLO con la palabra AZUL en mayúsculas, sin nada más.' })
        $c = Get-Contenido $r
        if ($c -match '^\W*AZUL\W*$') { Registrar 'Instrucciones' 'OK' "Respuesta exacta: $c" }
        elseif ($c -match 'AZUL') { Registrar 'Instrucciones' 'LIMITADO' ("Contiene AZUL pero añade texto: " + (Get-Corto $c)) }
        else { Registrar 'Instrucciones' 'FALLO' ("Respuesta: " + (Get-Corto $c)) }
    } catch { Registrar 'Instrucciones' 'FALLO' (Get-Corto $_.Exception.Message 200) }

    # 3. Respuesta estructurada (JSON)
    try {
        $r = Invoke-ChatOllama -Modelo $Modelo -Mensajes @(@{ role = 'user'; content = 'Devuelve únicamente un objeto JSON válido con las claves "nombre" y "edad" para una persona llamada Ana de 30 años. Sin explicaciones.' })
        $c = Get-Contenido $r
        $json = $c -replace '(?s)```(json)?', '' -replace '```', ''
        $m = [regex]::Match($json, '(?s)\{.*\}')
        if ($m.Success) {
            $o = $m.Value | ConvertFrom-Json
            if ($o.nombre -and $o.edad) { Registrar 'Respuesta estructurada' 'OK' ("JSON válido: " + (Get-Corto $m.Value)) }
            else { Registrar 'Respuesta estructurada' 'LIMITADO' 'JSON válido pero con claves distintas.' }
        } else { Registrar 'Respuesta estructurada' 'FALLO' ("Sin JSON: " + (Get-Corto $c)) }
    } catch { Registrar 'Respuesta estructurada' 'FALLO' (Get-Corto $_.Exception.Message 200) }
}

# 4. Tool calling
try {
    $tools = @(@{
        type = 'function'
        function = @{
            name = 'leer_nota'
            description = 'Lee una nota guardada por su título.'
            parameters = @{ type = 'object'; properties = @{ titulo = @{ type = 'string'; description = 'Título de la nota' } }; required = @('titulo') }
        }
    })
    $r = Invoke-ChatOllama -Modelo $Modelo -Herramientas $tools -Mensajes @(
        @{ role = 'system'; content = 'Eres un asistente. Usa las herramientas disponibles cuando hagan falta.' },
        @{ role = 'user'; content = 'Lee mi nota titulada "compras".' })
    $msg = $r.choices[0].message
    $tc = $null
    if ($msg.PSObject.Properties.Name -contains 'tool_calls' -and $msg.tool_calls) { $tc = $msg.tool_calls[0] }
    if ($tc -and $tc.function.name -eq 'leer_nota') {
        $argsTc = $tc.function.arguments
        if ($argsTc -is [string]) { try { $argsTc = $argsTc | ConvertFrom-Json } catch { $argsTc = $null } }
        if ($argsTc -and $argsTc.titulo) { Registrar 'Tool calling' 'OK' ("leer_nota(titulo='{0}')" -f $argsTc.titulo) }
        else { Registrar 'Tool calling' 'LIMITADO' 'Llamó a la herramienta pero con argumentos inválidos.' }
    } elseif ($tc) { Registrar 'Tool calling' 'LIMITADO' ("Herramienta incorrecta: " + $tc.function.name) }
    else { Registrar 'Tool calling' 'FALLO' ("No emitió tool_calls. Texto: " + (Get-Corto (Get-Contenido $r))) }
} catch { Registrar 'Tool calling' 'FALLO' (Get-Corto $_.Exception.Message 200) }

if (-not $Rapido) {
    # 5. Persistencia de contexto (multi-turno)
    try {
        $hist = @(
            @{ role = 'user'; content = 'Recuerda esto: mi número favorito es 47.' },
            @{ role = 'assistant'; content = 'Entendido, tu número favorito es 47.' },
            @{ role = 'user'; content = '¿Cuál es mi número favorito? Responde solo con el número.' })
        $r = Invoke-ChatOllama -Modelo $Modelo -Mensajes $hist
        $c = Get-Contenido $r
        if ($c -match '47') { Registrar 'Persistencia de contexto' 'OK' "Recordó el dato: $(Get-Corto $c)" }
        else { Registrar 'Persistencia de contexto' 'FALLO' ("Respuesta: " + (Get-Corto $c)) }
    } catch { Registrar 'Persistencia de contexto' 'FALLO' (Get-Corto $_.Exception.Message 200) }

    # 6. Manejo de errores (modelo inexistente)
    try {
        [void](Invoke-ChatOllama -Modelo 'modelo-que-no-existe-xyz' -Mensajes @(@{ role = 'user'; content = 'hola' }) -TimeoutSec 30)
        Registrar 'Manejo de errores' 'FALLO' 'Ollama aceptó un modelo inexistente (inesperado).'
    } catch {
        $txt = $_.Exception.Message
        $status = ''
        if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
        if ($status -eq 404 -or $txt -match 'not found') { Registrar 'Manejo de errores' 'OK' "Ollama devuelve un error claro (HTTP $status) para un modelo inexistente." }
        else { Registrar 'Manejo de errores' 'LIMITADO' (Get-Corto $txt 150) }
    }
}

Write-Host ""
$fallos = @($resultados | Where-Object { $_.Estado -eq 'FALLO' }).Count
$limit  = @($resultados | Where-Object { $_.Estado -eq 'LIMITADO' }).Count
Write-Host ("Resumen: {0} OK, {1} limitadas, {2} fallidas." -f @($resultados | Where-Object { $_.Estado -eq 'OK' }).Count, $limit, $fallos)
$salida = Join-Path (Get-RaizInstalacion) 'logs\ultima-prueba-modelo.json'
try { $resultados | ConvertTo-Json -Depth 3 | Set-Content -Path $salida -Encoding UTF8 } catch { }
if (($resultados | Where-Object { $_.Prueba -eq 'Conversación' -and $_.Estado -eq 'FALLO' })) { exit 2 }
if (($resultados | Where-Object { $_.Prueba -eq 'Tool calling' -and $_.Estado -ne 'OK' })) { exit 3 }
exit 0
