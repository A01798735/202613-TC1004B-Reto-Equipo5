#!/bin/zsh
# Muestra en vivo las ultimas lecturas que la pulsera mando a Railway (doble clic para abrir).
# Se actualiza cada 10 s. Cierra la ventana o presiona Ctrl+C para salir.
# Uso en Terminal:  ./VER_LECTURAS.command          (en vivo)
#                   ./VER_LECTURAS.command --una-vez (solo una vez)
cd "$(dirname "$0")"
URL="https://servidor-production-45ba3c6c.up.railway.app"
TOKEN=$(grep -E '^API_TOKEN=' .env 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"'"'")
if [ -z "$TOKEN" ]; then echo "No encontre API_TOKEN en .env"; exit 1; fi

read -r -d '' PY <<'EOF'
import json, sys, time
try:
    filas = json.load(sys.stdin)
except Exception:
    print("No se pudo leer el servidor (sin internet o servidor apagado).")
    sys.exit()
if isinstance(filas, dict):
    print("Error del servidor: %s" % filas.get("detail"))
    sys.exit()

def f(v, dec=0, unidad=""):
    if v is None:
        return "--"
    return ("%." + str(dec) + "f%s") % (v, unidad)

print("Ultimas lecturas que llegaron a Railway  (actualizado %s)\n" % time.strftime("%H:%M:%S"))
print("%8s  %6s  %5s  %6s  %5s  %4s  %5s" % ("Hora", "Pulso", "SpO2", "Temp", "Mov", "Bat", "Pasos"))
print("-" * 52)
for r in filas[:15]:
    hora = time.strftime("%H:%M:%S", time.localtime(r["ts"]))
    print("%8s  %6s  %5s  %6s  %5s  %4s  %5s" % (
        hora, f(r.get("hr")), f(r.get("spo2"), 0, "%"), f(r.get("temp"), 1),
        f(r.get("mov")), f(r.get("bat"), 0, "%"), f(r.get("steps"))))
if filas:
    hace = int(time.time() - filas[0]["ts"])
    nota = "  (la pulsera manda un lote cada ~60 s)" if hace < 180 else "  <- la pulsera no esta mandando"
    print("\nUltimo dato hace %d s%s" % (hace, nota))
else:
    print("\nTodavia no hay lecturas.")
EOF

mostrar() { curl -s -m 15 -H "X-Token: $TOKEN" "$URL/latest" | python3 -c "$PY"; }

if [ "$1" = "--una-vez" ]; then mostrar; exit 0; fi
while true; do clear; mostrar; echo "\n(Ctrl+C para salir)"; sleep 10; done
