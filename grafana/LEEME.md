# Dashboard de la pulsera en Grafana Cloud (HMI)

Pipeline: **sensores → ESP32-C6 → WiFi → MQTT (broker.hivemq.com) → servidor FastAPI en Railway (SQLite) → Grafana**.

Grafana no se conecta al broker: lee el JSON que ya da el servidor con el plugin **Infinity**.

| Panel | De dónde sale |
|---|---|
| Estado de la pulsera (En línea / Desconectada) | `GET /status` → `mqtt.status` (último mensaje de `reto2026/eq05/status`) |
| 5 indicadores: pulso (bpm), SpO₂ (%), temperatura (°C), movimiento (mg), batería (%) | `GET /status?max_age=600` → `hr.value`, `spo2.value`, `temp.value`, `mov.value`, `bat.value` (un dato de hace más de 10 min sale como "sin dato") |
| 5 gráficas en el tiempo | `GET /history?start=…&end=…` (usa el rango de tiempo que elijas arriba a la derecha) |
| Últimas alarmas | `GET /alarms?limit=20` |

Colores de los indicadores (rangos de la Etapa 3):

| Signo | Rojo / azul | Verde | Rojo |
|---|---|---|---|
| Pulso | < 60 bpm | 60 a 100 | > 100 |
| SpO₂ | < 90 % (naranja de 90 a 94) | ≥ 95 % | — |
| Temperatura | < 36.1 °C (azul) | 36.1 a 37.2 | > 37.2 |
| Batería | < 20 % (amarillo de 20 a 49) | ≥ 50 % | — |
| Movimiento | (sin alarma) verde < 150 mg, amarillo < 400, naranja arriba | | |

**El token no va en el JSON.** Se guarda una sola vez en el datasource, en un campo cifrado (header `X-Token`). El dashboard solo pide elegir ese datasource al importarlo (variable `DS_INFINITY`).

---

## Paso 1. Crear la cuenta (lo haces tú)

1. Entra a <https://grafana.com> → **Create free account** (plan **Free**, no pide tarjeta).
2. Elige un nombre para tu stack (por ejemplo `pulsera-eq05`). Quedará en `https://pulsera-eq05.grafana.net`.
3. Entra a tu stack con **Launch** o con esa dirección.

## Paso 2. Instalar el plugin Infinity

> En Grafana Cloud ya viene instalado ("Managed by Grafana"): si en la página del plugin ves **Add new data source**, sáltate este paso.

1. Menú ☰ → **Administration → Plugins and data → Plugins**.
2. Busca **Infinity** (autor: Grafana Labs / yesoreyeram) → **Install**. Tarda menos de un minuto.

## Paso 3. Crear el datasource (aquí va el token)

1. Menú ☰ → **Connections → Data sources → Add new data source** → busca **Infinity** (o desde la página del plugin: **Add new data source → Set up manually**).
2. **Name:** `Pulsera (Railway)`.
3. Sección **URL, Headers & Params**:
   - **Base URL:** `https://servidor-production-45ba3c6c.up.railway.app`
   - **Headers** → **Add header**: Key = `X-Token`, Value = el `API_TOKEN` que está en `pulsera-server/.env`.
     Grafana lo guarda cifrado y no se vuelve a mostrar.
4. Sección **Security → Allowed hosts**: agrega `https://servidor-production-45ba3c6c.up.railway.app`.
5. **Save & test**: debe decir que funciona.

Para comprobar el token: en **Explore** elige el datasource, Type `JSON`, URL `/status`, y corre la consulta. Si sale `401 Token invalido`, el header está mal escrito.

## Paso 4. Importar el dashboard

1. Menú ☰ → **Dashboards → New → Import**.
2. **Upload dashboard JSON file** → elige `grafana/dashboard_pulsera.json`.
3. En **Infinity (servidor de la pulsera)** elige `Pulsera (Railway)` → **Import**.
4. Arriba a la derecha: rango **Last 6 hours** y refresco **10s** (ya vienen así).

## Paso 5. Comprobar con datos

- Con la pulsera prendida (firmware con MQTT), los indicadores cambian cada 5 a 10 s y el estado dice **En línea**.
- Sin la pulsera puedes mandar datos de prueba desde la Mac, en `pulsera-server/`:

```bash
venv/bin/python pruebas/publicar_prueba.py normal --n 5
```

- Para ver una alarma en la tabla (también llega la notificación de verdad por ntfy y al iPhone):

```bash
venv/bin/python pruebas/publicar_prueba.py alarma
```

## Consultas SQL desde Grafana

Grafana no lee el SQLite directamente: manda tu SQL al servidor (`POST /query`, **solo lectura**), igual que la consola `CONSULTAR.command`.

**La forma rápida:** arriba del dashboard está el cuadro **Consulta SQL**. Escribe un `SELECT`, presiona **Enter**, y el resultado sale en la tabla "Consulta SQL" (casi al final del dashboard).

| Quiero ver… | Escribe |
|---|---|
| Últimas 20 lecturas | `SELECT hora_mx(ts) AS hora, hr AS pulso, spo2, temp, mov, bat FROM vitals ORDER BY ts DESC LIMIT 20` |
| Resumen por día | `SELECT fecha_mx(ts) AS dia, COUNT(*) AS muestras, ROUND(AVG(hr)) AS pulso, MAX(hr) AS maximo, SUM(steps) AS pasos FROM vitals GROUP BY dia ORDER BY dia DESC` |
| Lecturas de hoy con pulso alto | `SELECT hora_mx(ts) AS hora, hr FROM vitals WHERE fecha_mx(ts) = hoy_mx() AND hr > 100` |
| Ayer en la mañana | `SELECT hora_mx(ts) AS hora, hr, spo2 FROM vitals WHERE fecha_mx(ts) = hoy_mx(-1) AND substr(hora_mx(ts),12,5) BETWEEN '08:00' AND '12:00'` |
| Alarmas | `SELECT hora_mx(ts) AS hora, tipo, valor, mensaje FROM alarms ORDER BY ts DESC` |
| Alarmas por tipo | `SELECT tipo, COUNT(*) AS veces FROM alarms GROUP BY tipo` |

- Tablas: `vitals`, `alarms`, `alerts`, `messages`, `memories`, `todos`, `habit_log`, `settings`.
- Funciones extra: `hora_mx(ts)` → fecha y hora de CDMX, `fecha_mx(ts)` → solo la fecha, `hoy_mx()` / `hoy_mx(-1)` → hoy / ayer.
- `DELETE`, `UPDATE`, etc. se rechazan: "Solo se permiten consultas de lectura".

**Tu propio panel con SQL (por ejemplo, una gráfica):** Edit → Add → Visualization → datasource `Pulsera (Railway)`:

| Campo de Infinity | Valor |
|---|---|
| Type / Parser | `JSON` / `Backend` |
| Source → URL | `/query` |
| Method | `POST` |
| Body type / Content type | `Raw` / `application/json` |
| Body | `{"sql": "SELECT ...", "limit": 500}` |
| Parsing options → Root | `items` |

Para que use el rango de tiempo de arriba, pon en el SQL `ts BETWEEN ${__from:date:seconds} AND ${__to:date:seconds}`, y en Columns marca la columna de tiempo como **Timestamp (epoch seconds)**. El panel "Pulso por hora" del dashboard es un ejemplo listo para copiar (Edit → ver su query).

> El datasource necesita **Allow dangerous HTTP methods** activado (URL, Headers & Params → URL settings) para mandar POST. Ya está activado.

## Si algo no sale

| Síntoma | Causa probable |
|---|---|
| Todos los paneles dicen "No data" y el datasource falla | Falta el host en **Allowed hosts** o la Base URL tiene `/` al final |
| `401` en Explore | El header `X-Token` no coincide con `API_TOKEN` |
| Indicadores con `--` | El servidor no tiene lecturas recientes de ese signo (por ejemplo, la pulsera no está en la muñeca) |
| Temperatura sin dato y la demás sí | El NTC da una lectura imposible (fuera de 10 a 45 °C): cable flojo o en corto. El servidor la guarda como null. En el Monitor Serie sale `--- C (NTC … mV)` |
| Las gráficas salen vacías pero los indicadores no | Amplía el rango de tiempo (por ejemplo **Last 24 hours**) |
| Estado "Desconectada" con la pulsera prendida | La pulsera no ha publicado "online" (revisa el Monitor Serie: `MQTT: ... OK (status = online)`) |

## Alternativa gratis si no se pudiera usar Grafana Cloud

Lo más simple es la **app de iPhone** y la consola `pulsera-server/CONSULTAR.command`, que leen el mismo servidor.

Si el curso exige Grafana sí o sí: Grafana OSS local (`brew install grafana`) con el mismo plugin Infinity y este mismo JSON. Los pasos son iguales, pero en `http://localhost:3000`.
