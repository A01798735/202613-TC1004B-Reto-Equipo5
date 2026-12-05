#!/bin/zsh
# Sube el servidor de la pulsera a Railway (doble clic para ejecutar).
source "$(dirname "$0")/railway_comun.sh"
SVC=servidor
{
echo "=== SUBIR A RAILWAY $(date) ==="
echo "node: $(command -v node) $(node -v 2>&1)"
if ! command -v npx >/dev/null 2>&1; then echo "ERROR: no encuentro node/npx"; exit 1; fi
rw --version

echo "--- 1. Sesion ---"
rw whoami 2>&1 || rw login 2>&1
rw whoami 2>&1 || { echo "ERROR: no se inicio sesion"; exit 1; }

echo "--- 2. Proyecto ---"
if ! rw status >/dev/null 2>&1; then rw init --name pulsera-ia 2>&1; fi
rw status 2>&1

echo "--- 3. Servicio ---"
rw add --service "$SVC" 2>&1 || true
rw service "$SVC" 2>&1 || true

echo "--- 4. Variables (desde .env, sin mostrarlas) ---"
while IFS= read -r linea || [ -n "$linea" ]; do
  [[ "$linea" =~ '^[A-Z_][A-Z0-9_]*=' ]] || continue
  rw variables --service "$SVC" --skip-deploys --set "$linea" >/dev/null 2>&1 && echo "  ok ${linea%%=*}" || echo "  FALLO ${linea%%=*}"
done < .env
for v in "DB_PATH=/data/pulsera.db" "REC_DIR=/data/recordings" "TZ_NAME=America/Mexico_City"; do
  rw variables --service "$SVC" --skip-deploys --set "$v" >/dev/null 2>&1 && echo "  ok ${v%%=*}" || echo "  FALLO ${v%%=*}"
done

echo "--- 5. Volumen /data ---"
rw volume --service "$SVC" add --mount-path /data 2>&1 || rw volume add --mount-path /data 2>&1 || true

echo "--- 6. Subir el codigo ---"
rw up --service "$SVC" --detach 2>&1

echo "--- 7. Direccion publica ---"
rw domain --service "$SVC" 2>&1
echo "=== FIN ==="
} 2>&1 | tee -a "$LOG"
echo; echo "Listo. Ya puedes cerrar esta ventana (el log quedo en railway_log.txt)."
