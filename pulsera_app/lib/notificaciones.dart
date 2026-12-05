import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Notificaciones locales del iPhone (las dispara la app cuando detecta algo nuevo).
class Notificaciones {
  static final _p = FlutterLocalNotificationsPlugin();
  static bool _listo = false;

  static Future<void> init() async {
    const darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    try {
      await _p.initialize(
        settings: const InitializationSettings(
          iOS: darwin,
          macOS: darwin,
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );
      _listo = true;
    } catch (_) {
      _listo = false;
    }
  }

  /// Pide permiso al usuario (solo la primera vez aparece el diálogo de iOS).
  static Future<bool> pedirPermiso() async {
    if (!_listo) return false;
    final ios = _p.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    return await ios?.requestPermissions(alert: true, badge: true, sound: true) ?? false;
  }

  static Future<void> mostrar(int id, String titulo, String cuerpo, {String? hilo}) async {
    if (!_listo) return;
    await _p.show(
      id: id,
      title: titulo,
      body: cuerpo,
      notificationDetails: NotificationDetails(
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          presentSound: true,
          threadIdentifier: hilo,
        ),
        android: const AndroidNotificationDetails(
          'alertas',
          'Alertas de la pulsera',
          importance: Importance.max,
          priority: Priority.high,
        ),
      ),
    );
  }
}
