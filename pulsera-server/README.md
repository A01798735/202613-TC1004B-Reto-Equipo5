# Servidor de la Pulsera IA (corre en tu Mac)

## 1. Instalar (una sola vez)
    cd pulsera-server
    python3 -m venv venv
    source venv/bin/activate
    pip install -r requirements.txt
    cp .env.example .env        # y edita .env (ver abajo)

En `.env` llena:
- `OPENAI_API_KEY` : tu key de OpenAI.
- `API_TOKEN`      : inventa uno largo; el MISMO va en el .ino (API_TOKEN).
- `NTFY_TOPIC`     : un nombre dificil de adivinar, ej. pulsera-eq05-x7k2q9.
  Cualquiera que conozca el nombre puede leer tus notificaciones.

## 2. Notificaciones en el telefono
Instala la app **ntfy**, toca "+" y suscribete al mismo tema (NTFY_TOPIC).

## 3. Prender el servidor
    source venv/bin/activate
    uvicorn server:app --host 0.0.0.0 --port 8000

macOS puede preguntar si permites conexiones entrantes: acepta.

## 4. IP de tu Mac
    ipconfig getifaddr en0
Esa IP va en SERVER_URL del .ino, por ejemplo http://172.20.10.3:8000
La Mac y la pulsera deben estar en la MISMA red WiFi (hotspot del telefono).
El hotspot debe ser de 2.4 GHz; en iPhone activa "Maximizar compatibilidad".

## 5. Probar sin la pulsera
    python probar.py
Sin OPENAI_API_KEY responde en modo de prueba. Con la key, el audio de prueba
es solo un tono, asi que la transcripcion saldra vacia o rara; es normal.

## Donde queda todo
- `pulsera.db`    : signos vitales, conversacion y recuerdos (SQLite).
- `recordings/`   : cada audio recibido en .wav (sirve para revisar el microfono).
- `GET /latest`   : ultimos 20 signos (con header X-Token).

## Modelos
`STT_MODEL` y `CHAT_MODEL` en .env. Si OpenAI cambia nombres, solo los cambias ahi.

## 6. En la nube (Railway)
El servidor ya está preparado para Railway (`railway.json`, `Procfile`):
- Variables en Railway: las mismas del `.env` + `DB_PATH=/data/pulsera.db`, `REC_DIR=/data/recordings`, `TZ_NAME=America/Mexico_City`.
- Un volumen montado en `/data` para que la base de datos no se borre al redeployar.
- Subir cambios: `npx @railway/cli up` desde esta carpeta.
- En el firmware, `SERVER_URL` es la dirección pública `https://...up.railway.app` (sin puerto).

## 7. MQTT y alarmas (entrega final TC1004B)
Pipeline: pulsera → WiFi → MQTT (`broker.hivemq.com:1883`) → este servidor (SQLite) → app y Grafana.

- Al arrancar, el servidor abre un hilo (paho-mqtt) suscrito a `reto2026/eq05/data` y `reto2026/eq05/status`, con QoS 1 y reconexión automática.
- Cada mensaje de `data` se guarda en `vitals`: `temp_c` → temp, `mov_mg` → mov, `bat_pct` → bat, `ts` → ts. Si `ts` viene `null` (sin NTP), usa la hora del servidor. Si llega otro mensaje con el mismo device y ts, lo ignora.
- **Alarmas:** se activan cuando un dato válido sale de rango **3 lecturas seguidas**:

  | Alarma | Condición |
  |---|---|
  | `spo2_baja` | SpO₂ < 95 % |
  | `hr_baja` / `hr_alta` | pulso < 60 o > 100 bpm |
  | `temp_baja` / `temp_alta` | temperatura < 36.1 o > 37.2 °C (solo con `contacto: true`) |
  | `bateria_baja` | batería < 20 % |
  | `desconectada` | llega "offline" en `status`, en vivo (un "offline" retenido viejo no cuenta) |

  Cada alarma se guarda en la tabla `alarms (id, ts, tipo, valor, mensaje)` y avisa por ntfy (prioridad alta) y por push de Apple. Hay un enfriamiento de 10 min por tipo.
- Variables opcionales: `MQTT_ENABLED=0` lo apaga; `MQTT_BASE` cambia el prefijo de los tópicos (para pruebas); `ALARMA_LECTURAS` (3) y `ALARMA_ENFRIAMIENTO_S` (600).
- Prueba sin la pulsera: `venv/bin/python pruebas/publicar_prueba.py normal|alarma|offline|online` (con `--base otro/prefijo` no toca el tópico real).
- `GET /health` muestra si el hilo MQTT está conectado y cuántos mensajes lleva.

## Endpoints para la app
Todos con header `X-Token`:
- `GET /status`   ultimo valor de cada signo + bateria + "visto hace" + `mqtt` (online/offline) + `last_alarm`
- `GET /history?hours=24`   promedios para graficas (o `start`/`end` en epoch, o `day=AAAA-MM-DD`)
- `GET /alarms?limit=50`   alarmas de signos vitales (MQTT)
- `GET /messages?limit=60`  conversacion con la IA
- `GET /memories`  recuerdos guardados
