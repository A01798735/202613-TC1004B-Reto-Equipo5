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
