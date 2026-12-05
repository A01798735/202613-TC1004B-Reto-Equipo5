/*
  Pulsera IA - Firmware FINAL para Seeed XIAO ESP32C6 (case Pebble mini v6, opcion B)
  (base: 07_c6_adxl)

  Que hace:
    - MAX30102: pulso y SpO2.
    - NTC: temperatura. Se manda al servidor y al servicio PHP/MySQL (paso 5).
    - Boton: mientras lo mantienes, graba; al soltar manda el audio al servidor,
      que lo transcribe, consulta a la IA y te avisa por ntfy.
    - Motor de vibracion como respuesta.
    - Signos vitales: una muestra cada 5 s, publicada por MQTT (broker.hivemq.com,
      topico reto2026/eq05/data, QoS 1, JSON de la Etapa 3). Estado "online"/"offline"
      (retenido, Last Will) en reto2026/eq05/status. La hora (ts) sale de NTP.
      El envio viejo por lotes HTTP a /vitals sigue en el codigo: USA_HTTP_VITALS 1 lo reactiva.
    - ADXL345: movimiento (mg promedio de cada 5 s), se manda como "mov".
    - Podometro: cuenta pasos con el ADXL345 y los manda como "steps" (pasos de cada 5 s).
    - Deteccion de caidas: caida libre + golpe + quietud. Vibra 15 s: si estas bien,
      presiona el boton para cancelar; si no, avisa al servidor (POST /alert) y este
      manda la notificacion urgente al telefono.
    - Control de musica por Bluetooth: la pulsera es un "control multimedia" (HID) del iPhone.
      Doble toque en la cara de la pulsera (vista de reloj o boca abajo) = pausa / reanuda.
      Funciona con Musica, Spotify, YouTube...
      GIRO de muneca (sin tocar nada): con la pulsera viendo hacia arriba, voltea la muneca
      boca abajo y regresala en menos de 1 s = siguiente cancion.
      Emparejar una vez: iPhone > Ajustes > Bluetooth > "Pulsera IA".
      Tambien manda la bateria: aparece en el widget "Baterias" del iPhone.

  Diferencias con la Super Mini:
    - La C6 NO tiene PSRAM: el buffer de audio es mas chico. Se reserva el mas
      grande que quepa (hasta AUDIO_MAX_S segundos) y se imprime cuanto logro.
    - LED: usa el LED de usuario de la C6 (GPIO15, activo en LOW), un solo color.
    - Pines segun el pinout de Seeed (D0..D10).

  PINES (C6, opcion B):  I2C D4/D5 (se detecta solo cual es SDA y cual SCL) | INMP441 SCK=D8 (o D6, se detecta) WS=D9 SD=D10
               Boton D2 a GND | NTC D1 | Motor D7 (via 1k + 2N2222) | Bateria D0 (divisor 100k+100k)

  GESTOS DEL BOTON:
    - Mantener presionado  -> graba mientras lo mantienes (1 vibracion corta al empezar)
    - 2 clics rapidos      -> abre Siri en el iPhone (por Bluetooth). 1 vibracion cortita.
    - 3 clics rapidos      -> se apaga (deep sleep). 1 vibracion larga.
    - 1 clic estando apagada -> despierta. 2 vibraciones cortas = lista.
  Si la bateria baja de 3.3 V, se apaga sola para cuidarla.
  DOBLE TOQUE (con el dedo, sobre la cara de la pulsera):
    - Vista de reloj o boca abajo -> pausa / reanuda   (de lado no hace nada)
    - 1 vibracion cortita = listo | 3 cortitas = el iPhone no esta conectado por Bluetooth
  GIRO DE MUNECA (sin tocar): pulsera hacia arriba, quieta un momento -> voltear boca abajo
    y regresar rapido (menos de 1 s) -> siguiente cancion. No funciona mientras caminas.
  MODO PRESENTACION (MODO_PRESENTACION 1, apagado = 0): doble toque = siguiente diapositiva
    (flecha derecha del teclado), en cualquier posicion de la muneca; giro = diapositiva anterior.
    Al cambiar de modo hay que "Olvidar" la pulsera en el Bluetooth y volver a emparejarla.
  IMPORTANTE (Arduino IDE): Herramientas > Partition Scheme > "Huge APP (3MB No OTA/1MB SPIFFS)"
    (con Bluetooth el programa ya no cabe en la particion normal de 1.2 MB).
  CAIDA DETECTADA: vibraciones largas cada 2 s durante 15 s.
    - Presiona el boton = "estoy bien" (2 vibraciones cortas, no se avisa).
    - Si no lo presionas = se manda la alerta al telefono.

  Librerias: SparkFun MAX3010x Pulse and Proximity Sensor Library
             MQTT (de Joel Gaehwiler, NO PubSubClient)
  Placa:    XIAO_ESP32C6  (paquete esp32 de Espressif, version 3.x)
  Ajuste:   USB CDC On Boot = Enabled  (si no, no sale nada en el Monitor Serie)
  Si no sube: manten BOOT presionado mientras conectas el USB-C.

  EDITA secretos.h (WiFi y token) y la seccion "WiFi y servidor" antes de subir.
*/

#include <Wire.h>
#include <math.h>
#include <WiFi.h>
#include <HTTPClient.h>
#include <WiFiClientSecure.h>
#include <MQTT.h>                // libreria "MQTT" de Joel Gaehwiler
#include <time.h>
#include <ESP_I2S.h>
#include "MAX30105.h"
#include "spo2_algorithm.h"
#include "heartRate.h"
#include "esp_sleep.h"
#include "driver/rtc_io.h"
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEHIDDevice.h>
#include <BLESecurity.h>

// ---------- WiFi y servidor (EDITA ESTO) ----------
#include "secretos.h"     // WIFI_SSID, WIFI_PASS y API_TOKEN (no va a git; plantilla: secretos.h.ejemplo)
const char* SERVER_URL = "https://servidor-production-45ba3c6c.up.railway.app";  // servidor en la nube (Railway). Local: "http://IP-de-tu-Mac:8000"
const char* DEVICE_ID  = "pulsera1";

// ---------- Base de datos MySQL (paso 5: servicio PHP en Apache/XAMPP) ----------
const char* PHP_URL        = "http://172.20.10.2/prueba/insertarTemperatura.php";  // misma IP de tu Mac, puerto 80
const int   ID_SENSOR_TEMP = 1;          // id del sensor de temperatura en tu BD
const uint32_t PHP_MS      = 0xFFFFFFFF; // DESACTIVADO (pon 15000 cuando tengas la BD)

// ---------- MQTT (entrega final TC1004B) ----------
#define USA_MQTT        1         // signos vitales por MQTT cada 5 s
#define USA_HTTP_VITALS 0         // 1 = tambien manda lotes por HTTPS a /vitals (envio anterior)
const char* MQTT_BROKER       = "broker.hivemq.com";
const int   MQTT_PUERTO       = 1883;
const char* MQTT_TOPIC_DATA   = "reto2026/eq05/data";
const char* MQTT_TOPIC_STATUS = "reto2026/eq05/status";
const uint32_t MQTT_REINTENTO_MS = 10000;   // espera entre intentos de reconexion al broker
const uint32_t WIFI_REINTENTO_MS = 30000;   // espera entre intentos de reconexion al WiFi
// Rangos normales de la Etapa 3 (fuera de rango = alarm:true y el motivo en alarm_reasons)
const int   SPO2_MIN_OK = 95;
const int   HR_MIN_OK   = 60,   HR_MAX_OK   = 100;
const float TEMP_MIN_OK = 36.1, TEMP_MAX_OK = 37.2;
const int   BAT_MIN_OK  = 20;

// ---------- Pines (XIAO ESP32C6) ----------
int PIN_SDA = D4, PIN_SCL = D5;   // se corrigen solos en setup() si estan al reves
int PIN_I2S_SCK = D8;             // si el microfono no responde en D8, se prueba D6
#define PIN_I2S_WS  D9
#define PIN_I2S_SD  D10
#define PIN_BOTON   D2            // D2 puede despertar a la C6 del deep sleep
#define PIN_NTC     D1
#define PIN_MOTOR   D7
#define PIN_BAT     D0
#define PIN_LED     15        // LED de usuario de la C6, se enciende con LOW

#define USA_BATERIA 1         // divisor 100k+100k a D0

// ---------- Ajustes ----------
#define LED_AMP    0x1F      // brillo del MAX30102 (con 0x0A el dedo daba solo ~16000 de IR)
#define DEDO_MIN   15000     // IR minimo para decir "hay dedo"

const float NTC_OFFSET   = -2.0;
const float NTC_R_FIJA   = 10000.0;
const float NTC_R0       = 10000.0;
const float NTC_BETA     = 3950.0;
const float NTC_T0       = 298.15;
const float NTC_MIN_C    = 10.0;    // fuera de 10..45 C es lectura falsa (cable flojo o en corto): se manda null
const float NTC_MAX_C    = 45.0;
float ntcMV = 0;                    // ultimo voltaje leido del NTC (para diagnosticar)
const float VCC_MV       = 3300.0;

const int   AUDIO_HZ     = 16000;
const int   AUDIO_MAX_S  = 6;               // maximo que se intenta reservar
const uint32_t HEAP_MIN  = 130000;          // memoria libre que debe quedar para WiFi + HTTPS
const uint32_t RESUMEN_MS = 5000;
const uint32_t HOLD_MS    = 350;            // mantener mas de esto = grabar
const uint32_t CLICKS_MS  = 1200;           // ventana para los 3 clics
const float    BAT_APAGAR = 3.30;           // voltios: por debajo se apaga sola

#define LOTE_MAX 12                   // 12 muestras x 5 s = 60 s por lote
const uint32_t REINTENTO_MS = 10000;

// ---------- Objetos ----------
I2SClass i2s;
MAX30105 max30;

// ---------- MAX30102 ----------
#define MAX_BUF 100
uint32_t irBuf[MAX_BUF], redBuf[MAX_BUF];
int maxIdx = 0;
int32_t spo2 = 0, hr = 0;
int8_t spo2Ok = 0, hrOk = 0;
uint32_t ultimoIR = 0;
bool maxListo = false;

const byte RATE_SIZE = 8;
const byte RATES_MIN = 5;
byte rates[RATE_SIZE];
byte rateSpot = 0;
byte ratesLlenos = 0;
uint32_t ultimoLatido = 0;
int bpmPromedio = 0;
byte decim = 0;

// ---------- ADXL345 ----------
const uint8_t ADXL_ADDR = 0x53;          // SDO a GND (si lo pones a 3V3 seria 0x1D)
bool adxlListo = false;
float movAcum = 0;
int   movN = 0;
uint32_t tAdxl = 0;
const uint32_t ADXL_MS = 20;             // 50 lecturas por segundo (pasos y caidas)

// ---------- Podometro ----------
const float    PASO_UMBRAL = 0.18f;      // g sobre la base para contar un pico (sube si cuenta de mas)
const float    PASO_HISTER = 0.05f;      // debe bajar de esto antes del siguiente pico
const uint32_t PASO_MIN_MS = 280;        // maximo ~3.5 pasos por segundo
const uint32_t PASO_MAX_MS = 2000;       // mas separados = ya no esta caminando
const uint8_t  PASOS_RACHA = 4;          // pasos seguidos antes de contar (ignora gestos sueltos)
uint32_t pasosTotal = 0;                 // desde que se prendio (solo para el Monitor Serie)
uint16_t pasosIntervalo = 0;             // desde la ultima muestra: se manda como "steps"

// ---------- Deteccion de caidas ----------
const float    CAIDA_LIBRE_G    = 0.45f; // |a| menor a esto = cayendo
const uint8_t  CAIDA_LIBRE_N    = 4;     // 4 lecturas seguidas (80 ms)
const float    IMPACTO_G        = 2.5f;  // golpe despues de la caida libre
const float    IMPACTO_FUERTE_G = 4.0f;  // golpe que cuenta aunque no se viera la caida libre
const uint32_t VENTANA_IMPACTO_MS = 1000;
const uint32_t QUIETO_DESDE_MS  = 800;   // despues del golpe se revisa si quedo quieto...
const uint32_t QUIETO_HASTA_MS  = 2800;  // ...en esta ventana
const float    QUIETO_G         = 0.30f; // movimiento promedio menor a esto = quedo en el piso
const uint32_t CANCELAR_MS      = 15000; // tiempo para presionar el boton si estas bien

// ---------- Doble toque -> control de musica ----------
#define USA_BLE_MUSICA 1                 // 0 = sin Bluetooth (ahorra memoria)
const uint8_t  TOQUE_UMBRAL   = 0x30;    // 62.5 mg por cuenta: 0x30 = 3 g (sube si se activa solo)
const uint8_t  TOQUE_DUR      = 0x10;    // 0.625 ms/cuenta: golpe de maximo 10 ms
const uint8_t  TOQUE_LATENCIA = 0x40;    // 1.25 ms/cuenta: 80 ms de espera entre toques
const uint8_t  TOQUE_VENTANA  = 0xF0;    // 1.25 ms/cuenta: el 2o toque cabe en 300 ms
const uint8_t  TOQUE_EJES     = 0x01;    // solo eje Z = toques sobre la cara (0x07 = todos)
const int      Z_ARRIBA       = -1;      // -1: en esta pulsera el ADXL quedo volteado (vista de reloj = Z negativo)
const float    MUNECA_G       = 0.55f;   // |gravedad en Z| minima para decidir arriba/abajo
uint32_t tUltimoPaso = 0;                // para ignorar toques mientras caminas
uint32_t tSinCaidaHasta = 0;             // un doble toque no debe parecer una caida
int      toquePendiente = 0;             // 1 = siguiente, -1 = pausa, 2 = anterior

// ---------- Giro de muneca -> siguiente cancion (sin tocar nada) ----------
#define USA_GIRO_MUSICA 1                // 0 = desactivar el gesto de giro
const float    GIRO_ARRIBA    = 0.70f;   // gravedad en Z (g) para "pulsera viendo hacia arriba"
const float    GIRO_ABAJO     = -0.50f;  // gravedad en Z (g) para "boca abajo"
const uint32_t GIRO_QUIETO_MS = 300;     // debe estar arriba y quieta antes de girar (evita falsos)
const uint32_t GIRO_BAJAR_MS  = 600;     // tiempo maximo para llegar a boca abajo
const uint32_t GIRO_MAX_MS    = 1200;    // tiempo maximo de todo el gesto (bajar + regresar)
const bool     GIRO_ANTERIOR  = false;   // true = girar hacia el otro lado regresa a la cancion anterior
const int      GIRO_INVERTIR  = 1;       // si con GIRO_ANTERIOR los lados salen al reves, pon -1
float    gravX = 0, gravY = 0, gravZ = 1; // gravedad promedio = orientacion de la muneca

// ---------- Modo presentacion (temporal): el doble toque cambia de diapositiva ----------
// 1 = la pulsera tambien es un teclado: doble toque = flecha derecha (siguiente diapositiva),
//     giro de muneca = flecha izquierda (anterior). 0 = control de musica normal (play/pausa).
// Al cambiarlo, en la compu/iPhone: Bluetooth -> "Pulsera IA" -> Olvidar, y emparejar de nuevo.
#define MODO_PRESENTACION 0
const bool     PRES_GIRO_ATRAS = true;   // false = en presentacion el giro no hace nada

// ---------- 2 clics en el boton -> Siri ----------
#define USA_BOTON_SIRI 1                 // 0 = los 2 clics no hacen nada
const uint32_t SIRI_ESPERA_MS = 500;     // tras el 2o clic espera esto por si viene un 3o (apagar)
const uint32_t SIRI_PULSO_MS  = 100;     // cuanto se "mantiene" la tecla de Siri

bool     enImpacto = false;
uint8_t  nLibre = 0;
uint32_t tLibre = 0, tImpacto = 0;
float    quietoAcum = 0, impactoMax = 0;
int      quietoN = 0;
bool     caidaDetectada = false;
char     alertaPend[24] = "";            // alerta que no se pudo mandar (se reintenta)
float    alertaValor = 0;
uint32_t tAlerta = 0;

// ---------- Audio ----------
int16_t* audioBuf = nullptr;
size_t   audioMax = 0;

// ---------- MQTT ----------
WiFiClient cliMqtt;                     // conexion normal (puerto 1883, sin TLS: casi no usa memoria)
MQTTClient mqtt(512);                   // buffer de 512 bytes (el JSON mide ~230)
char mqttId[32];

// ---------- Lote de signos vitales ----------
struct Muestra { uint32_t ms; int16_t hr; int8_t spo2; int16_t t100; int16_t mov; int8_t bat; int16_t pasos; };
Muestra lote[LOTE_MAX];
int loteN = 0;
uint32_t tEnvio = 0;

// ================= utilidades =================
void led(uint8_t r, uint8_t g, uint8_t b) {      // un solo LED: cualquier color = encendido
  digitalWrite(PIN_LED, (r || g || b) ? LOW : HIGH);
}

void vibrar(int ms) {
  digitalWrite(PIN_MOTOR, HIGH);
  delay(ms);
  digitalWrite(PIN_MOTOR, LOW);
}

void vibrarLista() { vibrar(90); delay(120); vibrar(90); }   // 2 cortas

float promedioMV(int pin, int n = 32) {
  uint32_t s = 0;
  for (int i = 0; i < n; i++) { s += analogReadMilliVolts(pin); delay(1); }
  return s / (float)n;
}

float leerNTC() {
  float v = ntcMV = promedioMV(PIN_NTC);
  if (v < 50 || v > 3000) return NAN;   // fuera de rango = NTC desconectado o en corto
  float r = NTC_R_FIJA * v / (VCC_MV - v);
  float invT = 1.0 / NTC_T0 + log(r / NTC_R0) / NTC_BETA;
  float t = 1.0 / invT - 273.15 + NTC_OFFSET;
  if (t < NTC_MIN_C || t > NTC_MAX_C) return NAN;   // imposible en la muneca (ej. 125 C = pin casi en 0 V)
  return t;
}

#if USA_BATERIA
float leerBateriaV() { return promedioMV(PIN_BAT) * 2.0 / 1000.0; }   // divisor 1:2
int bateriaPct(float v) {
  int p = (int)((v - 3.30) / (4.15 - 3.30) * 100.0);                  // aproximado, lineal
  return constrain(p, 0, 100);
}
#endif

// ================= WiFi =================
const char* estadoWiFi(wl_status_t s) {
  switch (s) {
    case WL_IDLE_STATUS:    return "inactivo";
    case WL_NO_SSID_AVAIL:  return "no encuentra la red";
    case WL_CONNECT_FAILED: return "fallo (clave?)";
    case WL_CONNECTION_LOST:return "conexion perdida";
    case WL_DISCONNECTED:   return "desconectado";
    case WL_CONNECTED:      return "conectado";
    default:                return "?";
  }
}

bool conectarWiFi(uint32_t timeoutMs = 15000) {
  if (WiFi.status() == WL_CONNECTED) return true;
  WiFi.persistent(false);
  WiFi.mode(WIFI_STA);
  WiFi.disconnect(true);                     // evita "sta is connecting, cannot set config"
  delay(100);
  WiFi.setTxPower(WIFI_POWER_15dBm);         // potencia media: mejor alcance (8.5 dBm fallaba lejos del modem)
  WiFi.begin(WIFI_SSID, WIFI_PASS);
  uint32_t t0 = millis();
  while (WiFi.status() != WL_CONNECTED && millis() - t0 < timeoutMs) delay(200);
  if (WiFi.status() == WL_CONNECTED) {
    WiFi.setSleep(true);                      // ahorro: el modem duerme entre paquetes
    Serial.printf("WiFi OK, IP %s, RSSI %d dBm\n", WiFi.localIP().toString().c_str(), WiFi.RSSI());
    return true;
  }
  Serial.printf("WiFi: sin conexion (%s)\n", estadoWiFi(WiFi.status()));
  WiFi.disconnect();                          // detener el intento: si no, el escaneo falla (-2)
  delay(200);
  int n = WiFi.scanNetworks();
  if (n < 0) { Serial.printf("  Escaneo fallo (%d)\n", n); return false; }
  int rssi = 0; bool vista = false;
  for (int i = 0; i < n; i++) if (WiFi.SSID(i) == WIFI_SSID) { vista = true; rssi = WiFi.RSSI(i); }
  if (vista) Serial.printf("  Redes vistas: %d. '%s' SI aparece (RSSI %d dBm): revisa la clave o acercate al modem\n", n, WIFI_SSID, rssi);
  else       Serial.printf("  Redes vistas: %d. '%s' NO aparece (estas cerca? es de 2.4 GHz?)\n", n, WIFI_SSID);
  WiFi.scanDelete();
  return false;
}

// ================= ADXL345 =================
bool adxlEscribir(uint8_t reg, uint8_t val) {
  Wire.beginTransmission(ADXL_ADDR); Wire.write(reg); Wire.write(val);
  return Wire.endTransmission() == 0;
}

bool adxlInit() {
  Wire.beginTransmission(ADXL_ADDR); Wire.write(0x00);          // DEVID, debe ser 0xE5
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom((int)ADXL_ADDR, 1) != 1 || Wire.read() != 0xE5) return false;
  adxlEscribir(0x2C, 0x0A);       // 100 Hz
  adxlEscribir(0x31, 0x0B);       // FULL_RES, +-16 g (3.9 mg por cuenta; +-2 g no alcanza para ver golpes)
  // Doble toque por hardware: el ADXL345 lo detecta solo y lo marca en INT_SOURCE (0x30)
  adxlEscribir(0x1D, TOQUE_UMBRAL);
  adxlEscribir(0x21, TOQUE_DUR);
  adxlEscribir(0x22, TOQUE_LATENCIA);
  adxlEscribir(0x23, TOQUE_VENTANA);
  adxlEscribir(0x2A, TOQUE_EJES);
  adxlEscribir(0x2E, 0x20);       // habilita DOUBLE_TAP (el pin INT no se usa, se lee el registro)
  return adxlEscribir(0x2D, 0x08);  // modo medicion
}

int adxlLeerReg(uint8_t reg) {
  Wire.beginTransmission(ADXL_ADDR); Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return -1;
  if (Wire.requestFrom((int)ADXL_ADDR, 1) != 1) return -1;
  return Wire.read();
}

bool adxlLeerG(float &ax, float &ay, float &az) {
  Wire.beginTransmission(ADXL_ADDR); Wire.write(0x32);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom((int)ADXL_ADDR, 6) != 6) return false;
  uint8_t b[6];
  for (int i = 0; i < 6; i++) b[i] = Wire.read();      // bytes en orden: X0 X1 Y0 Y1 Z0 Z1
  int16_t x = (int16_t)(b[0] | (b[1] << 8));
  int16_t y = (int16_t)(b[2] | (b[3] << 8));
  int16_t z = (int16_t)(b[4] | (b[5] << 8));
  ax = x * 0.0039f; ay = y * 0.0039f; az = z * 0.0039f;
  return true;
}

void detectarDobleToque();   // (definidas mas abajo)
void detectarGiro(float x, float y, float z, float mag);
void sumarPasos(int n) { pasosTotal += n; pasosIntervalo += n; tUltimoPaso = millis(); }

// Podometro: cuenta picos de aceleracion con separacion de paso normal.
// Solo empieza a contar despues de PASOS_RACHA pasos seguidos (como los relojes comerciales).
void detectarPaso(float dyn) {
  static bool armado = true;
  static uint32_t tPaso = 0;
  static uint8_t racha = 0;
  if (armado && dyn > PASO_UMBRAL) {
    armado = false;
    uint32_t ahora = millis();
    uint32_t dt = ahora - tPaso;
    if (dt < PASO_MIN_MS) return;                      // rebote del mismo paso
    if (dt > PASO_MAX_MS) racha = 0;                   // se habia detenido
    tPaso = ahora;
    if (racha < PASOS_RACHA) {
      if (++racha == PASOS_RACHA) sumarPasos(PASOS_RACHA);
    } else {
      sumarPasos(1);
    }
  } else if (!armado && dyn < PASO_HISTER) {
    armado = true;
  }
}

// Caidas: caida libre (|a| ~ 0) -> golpe fuerte -> se queda quieto ~2 s.
void detectarCaida(float mag) {
  uint32_t ahora = millis();
  if (mag < CAIDA_LIBRE_G) { if (++nLibre >= CAIDA_LIBRE_N) tLibre = ahora; }
  else nLibre = 0;

  if (!enImpacto) {
    if ((int32_t)(ahora - tSinCaidaHasta) < 0) return;  // justo despues de un doble toque
    bool trasCaida = tLibre && (ahora - tLibre) < VENTANA_IMPACTO_MS;
    if ((trasCaida && mag > IMPACTO_G) || mag > IMPACTO_FUERTE_G) {
      enImpacto = true; tImpacto = ahora; impactoMax = mag;
      quietoAcum = 0; quietoN = 0; tLibre = 0;
    }
    return;
  }
  uint32_t dt = ahora - tImpacto;
  if (dt < QUIETO_DESDE_MS) {
    if (mag > impactoMax) impactoMax = mag;
  } else if (dt < QUIETO_HASTA_MS) {
    quietoAcum += fabsf(mag - 1.0f); quietoN++;
  } else {
    float q = quietoN >= 20 ? quietoAcum / quietoN : 9;
    Serial.printf(">> Golpe de %.1f g, despues %.2f g de movimiento -> %s\n",
                  impactoMax, q, q < QUIETO_G ? "CAIDA" : "no fue caida");
    if (q < QUIETO_G) caidaDetectada = true;
    enImpacto = false;
  }
}

void pollAdxl() {
  if (!adxlListo || millis() - tAdxl < ADXL_MS) return;
  tAdxl = millis();
  float ax, ay, az;
  if (!adxlLeerG(ax, ay, az)) return;
  float mag = sqrtf(ax * ax + ay * ay + az * az);
  static float base = -1;                               // "quieto" segun este sensor
  static float suave = 1.0f;
  if (base < 0) base = suave = mag;
  base += (mag - base) * 0.01f;                         // se ajusta en ~2 s
  suave += (mag - suave) * 0.35f;                       // quita el ruido fino
  movAcum += fabsf(mag - base);
  movN++;
  detectarPaso(suave - base);
  detectarCaida(mag);

  // Orientacion: gravedad promedio de ~0.4 s (los toques casi no la mueven)
  gravX += (ax - gravX) * 0.05f; gravY += (ay - gravY) * 0.05f; gravZ += (az - gravZ) * 0.05f;
#if USA_GIRO_MUSICA
  // Para el giro se usa un promedio mas rapido (~80 ms): sigue el movimiento sin el ruido fino
  static float rx = 0, ry = 0, rz = 1;
  rx += (ax - rx) * 0.25f; ry += (ay - ry) * 0.25f; rz += (az - rz) * 0.25f;
  detectarGiro(rx, ry, rz, mag);
#endif
  int fuente = adxlLeerReg(0x30);                       // leerlo borra la marca
  if (fuente > 0 && (fuente & 0x20)) detectarDobleToque();
}

// Giro: arriba y quieta -> boca abajo (rapido) -> arriba otra vez, todo en menos de GIRO_MAX_MS.
// Sin giroscopio: se sigue hacia donde apunta la gravedad. Un vistazo normal al reloj no cuenta
// (no llega a boca abajo) y dejar la mano boca abajo tampoco (no regresa a tiempo).
void detectarGiro(float x, float y, float z, float mag) {
  static uint8_t  fase = 0;        // 0 esperando | 1 lista arriba | 2 bajando | 3 boca abajo
  static uint32_t tArriba = 0, tInicio = 0, tGesto = 0;
  static float    lado = 0;        // por que lado paso la gravedad al girar (direccion del giro)
  uint32_t ahora = millis();
  z *= Z_ARRIBA;
  bool calmada = mag > 0.6f && mag < 1.5f;        // sin golpes ni sacudidas fuertes

  switch (fase) {
    case 0:                                       // espera: arriba y quieta un momento
      if (z > GIRO_ARRIBA && calmada) {
        if (!tArriba) tArriba = ahora;
        if (ahora - tArriba >= GIRO_QUIETO_MS) fase = 1;
      } else tArriba = 0;
      break;
    case 1:                                       // lista: empieza a girar
      if (z < GIRO_ARRIBA - 0.15f) { fase = 2; tInicio = ahora; lado = 0; }
      break;
    case 2:                                       // bajando
      if (fabsf(z) < 0.35f && lado == 0) lado = fabsf(x) > fabsf(y) ? x : y;
      if (z < GIRO_ABAJO) fase = 3;
      else if (z > GIRO_ARRIBA) fase = 1;         // se arrepintio: sigue lista
      else if (ahora - tInicio > GIRO_BAJAR_MS) { fase = 0; tArriba = 0; }   // muy lento
      break;
    case 3:                                       // boca abajo: debe regresar rapido
      if (z > GIRO_ARRIBA) {
        fase = 1;                                 // queda lista para otro giro
        if (ahora - tUltimoPaso < 1500) { Serial.println(">> Giro ignorado (caminando)"); break; }
        if (ahora - tGesto < 1500) break;         // evita dobles
        tGesto = ahora;
        bool otroLado = (lado * GIRO_INVERTIR) < 0;
        Serial.printf(">> Giro de muneca en %lu ms (lado %s)\n",
                      (unsigned long)(ahora - tInicio), otroLado ? "B" : "A");
        toquePendiente = (GIRO_ANTERIOR && otroLado) ? 2 : 1;
      } else if (ahora - tInicio > GIRO_MAX_MS) { fase = 0; tArriba = 0; }   // se quedo abajo
      break;
  }
}

void detectarDobleToque() {
  uint32_t ahora = millis();
  static uint32_t tAnterior = 0;
  enImpacto = false;                                    // el golpe del toque no es una caida
  tSinCaidaHasta = ahora + 1500;
  if (ahora - tUltimoPaso < 1500) { Serial.println(">> Doble toque ignorado (caminando)"); return; }
  if (ahora - tAnterior < 800) return;                  // evita repetir
  tAnterior = ahora;
#if MODO_PRESENTACION
  toquePendiente = -1;                                  // presentando: cuenta en cualquier posicion
  return;
#endif
  float z = gravZ * Z_ARRIBA;
  if (z > MUNECA_G || z < -MUNECA_G) toquePendiente = -1;   // vista de reloj o boca abajo = pausa
  else Serial.printf(">> Doble toque con la muneca de lado (z=%.2f g): no hace nada\n", z);
}

// ================= MAX30102 =================
void calcularMax() {
  maxim_heart_rate_and_oxygen_saturation(irBuf, MAX_BUF, redBuf,
                                         &spo2, &spo2Ok, &hr, &hrOk);
}

void pollMax() {
  if (!maxListo) return;
  max30.check();
  while (max30.available()) {
    uint32_t red = max30.getRed();
    uint32_t ir  = max30.getIR();
    max30.nextSample();
    ultimoIR = ir;

    if (ir > DEDO_MIN && checkForBeat(ir)) {
      uint32_t ahora = millis();
      uint32_t delta = ahora - ultimoLatido;
      if (delta >= 400) {                       // ignora segundo pico del latido
        ultimoLatido = ahora;
        float bpm = 60000.0 / delta;
        if (bpm > 40 && bpm < 150) {
          rates[rateSpot++] = (byte)bpm;
          rateSpot %= RATE_SIZE;
          if (ratesLlenos < RATE_SIZE) ratesLlenos++;
          byte tmp[RATE_SIZE];
          for (byte i = 0; i < ratesLlenos; i++) tmp[i] = rates[i];
          for (byte i = 1; i < ratesLlenos; i++) {
            byte v = tmp[i]; int j = i - 1;
            while (j >= 0 && tmp[j] > v) { tmp[j + 1] = tmp[j]; j--; }
            tmp[j + 1] = v;
          }
          bpmPromedio = tmp[ratesLlenos / 2];
        }
      }
    }

    decim++;
    if (decim < 4) continue;
    decim = 0;
    redBuf[maxIdx] = red;
    irBuf[maxIdx]  = ir;
    maxIdx++;
    if (maxIdx >= MAX_BUF) {
      calcularMax();
      for (int i = 25; i < MAX_BUF; i++) {
        redBuf[i - 25] = redBuf[i];
        irBuf[i - 25]  = irBuf[i];
      }
      maxIdx = MAX_BUF - 25;
    }
  }
}

void reiniciarMax() {
  maxIdx = 0;
  decim = 0;
  ratesLlenos = 0;
  bpmPromedio = 0;
  if (maxListo) max30.clearFIFO();
}

// ================= Bluetooth: control multimedia (HID) =================
#if USA_BLE_MUSICA
// Descriptor HID "Consumer Control": un solo campo de 16 bits con el codigo de la tecla multimedia.
// Normalmente solo teclas multimedia (no teclado), asi iOS no esconde el teclado en pantalla.
// En MODO_PRESENTACION se agrega un teclado (Report ID 2) para mandar las flechas.
const uint8_t hidMultimedia[] = {
  0x05, 0x0C,        // Usage Page (Consumer)
  0x09, 0x01,        // Usage (Consumer Control)
  0xA1, 0x01,        // Collection (Application)
  0x85, 0x01,        //   Report ID (1)
  0x15, 0x00,        //   Logical Minimum (0)
  0x26, 0xFF, 0x03,  //   Logical Maximum (0x3FF)
  0x19, 0x00,        //   Usage Minimum (0)
  0x2A, 0xFF, 0x03,  //   Usage Maximum (0x3FF)
  0x75, 0x10,        //   Report Size (16)
  0x95, 0x01,        //   Report Count (1)
  0x81, 0x00,        //   Input (Data, Array, Absolute)
  0xC0,              // End Collection
#if MODO_PRESENTACION
  0x05, 0x01,        // Usage Page (Generic Desktop)
  0x09, 0x06,        // Usage (Keyboard)
  0xA1, 0x01,        // Collection (Application)
  0x85, 0x02,        //   Report ID (2)
  0x05, 0x07,        //   Usage Page (Teclas)
  0x19, 0xE0,        //   Usage Minimum (Ctrl izq.)
  0x29, 0xE7,        //   Usage Maximum (GUI der.)
  0x15, 0x00,        //   Logical Minimum (0)
  0x25, 0x01,        //   Logical Maximum (1)
  0x75, 0x01,        //   Report Size (1)
  0x95, 0x08,        //   Report Count (8): modificadores
  0x81, 0x02,        //   Input (Data, Variable, Absolute)
  0x95, 0x01,        //   Report Count (1)
  0x75, 0x08,        //   Report Size (8)
  0x81, 0x01,        //   Input (Constant): byte reservado
  0x95, 0x06,        //   Report Count (6): hasta 6 teclas a la vez
  0x75, 0x08,        //   Report Size (8)
  0x15, 0x00,        //   Logical Minimum (0)
  0x25, 0x65,        //   Logical Maximum (101)
  0x05, 0x07,        //   Usage Page (Teclas)
  0x19, 0x00,        //   Usage Minimum (0)
  0x29, 0x65,        //   Usage Maximum (101)
  0x81, 0x00,        //   Input (Data, Array, Absolute)
  0xC0,              // End Collection
#endif
};
const uint8_t TECLA_DERECHA   = 0x4F;      // flecha derecha (teclado): siguiente diapositiva
const uint8_t TECLA_IZQUIERDA = 0x50;      // flecha izquierda: diapositiva anterior
const uint16_t TECLA_SIGUIENTE = 0x00B5;   // Scan Next Track
const uint16_t TECLA_PLAY      = 0x00CD;   // Play/Pause
const uint16_t TECLA_ANTERIOR  = 0x00B6;   // Scan Previous Track
const uint16_t TECLA_SIRI      = 0x00CF;   // Voice Command: en iPhone abre Siri

BLEHIDDevice* hid = nullptr;
BLECharacteristic* reporteMultimedia = nullptr;
BLECharacteristic* reporteTeclado = nullptr;      // solo en MODO_PRESENTACION
volatile bool bleConectado = false;

class AlConectar : public BLEServerCallbacks {
  void onConnect(BLEServer*) override { bleConectado = true; Serial.println(">> Bluetooth: iPhone conectado"); }
  void onDisconnect(BLEServer*) override {
    bleConectado = false;
    Serial.println(">> Bluetooth: desconectado (vuelve a anunciarse)");
    BLEDevice::startAdvertising();
  }
};

void iniciarBLE() {
  BLEDevice::init("Pulsera IA");
  BLESecurity* seg = new BLESecurity();
  seg->setCapability(ESP_IO_CAP_NONE);              // "Just Works": se empareja sin PIN
  seg->setAuthenticationMode(true, false, true);    // con vinculacion: se reconecta sola
  BLEServer* srv = BLEDevice::createServer();
  srv->setCallbacks(new AlConectar());
  hid = new BLEHIDDevice(srv);
  hid->manufacturer()->setValue("Equipo 5 TC1004B");
  hid->pnp(0x02, 0xE502, 0xA111, 0x0100);
  hid->hidInfo(0x00, 0x01);
  hid->reportMap((uint8_t*)hidMultimedia, sizeof(hidMultimedia));
  reporteMultimedia = hid->inputReport(1);
#if MODO_PRESENTACION
  reporteTeclado = hid->inputReport(2);
#endif
  hid->setBatteryLevel(100);
  hid->startServices();
  BLEAdvertising* adv = BLEDevice::getAdvertising();
  adv->setAppearance(0x0180);                       // "control remoto"
  adv->addServiceUUID(hid->hidService()->getUUID());
  adv->setScanResponse(true);
  BLEDevice::startAdvertising();
  Serial.println("Bluetooth listo: empareja 'Pulsera IA' en Ajustes > Bluetooth del iPhone");
}

void tecla(uint16_t codigo, uint32_t ms = 30) {
  uint8_t r[2] = {(uint8_t)(codigo & 0xFF), (uint8_t)(codigo >> 8)};
  reporteMultimedia->setValue(r, 2); reporteMultimedia->notify();
  delay(ms);
  uint8_t suelta[2] = {0, 0};                       // "soltar" la tecla
  reporteMultimedia->setValue(suelta, 2); reporteMultimedia->notify();
}

// Tecla normal de teclado (flechas), para el modo presentacion.
void teclaTeclado(uint8_t codigo) {
  if (!reporteTeclado) return;
  uint8_t r[8] = {0, 0, codigo, 0, 0, 0, 0, 0};
  reporteTeclado->setValue(r, 8); reporteTeclado->notify();
  delay(30);
  uint8_t suelta[8] = {0};
  reporteTeclado->setValue(suelta, 8); reporteTeclado->notify();
}

void bateriaBLE(int pct) {
  static int ultima = -1;
  if (hid && pct >= 0 && pct != ultima) { hid->setBatteryLevel((uint8_t)pct); ultima = pct; }
}
#else
bool bleConectado = false;
void iniciarBLE() {}
void tecla(uint16_t, uint32_t = 30) {}
void teclaTeclado(uint8_t) {}
const uint8_t TECLA_DERECHA = 0, TECLA_IZQUIERDA = 0;
void bateriaBLE(int) {}
const uint16_t TECLA_SIGUIENTE = 0, TECLA_PLAY = 0, TECLA_ANTERIOR = 0, TECLA_SIRI = 0;
#endif

void manejarToque() {
  int dir = toquePendiente;
  toquePendiente = 0;
  if (!bleConectado) {
    Serial.println(">> Gesto detectado, pero el iPhone no esta conectado por Bluetooth");
    for (int i = 0; i < 3; i++) { vibrar(35); delay(70); }
    return;
  }
#if MODO_PRESENTACION
  if (dir == -1) { teclaTeclado(TECLA_DERECHA); Serial.println(">> Presentacion: siguiente diapositiva"); }
  else if (PRES_GIRO_ATRAS) { teclaTeclado(TECLA_IZQUIERDA); Serial.println(">> Presentacion: diapositiva anterior"); }
  else return;                                   // giro desactivado en presentacion
  vibrar(40);
  return;
#endif
  if (dir == 1)      { tecla(TECLA_SIGUIENTE); Serial.println(">> Musica: siguiente cancion"); }
  else if (dir == 2) { tecla(TECLA_ANTERIOR);  Serial.println(">> Musica: cancion anterior"); }
  else               { tecla(TECLA_PLAY);      Serial.println(">> Musica: pausa / reanuda"); }
  vibrar(40);
}

// 2 clics en el boton: abre Siri en el iPhone (luego le hablas al iPhone o a tus AirPods).
void abrirSiri() {
  if (!bleConectado) {
    Serial.println(">> 2 clics: Siri, pero el iPhone no esta conectado por Bluetooth");
    for (int i = 0; i < 3; i++) { vibrar(35); delay(70); }
    return;
  }
  tecla(TECLA_SIRI, SIRI_PULSO_MS);
  Serial.println(">> 2 clics: abriendo Siri");
  vibrar(40);
}

// ================= Apagar (deep sleep) =================
// "Migaja": en que paso del apagado va. Sobrevive a un reinicio por error (no a quitar la
// bateria), asi al arrancar se puede imprimir donde se trabo si el apagado vuelve a fallar.
RTC_NOINIT_ATTR uint32_t pasoApagado;
const uint32_t APAGADO_MAGIA = 0xA9A90000;       // marca para saber que el valor es nuestro

// El apagado va en 2 partes porque con el Bluetooth y el WiFi prendidos la C6 tronaba
// ("Load access fault") al intentar dormirse y se reiniciaba en vez de apagarse:
//   1) dormir(): vibra, avisa "offline" por MQTT, pone los sensores en reposo y se REINICIA.
//   2) Al arrancar, setup() ve la migaja y se duerme de inmediato, antes de prender el
//      Bluetooth, el WiFi o el microfono (nada que apagar = nada que pueda tronar).
// Si algo truena a medio paso 1, el reinicio cae en el paso 2 de todos modos y se apaga.
void dormir(const char* motivo) {
  pasoApagado = APAGADO_MAGIA | 1;
  Serial.printf(">> Apagando (%s). Un clic en el boton la despierta.\n", motivo);
  vibrar(600);                                   // 1 vibracion larga
  led(0, 0, 0);
  digitalWrite(PIN_MOTOR, LOW);
  pasoApagado = APAGADO_MAGIA | 2;
#if USA_MQTT
  if (mqtt.connected()) {                        // al apagarse a proposito no salta el Last Will
    mqtt.publish(MQTT_TOPIC_STATUS, "offline", true, 1);
    mqtt.disconnect();
  }
#endif
  pasoApagado = APAGADO_MAGIA | 3;
  if (maxListo) max30.shutDown();                // MAX en reposo (~1 uA)
  if (adxlListo) adxlEscribir(0x2D, 0x00);       // ADXL en reposo
  pasoApagado = APAGADO_MAGIA | 4;
  while (digitalRead(PIN_BOTON) == LOW) delay(10);   // espera a que sueltes el boton
  delay(300);
  Serial.flush();
  pasoApagado = APAGADO_MAGIA | 5;
  esp_restart();                                 // reinicio limpio -> setup() -> dormirYa()
}

// Sensores en reposo sin saber cual pin es SDA (solo si el apagado se cayo antes de hacerlo).
void sensoresEnReposo() {
  for (int i = 0; i < 2; i++) {
    if (i == 0) Wire.begin(D4, D5); else { Wire.end(); Wire.begin(D5, D4); }
    Wire.beginTransmission(0x57); Wire.write(0x09); Wire.write(0x80); Wire.endTransmission();  // MAX30102: SHDN
    Wire.beginTransmission(0x53); Wire.write(0x2D); Wire.write(0x00); Wire.endTransmission();  // ADXL345: standby
  }
  Wire.end();
}

// Paso 2 del apagado: se llama al principio de setup(), con todo el radio apagado.
void dormirYa(uint32_t paso) {
  pinMode(PIN_MOTOR, OUTPUT);
  digitalWrite(PIN_MOTOR, LOW);
  pinMode(PIN_BOTON, INPUT_PULLUP);
  if (paso < 4) sensoresEnReposo();
  while (digitalRead(PIN_BOTON) == LOW) delay(10);   // que no despierte con el mismo clic
  delay(100);
  rtc_gpio_pullup_en((gpio_num_t)PIN_BOTON);
  rtc_gpio_pulldown_dis((gpio_num_t)PIN_BOTON);
  esp_sleep_enable_ext1_wakeup(1ULL << PIN_BOTON, ESP_EXT1_WAKEUP_ANY_LOW);
  pasoApagado = APAGADO_MAGIA | 6;               // si truena aqui, el siguiente arranque lo dice
  esp_deep_sleep_start();
}

// Al arrancar: por que se reinicio y, si venia de un apagado, lo termina (dormirYa).
void revisarArranque() {
  esp_reset_reason_t r = esp_reset_reason();
  const char* motivo = r == ESP_RST_POWERON ? "encendido" : r == ESP_RST_DEEPSLEEP ? "desperto del deep sleep"
                     : r == ESP_RST_PANIC ? "ERROR del programa (panic)" : r == ESP_RST_BROWNOUT ? "BAJO VOLTAJE"
                     : r == ESP_RST_SW ? "reinicio por software" : (r == ESP_RST_INT_WDT || r == ESP_RST_TASK_WDT || r == ESP_RST_WDT)
                     ? "watchdog (se trabo)" : "otro";
  Serial.printf("Ultimo reinicio: %s (%d)\n", motivo, (int)r);
  uint32_t n = pasoApagado & 0xFFFF;
  bool apagando = (pasoApagado & 0xFFFF0000) == APAGADO_MAGIA && r != ESP_RST_POWERON && r != ESP_RST_DEEPSLEEP;
  pasoApagado = 0;
  if (!apagando) return;
  const char* pasos[] = {"", "vibrar", "MQTT offline", "sensores en reposo", "esperar el boton", "reinicio", "deep sleep"};
  if (n == 5) Serial.println(">> Terminando el apagado...");
  else Serial.printf("!! El apagado anterior fallo en el paso %lu (%s)\n", (unsigned long)n, n <= 6 ? pasos[n] : "?");
  if (n == 6) return;                            // ni dormida en limpio se pudo: arranca normal (evita un ciclo)
  Serial.flush();
  dormirYa(n);
}

// ================= Envio al servidor =================
// Si SERVER_URL empieza con https (Railway) usa conexion cifrada; si no, normal (Mac en la red local).
// setInsecure(): cifra pero no valida el certificado (suficiente para este proyecto).
WiFiClientSecure cliSeguro;
WiFiClient cliNormal;
bool iniciarHttp(HTTPClient &http, const String &url) {
  if (url.startsWith("https")) { cliSeguro.setInsecure(); return http.begin(cliSeguro, url); }
  return http.begin(cliNormal, url);
}
// Stream de solo lectura sobre un buffer: HTTPClient manda el audio en trozos
// en vez de un solo bloque gigante (evita el crash de lwip pbuf_free).
class BufStream : public Stream {
  const uint8_t* p; size_t n; size_t i = 0;
 public:
  BufStream(const uint8_t* data, size_t len) : p(data), n(len) {}
  int available() override { return (int)(n - i); }
  int read() override { return i < n ? p[i++] : -1; }
  int peek() override { return i < n ? p[i] : -1; }
  size_t readBytes(char* buf, size_t len) override {
    size_t k = min(len, n - i); memcpy(buf, p + i, k); i += k; return k;
  }
  size_t write(uint8_t) override { return 0; }
  void flush() override {}
};

void guardarMuestra(int hrV, int spo2V, float tV, float movV, int batV, int pasosV) {
  if (loteN >= LOTE_MAX) {                      // lote lleno: descarta la mas vieja
    memmove(lote, lote + 1, sizeof(Muestra) * (LOTE_MAX - 1));
    loteN = LOTE_MAX - 1;
  }
  Muestra m;
  m.ms   = millis();
  m.hr   = (int16_t)hrV;
  m.spo2 = (int8_t)spo2V;
  m.t100 = isnan(tV) ? (int16_t)-32768 : (int16_t)(tV * 100);
  m.mov  = (int16_t)movV;
  m.bat  = (int8_t)batV;
  m.pasos = (int16_t)pasosV;
  lote[loteN++] = m;
}

bool enviarLote() {
  if (loteN == 0) return true;
  if (!conectarWiFi()) return false;

  static char json[2048];
  int n = snprintf(json, sizeof(json), "{\"device\":\"%s\",\"samples\":[", DEVICE_ID);
  uint32_t ahora = millis();
  for (int i = 0; i < loteN && n < (int)sizeof(json) - 160; i++) {
    Muestra &m = lote[i];
    n += snprintf(json + n, sizeof(json) - n, "%s{\"ago\":%lu", i ? "," : "",
                  (unsigned long)((ahora - m.ms) / 1000));
    if (m.hr > 0)   n += snprintf(json + n, sizeof(json) - n, ",\"hr\":%d", m.hr);
    if (m.spo2 > 0) n += snprintf(json + n, sizeof(json) - n, ",\"spo2\":%d", m.spo2);
    if (m.t100 != -32768)
      n += snprintf(json + n, sizeof(json) - n, ",\"temp\":%.2f", m.t100 / 100.0);
    if (m.bat >= 0) n += snprintf(json + n, sizeof(json) - n, ",\"bat\":%d", m.bat);
    if (m.pasos > 0) n += snprintf(json + n, sizeof(json) - n, ",\"steps\":%d", m.pasos);
    n += snprintf(json + n, sizeof(json) - n, ",\"mov\":%d}", m.mov);
  }
  n += snprintf(json + n, sizeof(json) - n, "]}");

  HTTPClient http;
  iniciarHttp(http, String(SERVER_URL) + "/vitals");
  http.addHeader("Content-Type", "application/json");
  http.addHeader("X-Token", API_TOKEN);
  http.setTimeout(8000);
  int code = http.POST((uint8_t*)json, n);
  http.end();

  if (code == 200) {
    Serial.printf(">> Lote enviado: %d muestras\n", loteN);
    loteN = 0;
    return true;
  }
  Serial.printf(">> Lote NO enviado (HTTP %d), se reintenta\n", code);
  return false;
}

void enviarAudio(size_t nMuestras) {
  if (nMuestras < (size_t)AUDIO_HZ / 2) {
    Serial.println(">> Audio muy corto (menos de 0.5 s), no se envia");
    return;
  }
  led(0, 0, 255);
  if (!conectarWiFi()) {
    Serial.println(">> Sin WiFi: el audio no se envio");
    led(255, 120, 0); delay(500); led(0, 0, 0);
    return;
  }
  Serial.println(">> Enviando audio al servidor...");
  HTTPClient http;
  iniciarHttp(http, String(SERVER_URL) + "/audio");
  http.addHeader("Content-Type", "application/octet-stream");
  http.addHeader("X-Token", API_TOKEN);
  http.addHeader("X-Rate", String(AUDIO_HZ));
  http.setTimeout(45000);                       // voz->texto + IA pueden tardar
  BufStream cuerpo((const uint8_t*)audioBuf, nMuestras * 2);
  int code = http.sendRequest("POST", &cuerpo, nMuestras * 2);
  if (code == 200) {
    String resp = http.getString();
    Serial.println("<< Servidor: " + resp);
    led(0, 255, 0);
    vibrar(60); delay(80); vibrar(60);
  } else {
    Serial.printf("<< Error HTTP %d (revisa IP, token y que el servidor este prendido)\n", code);
    led(255, 0, 0);
  }
  http.end();
  delay(400);
  led(0, 0, 0);
}

// Alerta inmediata (caida) -> el servidor la guarda y manda notificacion urgente
bool enviarAlerta(const char* tipo, float valor) {
  if (!conectarWiFi()) return false;
  char json[128];
  int n = snprintf(json, sizeof(json), "{\"device\":\"%s\",\"type\":\"%s\",\"value\":%.1f}",
                   DEVICE_ID, tipo, valor);
  HTTPClient http;
  iniciarHttp(http, String(SERVER_URL) + "/alert");
  http.addHeader("Content-Type", "application/json");
  http.addHeader("X-Token", API_TOKEN);
  http.setTimeout(8000);
  int code = http.POST((uint8_t*)json, n);
  http.end();
  Serial.printf(">> Alerta '%s' %s (HTTP %d)\n", tipo, code == 200 ? "enviada" : "NO enviada", code);
  return code == 200;
}

// Caida detectada: 15 s para cancelar con el boton; si no, se avisa al telefono.
void manejarCaida() {
  caidaDetectada = false;
  float golpe = impactoMax;
  Serial.printf(">> CAIDA DETECTADA. Presiona el boton en %lu s si estas bien.\n",
                (unsigned long)(CANCELAR_MS / 1000));
  while (digitalRead(PIN_BOTON) == LOW) delay(10);      // si ya estaba presionado, espera
  bool cancelada = false;
  uint32_t t0 = millis(), tVib = 0;
  while (millis() - t0 < CANCELAR_MS && !cancelada) {
    if (millis() - tVib >= 2000) { tVib = millis(); led(255, 0, 0); vibrar(400); led(0, 0, 0); }
    if (digitalRead(PIN_BOTON) == LOW) { delay(40); cancelada = digitalRead(PIN_BOTON) == LOW; }
    delay(10);
  }
  if (cancelada) {
    Serial.println(">> Cancelada: el usuario esta bien");
    while (digitalRead(PIN_BOTON) == LOW) delay(10);    // que no cuente como clic o grabacion
    vibrarLista();
    enviarAlerta("caida_cancelada", golpe);             // solo queda en el historial, sin aviso
  } else if (!enviarAlerta("caida", golpe)) {
    strncpy(alertaPend, "caida", sizeof(alertaPend));   // se reintenta en loop()
    alertaValor = golpe;
  }
  reiniciarMax();
}

// Paso 5: manda la temperatura al servicio PHP por GET (se guarda en MySQL)
void enviarTemperaturaPHP(float valor) {
  if (isnan(valor)) {
    Serial.println(">> PHP: temperatura invalida (revisa el NTC), no se envia");
    return;
  }
  if (!conectarWiFi()) return;
  String url = String(PHP_URL) + "?valor=" + String(valor, 2) + "&sensor=" + String(ID_SENSOR_TEMP);
  WiFiClient cli;                 // SIEMPRE antes que HTTPClient
  HTTPClient http;
  http.begin(cli, url);
  http.setTimeout(3000);          // corto, para no frenar la lectura del pulso
  int code = http.GET();
  if (code > 0) {
    String resp = http.getString();
    resp.replace("<h1>", ""); resp.replace("</h1>", " | ");
    Serial.printf(">> PHP %d: %s\n", code, resp.c_str());
  } else {
    Serial.printf(">> PHP error %d (Apache prendido? IP correcta?)\n", code);
  }
  http.end();
}

// ================= Audio / boton =================
void grabarMientrasBoton() {
  if (!audioBuf) { Serial.println("Sin memoria para audio"); return; }
  Serial.println(">> Grabando... (suelta el boton para terminar)");
  led(255, 0, 0);
  vibrar(80);

  size_t n = 0;
  int32_t tmp[256];
  int16_t pico = 0;
  double suma2 = 0;

  while (digitalRead(PIN_BOTON) == LOW && n < audioMax) {
    size_t bytes = i2s.readBytes((char*)tmp, sizeof(tmp));
    size_t k = bytes / 4;
    for (size_t i = 0; i < k && n < audioMax; i++) {
      int32_t v = tmp[i] >> 16;          // >>14 saturaba (pico 32767) con el microfono nuevo
      if (v > 32767) v = 32767;
      if (v < -32768) v = -32768;
      audioBuf[n++] = (int16_t)v;
      int16_t a = abs((int)v);
      if (a > pico) pico = a;
      suma2 += (double)v * v;
    }
  }

  float seg = n / (float)AUDIO_HZ;
  float rms = n ? sqrt(suma2 / n) : 0;
  Serial.printf(">> Fin: %.2f s, pico %d, RMS %.0f\n", seg, pico, rms);
  if (n >= audioMax) Serial.println("   (llego al maximo de grabacion)");
  if (rms < 30) Serial.println("   (nivel muy bajo: revisa el microfono)");
  led(0, 0, 0);

  enviarAudio(n);
  reiniciarMax();
}

// ================= MQTT =================
// Hora Unix real (UTC) desde NTP; 0 si todavia no se sincroniza.
uint32_t horaUnix() {
  time_t t = time(nullptr);
  return t > 1700000000 ? (uint32_t)t : 0;
}

bool conectarMqtt() {
  if (mqtt.connected()) return true;
  static uint32_t tIntento = 0;
  if (tIntento && millis() - tIntento < MQTT_REINTENTO_MS) return false;
  tIntento = millis();
  if (WiFi.status() != WL_CONNECTED) return false;
  Serial.printf("MQTT: conectando a %s:%d como %s... ", MQTT_BROKER, MQTT_PUERTO, mqttId);
  if (!mqtt.connect(mqttId)) {
    Serial.printf("fallo (error %d, codigo %d)\n", (int)mqtt.lastError(), (int)mqtt.returnCode());
    return false;
  }
  mqtt.publish(MQTT_TOPIC_STATUS, "online", true, 1);   // retenido: reemplaza el "offline"
  Serial.println("OK (status = online)");
  return true;
}

void iniciarMqtt() {
  uint8_t mac[6];
  WiFi.macAddress(mac);
  snprintf(mqttId, sizeof(mqttId), "eq05-pulsera-%02x%02x%02x", mac[3], mac[4], mac[5]);
  mqtt.begin(MQTT_BROKER, MQTT_PUERTO, cliMqtt);
  mqtt.setKeepAlive(30);                                  // aguanta grabaciones/envios largos de audio
  mqtt.setCleanSession(true);
  mqtt.setTimeout(3000);
  mqtt.setWill(MQTT_TOPIC_STATUS, "offline", true, 1);    // Last Will: retenido, QoS 1
  configTime(0, 0, "pool.ntp.org", "time.google.com");    // NTP: ts en hora Unix (UTC)
  conectarMqtt();
}

// Agrega "null" o el numero al JSON
static int jsonNum(char* b, size_t n, const char* k, bool ok, const char* fmt, double v) {
  if (!ok) return snprintf(b, n, ",\"%s\":null", k);
  char num[16]; snprintf(num, sizeof(num), fmt, v);
  return snprintf(b, n, ",\"%s\":%s", k, num);
}

// Publica una muestra con el formato de la Etapa 3 (invalidos = null). Se llama cada 5 s.
void publicarMqtt(bool hrOkV, int hrV, bool spo2OkV, int spo2V, float tV, float movV,
                  int batV, int pasosV, bool contacto) {
  if (WiFi.status() != WL_CONNECTED) {
    static uint32_t tWifi = 0;
    if (tWifi && millis() - tWifi < WIFI_REINTENTO_MS) return;   // no bloquear cada 5 s
    tWifi = millis();
    if (!conectarWiFi(8000)) return;
  }
  if (!conectarMqtt()) return;

  bool tOk   = !isnan(tV) && contacto;      // sin contacto el NTC mide el aire, no la piel
  bool batOk = batV >= 0;
  char motivos[96] = "";
  int m = 0;
  auto motivo = [&](const char* r) { m += snprintf(motivos + m, sizeof(motivos) - m, "%s\"%s\"", m ? "," : "", r); };
  if (spo2OkV && spo2V < SPO2_MIN_OK) motivo("spo2_baja");
  if (hrOkV && hrV < HR_MIN_OK)       motivo("hr_baja");
  if (hrOkV && hrV > HR_MAX_OK)       motivo("hr_alta");
  if (tOk && tV < TEMP_MIN_OK)        motivo("temp_baja");
  if (tOk && tV > TEMP_MAX_OK)        motivo("temp_alta");
  if (batOk && batV < BAT_MIN_OK)     motivo("bateria_baja");

  char json[384];
  uint32_t ts = horaUnix();
  int n = snprintf(json, sizeof(json), "{\"device_id\":\"%s\"", DEVICE_ID);
  n += jsonNum(json + n, sizeof(json) - n, "ts", ts > 0, "%.0f", ts);
  n += jsonNum(json + n, sizeof(json) - n, "spo2", spo2OkV, "%.0f", spo2V);
  n += jsonNum(json + n, sizeof(json) - n, "hr", hrOkV, "%.0f", hrV);
  n += jsonNum(json + n, sizeof(json) - n, "temp_c", !isnan(tV), "%.2f", tV);
  n += jsonNum(json + n, sizeof(json) - n, "mov_mg", true, "%.0f", movV);
  n += jsonNum(json + n, sizeof(json) - n, "bat_pct", batOk, "%.0f", batV);
  n += snprintf(json + n, sizeof(json) - n, ",\"contacto\":%s,\"alarm\":%s,\"alarm_reasons\":[%s],\"steps\":%d}",
                contacto ? "true" : "false", m ? "true" : "false", motivos, pasosV);

  bool ok = mqtt.publish(MQTT_TOPIC_DATA, json, n, false, 1);   // QoS 1, no retenido
  Serial.printf("MQTT %s %s %s\n", MQTT_TOPIC_DATA, ok ? "->" : "FALLO", json);
}

// ================= resumen =================
void imprimirResumen() {
  float t = leerNTC();
  float mov = movN ? (movAcum / movN) * 1000.0f : 0;
  movAcum = 0; movN = 0;
  int pasos = pasosIntervalo;
  pasosIntervalo = 0;

  int batPct = -1;
  bool dedo = ultimoIR > DEDO_MIN;
  bool latidoReciente = (millis() - ultimoLatido) < 4000;
  bool hrValido   = dedo && latidoReciente && ratesLlenos >= RATES_MIN;
  bool spo2Valido = hrValido && spo2Ok && spo2 >= 85 && spo2 <= 100;   // solo con pulso valido y >= 85 %

  Serial.print("HR ");
  if (hrValido) Serial.printf("%3d bpm", bpmPromedio); else Serial.print(" -- bpm");
  Serial.print(" | SpO2 ");
  if (spo2Valido) Serial.printf("%3d %%", (int)spo2); else Serial.print(" -- %");
  Serial.print(" | Temp ");
  if (isnan(t)) Serial.printf("  --- C (NTC %.0f mV: revisa el cable)", ntcMV); else Serial.printf("%5.2f C", t);
  Serial.printf(" | Pasos %lu (+%d)", (unsigned long)pasosTotal, pasos);
  float zm = gravZ * Z_ARRIBA;
  Serial.printf(" | Muneca %s", zm > MUNECA_G ? "arriba" : (zm < -MUNECA_G ? "abajo" : "de lado"));
  Serial.printf(" | Mov %4.0f mg | IR %lu %s", mov,
                (unsigned long)ultimoIR, dedo ? "(dedo)" : "(sin dedo)");
#if USA_HTTP_VITALS
  Serial.printf(" | lote %d/%d", loteN + 1, LOTE_MAX);
#endif
#if USA_BATERIA
  float vb = leerBateriaV();
  Serial.printf(" | Bat %.2f V (%d%%)", vb, bateriaPct(vb));
  batPct = bateriaPct(vb);
  bateriaBLE(batPct);
  static int bajas = 0;
  if (vb > 2.5 && vb < BAT_APAGAR) { if (++bajas >= 3) { Serial.println(); dormir("bateria baja"); } } else bajas = 0;
#endif
  Serial.println();

#if USA_HTTP_VITALS
  guardarMuestra(hrValido ? bpmPromedio : -1, spo2Valido ? (int)spo2 : -1, t, mov, batPct, pasos);
#endif
#if USA_MQTT
  publicarMqtt(hrValido, bpmPromedio, spo2Valido, (int)spo2, t, mov, batPct, pasos, dedo);
#endif
}

// ================= setup / loop =================
void setup() {
  Serial.begin(115200);
  delay(300);
  revisarArranque();                            // si venia de apagarse, aqui se duerme y no sigue
  delay(1200);
  Serial.println("\n=== Pulsera IA (XIAO ESP32C6): WiFi + servidor ===");

  rtc_gpio_deinit((gpio_num_t)PIN_BOTON);       // por si viene de dormir: regresa el pin a modo normal
  pinMode(PIN_LED, OUTPUT);
  pinMode(PIN_BOTON, INPUT_PULLUP);
  pinMode(PIN_MOTOR, OUTPUT);
  digitalWrite(PIN_MOTOR, LOW);
  analogSetPinAttenuation(PIN_NTC, ADC_11db);
#if USA_BATERIA
  analogSetPinAttenuation(PIN_BAT, ADC_11db);
#endif
  led(0, 0, 40);

  bool despertando = esp_sleep_get_wakeup_cause() == ESP_SLEEP_WAKEUP_EXT1;
  if (despertando) Serial.println("(desperto con el boton)");

  // I2C: prueba SDA=D4/SCL=D5 y, si no aparece nada, al reves
  for (int intento = 0; intento < 2; intento++) {
    Wire.end();
    Wire.begin(PIN_SDA, PIN_SCL);
    Wire.setClock(100000);
    delay(20);
    Wire.beginTransmission(0x57);
    if (Wire.endTransmission() == 0) break;
    int tmp = PIN_SDA; PIN_SDA = PIN_SCL; PIN_SCL = tmp;
  }
  Wire.setClock(400000);
  Serial.printf("I2C en SDA=%s, SCL=%s\n", PIN_SDA == D4 ? "D4" : "D5", PIN_SCL == D5 ? "D5" : "D4");

  Serial.print("I2C: ");
  int hallados = 0;
  for (uint8_t a = 1; a < 127; a++) {
    Wire.beginTransmission(a);
    if (Wire.endTransmission() == 0) { Serial.printf("0x%02X ", a); hallados++; }
  }
  Serial.println(hallados ? "" : "(nada: revisa SDA/SCL)");
  adxlListo = adxlInit();
  Serial.println(adxlListo ? "ADXL345 OK" : "ADXL345 NO responde (revisa SDA/SCL, CS a 3V3, SDO a GND)");

  maxListo = max30.begin(Wire, I2C_SPEED_FAST);
  if (maxListo) {
    max30.setup(LED_AMP, 4, 2, 400, 411, 4096);
    Serial.println("MAX30102 OK");
  } else {
    Serial.println("MAX30102 NO responde");
  }

  bool i2sOk = false;
  const int candidatosSCK[2] = {D8, D6};
  for (int c = 0; c < 2 && !i2sOk; c++) {
    PIN_I2S_SCK = candidatosSCK[c];
    i2s.setPins(PIN_I2S_SCK, PIN_I2S_WS, -1, PIN_I2S_SD);
    if (!i2s.begin(I2S_MODE_STD, AUDIO_HZ, I2S_DATA_BIT_WIDTH_32BIT, I2S_SLOT_MODE_MONO, I2S_STD_SLOT_LEFT)) continue;
    int32_t prueba[128]; bool hayDatos = false;
    for (int k = 0; k < 12 && !hayDatos; k++) {               // ~100 ms de audio
      size_t b = i2s.readBytes((char*)prueba, sizeof(prueba));
      if (k < 3) continue;                                     // descarta lo primero
      for (size_t i = 0; i < b / 4; i++) if (prueba[i] != 0 && prueba[i] != -1) { hayDatos = true; break; }
    }
    if (hayDatos) i2sOk = true; else i2s.end();
  }
  if (i2sOk) Serial.printf("Microfono (I2S) OK, SCK en %s\n", PIN_I2S_SCK == D8 ? "D8" : "D6");
  else Serial.println("Microfono (I2S) sin datos en D8 ni D6: revisa VDD, SCK, WS y SD");

  // Bluetooth antes de reservar el audio: asi el buffer de audio se ajusta a lo que quede
  iniciarBLE();
  Serial.printf("Heap libre tras Bluetooth: %u bytes\n", (unsigned)ESP.getFreeHeap());

  // Sin PSRAM: reserva el buffer mas grande que quepa, dejando memoria para el WiFi
  audioMax = (size_t)AUDIO_HZ * AUDIO_MAX_S;
  while (audioMax >= (size_t)AUDIO_HZ * 2) {
    audioBuf = (int16_t*)malloc(audioMax * 2);
    if (audioBuf && ESP.getFreeHeap() >= HEAP_MIN) break;
    if (audioBuf) { free(audioBuf); audioBuf = nullptr; }
    audioMax -= AUDIO_HZ;                       // prueba con 1 s menos
  }
  if (audioBuf) {
    Serial.printf("Audio: memoria OK, %u s max (heap libre %u bytes)\n",
                  (unsigned)(audioMax / AUDIO_HZ), (unsigned)ESP.getFreeHeap());
  } else {
    audioMax = 0;
    Serial.println("Audio: SIN MEMORIA");
  }

  Serial.printf("Conectando a WiFi '%s'...\n", WIFI_SSID);
  conectarWiFi(20000);
#if USA_MQTT
  iniciarMqtt();
#endif

  vibrarLista();                                  // 2 vibraciones cortas = lista
  led(0, 0, 0);
  while (digitalRead(PIN_BOTON) == LOW) delay(10);  // el clic que la desperto no cuenta
  tEnvio = millis();
  Serial.println("Lista. Manten el boton para grabar; 2 clics = Siri; 3 clics rapidos para apagar.");
#if MODO_PRESENTACION
  Serial.println("MODO PRESENTACION: doble toque = siguiente diapositiva, giro = anterior.");
#endif
  Serial.println("Cuenta pasos y detecta caidas (15 s para cancelar con el boton).\n");
}

uint32_t tResumen = 0;
uint32_t tBoton = 0;
uint32_t tPhp = 0;

void loop() {
  pollMax();
  pollAdxl();
#if USA_MQTT
  mqtt.loop();                                   // mantiene viva la conexion (keepalive, QoS 1)
#endif

  // Gestos del boton: mantener = grabar | 2 clics = Siri | 3 clics rapidos = apagar
  static uint32_t tPresion = 0, tUltimoClic = 0;
  static int clics = 0;
  static bool presionado = false;
  bool abajo = digitalRead(PIN_BOTON) == LOW;
  if (abajo && !presionado && millis() - tBoton > 40) { presionado = true; tPresion = millis(); }
  if (presionado && abajo && millis() - tPresion >= HOLD_MS) {     // lo esta manteniendo
    clics = 0;
    grabarMientrasBoton();
    presionado = false; tBoton = millis();
  }
  if (presionado && !abajo) {                                      // fue un clic corto
    presionado = false; tBoton = millis();
    clics++; tUltimoClic = millis();
    Serial.printf(">> clic %d\n", clics);
    if (clics >= 3) { clics = 0; dormir("3 clics"); }
  }
#if USA_BOTON_SIRI && USA_BLE_MUSICA
  // 2 clics y ya no llego el 3o (ni lo estas presionando) -> Siri
  if (clics == 2 && !presionado && millis() - tUltimoClic > SIRI_ESPERA_MS) { clics = 0; abrirSiri(); }
#endif
  if (clics && millis() - tUltimoClic > CLICKS_MS) clics = 0;

  // Caidas: aviso con tiempo para cancelar; si la alerta no salio, se reintenta
  if (caidaDetectada) {
    manejarCaida();
    presionado = false; clics = 0; tBoton = millis();
  }
  if (toquePendiente) manejarToque();
  if (alertaPend[0] && millis() - tAlerta >= REINTENTO_MS) {
    tAlerta = millis();
    if (enviarAlerta(alertaPend, alertaValor)) alertaPend[0] = 0;
  }

  if (millis() - tResumen >= RESUMEN_MS) {
    tResumen = millis();
    imprimirResumen();
  }

  // Paso 5: temperatura a MySQL cada 15 s (sin bloquear con sleep)
  if (millis() - tPhp >= PHP_MS) {
    tPhp = millis();
    enviarTemperaturaPHP(leerNTC());
  }

#if USA_HTTP_VITALS
  // Envio por lotes: cuando el lote esta lleno (60 s), con espera si falla
  if (loteN >= LOTE_MAX && millis() - tEnvio >= REINTENTO_MS) {
    tEnvio = millis();
    enviarLote();
  }
#endif
}
