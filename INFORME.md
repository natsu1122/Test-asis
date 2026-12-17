# Informe de cambios, pruebas y limitaciones

Paquete: RustFox **v1.0.10** (binario oficial de GitHub Releases) + **LFM3 1.7B** vía Ollama.

## 1. Decisión principal: no se modificó el código de RustFox

La auditoría del código (config.rs, main.rs, llm.rs, portal, secret_store, sandbox) mostró que RustFox ya soporta
todo lo pedido solo con configuración: proveedor `type = "ollama"`, embeddings por API compatible con OpenAI,
portal con `bind` y `token_sha256`, lista blanca de herramientas por bot, sellado de secretos y binario oficial
para Windows (`x86_64-pc-windows-msvc`). Por eso **no hay fork**: se descarga el binario oficial, se verifica su
SHA-256 y se genera `config.toml`. Ventaja: `Actualizar.ps1` puede instalar futuras versiones sin reaplicar parches.
Todos los campos TOML de `config/config.template.toml` fueron cargados con el cargador real (`Config::load`) de v1.0.10.

## 2. Qué se probó realmente y qué no

| Prueba | Estado | Cómo |
|---|---|---|
| Config generada es válida | **Hecha** | Cargada con el código real de RustFox v1.0.10 |
| Arranque de RustFox | **Hecha (Linux, no Windows)** | Binario compilado desde el mismo código en Linux |
| Conexión con Ollama / ruta de chat | **Parcial** | Contra un Ollama *simulado* (stub): confirma que RustFox llama a `/v1/chat/completions` con el modelo `lfm3-rustfox` y a `/v1/embeddings` |
| Respuesta real de LFM3 | **NO hecha** | No hay Ollama ni el modelo en este entorno. Lo comprueba `Probar-Modelo.ps1` en tu PC |
| Conversación por Telegram | **Parcial** | Contra un Telegram *simulado*: llega `/start`/mensaje del ID 42, responde; el rechazo de IDs no autorizados no se probó. Telegram real estaba bloqueado en el entorno |
| Detección del ID con `/start` | **NO hecha con Telegram real** | La lógica de `getUpdates` está escrita pero no ejecutada |
| Portal solo en loopback | **Hecha (Linux)** | Socket escuchando únicamente en 127.0.0.1:8090 |
| Autenticación del portal | **Hecha** | Token incorrecto → 401; sin sesión → 401; token correcto → 200 |
| Memoria SQLite persistente | **Hecha** | Historial y búsqueda de memoria intactos tras reiniciar |
| Reinicio conserva configuración | **Hecha** | Idem |
| Una sola instancia | **Hecha** | Segundo arranque rechazado por bloqueo |
| Errores de Ollama | **Hecha** | Con Ollama caído, el portal devuelve el error real de conexión (no se cuelga) |
| Sellado del token de Telegram | **Hecha (almacén de Linux)** | Ver hallazgo 3.1; en Windows usará el Administrador de credenciales, **no verificado** |
| Scripts PowerShell | **NO ejecutados** | No se pudo instalar PowerShell aquí. Solo revisión estática de paréntesis/comillas. Pueden tener errores de sintaxis o de comportamiento en Windows |
| Instalador completo en Windows | **NO hecha** | Es la primera ejecución real que ocurrirá en tu PC |
| Reinicio del PC | **NO hecha** | Por diseño: `Start-RustFox.cmd` es idempotente |
| Uso de RAM en tu equipo | **NO medida** | El instalador y `Diagnostico.ps1` la reportan al ejecutarse |
| Binario de Windows ejecutado | **NO** | Solo se verificó su hash y su contenido |

## 3. Hallazgos de seguridad y diseño

1. **Copia con el token en texto plano.** Al sellar el token, RustFox deja `config.toml.bak` con el token original.
   El instalador y cada inicio lo borran, y `Diagnostico.ps1` lo comprueba. (Verificado en Linux.)
2. **Comandos en Windows.** El sandbox de RustFox no existe en Windows: `trusted` ejecuta comandos sin confinar ni pedir
   aprobación; `sandbox` los rechaza. Se usa `sandbox`, y `execute_command` queda fuera de la lista de herramientas.
   Esto cumple "no ejecutar comandos arbitrarios", pero significa que **no hay automatización por shell**.
3. **Herramientas excluidas** del asistente: `execute_command`, `try_new_tech`, `self_upgrade`, `patch_skill`,
   `write_skill_file`, `write_agent_file`, `update_soul_file`, `revert_soul_file`. Se mantienen archivos del workspace,
   memoria, planes, agentes/subagentes, tareas programadas y lectura de skills.
4. **Aprobación de operaciones destructivas.** No se encontró un mecanismo de aprobación interactiva en RustFox para
   estas operaciones; la protección es excluir las herramientas peligrosas. `write_file` sigue disponible y limitado al workspace.
5. **Binario sin firmar** y sin sumas oficiales: el SHA-256 fijado es el que calculé al descargarlo. Quien tenga acceso a
   esa descarga original debería contrastarlo. SmartScreen puede avisar.
6. **Token del portal:** se guarda cifrado con DPAPI y se copia al portapapeles (no se imprime). En `config.toml`
   solo está su hash. Un portapapeles puede ser leído por otros programas mientras contenga el token.
7. **Cookie de sesión** del portal: sobrevive a reinicios; `Mostrar-TokenPortal.ps1 -Rotar` invalida el acceso.

## 4. Limitaciones de LFM3 1.7B (documentadas, sin cambiar de modelo)

- Ollama lista `lfm3:1.7b` con capacidades *tools* y *thinking*, contexto de 256K y 1,1–1,7 GB. La página **no indica
  versión mínima de Ollama**; tu versión declarada (0.40.22) no pude contrastarla. La compatibilidad real se decide
  en el paso 3–5 del instalador (descarga + prueba).
- **Perfil asistente (actual):** solo 6 herramientas (memoria y recordatorios) + 5 de Google si lo conectas = 11. Medido con un servidor Ollama simulado: el prompt de sistema de RustFox ocupa ~8.6K caracteres fijos y cada herramienta suma ~0.8K; con 30 herramientas eran ~24K caracteres solo de definiciones (la causa más probable de que tu bot se quedara en «Working» en CPU; no confirmado con el modelo real). `Ajustar-Herramientas.cmd` aplica este perfil. Antes: RustFox enviaba 21 definiciones de herramientas por turno (33 sin lista blanca). En un modelo de 1.7B con 8K de contexto
  eso ocupa mucho contexto y degrada la fiabilidad del tool calling. Si `Probar-Modelo.ps1` falla en tool calling, el
  instalador avisa y puedes seguir como chat con memoria. Mitigación: reducir `tools` en `config.toml`.
- Inferencia solo CPU en un i5-7400 (4 hilos): espera respuestas lentas (decenas de segundos a minutos con herramientas).
  `llm_request_timeout_secs = 300` lo tiene en cuenta.
- La GTX 750 Ti (2 GB, Maxwell) se desactiva a propósito (`num_gpu 0`).
- Funciones que dependen de razonar bien (subagentes en paralelo, planes largos, tareas programadas complejas) deben
  considerarse experimentales con este modelo.
- Extracción automática de skills desactivada para ahorrar llamadas al modelo.
- No se configuró ningún servidor MCP: no hay ninguno necesario y cada uno añade herramientas al contexto.
  Se pueden añadir editando `config.toml`.

## 5. Integración con Google (añadida a petición, `Configurar-Google.ps1`)

- RustFox soporta MCP; su ejemplo oficial de Google (`google-workspace-mcp`) **no incluye Tasks**, por eso se usa
  `workspace-mcp` (Gmail, Calendar y Tasks), ejecutado con `uvx`.
- Los nombres de herramientas se tomaron de la documentación del proyecto (`send_gmail_message`, `draft_gmail_message`,
  `get_events`, `manage_event`, `list_tasks`, `manage_task`...). En RustFox se llaman `mcp_google_<herramienta>` y
  deben estar en la lista `tools` del bot, cosa que el script hace.
- **Probado:** la edición de `config.toml` que hace el script (misma expresión regular) carga correctamente con el
  cargador real de RustFox (11 herramientas en el perfil asistente, servidor `google`).
- **NO probado:** que `uvx workspace-mcp` arranque en tu PC, que el cliente OAuth tipo "Aplicación de escritorio"
  funcione, el flujo de la primera autorización (la documentación que pude leer no lo describe en modo stdio, usa un
  callback local en el puerto 8000) y que el servidor MCP herede `GOOGLE_OAUTH_CLIENT_ID/SECRET` del entorno de RustFox.
- **Riesgo:** sin aprobación interactiva, el modelo puede enviar correos o modificar eventos por error o por
  inyección. Por eso no se activa la lectura de la bandeja. Más herramientas también reducen la fiabilidad de LFM3 1.7B.

## 6. Cosas que NO hace el paquete

- No instala Ollama (programa de terceros; se indica dónde descargarlo).
- No configura inicio automático con Windows.
- `-Compilar` (compilar desde fuente si no hay binario) está escrito pero **sin probar**.
- No hay voz (desactivada) ni acceso desde la red local.

## 7. Qué mirar si algo falla

`%LOCALAPPDATA%\RustFoxLFM3\logs\` y `Diagnostico.ps1`. Un error de PowerShell en el instalador es probable en alguna
parte, dado que no pudo ejecutarse: envía el texto del error (sin tokens) y se corrige.

## 8. Corrección: herramientas de Google demasiado grandes

- Error mío: estimé ~800 caracteres por herramienta, pero `manage_event` mide ~7.0K caracteres (34 parámetros) y
  `send_gmail_message` ~6.6K. Las 5 herramientas de Google sumaban ~20K+ caracteres; con el prompt base (~8.7K)
  el total pasaba del contexto de 8K tokens y el modelo perdía las instrucciones (respondía «¿qué necesitas que haga?»).
- Solución: `servidor/google_simple.py`, un puente MCP mínimo (5 herramientas: `crear_evento`, `ver_eventos`,
  `crear_tarea`, `ver_tareas`, `enviar_correo`) que llama a `workspace-mcp` por dentro. Mide ~2.5K caracteres.
  Prompt total medido en pruebas con 11 herramientas: ~8.9K (sistema) + ~6.5K (herramientas) caracteres.
- **Probado (Linux, Google simulado):** el puente arranca, lista las 5 herramientas, RustFox lo carga como servidor MCP
  y devuelve el aviso «falta autorizar» cuando no hay credenciales; `uvx --from workspace-mcp python` funciona.
- **NO probado:** llamadas reales a Google (necesitan tu autorización), que `@default` sea aceptado como lista de
  tareas (hay un plan B que busca el ID), y que LFM3 1.7B elija bien las herramientas y rellene los parámetros.

## 9. Skills

- RustFox incluye 15 skills (código, creación de agentes/skills, análisis de repositorios...). Su catálogo va en cada
  prompt. `Ajustar-Herramientas.cmd` apunta `[skills] directory` a `skills-asistente` (solo `memory-manager`); no borra
  nada, las originales siguen en `home\skills` y se revierte quitando esa línea.
- Medido (Linux, Ollama simulado): prompt de sistema 8.866 -> 6.837 caracteres (-23%). Fuera de los avisos del
  portal («bundled skills cannot be deleted here»), eso es normal: son las incluidas y no se borran desde allí.
