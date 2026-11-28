<?php
    ini_set('display_errors', 1);
    ini_set('display_startup_errors', 1);
    error_reporting(E_ALL);

    include 'conexion.php';    // Abre la conexión a la Base de datos

    if ($_GET) {
        // Recuperamos los datos enviados. Solo el valor de la temperatura y el id del sensor
        $valor  = $_GET['valor'];
        $sensor = $_GET['sensor'];

        // Identificadores definidos en la Base de datos/tablas
        $sqlInserta = 'INSERT INTO Temperatura(valor, idSensor) VALUES (?, ?)';
        $insertar = $pdo->prepare($sqlInserta);

        try {
            $resultado = $insertar->execute(array($valor, $sensor));
            if ($resultado == true) {
                $insertar = null;
                $pdo = null;
                echo 'Datos guardados correctamente';
            } else {
                echo 'Error al insertar ', $resultado;
            }
        } catch(Exception $e) {
            echo $e->getMessage();
        }
    } else {
        echo 'No hay parámetros del método GET';
    }
?>
