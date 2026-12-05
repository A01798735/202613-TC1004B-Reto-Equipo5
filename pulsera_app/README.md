# Pulsera IA — app de iPhone (Flutter)

Muestra en vivo los datos que la pulsera manda al servidor en Railway.

| Pestaña | Qué muestra |
|---|---|
| Hoy | **Aviso rojo si hubo una alarma en los últimos 15 min** (toca para ver el historial), anillo de pasos, pendientes, signos vitales y resumen de 24 h (se actualiza cada 15 s) |
| Pendientes | Hoy / Hábitos / Registro (con periodo, "Lo que faltó" y % cumplido) |
| Tendencias | Pasos de 7 o 30 días; gráficas de 1H a 30D o de un día del calendario; eliges qué gráficas ver |
| Alertas | Caídas, signos, batería y metas, con filtro por tipo y periodo |
| Asistente | Lo que le dijiste a la pulsera y lo que respondió + "Recuerdos" |
| Bloqueo de redes (tarjeta en Hoy) | Estilo Brick: eliges qué apps bloquear (Tiempo en pantalla) y solo tu chip NFC las bloquea o desbloquea; también con una automatización NFC de Atajos |
| Ajustes (engrane) | Notificaciones, **Historial de alarmas** (las de MQTT), meta de pasos, servidor y token |

## Correrla en tu iPhone (una sola vez)

```bash
cd ~/Documents/Pulsera/pulsera_app
flutter create --platforms=ios --org mx.tec.equipo5 .
flutter pub get
open ios/Runner.xcworkspace
```

En Xcode: **Runner → Signing & Capabilities → Team** = tu Apple ID; cambia el Bundle Identifier si marca error.
Conecta el iPhone por cable, selecciónalo arriba y dale ▶. En el iPhone: Ajustes → General → VPN y gestión de dispositivos → confía en tu cuenta.
Con Apple ID gratis la app dura 7 días; vuelve a darle ▶ para renovarla.

También puedes: `flutter run --release` con el iPhone conectado.
