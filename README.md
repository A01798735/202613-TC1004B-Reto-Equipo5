# 202613-TC1004B-Reto-Equipo5

Repositorio correspondiente al reto de TC1004B del equipo 5, semestre 202613.

## Introducción

El reto consiste en desarrollar un wearable biomédico capaz de medir signos vitales. Los datos obtenidos se utilizarán para actualizar una base de datos, con el propósito de facilitar su almacenamiento y análisis.

## Avance 1

- **Prueba del sensor de temperatura con LEDs:** se realizó una prueba del sensor de temperatura y se utilizaron LEDs para representar visualmente la lectura o el comportamiento del sensor.
- **Obtención de la dirección MAC:** se logró obtener la dirección MAC del dispositivo, avance necesario para identificarlo en las comunicaciones.

## Avance 2

- **Servidor HTTP en el ESP32 con conexión WiFi:** se implementó un servidor HTTP para el dispositivo. [Ver commit](https://github.com/A01798735/202613-TC1004B-Reto-Equipo5/commit/ec618d30092fff783a96f3127ed321161cedab1)
- **Configuración de conectividad WiFi:** se agregó la configuración de conexión WiFi en `connectivity.c`. [Ver commit](https://github.com/A01798735/202613-TC1004B-Reto-Equipo5/commit/6f6b7c85643f78628f93a3efa940246fae3048f2)
- **Lectura de sensores y salida por Serial:** se agregó `sensor2csv.c` para leer datos del MAX30102 y del LM35 y mostrarlos en el monitor Serial. [Ver commit](https://github.com/A01798735/202613-TC1004B-Reto-Equipo5/commit/e925fa1ac6e0544745086c79417a1fce31fe2b69)
- **Lectura del sensor de temperatura LM35:** se agregó código para obtener lecturas de temperatura. [Ver commit](https://github.com/A01798735/202613-TC1004B-Reto-Equipo5/commit/466c66f941fc4fe089fd5b3c93ed8b4ff750cb6a)
- **Sensor de ritmo cardíaco MAX30102:** se agregó funcionalidad para inicializar el sensor, leer sus datos y mostrar mediciones por Serial. [Ver commit](https://github.com/A01798735/202613-TC1004B-Reto-Equipo5/commit/5e8b6c35d5245725a844e3a55127e9d1bca1f24c)

## Avance 3: Base de datos y envío de temperatura

En el último commit se integró una prueba de persistencia de datos con MySQL y el envío de lecturas desde un XIAO ESP32-C6.

- Se creó la base de datos `PruebaESP32` y la tabla `Temperatura` mediante `bd_mysql/01_crear_bd.sql`.
- La tabla almacena el valor medido, la fecha, la hora y el identificador del sensor.
- Se agregó un registro inicial de prueba con una temperatura de 36.7 °C.
- Se creó `conexion.php` para establecer la conexión con MySQL desde PHP usando PDO.
- Se creó `insertarTemperatura.php` para recibir por GET el valor y el identificador del sensor e insertarlos en la base de datos.
- Se agregó `09_c6_mysql.ino`, un programa que lee el NTC de la pulsera y envía su temperatura al servidor PHP cada 15 segundos.
- Se verificó el flujo de conexión mediante pruebas de WiFi, HTTP y comunicación con la base de datos.

[Ver último commit](https://github.com/A01798735/202613-TC1004B-Reto-Equipo5/commit/c686ca410336c4e280a273d9e1ff28b1793347ab)

## Avance 4: Pulsera final, MQTT, servidor, app y dashboard

Versión final del sistema completo. Cada parte vive en su propia carpeta:

| Carpeta | Contenido |
|---|---|
| `14_pulsera_final/` | Firmware final de la pulsera (XIAO ESP32-C6, Arduino) |
| `pulsera-server/` | Servidor en FastAPI (Python) con SQLite, desplegado en Railway |
| `pulsera_app/` | App de iPhone en Flutter |
| `grafana/` | Dashboard HMI para Grafana Cloud (plugin Infinity) e instrucciones en `LEEME.md` |
| `case/` | Modelos STL del case final (v8) para imprimir en 3D |

### Pulsera (`14_pulsera_final/`)

- **Sensores:** MAX30102 (ritmo cardíaco y SpO₂), NTC de 10k (temperatura de piel), ADXL345 (movimiento, pasos y caídas), INMP441 (micrófono) y divisor para medir la batería.
- **MQTT:** cada 5 s publica en `reto2026/eq05/data` (broker.hivemq.com:1883, QoS 1) un JSON con `device_id, ts, spo2, hr, temp_c, mov_mg, bat_pct, contacto, alarm, alarm_reasons` y `steps`. Las lecturas inválidas van como `null` y `ts` se obtiene por NTP. En `reto2026/eq05/status` publica `online` (retenido) y el Last Will es `offline`.
- **Asistente de voz:** al mantener el botón graba audio y lo manda al servidor, que lo transcribe y responde con IA.
- **Detección de caídas:** caída libre + golpe + quietud; vibra 15 s y, si no se cancela con el botón, manda una alerta.
- **Bluetooth (BLE HID):** doble toque en la cara = pausa/reanuda la música, giro de muñeca = siguiente canción, 2 clics en el botón = abre Siri.
- **Ahorro de energía:** 3 clics = deep sleep; 1 clic la despierta. Se apaga sola con batería baja.
- Para compilar: copiar `secretos.h.ejemplo` como `secretos.h` y llenar el WiFi y el token. En el Arduino IDE usar *Partition Scheme* = "Huge APP (3MB No OTA/1MB SPIFFS)".

### Servidor (`pulsera-server/`)

- Se suscribe al tema MQTT y guarda cada lectura en la tabla `vitals`.
- Genera **alarmas** cuando un signo sale de rango 3 lecturas seguidas (SpO₂ < 95 %, pulso < 60 o > 100 lpm, temperatura < 36.1 o > 37.2 °C, batería < 20 %) y avisa por ntfy y notificaciones push.
- Endpoints principales: `/status`, `/history`, `/alarms`, `/alerts`, `/steps`, `/audio` (voz → Whisper → respuesta de IA) y `/query` (consultas SQL de solo lectura para Grafana).
- Las variables (token, claves) se configuran en un `.env` a partir de `.env.example`; el `.env` no se sube al repositorio.

### App de iPhone (`pulsera_app/`)

- Pestañas Hoy (signos vitales, pasos y aviso de alarmas), Pendientes, Tendencias (gráficas por periodo), Alertas y Asistente.
- Notificaciones push, widget de pendientes para la pantalla de inicio y bloqueo de redes sociales con un chip NFC.
- Para compilar: copiar `lib/secretos.dart.ejemplo` como `lib/secretos.dart`.

### Dashboard (`grafana/`)

- `dashboard_pulsera.json` se importa en Grafana Cloud. Muestra indicadores de SpO₂, pulso, temperatura, movimiento y batería, gráficas históricas, pasos por día y la tabla de alarmas, leyendo el servidor con el plugin Infinity.
