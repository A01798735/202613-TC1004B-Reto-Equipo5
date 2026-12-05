"""
Servidor de la Pulsera IA (etapa 2)

  POST /vitals  -> lote de signos vitales (JSON) desde la pulsera
  POST /audio   -> audio crudo PCM 16 kHz, 16 bits, mono
                   voz->texto (Whisper) -> LLM con memoria -> notificacion ntfy
  GET  /latest   -> ultimos signos crudos (para depurar)
  GET  /status   -> ultimo valor de cada signo, bateria y hace cuanto se vio la pulsera (app)
  GET  /history  -> promedios por intervalo para graficas (app)
  GET  /messages -> conversacion con la IA (app)
  GET  /memories -> recuerdos guardados (app)
  POST /alert    -> alerta inmediata desde la pulsera (caida) -> notificacion urgente
  GET  /alerts   -> historial de alertas (caidas, pulso, SpO2, bateria, meta de pasos)
  GET  /steps    -> pasos por dia (app)
  GET/POST /settings -> meta de pasos (app)
  GET  /notify-info  -> tema de ntfy para suscribirse (app)
  POST /devices      -> registra el token de push (APNs) del iPhone y sus preferencias
  GET  /todos        -> pendientes del dia + habitos (permanentes) + atrasados (app y widget)
  POST /todos        -> agrega uno a mano;  POST /todos/{id}/toggle -> marcar/desmarcar
  POST /todos/{id}/move -> cambiar de dia;  DELETE /todos/{id} -> quitar (queda en el registro)
  GET  /todos/history -> registro por dia (que se hizo y que no)
  POST /query        -> consulta SQL de SOLO LECTURA (SELECT) para explorar los datos
  Por voz: si lo que dices empieza con "recordar" / "recuerdame", se agrega a pendientes.

Push de Apple (opcional): APNS_KEY (contenido del .p8 en base64), APNS_KEY_ID, APNS_TEAM_ID,
APNS_TOPIC (bundle id de la app). Sin ellas solo se usa ntfy.
  GET  /alarms   -> historial de alarmas de signos vitales que llegaron por MQTT
  GET  /health   -> prueba rapida (sin token)

MQTT (entrega TC1004B): un hilo suscrito a reto2026/eq05/data y reto2026/eq05/status en
broker.hivemq.com. Cada muestra se guarda en vitals; si un signo sale de rango 3 lecturas
seguidas se guarda en alarms y se avisa por ntfy (y push de Apple). "offline" = pulsera
desconectada. Variables: MQTT_ENABLED=0 lo apaga, MQTT_BASE cambia el prefijo de los topicos.

En la nube (Railway): DB_PATH=/data/pulsera.db y REC_DIR=/data/recordings en un volumen.

Sin OPENAI_API_KEY funciona en modo de prueba (respuestas falsas).
"""
import base64
import hmac
import re
import unicodedata
import io
import json
import os
import sqlite3
import threading
import time
import wave
from contextlib import closing
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo
from typing import List, Optional

import requests
from dotenv import load_dotenv
from fastapi import FastAPI, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel

load_dotenv()
import sys
sys.stdout.reconfigure(line_buffering=True)   # logs al momento (Railway / MQTT)

API_TOKEN = os.getenv("API_TOKEN", "")
OPENAI_API_KEY = os.getenv("OPENAI_API_KEY", "")
NTFY_SERVER = os.getenv("NTFY_SERVER", "https://ntfy.sh")
NTFY_TOPIC = os.getenv("NTFY_TOPIC", "")
STT_MODEL = os.getenv("STT_MODEL", "whisper-1")
CHAT_MODEL = os.getenv("CHAT_MODEL", "gpt-4o-mini")
# Algunos modelos nuevos exigen reasoning_effort=none para usar herramientas.
# Si tu modelo no lo acepta, deja esta variable vacia o borrala.
REASONING_EFFORT = os.getenv("REASONING_EFFORT", "").strip()
CHAT_EXTRA = {"reasoning_effort": REASONING_EFFORT} if REASONING_EFFORT else {}
DB_PATH = os.getenv("DB_PATH", "pulsera.db")


def _leer_llave_apns(v: str) -> str:
    """El .p8 puede venir en base64 (recomendado: una sola linea) o con \\n literales."""
    v = v.strip().strip('"').strip("'")
    if not v:
        return ""
    if "BEGIN" in v:
        return v.replace("\\n", "\n")
    try:
        return base64.b64decode(v).decode()
    except Exception:
        print("[apns] APNS_KEY no es base64 valido")
        return ""


APNS_KEY = _leer_llave_apns(os.getenv("APNS_KEY", ""))
APNS_KEY_ID = os.getenv("APNS_KEY_ID", "").strip()
APNS_TEAM_ID = os.getenv("APNS_TEAM_ID", "").strip()
APNS_TOPIC = os.getenv("APNS_TOPIC", "mx.tec.equipo5.pulseraApp").strip()
APNS_SANDBOX = os.getenv("APNS_SANDBOX", "1") != "0"   # primer intento; si falla se prueba el otro
APNS_OK = bool(APNS_KEY and APNS_KEY_ID and APNS_TEAM_ID)
REC_DIR = os.getenv("REC_DIR", "recordings")
HISTORIAL_TURNOS = 12
STEPS_GOAL_DEFAULT = int(os.getenv("STEPS_GOAL", "8000"))
# Umbrales de alertas automaticas (se revisan con cada lote de /vitals)
HR_ALTA = int(os.getenv("HR_ALTA", "120"))        # bpm en reposo
HR_BAJA = int(os.getenv("HR_BAJA", "45"))
SPO2_BAJA = int(os.getenv("SPO2_BAJA", "90"))
TEMP_ALTA = float(os.getenv("TEMP_ALTA", "38.5"))  # muneca, sin calibrar: umbral conservador
BAT_BAJA = int(os.getenv("BAT_BAJA", "15"))
TZ = ZoneInfo(os.getenv("TZ_NAME", "America/Mexico_City"))

os.makedirs(REC_DIR, exist_ok=True)
if os.path.dirname(DB_PATH):
    os.makedirs(os.path.dirname(DB_PATH), exist_ok=True)
app = FastAPI(title="Pulsera IA")

_client = None
if OPENAI_API_KEY:
    from openai import OpenAI
    _client = OpenAI(api_key=OPENAI_API_KEY)


# ---------------------------------------------------------------- base de datos
def db():
    con = sqlite3.connect(DB_PATH)
    con.row_factory = sqlite3.Row
    return con


def init_db():
    with closing(db()) as con:
        con.executescript(
            """
            CREATE TABLE IF NOT EXISTS vitals(
              ts REAL, device TEXT, hr INTEGER, spo2 INTEGER, temp REAL, mov INTEGER);
            CREATE TABLE IF NOT EXISTS messages(
              id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL, role TEXT, content TEXT);
            CREATE TABLE IF NOT EXISTS memories(
              id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL, text TEXT);
            CREATE INDEX IF NOT EXISTS idx_vitals_ts ON vitals(ts);
            CREATE TABLE IF NOT EXISTS alerts(
              id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL, device TEXT, type TEXT,
              level TEXT, title TEXT, body TEXT, value REAL);
            CREATE INDEX IF NOT EXISTS idx_alerts_type_ts ON alerts(type, ts);
            CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT);
            CREATE TABLE IF NOT EXISTS todos(
              id INTEGER PRIMARY KEY AUTOINCREMENT, created REAL, text TEXT,
              kind TEXT,              -- 'daily' (de un dia) o 'habit' (permanente, diario)
              day TEXT,               -- YYYY-MM-DD para 'daily'
              done_ts REAL,           -- cuando se hizo ('daily')
              archived_ts REAL,       -- cuando se quito (sigue en el registro)
              source TEXT);           -- 'voz' o 'app'
            CREATE TABLE IF NOT EXISTS habit_log(
              habit_id INTEGER, day TEXT, ts REAL, PRIMARY KEY(habit_id, day));
            CREATE TABLE IF NOT EXISTS alarms(
              id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL, tipo TEXT, valor REAL, mensaje TEXT);
            CREATE INDEX IF NOT EXISTS idx_alarms_tipo_ts ON alarms(tipo, ts);
            CREATE INDEX IF NOT EXISTS idx_vitals_dev_ts ON vitals(device, ts);
            CREATE TABLE IF NOT EXISTS devices(
              token TEXT PRIMARY KEY, ts REAL, platform TEXT,
              alerts INTEGER DEFAULT 1, ai INTEGER DEFAULT 1, sandbox INTEGER);
            """
        )
        cols = [r["name"] for r in con.execute("PRAGMA table_info(vitals)")]
        if "bat" not in cols:
            con.execute("ALTER TABLE vitals ADD COLUMN bat INTEGER")
        if "steps" not in cols:
            con.execute("ALTER TABLE vitals ADD COLUMN steps INTEGER")
        con.commit()


def get_setting(key: str, default: str) -> str:
    with closing(db()) as con:
        r = con.execute("SELECT value FROM settings WHERE key=?", (key,)).fetchone()
    return r["value"] if r else default


def set_setting(key: str, value: str):
    with closing(db()) as con:
        con.execute("INSERT INTO settings(key,value) VALUES (?,?) "
                    "ON CONFLICT(key) DO UPDATE SET value=excluded.value", (key, value))
        con.commit()


def steps_goal() -> int:
    try:
        return int(get_setting("steps_goal", str(STEPS_GOAL_DEFAULT)))
    except ValueError:
        return STEPS_GOAL_DEFAULT


def inicio_del_dia(ts: Optional[float] = None) -> float:
    """Medianoche (hora de Mexico) del dia de ts."""
    d = datetime.fromtimestamp(ts or time.time(), TZ)
    return d.replace(hour=0, minute=0, second=0, microsecond=0).timestamp()


def pasos_desde(desde: float) -> int:
    with closing(db()) as con:
        r = con.execute("SELECT COALESCE(SUM(steps),0) FROM vitals WHERE ts > ?",
                        (desde,)).fetchone()
    return int(r[0] or 0)


init_db()


# ---------------------------------------------------------------- seguridad
def revisar_token(token: Optional[str]):
    if not API_TOKEN:
        raise HTTPException(500, "Falta API_TOKEN en el servidor (.env)")
    if not token or not hmac.compare_digest(token, API_TOKEN):
        raise HTTPException(401, "Token invalido")


# ---------------------------------------------------------------- signos vitales
class Sample(BaseModel):
    ago: int = 0                # segundos antes de enviar el lote
    hr: Optional[int] = None
    spo2: Optional[int] = None
    temp: Optional[float] = None
    mov: Optional[int] = None
    bat: Optional[int] = None   # % de bateria
    steps: Optional[int] = None # pasos dados en el intervalo de esta muestra


class Batch(BaseModel):
    device: str
    samples: List[Sample]


# Temperatura posible en la muneca (o en el aire). Fuera de esto es lectura falsa del NTC
# (cable flojo o en corto: el 3 dic llego 125 C). Se guarda como null y no se muestra.
TEMP_VALIDA_MIN = float(os.getenv("TEMP_VALIDA_MIN", "10"))
TEMP_VALIDA_MAX = float(os.getenv("TEMP_VALIDA_MAX", "45"))
# Para las consultas: ignora las lecturas falsas que ya estaban guardadas (no se borran)
TEMP_SQL = f"(CASE WHEN temp BETWEEN {TEMP_VALIDA_MIN} AND {TEMP_VALIDA_MAX} THEN temp END)"


def temp_valida(v: Optional[float]) -> Optional[float]:
    return v if v is not None and TEMP_VALIDA_MIN <= v <= TEMP_VALIDA_MAX else None


@app.post("/vitals")
async def vitals(batch: Batch, request: Request):
    revisar_token(request.headers.get("x-token"))
    ahora = time.time()
    for s in batch.samples:
        s.temp = temp_valida(s.temp)
    with closing(db()) as con:
        con.executemany(
            "INSERT INTO vitals(ts,device,hr,spo2,temp,mov,bat,steps) VALUES (?,?,?,?,?,?,?,?)",
            [(ahora - s.ago, batch.device, s.hr, s.spo2, s.temp, s.mov, s.bat, s.steps)
             for s in batch.samples],
        )
        con.commit()
    print(f"[vitals] {len(batch.samples)} muestras de {batch.device}")
    nuevas = await run_in_threadpool(revisar_vitales, batch)
    return {"ok": True, "recibidas": len(batch.samples), "alertas": nuevas}


# ---------------------------------------------------------------- alertas
# tipo -> (nivel, titulo, tags de ntfy, prioridad ntfy 1-5)
TIPOS_ALERTA = {
    "caida":           ("critical", "Caída detectada",        ["rotating_light", "sos"], 5),
    "caida_cancelada": ("info",     "Caída cancelada",        ["white_check_mark"], 0),
    "hr_alta":         ("warning",  "Pulso alto en reposo",   ["heart", "warning"], 4),
    "hr_baja":         ("warning",  "Pulso bajo",             ["heart", "warning"], 4),
    "spo2_baja":       ("warning",  "Oxígeno bajo",           ["lungs", "warning"], 4),
    "temp_alta":       ("warning",  "Temperatura alta",       ["thermometer"], 3),
    "bateria":         ("info",     "Batería baja",           ["battery"], 3),
    "meta_pasos":      ("success",  "Meta de pasos cumplida", ["tada", "athletic_shoe"], 3),
}


def crear_alerta(tipo: str, cuerpo: str, valor: Optional[float] = None,
                 device: str = "", espera_s: float = 0, desde: Optional[float] = None) -> Optional[dict]:
    """Guarda la alerta y manda la notificacion. Si ya hubo una igual hace menos de
    espera_s segundos (o despues de 'desde'), no se repite."""
    nivel, titulo, tags, prioridad = TIPOS_ALERTA[tipo]
    ahora = time.time()
    limite = desde if desde is not None else ahora - espera_s
    with closing(db()) as con:
        if espera_s or desde is not None:
            r = con.execute("SELECT 1 FROM alerts WHERE type=? AND ts > ? LIMIT 1",
                            (tipo, limite)).fetchone()
            if r:
                return None
        cur = con.execute(
            "INSERT INTO alerts(ts,device,type,level,title,body,value) VALUES (?,?,?,?,?,?,?)",
            (ahora, device, tipo, nivel, titulo, cuerpo, valor))
        con.commit()
        aid = cur.lastrowid
    print(f"[alerta] {tipo}: {cuerpo}")
    if prioridad:
        notificar(cuerpo, titulo=titulo, tags=tags, prioridad=prioridad)
        push(titulo, cuerpo, tipo="alerta", urgente=nivel in ("critical", "warning"), hilo="alertas")
    return {"id": aid, "ts": ahora, "type": tipo, "level": nivel, "title": titulo,
            "body": cuerpo, "value": valor}


def revisar_vitales(batch: "Batch") -> int:
    """Alertas automaticas a partir de un lote. Pide 2+ muestras para evitar falsas alarmas."""
    ss = batch.samples
    dev = batch.device
    nuevas = []
    hr_altas = [s.hr for s in ss if s.hr and s.hr > HR_ALTA and (s.mov or 0) < 150]
    if len(hr_altas) >= 2:
        nuevas.append(crear_alerta("hr_alta", f"Tu pulso está en {max(hr_altas)} bpm sin que te "
                                   "estés moviendo. Respira con calma y descansa.",
                                   max(hr_altas), dev, espera_s=1800))
    hr_bajas = [s.hr for s in ss if s.hr and s.hr < HR_BAJA]
    if len(hr_bajas) >= 2:
        nuevas.append(crear_alerta("hr_baja", f"Tu pulso bajó a {min(hr_bajas)} bpm.",
                                   min(hr_bajas), dev, espera_s=1800))
    spo2_bajas = [s.spo2 for s in ss if s.spo2 and s.spo2 < SPO2_BAJA]
    if len(spo2_bajas) >= 2:
        nuevas.append(crear_alerta("spo2_baja", f"Tu oxigenación bajó a {min(spo2_bajas)} %. "
                                   "Revisa que la pulsera esté bien ajustada.",
                                   min(spo2_bajas), dev, espera_s=1800))
    temps = [s.temp for s in ss if s.temp and s.temp > TEMP_ALTA]
    if len(temps) >= 3:
        nuevas.append(crear_alerta("temp_alta", f"Temperatura de muñeca en {max(temps):.1f} °C.",
                                   max(temps), dev, espera_s=3600))
    bats = [s.bat for s in ss if s.bat is not None]
    if bats and bats[-1] <= BAT_BAJA:
        nuevas.append(crear_alerta("bateria", f"A la pulsera le queda {bats[-1]} % de batería. "
                                   "Cárgala pronto.", bats[-1], dev, espera_s=6 * 3600))
    if any(s.steps for s in ss):
        nuevas.append(revisar_meta_pasos(dev))
    return len([a for a in nuevas if a])


def revisar_meta_pasos(dev: str) -> Optional[dict]:
    """Aviso (una vez al dia) cuando los pasos de hoy llegan a la meta."""
    hoy = inicio_del_dia()
    meta = steps_goal()
    pasos = pasos_desde(hoy)
    if pasos >= meta:
        return crear_alerta("meta_pasos", f"Llevas {pasos:,} pasos hoy. "
                            f"Cumpliste tu meta de {meta:,}.", pasos, dev, desde=hoy)
    return None


class AlertIn(BaseModel):
    device: str = ""
    type: str
    value: Optional[float] = None


@app.post("/alert")
async def alert(a: AlertIn, request: Request):
    """Alerta inmediata desde la pulsera (por ahora: caida / caida_cancelada)."""
    revisar_token(request.headers.get("x-token"))
    if a.type not in ("caida", "caida_cancelada"):
        raise HTTPException(400, "Tipo de alerta desconocido")
    hora = datetime.now(TZ).strftime("%H:%M")
    if a.type == "caida":
        cuerpo = (f"La pulsera detectó una caída a las {hora} y no se canceló. "
                  "Comunícate para ver si está bien.")
    else:
        cuerpo = f"Se detectó una posible caída a las {hora}, pero el usuario indicó que está bien."
    r = await run_in_threadpool(crear_alerta, a.type, cuerpo, a.value, a.device)
    return {"ok": True, "alert": r}


@app.get("/alerts")
async def alerts(request: Request, limit: int = 50, since_id: int = 0, types: str = "",
                 since_ts: float = 0, until_ts: float = 0, level: str = ""):
    """Filtros opcionales: types=caida,bateria  since_ts/until_ts (epoch)  level=critical,warning"""
    revisar_token(request.headers.get("x-token"))
    limit = max(1, min(limit, 500))
    sql, args = "SELECT id, ts, type, level, title, body, value FROM alerts WHERE id > ?", [since_id]
    tipos = [t.strip() for t in types.split(",") if t.strip()]
    if tipos:
        sql += f" AND type IN ({','.join('?' * len(tipos))})"
        args += tipos
    niveles = [t.strip() for t in level.split(",") if t.strip()]
    if niveles:
        sql += f" AND level IN ({','.join('?' * len(niveles))})"
        args += niveles
    if since_ts > 0:
        sql += " AND ts >= ?"
        args.append(since_ts)
    if until_ts > 0:
        sql += " AND ts < ?"
        args.append(until_ts)
    with closing(db()) as con:
        rows = con.execute(sql + " ORDER BY id DESC LIMIT ?", (*args, limit)).fetchall()
    return [dict(r) for r in rows]


@app.get("/steps")
async def steps(request: Request, days: int = 7):
    """Pasos por dia (hora de Mexico), del mas viejo al de hoy."""
    revisar_token(request.headers.get("x-token"))
    days = max(1, min(days, 90))
    hoy = datetime.fromtimestamp(inicio_del_dia(), TZ)
    dias = [(hoy - timedelta(days=i)) for i in range(days - 1, -1, -1)]
    totales = {d.date().isoformat(): 0 for d in dias}
    with closing(db()) as con:
        rows = con.execute("SELECT ts, steps FROM vitals WHERE ts > ? AND steps IS NOT NULL",
                           (dias[0].timestamp(),)).fetchall()
    for r in rows:
        k = datetime.fromtimestamp(r["ts"], TZ).date().isoformat()
        if k in totales:
            totales[k] += r["steps"]
    return {"goal": steps_goal(), "days": [{"date": k, "steps": v} for k, v in totales.items()]}


class SettingsIn(BaseModel):
    steps_goal: Optional[int] = None


@app.get("/notify-info")
async def notify_info(request: Request):
    """Tema de ntfy para que la app ensene como suscribirse (avisos con la app cerrada)."""
    revisar_token(request.headers.get("x-token"))
    return {"server": NTFY_SERVER, "topic": NTFY_TOPIC or None}


class DeviceIn(BaseModel):
    token: str
    platform: str = "ios"
    alerts: bool = True
    ai: bool = True


@app.post("/devices")
async def devices(d: DeviceIn, request: Request):
    """La app registra aqui su token de push (y que avisos quiere)."""
    revisar_token(request.headers.get("x-token"))
    tok = d.token.strip().lower()
    if not tok or len(tok) > 200 or any(c not in "0123456789abcdef" for c in tok):
        raise HTTPException(400, "Token de push invalido")
    with closing(db()) as con:
        con.execute("INSERT INTO devices(token,ts,platform,alerts,ai) VALUES (?,?,?,?,?) "
                    "ON CONFLICT(token) DO UPDATE SET ts=excluded.ts, platform=excluded.platform, "
                    "alerts=excluded.alerts, ai=excluded.ai",
                    (tok, time.time(), d.platform, int(d.alerts), int(d.ai)))
        con.commit()
    return {"ok": True, "apns": APNS_OK}


# ---------------------------------------------------------------- pendientes y habitos
def hoy_str() -> str:
    return datetime.now(TZ).date().isoformat()


def _racha(dias_hechos: set, hoy: str) -> int:
    """Dias seguidos cumplidos, contando hoy (o desde ayer si hoy aun no se hace)."""
    d = datetime.fromisoformat(hoy).date()
    if d.isoformat() not in dias_hechos:
        d -= timedelta(days=1)
    n = 0
    while d.isoformat() in dias_hechos:
        n += 1
        d -= timedelta(days=1)
    return n


def estado_pendientes(dia: Optional[str] = None) -> dict:
    hoy = hoy_str()
    dia = dia or hoy
    with closing(db()) as con:
        habitos = []
        for h in con.execute("SELECT id, text, created FROM todos WHERE kind='habit' "
                             "AND archived_ts IS NULL ORDER BY id").fetchall():
            hechos = {r["day"] for r in con.execute(
                "SELECT day FROM habit_log WHERE habit_id=?", (h["id"],))}
            habitos.append({"id": h["id"], "text": h["text"], "done": dia in hechos,
                            "streak": _racha(hechos, hoy)})
        diarios = [{"id": r["id"], "text": r["text"], "day": r["day"],
                    "done": r["done_ts"] is not None, "done_ts": r["done_ts"]}
                   for r in con.execute("SELECT * FROM todos WHERE kind='daily' AND day=? "
                                        "AND archived_ts IS NULL ORDER BY done_ts IS NOT NULL, id",
                                        (dia,))]
        atrasados = []
        if dia == hoy:
            atrasados = [{"id": r["id"], "text": r["text"], "day": r["day"], "done": False}
                         for r in con.execute("SELECT * FROM todos WHERE kind='daily' AND day<? "
                                              "AND done_ts IS NULL AND archived_ts IS NULL "
                                              "ORDER BY day, id", (hoy,))]
    return {"date": dia, "today": hoy, "habits": habitos, "daily": diarios, "overdue": atrasados,
            "summary": {"habits_done": sum(h["done"] for h in habitos), "habits_total": len(habitos),
                        "daily_done": sum(d["done"] for d in diarios), "daily_total": len(diarios)}}


def agregar_pendiente(texto: str, tipo: str, dia: Optional[str] = None, fuente: str = "app") -> dict:
    texto = texto.strip().rstrip(".")
    if not texto:
        raise ValueError("vacio")
    texto = texto[0].upper() + texto[1:]
    kind = "habit" if tipo in ("habit", "habito") else "daily"
    day = None
    if kind == "daily":
        day = dia if dia and re.fullmatch(r"\d{4}-\d{2}-\d{2}", dia) else hoy_str()
    with closing(db()) as con:
        cur = con.execute("INSERT INTO todos(created,text,kind,day,source) VALUES (?,?,?,?,?)",
                          (time.time(), texto[:200], kind, day, fuente))
        con.commit()
        return {"id": cur.lastrowid, "text": texto[:200], "kind": kind, "day": day}


class TodoIn(BaseModel):
    text: str
    kind: str = "daily"           # 'daily' o 'habit'
    day: Optional[str] = None     # YYYY-MM-DD (solo 'daily'; por defecto hoy)


class DiaIn(BaseModel):
    day: Optional[str] = None


@app.get("/todos")
async def todos(request: Request, day: Optional[str] = None):
    revisar_token(request.headers.get("x-token"))
    return estado_pendientes(day)


@app.post("/todos")
async def crear_todo(t: TodoIn, request: Request):
    revisar_token(request.headers.get("x-token"))
    try:
        return agregar_pendiente(t.text, t.kind, t.day, "app")
    except ValueError:
        raise HTTPException(400, "Escribe algo")


@app.post("/todos/{tid}/toggle")
async def toggle_todo(tid: int, request: Request, d: Optional[DiaIn] = None):
    """Marca o desmarca. Habitos: para el dia dado (por defecto hoy)."""
    revisar_token(request.headers.get("x-token"))
    dia = (d.day if d and d.day else None) or hoy_str()
    with closing(db()) as con:
        t = con.execute("SELECT * FROM todos WHERE id=?", (tid,)).fetchone()
        if not t:
            raise HTTPException(404, "No existe")
        if t["kind"] == "habit":
            hecho = con.execute("SELECT 1 FROM habit_log WHERE habit_id=? AND day=?",
                                (tid, dia)).fetchone()
            if hecho:
                con.execute("DELETE FROM habit_log WHERE habit_id=? AND day=?", (tid, dia))
            else:
                con.execute("INSERT INTO habit_log(habit_id,day,ts) VALUES (?,?,?)",
                            (tid, dia, time.time()))
            done = not hecho
        else:
            done = t["done_ts"] is None
            con.execute("UPDATE todos SET done_ts=? WHERE id=?", (time.time() if done else None, tid))
        con.commit()
    return {"id": tid, "done": done}


@app.post("/todos/{tid}/move")
async def mover_todo(tid: int, d: DiaIn, request: Request):
    revisar_token(request.headers.get("x-token"))
    dia = d.day or hoy_str()
    with closing(db()) as con:
        con.execute("UPDATE todos SET day=? WHERE id=? AND kind='daily'", (dia, tid))
        con.commit()
    return {"id": tid, "day": dia}


@app.delete("/todos/{tid}")
async def borrar_todo(tid: int, request: Request):
    """Lo quita de las listas, pero se conserva en el registro."""
    revisar_token(request.headers.get("x-token"))
    with closing(db()) as con:
        con.execute("UPDATE todos SET archived_ts=? WHERE id=?", (time.time(), tid))
        con.commit()
    return {"ok": True}


@app.get("/todos/history")
async def historial_todos(request: Request, days: int = 14):
    """Registro por dia: pendientes del dia (hechos o no) y habitos cumplidos."""
    revisar_token(request.headers.get("x-token"))
    days = max(1, min(days, 120))
    hoy = datetime.now(TZ).date()
    out = []
    with closing(db()) as con:
        habitos = con.execute("SELECT id, text, created, archived_ts FROM todos "
                              "WHERE kind='habit'").fetchall()
        for i in range(days):
            d = hoy - timedelta(days=i)
            ds = d.isoformat()
            fin = datetime(d.year, d.month, d.day, tzinfo=TZ).timestamp() + 86400
            ini = fin - 86400
            vivos = [h for h in habitos if h["created"] < fin and
                     (h["archived_ts"] is None or h["archived_ts"] > ini)]
            hechos = {r["habit_id"] for r in con.execute(
                "SELECT habit_id FROM habit_log WHERE day=?", (ds,))}
            diarios = con.execute("SELECT id, text, done_ts, archived_ts FROM todos "
                                  "WHERE kind='daily' AND day=? ORDER BY id", (ds,)).fetchall()
            diarios = [r for r in diarios if r["archived_ts"] is None or r["done_ts"] is not None]
            if not vivos and not diarios:
                continue
            out.append({
                "date": ds,
                "habits": [{"id": h["id"], "text": h["text"], "done": h["id"] in hechos} for h in vivos],
                "daily": [{"id": r["id"], "text": r["text"], "done": r["done_ts"] is not None}
                          for r in diarios],
            })
    return {"days": out}


@app.get("/settings")
async def get_settings(request: Request):
    revisar_token(request.headers.get("x-token"))
    return {"steps_goal": steps_goal()}


@app.post("/settings")
async def post_settings(cfg: SettingsIn, request: Request):
    revisar_token(request.headers.get("x-token"))
    if cfg.steps_goal is not None:
        if not 500 <= cfg.steps_goal <= 100000:
            raise HTTPException(400, "La meta debe estar entre 500 y 100000 pasos")
        set_setting("steps_goal", str(cfg.steps_goal))
    return {"steps_goal": steps_goal()}


def resumen_vitales(minutos: int = 10) -> str:
    desde = time.time() - minutos * 60
    with closing(db()) as con:
        r = con.execute(
            f"SELECT AVG(hr) hr, AVG(spo2) spo2, AVG({TEMP_SQL}) temp, AVG(mov) mov, COUNT(*) n "
            "FROM vitals WHERE ts > ?", (desde,)).fetchone()
    if not r or not r["n"]:
        return "Sin datos recientes de los sensores."
    partes = []
    if r["hr"] is not None:
        partes.append(f"pulso promedio {r['hr']:.0f} bpm")
    if r["spo2"] is not None:
        partes.append(f"SpO2 {r['spo2']:.0f}%")
    if r["temp"] is not None:
        partes.append(f"temperatura de muneca {r['temp']:.1f} C")
    if r["mov"] is not None:
        partes.append(f"movimiento {r['mov']:.0f} mg")
    partes.append(f"pasos de hoy {pasos_desde(inicio_del_dia())} (meta {steps_goal()})")
    return f"Ultimos {minutos} min: " + ", ".join(partes) + "." if partes else \
        "Sin datos validos recientes."


# ---------------------------------------------------------------- consultas SQL (solo lectura)
class ConsultaIn(BaseModel):
    sql: str
    limit: int = 200


_SQL_PERMITIDO = {sqlite3.SQLITE_SELECT, sqlite3.SQLITE_READ, sqlite3.SQLITE_FUNCTION,
                  getattr(sqlite3, "SQLITE_RECURSIVE", 33)}


def _solo_lectura(accion, *_):
    """SQLite pregunta antes de cada operacion: solo dejamos leer."""
    return sqlite3.SQLITE_OK if accion in _SQL_PERMITIDO else sqlite3.SQLITE_DENY


def _hora_mx(ts):
    return None if ts is None else datetime.fromtimestamp(ts, TZ).strftime("%Y-%m-%d %H:%M:%S")


def _fecha_mx(ts):
    return None if ts is None else datetime.fromtimestamp(ts, TZ).strftime("%Y-%m-%d")


def _hoy_mx(dias=0):
    """hoy_mx() = fecha de hoy en CDMX; hoy_mx(-1) = ayer; hoy_mx(-7) = hace una semana."""
    return (datetime.now(TZ) + timedelta(days=int(dias or 0))).strftime("%Y-%m-%d")


def ejecutar_consulta(sql: str, limit: int) -> dict:
    # Archivo abierto en modo solo lectura + autorizador: aunque escribas DELETE, no se puede.
    con = sqlite3.connect(f"file:{DB_PATH}?mode=ro", uri=True)
    try:
        con.create_function("hora_mx", 1, _hora_mx)    # ts -> "2026-12-02 16:25:38" (CDMX)
        con.create_function("fecha_mx", 1, _fecha_mx)  # ts -> "2026-12-02"
        con.create_function("hoy_mx", 0, _hoy_mx)       # "2026-12-02" (hoy en CDMX)
        con.create_function("hoy_mx", 1, _hoy_mx)       # hoy_mx(-1) = ayer
        con.set_authorizer(_solo_lectura)
        inicio = time.time()
        con.set_progress_handler(lambda: 1 if time.time() - inicio > 5 else 0, 10000)  # max 5 s
        cur = con.execute(sql)
        columnas = [d[0] for d in (cur.description or [])]
        filas = cur.fetchmany(limit + 1)
    except (sqlite3.Error, sqlite3.Warning) as e:   # "one statement at a time" es Warning en Python < 3.12
        msg = str(e)
        if "not authorized" in msg:
            msg = "Solo se permiten consultas de lectura (SELECT)."
        elif "one statement at a time" in msg:
            msg = "Solo una consulta a la vez."
        elif "interrupted" in msg:
            msg = "La consulta tardo demasiado (mas de 5 s)."
        raise HTTPException(400, f"Error de SQL: {msg}")
    finally:
        con.close()
    truncado = len(filas) > limit
    filas = filas[:limit]
    return {"columns": columnas, "rows": [list(r) for r in filas],
            # mismas filas como objetos {columna: valor}: asi las lee Grafana (Infinity)
            "items": [dict(zip(columnas, r)) for r in filas],
            "truncated": truncado}


@app.post("/query")
async def consulta(q: ConsultaIn, request: Request):
    """Explorar los datos con SQL. Ej.: SELECT hora_mx(ts), hr FROM vitals WHERE hr > 100"""
    revisar_token(request.headers.get("x-token"))
    sql = q.sql.strip().rstrip(";").strip()
    if not sql:
        raise HTTPException(400, "Escribe una consulta")
    return await run_in_threadpool(ejecutar_consulta, sql, max(1, min(q.limit, 2000)))


@app.get("/latest")
async def latest(request: Request):
    revisar_token(request.headers.get("x-token"))
    with closing(db()) as con:
        rows = con.execute(
            "SELECT * FROM vitals ORDER BY ts DESC LIMIT 20").fetchall()
    return [dict(r) for r in rows]


@app.get("/status")
async def status(request: Request, max_age: float = 0):
    """Ultimo valor valido de cada signo y hace cuanto llego cada uno.
    max_age (segundos, opcional): si el ultimo valor es mas viejo, ese signo sale null
    (asi Grafana muestra "sin dato" en vez de una lectura de hace horas)."""
    revisar_token(request.headers.get("x-token"))
    out = {"now": time.time()}
    with closing(db()) as con:
        ultimo = con.execute("SELECT ts, device FROM vitals ORDER BY ts DESC LIMIT 1").fetchone()
        out["last_seen"] = ultimo["ts"] if ultimo else None
        out["device"] = ultimo["device"] if ultimo else None
        for campo in ("hr", "spo2", "temp", "mov", "bat"):
            expr = TEMP_SQL if campo == "temp" else campo
            r = con.execute(f"SELECT ts, {expr} v FROM vitals WHERE {expr} IS NOT NULL "
                            "ORDER BY ts DESC LIMIT 1").fetchone()
            if r and max_age > 0 and out["now"] - r["ts"] > max_age:
                r = None
            out[campo] = {"value": r["v"], "ts": r["ts"]} if r else None
        desde = time.time() - 86400
        r = con.execute("SELECT MIN(hr) hr_min, MAX(hr) hr_max, AVG(hr) hr_avg, "
                        f"MIN(spo2) spo2_min, AVG({TEMP_SQL}) temp_avg, COUNT(*) n "
                        "FROM vitals WHERE ts > ?", (desde,)).fetchone()
        out["last24h"] = dict(r)
        out["messages"] = con.execute("SELECT COUNT(*) FROM messages").fetchone()[0] // 2
        a = con.execute("SELECT id, ts, type, level, title, body, value FROM alerts "
                        "ORDER BY id DESC LIMIT 1").fetchone()
        out["last_alert"] = dict(a) if a else None
    try:
        out["mqtt"] = json.loads(get_setting("mqtt_status", "null"))   # {status, ts}
    except ValueError:
        out["mqtt"] = None
    with closing(db()) as con:
        a = con.execute("SELECT id, ts, tipo, valor, mensaje FROM alarms "
                        "ORDER BY ts DESC LIMIT 1").fetchone()
    out["last_alarm"] = dict(a) if a else None
    out["steps_today"] = pasos_desde(inicio_del_dia())
    out["steps_goal"] = steps_goal()
    return out


@app.get("/history")
async def history(request: Request, hours: float = 24, bucket: int = 0,
                  start: float = 0, end: float = 0, day: str = ""):
    """Promedios por intervalo (bucket en segundos; 0 = automatico).
    Rango: las ultimas `hours`, o de `start` a `end` (epoch), o un dia completo `day=2026-12-01` (CDMX)."""
    revisar_token(request.headers.get("x-token"))
    if day:
        try:
            d = datetime.strptime(day, "%Y-%m-%d").replace(tzinfo=TZ)
        except ValueError:
            raise HTTPException(400, "day debe ser AAAA-MM-DD")
        start, end = d.timestamp(), (d + timedelta(days=1)).timestamp()
    if start > 0:
        end = end if end > start else time.time()
        end = min(end, start + 31 * 86400)
    else:
        hours = max(0.25, min(hours, 24 * 31))
        end, start = time.time(), time.time() - hours * 3600
    hours = (end - start) / 3600
    if bucket <= 0:
        bucket = max(60, int(hours * 3600 / 120))      # ~120 puntos por grafica
    with closing(db()) as con:
        rows = con.execute(
            "SELECT CAST(ts / ? AS INTEGER) * ? AS t, AVG(hr) hr, AVG(spo2) spo2, "
            f"AVG({TEMP_SQL}) temp, AVG(mov) mov, AVG(bat) bat, SUM(steps) steps, COUNT(*) n "
            "FROM vitals WHERE ts >= ? AND ts < ? GROUP BY 1 ORDER BY 1",
            (bucket, bucket, start, end)).fetchall()
    return {"hours": hours, "bucket": bucket, "start": start, "end": end,
            "points": [dict(r) for r in rows]}


@app.get("/messages")
async def messages(request: Request, limit: int = 60):
    revisar_token(request.headers.get("x-token"))
    limit = max(1, min(limit, 500))
    with closing(db()) as con:
        rows = con.execute("SELECT id, ts, role, content FROM messages ORDER BY id DESC LIMIT ?",
                           (limit,)).fetchall()
    return [dict(r) for r in rows][::-1]


@app.get("/memories")
async def memories(request: Request):
    revisar_token(request.headers.get("x-token"))
    with closing(db()) as con:
        rows = con.execute("SELECT id, ts, text FROM memories ORDER BY id DESC").fetchall()
    return [dict(r) for r in rows]

# ---------------------------------------------------------------- MQTT (entrega TC1004B)
MQTT_ACTIVO = os.getenv("MQTT_ENABLED", "1") != "0"
MQTT_BROKER = os.getenv("MQTT_BROKER", "broker.hivemq.com")
MQTT_PORT = int(os.getenv("MQTT_PORT", "1883"))
MQTT_BASE = os.getenv("MQTT_BASE", "reto2026/eq05").strip("/")
TOPIC_DATA = f"{MQTT_BASE}/data"
TOPIC_STATUS = f"{MQTT_BASE}/status"

# Rangos normales de la Etapa 3. Alarma = dato valido fuera de rango 3 lecturas seguidas.
ALARMA_LECTURAS = int(os.getenv("ALARMA_LECTURAS", "3"))
ALARMA_ENFRIAMIENTO_S = int(os.getenv("ALARMA_ENFRIAMIENTO_S", "600"))   # 10 min por tipo
# tipo -> (campo del payload, condicion fuera de rango, titulo, como se describe el valor)
REGLAS_ALARMA = {
    "spo2_baja":    ("spo2",    lambda v: v < 95,   "Oxígeno bajo",       "SpO₂ de {v:.0f} % (normal: 95 % o más)"),
    "hr_baja":      ("hr",      lambda v: v < 60,   "Pulso bajo",         "Pulso de {v:.0f} bpm (normal: 60 a 100)"),
    "hr_alta":      ("hr",      lambda v: v > 100,  "Pulso alto",         "Pulso de {v:.0f} bpm (normal: 60 a 100)"),
    "temp_baja":    ("temp_c",  lambda v: v < 36.1, "Temperatura baja",   "Temperatura de {v:.1f} °C (normal: 36.1 a 37.2)"),
    "temp_alta":    ("temp_c",  lambda v: v > 37.2, "Temperatura alta",   "Temperatura de {v:.1f} °C (normal: 36.1 a 37.2)"),
    "bateria_baja": ("bat_pct", lambda v: v < 20,   "Batería baja",       "Batería al {v:.0f} % (cárgala pronto)"),
}
TITULO_DESCONECTADA = "Pulsera desconectada"

_mqtt = {"cliente": None, "conectado": False, "mensajes": 0, "ultimo": None}
_rachas: dict = {}                # (device, tipo) -> lecturas seguidas fuera de rango
_lock_alarmas = threading.Lock()


def _numero(v) -> Optional[float]:
    """Numero valido o None (null, texto, NaN)."""
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return None
    return None if v != v else float(v)


def crear_alarma(tipo: str, titulo: str, mensaje: str, valor: Optional[float]) -> Optional[dict]:
    """Guarda la alarma y avisa (ntfy prioridad alta + push). Enfriamiento de 10 min por tipo."""
    ahora = time.time()
    with _lock_alarmas, closing(db()) as con:
        if con.execute("SELECT 1 FROM alarms WHERE tipo=? AND ts > ? LIMIT 1",
                       (tipo, ahora - ALARMA_ENFRIAMIENTO_S)).fetchone():
            return None
        cur = con.execute("INSERT INTO alarms(ts,tipo,valor,mensaje) VALUES (?,?,?,?)",
                          (ahora, tipo, valor, mensaje))
        con.commit()
        aid = cur.lastrowid
    print(f"[alarma] {tipo}: {mensaje}")

    def avisar():                  # en otro hilo para no frenar la recepcion de MQTT
        notificar(mensaje, titulo=titulo, tags=["rotating_light", "warning"], prioridad=4)
        push(titulo, mensaje, tipo="alerta", urgente=True, hilo="alarmas")
    threading.Thread(target=avisar, daemon=True).start()
    return {"id": aid, "ts": ahora, "tipo": tipo, "valor": valor, "mensaje": mensaje}


def revisar_alarmas(device: str, d: dict) -> list:
    """Cuenta lecturas seguidas fuera de rango por tipo; a la 3a se crea la alarma.
    Un dato invalido (null) o dentro de rango reinicia la cuenta."""
    contacto = d.get("contacto")
    nuevas = []
    for tipo, (campo, fuera, titulo, texto) in REGLAS_ALARMA.items():
        v = _numero(d.get(campo))
        if campo == "temp_c" and contacto is False:
            v = None               # sin contacto el NTC mide el aire, no la piel
        clave = (device, tipo)
        if v is None or not fuera(v):
            _rachas[clave] = 0
            continue
        _rachas[clave] = _rachas.get(clave, 0) + 1
        if _rachas[clave] >= ALARMA_LECTURAS:
            msg = texto.format(v=v) + f". {ALARMA_LECTURAS} lecturas seguidas fuera de rango."
            a = crear_alarma(tipo, titulo, msg, v)
            if a:
                nuevas.append(a)
    return nuevas


def guardar_muestra_mqtt(payload: bytes) -> Optional[str]:
    """Guarda una muestra del topico data. Devuelve un texto de resultado (para el log)."""
    if len(payload) > 4096:
        return "ignorado: mensaje demasiado grande"
    try:
        d = json.loads(payload.decode("utf-8"))
    except Exception:
        return "ignorado: no es JSON"
    if not isinstance(d, dict):
        return "ignorado: no es un objeto JSON"
    device = str(d.get("device_id") or "desconocido")[:40]
    d["temp_c"] = temp_valida(_numero(d.get("temp_c")))   # lectura falsa del NTC -> null (sin alarma)
    ahora = time.time()
    ts = _numero(d.get("ts"))
    if ts is None or not (ahora - 7 * 86400 < ts < ahora + 300):
        ts = ahora                 # sin NTP todavia (ts null) o reloj raro: hora del servidor
    entero = lambda v: None if v is None else int(round(v))
    fila = (ts, device, entero(_numero(d.get("hr"))), entero(_numero(d.get("spo2"))),
            _numero(d.get("temp_c")), entero(_numero(d.get("mov_mg"))),
            entero(_numero(d.get("bat_pct"))), entero(_numero(d.get("steps"))))
    with closing(db()) as con:
        if con.execute("SELECT 1 FROM vitals WHERE device=? AND ts=? LIMIT 1",
                       (device, ts)).fetchone():
            return "duplicado (mismo device y ts), ignorado"
        con.execute("INSERT INTO vitals(ts,device,hr,spo2,temp,mov,bat,steps) "
                    "VALUES (?,?,?,?,?,?,?,?)", fila)
        con.commit()
    _mqtt["mensajes"] += 1
    _mqtt["ultimo"] = ahora
    alarmas = revisar_alarmas(device, d)
    if fila[7]:
        revisar_meta_pasos(device)
    return f"guardado ({device})" + (f", {len(alarmas)} alarma(s)" if alarmas else "")


def estado_pulsera(texto: str, retenido: bool):
    """online / offline del topico status. Un 'offline' retenido (viejo) no dispara alarma."""
    estado = texto.strip().lower()[:20]
    set_setting("mqtt_status", json.dumps({"status": estado, "ts": time.time()}))
    if estado == "offline" and not retenido:
        crear_alarma("desconectada", TITULO_DESCONECTADA,
                     "La pulsera se desconectó del broker MQTT (sin WiFi, apagada o sin batería).",
                     None)


def _on_connect(cli, userdata, flags, reason_code, properties=None):
    if reason_code == 0:
        _mqtt["conectado"] = True
        cli.subscribe([(TOPIC_DATA, 1), (TOPIC_STATUS, 1)])
        print(f"[mqtt] conectado a {MQTT_BROKER}, suscrito a {TOPIC_DATA} y {TOPIC_STATUS}")
    else:
        print(f"[mqtt] no se pudo conectar: {reason_code}")


def _on_disconnect(cli, userdata, flags, reason_code, properties=None):
    _mqtt["conectado"] = False
    print(f"[mqtt] desconectado ({reason_code}); se reconecta solo")


def _on_message(cli, userdata, msg):
    try:
        if msg.topic == TOPIC_DATA:
            r = guardar_muestra_mqtt(msg.payload)
            print(f"[mqtt] {msg.topic}: {r}")
        elif msg.topic == TOPIC_STATUS:
            texto = msg.payload.decode("utf-8", "replace")
            print(f"[mqtt] {msg.topic}: {texto}{' (retenido)' if msg.retain else ''}")
            estado_pulsera(texto, bool(msg.retain))
    except Exception as e:          # un mensaje malo no debe tumbar el hilo
        print(f"[mqtt] error con un mensaje de {msg.topic}: {e}")


def iniciar_mqtt():
    if not MQTT_ACTIVO or _mqtt["cliente"]:
        return
    try:
        import paho.mqtt.client as mqtt
    except ImportError:
        print("[mqtt] falta paho-mqtt (pip install paho-mqtt)")
        return
    cli = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2,
                      client_id=f"eq05-servidor-{os.urandom(3).hex()}", clean_session=True)
    cli.on_connect, cli.on_disconnect, cli.on_message = _on_connect, _on_disconnect, _on_message
    cli.reconnect_delay_set(min_delay=1, max_delay=60)      # reconexion automatica
    cli.connect_async(MQTT_BROKER, MQTT_PORT, keepalive=60)
    cli.loop_start()                                       # hilo propio de paho
    _mqtt["cliente"] = cli


@app.on_event("startup")
async def _arranque():
    iniciar_mqtt()


@app.on_event("shutdown")
async def _apagado():
    if _mqtt["cliente"]:
        _mqtt["cliente"].loop_stop()
        _mqtt["cliente"].disconnect()


@app.get("/alarms")
async def alarms(request: Request, limit: int = 50, since_ts: float = 0):
    """Historial de alarmas (la mas reciente primero)."""
    revisar_token(request.headers.get("x-token"))
    limit = max(1, min(limit, 500))
    with closing(db()) as con:
        rows = con.execute("SELECT id, ts, tipo, valor, mensaje FROM alarms WHERE ts >= ? "
                           "ORDER BY ts DESC, id DESC LIMIT ?", (since_ts, limit)).fetchall()
    return [dict(r) for r in rows]


@app.get("/")
async def root():
    return {"ok": True, "servicio": "Pulsera IA"}


@app.get("/health")
async def health():
    return {"ok": True, "ia": bool(_client), "ntfy": bool(NTFY_TOPIC), "apns": APNS_OK,
            "mqtt": {"activo": MQTT_ACTIVO, "conectado": _mqtt["conectado"], "broker": MQTT_BROKER,
                     "topico": TOPIC_DATA, "mensajes": _mqtt["mensajes"], "ultimo": _mqtt["ultimo"]}}


# ---------------------------------------------------------------- audio -> IA
def pcm_a_wav(pcm: bytes, rate: int = 16000) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(pcm)
    return buf.getvalue()


def transcribir(wav: bytes) -> str:
    if not _client:
        return "(modo prueba: sin OPENAI_API_KEY, no se transcribio)"
    r = _client.audio.transcriptions.create(
        model=STT_MODEL, file=("audio.wav", wav, "audio/wav"), language="es")
    return r.text.strip()


TOOLS = [{
    "type": "function",
    "function": {
        "name": "guardar_recuerdo",
        "description": "Guarda un dato duradero que el usuario pidio recordar "
                       "o que sera util en el futuro (gustos, tareas, fechas).",
        "parameters": {
            "type": "object",
            "properties": {"texto": {"type": "string"}},
            "required": ["texto"],
        },
    },
}]


def resumen_pendientes() -> str:
    e = estado_pendientes()
    falta = [d["text"] for d in e["daily"] + e["overdue"] if not d["done"]]
    habitos = [f"{h['text']} ({'hecho' if h['done'] else 'pendiente'})" for h in e["habits"]]
    return (f"por hacer hoy: {', '.join(falta) or 'nada'}; "
            f"habitos: {', '.join(habitos) or 'ninguno'}.")


def preparar_mensajes(texto: str):
    with closing(db()) as con:
        mem = [r["text"] for r in con.execute(
            "SELECT text FROM memories ORDER BY id DESC LIMIT 50").fetchall()]
        hist = con.execute(
            "SELECT role, content FROM messages ORDER BY id DESC LIMIT ?",
            (HISTORIAL_TURNOS * 2,)).fetchall()[::-1]
    sistema = (
        "Eres el asistente personal de una pulsera inteligente. "
        "Responde en espanol, MUY breve: maximo 2 frases, porque se lee como "
        "notificacion en el telefono. Eres amable y directo. "
        "No eres medico: si los signos parecen preocupantes, sugiere con calma "
        "consultar a un profesional. Si el usuario pide recordar algo, usa "
        "la herramienta guardar_recuerdo.\n\n"
        f"Hoy es {datetime.now(TZ).strftime('%A %d/%m/%Y %H:%M')} (hora de la Ciudad de Mexico).\n"
        f"Signos vitales: {resumen_vitales()}\n"
        f"Pendientes: {resumen_pendientes()}\n"
        "Recuerdos del usuario:\n" + ("\n".join(f"- {m}" for m in mem) or "(ninguno)")
    )
    msgs = [{"role": "system", "content": sistema}]
    msgs += [{"role": h["role"], "content": h["content"]} for h in hist]
    msgs.append({"role": "user", "content": texto})
    return msgs


def responder(texto: str) -> str:
    if not _client:
        return f"Modo prueba. Escuche: {texto}"
    msgs = preparar_mensajes(texto)
    r = _client.chat.completions.create(model=CHAT_MODEL, messages=msgs, tools=TOOLS,
                                        **CHAT_EXTRA)
    m = r.choices[0].message
    if m.tool_calls:
        msgs.append(m)
        for call in m.tool_calls:
            try:
                dato = json.loads(call.function.arguments).get("texto", "")
            except Exception:
                dato = ""
            if dato:
                with closing(db()) as con:
                    con.execute("INSERT INTO memories(ts,text) VALUES (?,?)",
                                (time.time(), dato))
                    con.commit()
                print(f"[memoria] guardado: {dato}")
            msgs.append({"role": "tool", "tool_call_id": call.id, "content": "guardado"})
        r = _client.chat.completions.create(model=CHAT_MODEL, messages=msgs, **CHAT_EXTRA)
        m = r.choices[0].message
    return (m.content or "").strip()


def guardar_turno(usuario: str, asistente: str):
    ahora = time.time()
    with closing(db()) as con:
        con.execute("INSERT INTO messages(ts,role,content) VALUES (?,?,?)",
                    (ahora, "user", usuario))
        con.execute("INSERT INTO messages(ts,role,content) VALUES (?,?,?)",
                    (ahora, "assistant", asistente))
        con.commit()


def notificar(texto: str, titulo: str = "Pulsera", tags: Optional[list] = None,
              prioridad: int = 3):
    """Notificacion al telefono por ntfy (JSON: acepta acentos en el titulo)."""
    if not NTFY_TOPIC:
        print("[ntfy] sin NTFY_TOPIC, no se envio notificacion")
        return
    try:
        requests.post(NTFY_SERVER, json={
            "topic": NTFY_TOPIC, "title": titulo, "message": texto,
            "tags": tags or ["watch"], "priority": prioridad}, timeout=10)
    except Exception as e:
        print(f"[ntfy] error: {e}")


# ---------------------------------------------------------------- push de Apple (APNs)
_APNS_HOST = {True: "https://api.sandbox.push.apple.com", False: "https://api.push.apple.com"}
_jwt = {"t": 0.0, "tok": ""}


def _apns_jwt() -> str:
    """Token firmado con la llave .p8 (Apple pide renovarlo entre 20 y 60 min)."""
    if time.time() - _jwt["t"] > 40 * 60:
        import jwt
        _jwt["tok"] = jwt.encode({"iss": APNS_TEAM_ID, "iat": int(time.time())}, APNS_KEY,
                                 algorithm="ES256", headers={"kid": APNS_KEY_ID})
        _jwt["t"] = time.time()
    return _jwt["tok"]


def push(titulo: str, cuerpo: str, tipo: str = "ia", urgente: bool = False,
         hilo: str = "general") -> int:
    """Manda la notificacion a todos los iPhones registrados. Devuelve cuantos la recibieron."""
    if not APNS_OK:
        return 0
    campo = "ai" if tipo == "ia" else "alerts"
    with closing(db()) as con:
        devs = con.execute(f"SELECT token, sandbox FROM devices WHERE {campo}=1").fetchall()
    if not devs:
        return 0
    aps = {"alert": {"title": titulo, "body": cuerpo}, "sound": "default", "thread-id": hilo,
           "interruption-level": "time-sensitive" if urgente else "active"}
    if urgente:
        aps["relevance-score"] = 1.0
    import httpx
    enviados = 0
    try:
        cli = httpx.Client(http2=True, timeout=10)
    except Exception as e:
        print(f"[apns] no se pudo crear el cliente HTTP/2: {e}")
        return 0
    with cli:
        for d in devs:
            primero = bool(d["sandbox"]) if d["sandbox"] is not None else APNS_SANDBOX
            for sandbox in (primero, not primero):     # dev (flutter run) o produccion (TestFlight)
                try:
                    r = cli.post(f"{_APNS_HOST[sandbox]}/3/device/{d['token']}", json={"aps": aps},
                                 headers={"authorization": f"bearer {_apns_jwt()}",
                                          "apns-topic": APNS_TOPIC, "apns-push-type": "alert",
                                          "apns-priority": "10"})
                except Exception as e:
                    print(f"[apns] error de red: {e}")
                    break
                if r.status_code == 200:
                    enviados += 1
                    if d["sandbox"] is None or bool(d["sandbox"]) != sandbox:
                        with closing(db()) as con:
                            con.execute("UPDATE devices SET sandbox=? WHERE token=?",
                                        (int(sandbox), d["token"]))
                            con.commit()
                    break
                try:
                    razon = r.json().get("reason", "")
                except Exception:
                    razon = ""
                if razon == "BadDeviceToken" and sandbox == primero:
                    continue                            # probar el otro entorno
                print(f"[apns] {r.status_code} {razon} ({d['token'][:8]}...)")
                if r.status_code == 410 or razon in ("Unregistered", "BadDeviceToken"):
                    with closing(db()) as con:
                        con.execute("DELETE FROM devices WHERE token=?", (d["token"],))
                        con.commit()
                break
    print(f"[apns] '{titulo}' -> {enviados}/{len(devs)} iPhone(s)")
    return enviados


def _sin_acentos(s: str) -> str:
    return "".join(c for c in unicodedata.normalize("NFD", s)
                   if unicodedata.category(c) != "Mn").lower()


_DISPARADOR = re.compile(r"^\W*(recordar|recuerdame|recordarme|recuerdeme)\b[\s,:;.]*")
_HABITO = re.compile(r"\b(todos los dias|cada dia|diario|diariamente|cada manana|cada noche|"
                     r"siempre|habito)\b")

TOOL_PENDIENTES = [{
    "type": "function",
    "function": {
        "name": "agregar_pendientes",
        "description": "Agrega a la lista de pendientes lo que el usuario dicto.",
        "parameters": {
            "type": "object",
            "properties": {"items": {"type": "array", "items": {
                "type": "object",
                "properties": {
                    "texto": {"type": "string",
                              "description": "La tarea, breve, en infinitivo (ej. 'Comprar leche')"},
                    "tipo": {"type": "string", "enum": ["habito", "diario"],
                             "description": "habito = se repite todos los dias (permanente); "
                                            "diario = una sola vez"},
                    "fecha": {"type": "string",
                              "description": "YYYY-MM-DD para 'diario' (hoy si no dice otra)"},
                },
                "required": ["texto", "tipo"]}}},
            "required": ["items"],
        },
    },
}]


def separar_pendientes(texto: str) -> list:
    """Convierte lo dictado en tareas. Usa la IA; sin ella, una regla sencilla."""
    if _client:
        hoy = datetime.now(TZ)
        sistema = ("Convierte lo que dicta el usuario en tareas para su lista de pendientes. "
                   "Puede dictar varias: separalas. Quita muletillas. "
                   "'habito' solo si se repite (todos los dias, cada manana, siempre...). "
                   f"Hoy es {hoy.strftime('%A %Y-%m-%d')} (Ciudad de Mexico): convierte 'manana', "
                   "'el viernes', etc. a fecha YYYY-MM-DD.")
        try:
            r = _client.chat.completions.create(
                model=CHAT_MODEL, tools=TOOL_PENDIENTES,
                tool_choice={"type": "function", "function": {"name": "agregar_pendientes"}},
                messages=[{"role": "system", "content": sistema}, {"role": "user", "content": texto}],
                **CHAT_EXTRA)
            calls = r.choices[0].message.tool_calls or []
            if calls:
                items = json.loads(calls[0].function.arguments).get("items", [])
                return [i for i in items if (i.get("texto") or "").strip()]
        except Exception as e:
            print(f"[pendientes] error de la IA, uso la regla sencilla: {e}")
    resto = _DISPARADOR.sub("", _sin_acentos(texto)).strip()
    original = texto[len(texto) - len(resto):].strip() if resto else ""
    if not original:
        return []
    return [{"texto": original, "tipo": "habito" if _HABITO.search(resto) else "diario"}]


def procesar_pendientes(texto: str) -> str:
    items = separar_pendientes(texto)
    if not items:
        return "No entendí qué quieres que te recuerde. Intenta: «recordar comprar leche»."
    hoy = hoy_str()
    manana = (datetime.now(TZ).date() + timedelta(days=1)).isoformat()
    partes = []
    for i in items[:10]:
        try:
            t = agregar_pendiente(i["texto"], i.get("tipo", "diario"), i.get("fecha"), "voz")
        except ValueError:
            continue
        if t["kind"] == "habit":
            partes.append(f"nuevo hábito: {t['text']}")
        elif t["day"] == hoy:
            partes.append(f"{t['text']} (hoy)")
        elif t["day"] == manana:
            partes.append(f"{t['text']} (mañana)")
        else:
            partes.append(f"{t['text']} ({t['day'][8:]}/{t['day'][5:7]})")
    print(f"[pendientes] {partes}")
    return "Anotado: " + "; ".join(partes) + "." if partes else "No pude anotar nada."


def procesar_audio(pcm: bytes, rate: int) -> dict:
    wav = pcm_a_wav(pcm, rate)
    nombre = os.path.join(REC_DIR, datetime.now(TZ).strftime("%Y%m%d_%H%M%S") + ".wav")
    with open(nombre, "wb") as f:
        f.write(wav)
    texto = transcribir(wav)
    print(f"[stt] {texto!r}")
    es_pendiente = bool(texto) and bool(_DISPARADOR.match(_sin_acentos(texto)))
    if es_pendiente:
        respuesta = procesar_pendientes(texto)
    elif not texto or texto.startswith("(modo prueba"):
        respuesta = responder(texto or "(silencio)")
    else:
        respuesta = responder(texto)
    print(f"[llm] {respuesta!r}")
    guardar_turno(texto, respuesta)
    titulo = "Pendientes" if es_pendiente else "Asistente"
    notificar(respuesta, titulo=titulo)
    push(titulo, respuesta, tipo="ia", hilo="pendientes" if es_pendiente else "ia")
    return {"heard": texto, "reply": respuesta, "file": nombre}


@app.post("/audio")
async def audio(request: Request):
    revisar_token(request.headers.get("x-token"))
    rate = int(request.headers.get("x-rate", "16000"))
    pcm = await request.body()
    if len(pcm) < rate:          # menos de 0.5 s
        raise HTTPException(400, "Audio demasiado corto")
    print(f"[audio] {len(pcm)} bytes ({len(pcm) / 2 / rate:.1f} s)")
    return await run_in_threadpool(procesar_audio, pcm, rate)
