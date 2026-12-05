import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'notificaciones.dart';
import 'util.dart';

/// Pestaña visible (para saltar a Alertas desde otras pantallas).
final pestana = ValueNotifier<int>(0);

/// Estado compartido de la app: consulta el servidor cada 15 s y dispara
/// notificaciones locales cuando llega una alerta o una respuesta nueva de la IA.
class Monitor extends ChangeNotifier with WidgetsBindingObserver {
  Map<String, dynamic>? status;
  String? error;
  List<Map<String, dynamic>> historia6h = [];
  Map<String, dynamic>? semana; // {goal, days:[{date, steps}]}
  Map<String, dynamic>? todos;  // {date, habits, daily, overdue, summary}
  bool todosDisponibles = true;
  static const _canalWidget = MethodChannel('pulsera/widget');
  List<Map<String, dynamic>> alertas = [];
  bool alertasDisponibles = true; // false si el servidor aún no tiene /alerts
  List<Map<String, dynamic>> alarmas = []; // alarmas de signos vitales (/alarms, vía MQTT)

  // Preferencias de notificaciones
  bool notifAlertas = true;
  bool notifIA = true;

  // Push de Apple (APNs): si el servidor puede mandar push a este iPhone, la app ya no
  // lanza notificaciones locales (llegarían dobles).
  static const _canalPush = MethodChannel('pulsera/push');
  String? pushToken;
  String? pushError;
  bool pushActivo = false;      // el servidor registró el token y tiene APNs configurado
  bool? pushServidor;           // null = aún no se sabe; false = servidor sin APNs

  int _alertaVista = 0;       // la más nueva que el usuario ya vio en la pestaña Alertas
  int _alertaNotificada = -1; // -1 = primera carga (no notificar lo viejo)
  int _mensajeNotificado = -1;
  Timer? _timer;
  int _tick = 0;
  bool _cargando = false;
  SharedPreferences? _prefs;

  int get noLeidas => alertas
      .where((a) => (a['id'] as num) > _alertaVista && a['level'] != 'info')
      .length;

  /// Pendientes de hoy (y atrasados) sin hacer.
  int get pendientesHoy {
    final t = todos;
    if (t == null) return 0;
    return (t['overdue'] as List).length +
        (t['daily'] as List).where((d) => d['done'] != true).length;
  }

  /// La alarma más reciente si fue en los últimos 15 minutos (aviso rojo en Hoy).
  Map<String, dynamic>? get alarmaReciente {
    if (alarmas.isEmpty) return null;
    final a = alarmas.first;
    final ts = (a['ts'] as num?) ?? 0;
    return DateTime.now().difference(fromTs(ts)).inMinutes < 15 ? a : null;
  }

  int get stepsHoy => (status?['steps_today'] as num?)?.toInt() ?? 0;
  int get metaPasos =>
      (status?['steps_goal'] as num?)?.toInt() ?? (semana?['goal'] as num?)?.toInt() ?? 8000;

  Future<void> iniciar() async {
    _prefs = await SharedPreferences.getInstance();
    _leerMarcas();
    notifAlertas = _prefs!.getBool('notifAlertas') ?? true;
    notifIA = _prefs!.getBool('notifIA') ?? true;
    WidgetsBinding.instance.addObserver(this);
    config.addListener(_servidorCambio);
    _iniciarPush();
    refrescar(todo: true);
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      _tick++;
      refrescar(todo: _tick % 8 == 0); // gráficas cada 2 min
    });
  }

  // Lo ya visto/notificado se guarda por servidor (los ids cambian entre servidores).
  String _k(String n) => '$n@${config.baseUrl}';

  void _leerMarcas() {
    _alertaVista = _prefs?.getInt(_k('alertaVista')) ?? 0;
    _alertaNotificada = _prefs?.getInt(_k('alertaNotificada')) ?? -1;
    _mensajeNotificado = _prefs?.getInt(_k('mensajeNotificado')) ?? -1;
  }

  Future<void> _iniciarPush() async {
    _canalPush.setMethodCallHandler((c) async {
      if (c.method == 'token' && c.arguments is String) {
        pushToken = c.arguments as String;
        await registrarPush();
      }
    });
    try {
      final r = await _canalPush.invokeMapMethod<String, dynamic>('token');
      pushToken ??= r?['token'] as String?;
      pushError = r?['error'] as String?;
    } catch (_) {
      // sin canal (simulador viejo, otra plataforma): seguimos con notificaciones locales
    }
    await registrarPush();
  }

  Future<void> registrarPush() async {
    final t = pushToken;
    if (t == null) {
      notifyListeners();
      return;
    }
    try {
      final r = await Api.registrarDispositivo(t, alertas: notifAlertas, ia: notifIA);
      pushServidor = r['apns'] == true;
      pushActivo = pushServidor!;
    } catch (_) {
      pushActivo = false;
    }
    notifyListeners();
  }

  void detener() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    config.removeListener(_servidorCambio);
  }

  void _servidorCambio() {
    status = null;
    alertas = [];
    alarmas = [];
    historia6h = [];
    semana = null;
    todos = null;
    _leerMarcas();
    pushActivo = false;
    pushServidor = null;
    notifyListeners();
    registrarPush();
    refrescar(todo: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refrescar(todo: true);
  }

  Future<void> refrescar({bool todo = false}) async {
    if (_cargando) return;
    _cargando = true;
    try {
      status = await Api.status();
      error = null;
    } catch (e) {
      error = e.toString();
    }
    if (error == null) {
      await Future.wait([
        _cargarAlertas(),
        _cargarAlarmas(),
        _revisarMensajes(),
        cargarTodos(),
        if (todo || historia6h.isEmpty) _cargarGraficas(),
      ]);
    }
    _cargando = false;
    notifyListeners();
  }

  Future<void> _cargarGraficas() async {
    try {
      historia6h = await Api.history(6);
    } catch (_) {}
    try {
      semana = await Api.steps(days: 7);
    } catch (_) {}
  }

  Future<void> _cargarAlarmas() async {
    try {
      alarmas = await Api.alarms(limit: 20);
    } catch (_) {} // servidor viejo sin /alarms: no se muestra el aviso
  }

  Future<void> _cargarAlertas() async {
    try {
      alertas = await Api.alerts(limit: 100);
      alertasDisponibles = true;
    } on ApiError catch (e) {
      if (e.code == 404) alertasDisponibles = false;
      return;
    } catch (_) {
      return;
    }
    final maxId = alertas.isEmpty ? 0 : (alertas.first['id'] as num).toInt();
    if (_alertaNotificada < 0) {
      _alertaNotificada = maxId;
    } else if (maxId > _alertaNotificada) {
      final nuevas = alertas.where((a) => (a['id'] as num) > _alertaNotificada).toList().reversed;
      for (final a in nuevas) {
        if (notifAlertas && !pushActivo && a['level'] != 'info') {
          await Notificaciones.mostrar(
              (a['id'] as num).toInt(), '${a['title']}', '${a['body']}', hilo: 'alertas');
        }
      }
      _alertaNotificada = maxId;
    }
    await _prefs?.setInt(_k('alertaNotificada'), _alertaNotificada);
  }

  Future<void> _revisarMensajes() async {
    try {
      final m = await Api.messages(limit: 2);
      if (m.isEmpty) return;
      final ultimo = m.last;
      final id = (ultimo['id'] as num).toInt();
      if (_mensajeNotificado < 0) {
        _mensajeNotificado = id;
      } else if (id > _mensajeNotificado) {
        _mensajeNotificado = id;
        if (notifIA && !pushActivo && ultimo['role'] == 'assistant') {
          await Notificaciones.mostrar(100000 + id, 'Asistente', '${ultimo['content']}', hilo: 'ia');
        }
      }
      await _prefs?.setInt(_k('mensajeNotificado'), _mensajeNotificado);
    } catch (_) {}
  }

  Future<void> cargarTodos() async {
    try {
      todos = await Api.todos();
      todosDisponibles = true;
      _actualizarWidget();
    } on ApiError catch (e) {
      if (e.code == 404) todosDisponibles = false;
    } catch (_) {}
  }

  /// Cambio local inmediato (la casilla responde al instante) y luego el servidor.
  Future<void> toggleTodo(Map<String, dynamic> t) async {
    t['done'] = !(t['done'] as bool);
    notifyListeners();
    try {
      await Api.toggleTodo((t['id'] as num).toInt());
    } catch (_) {
      t['done'] = !(t['done'] as bool);
    }
    await cargarTodos();
    notifyListeners();
  }

  /// Copia de los pendientes para el widget de la pantalla de inicio (App Group).
  void _actualizarWidget() {
    final t = todos;
    if (t == null) return;
    _canalWidget.invokeMethod('guardar', {
      'json': jsonEncode(t),
      'url': config.baseUrl,
      'token': config.token,
    }).catchError((_) => null);
  }

  void marcarAlertasLeidas() {
    if (alertas.isEmpty) return;
    final maxId = (alertas.first['id'] as num).toInt();
    if (maxId == _alertaVista) return;
    _alertaVista = maxId;
    _prefs?.setInt(_k('alertaVista'), maxId);
    notifyListeners();
  }

  bool alertaNoVista(Map<String, dynamic> a) => (a['id'] as num) > _alertaVista;

  Future<void> setNotif({bool? alertas, bool? ia}) async {
    if (alertas != null) notifAlertas = alertas;
    if (ia != null) notifIA = ia;
    await _prefs?.setBool('notifAlertas', notifAlertas);
    await _prefs?.setBool('notifIA', notifIA);
    notifyListeners();
    await registrarPush(); // el servidor también respeta estas preferencias al mandar push
  }

  Future<void> cambiarMeta(int meta) async {
    final m = await Api.setStepsGoal(meta);
    status?['steps_goal'] = m;
    semana?['goal'] = m;
    notifyListeners();
  }
}

final monitor = Monitor();
