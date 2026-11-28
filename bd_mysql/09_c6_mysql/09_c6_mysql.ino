// =====================================================================
//  09_c6_mysql.ino  —  Paso 5: la pulsera manda la temperatura a MySQL
//  Placa: XIAO ESP32C6  |  Monitor serie: 115200
//
//  Prueba SOLO la base de datos: lee el NTC (D1) y cada 15 s llama a
//    http://<IP de tu compu>/prueba/insertarTemperatura.php?valor=..&sensor=..
//  En la pulsera completa esto mismo ya está dentro de 07_c6_adxl.ino
//  (PHP_URL / PHP_MS / enviarTemperaturaPHP).
// =====================================================================
#include <WiFi.h>
#include <HTTPClient.h>

// ---------- CAMBIA ESTO ----------
const char* WIFI_SSID = "INFINITUMCAC2";
const char* WIFI_PASS = "QF4GdtXS7u";
// IP de la compu donde corre XAMPP (Mac: en Terminal  ipconfig getifaddr en0)
const char* PHP_URL   = "http://192.168.1.82/prueba/insertarTemperatura.php";
const int   ID_SENSOR_TEMP = 1;          // id del sensor en tu tabla
const uint32_t PHP_MS = 15000;           // un registro cada 15 s

// ---------- NTC (igual que en la pulsera) ----------
#define PIN_NTC D1
const float NTC_OFFSET = -2.0;
const float NTC_R_FIJA = 10000.0;
const float NTC_R0     = 10000.0;
const float NTC_BETA   = 3950.0;
const float NTC_T0     = 298.15;
const float VCC_MV     = 3300.0;

float promedioMV(int pin, int n = 32) {
  uint32_t s = 0;
  for (int i = 0; i < n; i++) { s += analogReadMilliVolts(pin); delay(1); }
  return s / (float)n;
}

float leerNTC() {
  float v = promedioMV(PIN_NTC);
  if (v < 50 || v > 3000) return NAN;    // NTC desconectado o en corto
  float r = NTC_R_FIJA * v / (VCC_MV - v);
  float invT = 1.0 / NTC_T0 + log(r / NTC_R0) / NTC_BETA;
  return 1.0 / invT - 273.15 + NTC_OFFSET;
}

bool conectarWiFi() {
  if (WiFi.status() == WL_CONNECTED) return true;
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASS);
  Serial.printf("Conectando a '%s'", WIFI_SSID);
  uint32_t t0 = millis();
  while (WiFi.status() != WL_CONNECTED && millis() - t0 < 15000) { delay(500); Serial.print('.'); }
  if (WiFi.status() == WL_CONNECTED) {
    Serial.printf("\nWiFi OK. IP de la pulsera: %s\n", WiFi.localIP().toString().c_str());
    return true;
  }
  Serial.println("\nWiFi: sin conexion (red correcta? es de 2.4 GHz?)");
  return false;
}

void enviarTemperaturaPHP(float valor) {
  if (isnan(valor)) { Serial.println(">> Temperatura invalida (revisa el NTC), no se envia"); return; }
  if (!conectarWiFi()) return;
  String url = String(PHP_URL) + "?valor=" + String(valor, 2) + "&sensor=" + String(ID_SENSOR_TEMP);
  Serial.println("URL: " + url);
  WiFiClient cli;                        // SIEMPRE antes que HTTPClient
  HTTPClient http;
  http.begin(cli, url);
  http.setTimeout(3000);
  int code = http.GET();
  if (code > 0) {
    String resp = http.getString();
    resp.replace("<h1>", ""); resp.replace("</h1>", " | ");
    Serial.printf(">> PHP %d: %s\n", code, resp.c_str());
  } else {
    Serial.printf(">> PHP error %d (Apache prendido? IP correcta? misma red?)\n", code);
  }
  http.end();
}

void setup() {
  Serial.begin(115200);
  while (!Serial && millis() < 4000) {}
  analogSetPinAttenuation(PIN_NTC, ADC_11db);
  Serial.println("\n##### PULSERA -> MySQL #####");
  conectarWiFi();
}

uint32_t tPhp = 0;
void loop() {
  if (tPhp == 0 || millis() - tPhp >= PHP_MS) {
    tPhp = millis();
    float t = leerNTC();
    Serial.printf("\nTemperatura: %.2f C\n", t);
    enviarTemperaturaPHP(t);
  }
}
