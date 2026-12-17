# RustFox + LFM3 1.7B — asistente personal local para Windows

Asistente basado en [RustFox](https://github.com/chinkan/RustFox) v1.0.10 que usa **LFM3 1.7B mediante Ollama**,
sin ninguna API externa para generar respuestas. Se usa desde **Telegram** y desde un **portal web local**
(`http://127.0.0.1:8090`). Ajustado a Intel i5-7400, 12 GB de RAM, inferencia solo por CPU.

> Antes de empezar, lee la sección **Limitaciones** de `INFORME.md`: LFM3 1.7B es un modelo muy pequeño y
> las llamadas a herramientas pueden ser poco fiables. El instalador lo comprueba con una prueba real en tu PC.

## Requisitos

- Windows 10/11 de 64 bits y PowerShell 5.1 (viene con Windows).
- **Ollama ya instalado** (https://ollama.com/download). El instalador no lo instala por ti.
- ~4 GB libres (modelo ≈1,1 GB + embeddings ≈0,3 GB + RustFox ≈50 MB) e Internet para las descargas.
- Un bot de Telegram creado con **@BotFather** (te da un token como `123456789:AA...`).

## Instalación (lo único que haces tú)

1. Extrae el ZIP en cualquier carpeta.
2. Doble clic en **`Instalar.cmd`**.
3. Cuando lo pida, pega el **token de Telegram** (no se muestra al escribir; se queda solo en tu PC).
4. En Telegram, abre tu bot y envíale **`/start`**. El instalador detecta tu ID, te lo muestra y te pide confirmar.
5. Espera. Al final tendrás el token del portal **copiado al portapapeles** (no se imprime en pantalla).

Si Windows muestra “Windows protegió tu PC” (SmartScreen) al ejecutar `rustfox.exe`, es porque el binario oficial
de RustFox **no está firmado**. El instalador solo lo ejecuta tras verificar su SHA-256.

## Uso diario

| Acción | Cómo |
|---|---|
| Iniciar | `Start-RustFox.cmd` en `%LOCALAPPDATA%\RustFoxLFM3` (RustFox corre oculto, sin consolas extra) |
| Detener | `Stop-RustFox.cmd` |
| Portal | http://127.0.0.1:8090 — pega el token del portal |
| Ver token del portal | `Token-Portal.cmd` (lo copia al portapapeles; con `-Mostrar` lo imprime; `-Rotar` genera otro) |
| Diagnóstico | `Diagnostico.cmd` (`-ProbarModelo` para pruebas completas) |
| Actualizar RustFox | `Actualizar.cmd` |

Tras reiniciar el PC solo hay que volver a ejecutar `Start-RustFox.cmd`. **No se configuró inicio automático.**

## Gmail, Google Calendar y Google Tasks (opcional)

Después de instalar, ejecuta `Configurar-Google.cmd` (en `%LOCALAPPDATA%\RustFoxLFM3`). Usa el servidor MCP
[workspace-mcp](https://github.com/taylorwilsdon/google_workspace_mcp) y te guía para crear un cliente OAuth propio
en Google Cloud Console (gratis). El secreto del cliente se guarda cifrado con DPAPI, no en `config.toml`.
Habilita: **enviar/redactar correos**, **ver/crear/modificar eventos** y **gestionar tareas**.
**No** se habilita la lectura de tu bandeja (reduce el riesgo de que un correo malicioso dé órdenes al modelo).
Atención: RustFox no ofrece aprobación interactiva, así que el envío de correos no pide confirmación.
Después ejecuta `Autorizar-Google.cmd`: abre la ventana de acceso de Google (el servidor no la abre por sí solo; el enlace solo lo recibe el modelo). Si falla o quieres repetir el registro, vuelve a ejecutarlo.

Para quitarlo: `Configurar-Google.cmd -Quitar`.

## Perfil de asistente (pocas herramientas)

El modelo es pequeño (1.7B, 8K de contexto, solo CPU): cada herramienta añade ~800 caracteres al prompt y lo vuelve más lento y menos fiable. El perfil por defecto solo permite memoria, recordatorios y (si conectas Google) enviar correo, eventos y tareas. Sin código, archivos, agentes ni comandos. Si ya instalaste, haz doble clic en `Ajustar-Herramientas.cmd` (en `%LOCALAPPDATA%\RustFoxLFM3`) para aplicarlo; guarda copia `config.toml.pre-herramientas.bak` y reinicia el bot.

## Qué se instala y dónde

Todo en `%LOCALAPPDATA%\RustFoxLFM3`:

- `bin\rustfox.exe` — binario oficial v1.0.10 verificado por SHA-256.
- `home\` — configuración (`config.toml`), memoria (`rustfox.db`), `workspace\`, skills y agentes.
- `secretos\portal-token.dpapi` — token del portal cifrado con DPAPI (solo tu usuario de Windows lo descifra).
- `logs\` — registros de instalación, de arranque y de RustFox.
- `backups\` — copias creadas por `Actualizar.ps1`.

El token de Telegram queda en el **Administrador de credenciales de Windows**: RustFox lo mueve ahí en el primer
arranque y lo borra de `config.toml`.

## Seguridad en resumen

- Portal solo en `127.0.0.1` (el instalador comprueba que no escuche en otra dirección).
- Solo tu ID de Telegram queda autorizado.
- `execute_command` está **deshabilitado**: en Windows, RustFox solo ofrece modo “trusted” (sin confinar, sin
  aprobación) o “sandbox” (que rechaza los comandos). Se usa “sandbox”. Además se excluyen del asistente las
  herramientas `try_new_tech`, `self_upgrade`, `patch_skill`, `write_skill_file`, `write_agent_file`,
  `update_soul_file` y `revert_soul_file`.
- Los archivos que el asistente lee/escribe se limitan a `home\workspace`.
- Las actualizaciones no tocan memoria, configuración ni credenciales.

## Si algo falla

El instalador muestra el error real y deja los registros en `%LOCALAPPDATA%\RustFoxLFM3\logs`. Ejecuta
`Diagnostico.ps1` y revisa el informe que genera (los secretos se ocultan automáticamente).
Detalles de diseño, pruebas realizadas y limitaciones: **`INFORME.md`**.
