#!/bin/zsh
# Consola SQL de SOLO LECTURA para la base de datos de la pulsera en Railway (doble clic para abrir).
# Escribe un SELECT y presiona Enter. Escribe "ayuda" para ver ejemplos y "salir" para terminar.
# Tambien desde Terminal:  ./CONSULTAR.command "SELECT hora_mx(ts), hr FROM vitals WHERE hr > 100"
# Otro servidor (pruebas):  PULSERA_URL=http://127.0.0.1:8765 PULSERA_TOKEN=t ./CONSULTAR.command
cd "$(dirname "$0")"
URL="${PULSERA_URL:-https://servidor-production-45ba3c6c.up.railway.app}"
TOKEN="${PULSERA_TOKEN:-$(grep -E '^API_TOKEN=' .env 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"'"'")}"
if [ -z "$TOKEN" ]; then echo "No encontre API_TOKEN en .env"; exit 1; fi

read -r -d '' PY <<'EOF'
import json, sys, urllib.request, urllib.error
url, token, sql = sys.argv[1], sys.argv[2], sys.argv[3]
req = urllib.request.Request(url + "/query", method="POST",
                             data=json.dumps({"sql": sql, "limit": 200}).encode(),
                             headers={"X-Token": token, "Content-Type": "application/json"})
try:
    d = json.load(urllib.request.urlopen(req, timeout=20))
except urllib.error.HTTPError as e:
    try:
        print("  " + json.load(e).get("detail", str(e)))
    except Exception:
        print("  Error %s (si es 404, falta subir el servidor nuevo)" % e.code)
    sys.exit()
except Exception as e:
    print("  No se pudo conectar: %s" % e)
    sys.exit()

cols, rows = d["columns"], d["rows"]
if not cols:
    print("  (sin resultados)")
    sys.exit()
def txt(v):
    if v is None: return "--"
    if isinstance(v, float): return ("%.2f" % v).rstrip("0").rstrip(".")
    s = str(v).replace("\n", " ")
    return s if len(s) <= 40 else s[:37] + "..."
tabla = [[txt(v) for v in r] for r in rows]
anchos = [max([len(c)] + [len(f[i]) for f in tabla]) for i, c in enumerate(cols)]
print("  " + "  ".join(c.ljust(anchos[i]) for i, c in enumerate(cols)))
print("  " + "  ".join("-" * a for a in anchos))
for f in tabla:
    print("  " + "  ".join(v.ljust(anchos[i]) for i, v in enumerate(f)))
print("\n  %d fila(s)%s" % (len(rows), " (se muestran las primeras 200)" if d.get("truncated") else ""))
EOF

# Atajos: escribe una palabra en lugar de todo el SQL
resumen_dia() {  # $1 = AAAA-MM-DD -> promedios por hora de ese dia
  echo "SELECT substr(hora_mx(ts),12,2) || ':00' hora, COUNT(*) muestras, ROUND(AVG(hr)) pulso, ROUND(AVG(spo2)) spo2, ROUND(AVG(temp),1) temp, ROUND(AVG(mov)) mov, MIN(bat) bat, SUM(steps) pasos FROM vitals WHERE fecha_mx(ts) = '$1' GROUP BY hora ORDER BY hora"
}
atajo() {  # imprime el SQL del atajo, o nada si no es atajo
  local a=(${=1})
  case "${a[1]}" in
    hoy)      resumen_dia "$(date +%F)" ;;
    ayer)     resumen_dia "$(date -v-1d +%F)" ;;
    dia|día)  [[ "${a[2]}" == ????-??-?? ]] && resumen_dia "${a[2]}" || echo "ERROR Usa: dia 2026-12-01" ;;
    dias|días) echo "SELECT fecha_mx(ts) dia, COUNT(*) muestras, ROUND(AVG(hr)) pulso, MAX(hr) pulso_max, ROUND(AVG(spo2)) spo2, ROUND(AVG(temp),1) temp, SUM(steps) pasos FROM vitals WHERE ts > strftime('%s','now') - ${a[2]:-14}*86400 GROUP BY dia ORDER BY dia DESC" ;;
    alertas)  if [ -n "${a[2]}" ]; then
                echo "SELECT hora_mx(ts) hora, type tipo, title, body FROM alerts WHERE fecha_mx(ts) = '${a[2]}' ORDER BY ts DESC"
              else
                echo "SELECT hora_mx(ts) hora, type tipo, title, body FROM alerts ORDER BY ts DESC LIMIT 20"
              fi ;;
    alarmas)  if [ -n "${a[2]}" ]; then
                echo "SELECT hora_mx(ts) hora, tipo, valor, mensaje FROM alarms WHERE fecha_mx(ts) = '${a[2]}' ORDER BY ts DESC"
              else
                echo "SELECT hora_mx(ts) hora, tipo, valor, mensaje FROM alarms ORDER BY ts DESC LIMIT 20"
              fi ;;
    ultimas|últimas) echo "SELECT hora_mx(ts) hora, hr, spo2, temp, mov, bat, steps FROM vitals ORDER BY ts DESC LIMIT ${a[2]:-20}" ;;
  esac
}

AYUDA='
  Atajos (sin escribir SQL):
    hoy / ayer            promedios por hora de ese dia
    dia 2026-12-01        promedios por hora de un dia especifico
    dias  (o: dias 30)    resumen por dia de los ultimos 14 (o 30) dias
    alertas [2026-12-01]  ultimas alertas, o las de un dia
    alarmas [2026-12-01]  ultimas alarmas de MQTT, o las de un dia
    ultimas [50]          ultimas 20 (o 50) lecturas tal cual

  Tablas: vitals (ts, hr, spo2, temp, mov, bat, steps)   alerts (ts, type, level, title, body)
          messages (ts, role, content)   memories (ts, text)   todos (text, kind, day, done_ts)
          habit_log (habit_id, day)      settings (key, value)
          alarms (ts, tipo, valor, mensaje)  <- alarmas de signos que llegan por MQTT
  Funciones extra: hora_mx(ts) -> fecha y hora de CDMX,  fecha_mx(ts) -> solo la fecha
                   hoy_mx() -> fecha de hoy,  hoy_mx(-1) -> ayer,  hoy_mx(-7) -> hace una semana

  Ejemplos:
    SELECT hora_mx(ts), hr, spo2 FROM vitals WHERE hr > 100 ORDER BY ts DESC LIMIT 20
    SELECT fecha_mx(ts) dia, ROUND(AVG(hr)) pulso, MAX(hr) maximo FROM vitals WHERE hr IS NOT NULL GROUP BY dia
    SELECT fecha_mx(ts) dia, SUM(steps) pasos FROM vitals GROUP BY dia ORDER BY dia DESC
    SELECT hora_mx(ts), hr FROM vitals WHERE fecha_mx(ts) = hoy_mx(-1) AND hr IS NOT NULL
    SELECT hora_mx(ts), temp FROM vitals WHERE fecha_mx(ts) BETWEEN "2026-11-25" AND "2026-12-01"
    SELECT hora_mx(ts), hr FROM vitals WHERE fecha_mx(ts) = hoy_mx() AND substr(hora_mx(ts),12,5) BETWEEN "08:00" AND "12:00"
    SELECT hora_mx(ts), title, body FROM alerts ORDER BY ts DESC LIMIT 10
    SELECT text, kind, day, done_ts IS NOT NULL hecho FROM todos
    SELECT name FROM sqlite_master WHERE type = "table"
'

consultar() { python3 -c "$PY" "$URL" "$TOKEN" "$1"; }

ejecutar() {  # atajo o SQL tal cual
  local sql="$(atajo "$1")"
  if [[ "$sql" == ERROR* ]]; then echo "  ${sql#ERROR }"; return; fi
  [ -n "$sql" ] && echo "  ($sql)\n"
  consultar "${sql:-$1}"
}

if [ -n "$1" ]; then ejecutar "$1"; exit 0; fi

echo "Consola SQL de la pulsera (solo lectura) — $URL"
echo "Escribe una consulta y Enter. \"ayuda\" = ejemplos, \"salir\" = terminar."
echo "$AYUDA"
while true; do
  printf "sql> "
  IFS= read -r linea || break
  case "$linea" in
    "") continue ;;
    salir|exit|quit) break ;;
    ayuda|help) echo "$AYUDA"; continue ;;
  esac
  ejecutar "$linea"
  echo
done
