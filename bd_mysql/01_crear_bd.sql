-- =====================================================================
--  01_crear_bd.sql  —  Base de datos de la pulsera (pasos 1, 2 y 3)
--  Cómo usarlo: phpMyAdmin → pestaña SQL → pega todo → Continuar
-- =====================================================================

-- Paso 1: base de datos
CREATE DATABASE IF NOT EXISTS PruebaESP32
  CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
USE PruebaESP32;

-- Paso 2: tabla Temperatura (fecha y hora se llenan solas)
CREATE TABLE IF NOT EXISTS Temperatura (
  idTemperatura INT(11) NOT NULL AUTO_INCREMENT,
  valor         FLOAT   NOT NULL,
  fecha         DATE    NOT NULL DEFAULT (CURRENT_DATE),
  hora          TIME    NOT NULL DEFAULT (CURRENT_TIME),
  idSensor      INT(11) NOT NULL,
  PRIMARY KEY (idTemperatura)
);

-- Paso 3: registro de prueba (36.7 °C del sensor 1)
INSERT INTO Temperatura (valor, idSensor) VALUES (36.7, 1);
SELECT * FROM Temperatura;
