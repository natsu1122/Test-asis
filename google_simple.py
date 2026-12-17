"""Servidor MCP minimo para el asistente: 5 herramientas simples sobre workspace-mcp.

Las herramientas originales de workspace-mcp tienen esquemas enormes (manage_event ~7K caracteres, 34
parametros). Con un modelo de 1.7B y 8K de contexto eso desborda el prompt. Este puente expone solo lo
necesario, con 2-3 parametros por herramienta, y llama a workspace-mcp (que gestiona la autorizacion).
No guarda ni imprime credenciales. No lee la bandeja de Gmail.
"""
import json, os, queue, subprocess, sys, threading
from datetime import datetime, timedelta, timezone

from fastmcp import FastMCP

MAIL = os.environ.get("USER_GOOGLE_EMAIL", "")
TZ = os.environ.get("ASISTENTE_TZ", "America/La_Paz")
AVISO_AUTH = ("Falta autorizar Google. Pide al usuario que ejecute Autorizar-Google.cmd "
              "(carpeta de instalacion) y vuelva a intentar.")

mcp = FastMCP("google")
_lock = threading.Lock()
_proc = None
_q = queue.Queue()
_id = 10


def _lector(p):
    for linea in p.stdout:
        _q.put(linea)
    _q.put(None)


def _enviar(o):
    _proc.stdin.write(json.dumps(o) + "\n")
    _proc.stdin.flush()


def _esperar(i, timeout=90):
    while True:
        l = _q.get(timeout=timeout)
        if l is None:
            raise RuntimeError("El servidor de Google se cerro")
        try:
            r = json.loads(l)
        except ValueError:
            continue
        if r.get("id") == i:
            return r


def _arrancar():
    global _proc
    if _proc and _proc.poll() is None:
        return
    exe = os.path.join(os.path.dirname(sys.executable), "workspace-mcp.exe" if os.name == "nt" else "workspace-mcp")
    _proc = subprocess.Popen([exe, "--tools", "gmail", "calendar", "tasks"], stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, stderr=sys.stderr, text=True, encoding="utf-8")
    threading.Thread(target=_lector, args=(_proc,), daemon=True).start()
    _enviar({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
        "protocolVersion": "2024-11-05", "capabilities": {}, "clientInfo": {"name": "google_simple", "version": "1"}}})
    _esperar(1)
    _enviar({"jsonrpc": "2.0", "method": "notifications/initialized"})


def _llamar(nombre, args):
    global _id
    with _lock:
        try:
            _arrancar()
            _id += 1
            args = dict(args, user_google_email=MAIL)
            _enviar({"jsonrpc": "2.0", "id": _id, "method": "tools/call", "params": {"name": nombre, "arguments": args}})
            r = _esperar(_id)
        except Exception as e:  # noqa
            return "Error al hablar con Google: %s" % e
    if "error" in r:
        txt = str(r["error"].get("message", r["error"]))
    else:
        txt = "".join(c.get("text", "") for c in r["result"].get("content", []))
    if "ACTION REQUIRED" in txt or "Authentication Needed" in txt:
        return AVISO_AUTH
    return txt[:3000]


def _fin(inicio, fin):
    if fin:
        return fin
    if len(inicio) == 10:
        d = datetime.strptime(inicio, "%Y-%m-%d") + timedelta(days=1)
        return d.strftime("%Y-%m-%d")
    d = datetime.fromisoformat(inicio) + timedelta(hours=1)
    return d.strftime("%Y-%m-%dT%H:%M:%S")


@mcp.tool()
def crear_evento(titulo: str, inicio: str, fin: str = "") -> str:
    """Crea un evento en el calendario. inicio y fin: 2026-12-16T15:00:00 (hora local) o solo fecha 2026-12-16 (todo el dia)."""
    inicio = inicio.strip()
    return _llamar("manage_event", {"action": "create", "summary": titulo, "start_time": inicio,
                                    "end_time": _fin(inicio, fin.strip()), "timezone": TZ, "calendar_id": "primary"})


@mcp.tool()
def ver_eventos(desde: str = "", hasta: str = "") -> str:
    """Lista eventos del calendario entre dos fechas (2026-12-16). Sin fechas: los proximos."""
    a = {"calendar_id": "primary", "max_results": 10}
    if desde:
        a["time_min"] = desde if len(desde) > 10 else desde + "T00:00:00Z"
    if hasta:
        a["time_max"] = hasta if len(hasta) > 10 else hasta + "T23:59:59Z"
    return _llamar("get_events", a)


def _lista_defecto():
    t = _llamar("list_task_lists", {})
    import re
    m = re.search(r"ID:\s*([A-Za-z0-9_\-]+)", t)
    return m.group(1) if m else "@default"


@mcp.tool()
def crear_tarea(titulo: str, fecha: str = "", notas: str = "") -> str:
    """Crea una tarea en Google Tasks. fecha opcional: 2026-12-16."""
    a = {"action": "create", "task_list_id": "@default", "title": titulo}
    if fecha:
        a["due"] = fecha if "T" in fecha else fecha + "T00:00:00Z"
    if notas:
        a["notes"] = notas
    r = _llamar("manage_task", a)
    if r != AVISO_AUTH and any(x in r.lower() for x in ("404", "not found", "invalid", "error")):
        a["task_list_id"] = _lista_defecto()
        r = _llamar("manage_task", a)
    return r


@mcp.tool()
def ver_tareas() -> str:
    """Lista las tareas pendientes de Google Tasks."""
    r = _llamar("list_tasks", {"task_list_id": "@default", "show_completed": False})
    if r != AVISO_AUTH and any(x in r.lower() for x in ("404", "not found", "invalid", "error")):
        r = _llamar("list_tasks", {"task_list_id": _lista_defecto(), "show_completed": False})
    return r


@mcp.tool()
def enviar_correo(para: str, asunto: str, texto: str) -> str:
    """Envia un correo desde la cuenta Gmail del usuario. Se envia de inmediato."""
    return _llamar("send_gmail_message", {"to": para, "subject": asunto, "body": texto})


if __name__ == "__main__":
    mcp.run()
