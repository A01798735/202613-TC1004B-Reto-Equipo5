"""
Publica payloads de prueba por MQTT con el mismo formato que la pulsera (Etapa 3).

Uso (desde pulsera-server/, con el venv):
  venv/bin/python pruebas/publicar_prueba.py normal          # 3 lecturas normales
  venv/bin/python pruebas/publicar_prueba.py alarma          # 3 lecturas con SpO2 91 % y pulso 112 -> alarma
  venv/bin/python pruebas/publicar_prueba.py offline         # "offline" en status -> "pulsera desconectada"
  venv/bin/python pruebas/publicar_prueba.py online          # regresa el status a "online"

Opciones:
  --base reto2026/eq05     prefijo de los topicos (para probar sin tocar el real usa otro,
                           p. ej. --base reto2026/eq05/prueba y el servidor con MQTT_BASE igual)
  --n 3                    cuantas lecturas manda
  --cada 1                 segundos entre lecturas
  --device pulsera-prueba  device_id del payload

Ojo: con el prefijo real (reto2026/eq05) los datos llegan al servidor de Railway y la alarma
manda una notificacion de verdad.
"""
import argparse
import json
import random
import sys
import time

import paho.mqtt.client as mqtt

BROKER, PUERTO = "broker.hivemq.com", 1883

# Rangos normales de la Etapa 3 (iguales al firmware y al servidor)
def motivos(m):
    r = []
    if m["spo2"] is not None and m["spo2"] < 95: r.append("spo2_baja")
    if m["hr"] is not None and m["hr"] < 60: r.append("hr_baja")
    if m["hr"] is not None and m["hr"] > 100: r.append("hr_alta")
    if m["contacto"] and m["temp_c"] is not None and m["temp_c"] < 36.1: r.append("temp_baja")
    if m["contacto"] and m["temp_c"] is not None and m["temp_c"] > 37.2: r.append("temp_alta")
    if m["bat_pct"] is not None and m["bat_pct"] < 20: r.append("bateria_baja")
    return r


def muestra(modo, device):
    if modo == "alarma":
        m = {"spo2": 91, "hr": 112, "temp_c": 36.6, "mov_mg": 12, "bat_pct": 80}
    else:
        m = {"spo2": random.randint(96, 99), "hr": random.randint(68, 82),
             "temp_c": round(random.uniform(36.3, 36.9), 2), "mov_mg": random.randint(5, 40),
             "bat_pct": 82}
    m = {"device_id": device, "ts": int(time.time()), **m, "contacto": True}
    m["alarm_reasons"] = motivos(m)
    m["alarm"] = bool(m["alarm_reasons"])
    m["steps"] = 0
    return m


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("modo", choices=["normal", "alarma", "offline", "online"])
    ap.add_argument("--base", default="reto2026/eq05")
    ap.add_argument("--n", type=int, default=3)
    ap.add_argument("--cada", type=float, default=1.0)
    ap.add_argument("--device", default="pulsera-prueba")
    a = ap.parse_args()
    base = a.base.strip("/")

    cli = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=f"eq05-prueba-{random.randint(0, 99999)}")
    cli.connect(BROKER, PUERTO, keepalive=30)
    cli.loop_start()

    if a.modo in ("offline", "online"):
        info = cli.publish(f"{base}/status", a.modo, qos=1, retain=True)
        info.wait_for_publish(10)
        print(f"{base}/status <- {a.modo} (retenido)")
    else:
        ultimo_ts = 0
        for i in range(a.n):
            m = muestra(a.modo, a.device)
            m["ts"] = max(m["ts"], ultimo_ts + 1)   # ts distinto en cada lectura (el servidor ignora duplicados)
            ultimo_ts = m["ts"]
            info = cli.publish(f"{base}/data", json.dumps(m), qos=1)
            info.wait_for_publish(10)
            print(f"{base}/data <- {json.dumps(m)}")
            if i < a.n - 1:
                time.sleep(a.cada)

    cli.loop_stop()
    cli.disconnect()


if __name__ == "__main__":
    sys.exit(main())
