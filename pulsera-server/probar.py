"""Prueba el servidor sin la pulsera:  python probar.py [http://localhost:8000]"""
import math, os, struct, sys
import requests
from dotenv import load_dotenv
load_dotenv()
url = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:8000"
h = {"X-Token": os.getenv("API_TOKEN", "")}
print(requests.get(url + "/health").json())
r = requests.post(url + "/vitals", headers=h, json={"device": "prueba", "samples": [
    {"ago": 10, "hr": 72, "spo2": 98, "temp": 33.1, "mov": 20},
    {"ago": 5, "hr": 74, "spo2": 97, "temp": 33.2, "mov": 25}]})
print("vitals:", r.status_code, r.text)
pcm = b"".join(struct.pack("<h", int(3000 * math.sin(2 * math.pi * 440 * i / 16000)))
               for i in range(16000 * 2))
r = requests.post(url + "/audio", headers={**h, "X-Rate": "16000",
                  "Content-Type": "application/octet-stream"}, data=pcm)
print("audio:", r.status_code, r.text)
