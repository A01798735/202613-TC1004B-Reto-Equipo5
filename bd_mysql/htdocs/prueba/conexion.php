<?php
    // Conexión a la Base de datos -PruebaESP32-
    try {
        $pdo = new PDO('mysql:host=localhost;dbname=PruebaESP32','root','');
        echo "<h1>Conexión exitosa a la BD</h1>";
    } catch(PDOException $e) {
        echo "<h1>Error: </h1>";
        echo "Error", " ", $e->getMessage();
        die();
    }
?>
