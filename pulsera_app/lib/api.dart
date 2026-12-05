import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'secretos.dart';

/// Direccion y token del servidor. Se guardan en el telefono.
class AppConfig extends ChangeNotifier {
  static const defaultUrl = 'https://servidor-production-45ba3c6c.up.railway.app';
  static const defaultToken = Secretos.token; // lib/secretos.dart (no va a git)

  String baseUrl = defaultUrl;
  String token = defaultToken;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    baseUrl = p.getString('baseUrl') ?? defaultUrl;
    token = p.getString('token') ?? defaultToken;
    // Solo para pruebas: flutter run --dart-define=PULSERA_URL=http://... --dart-define=PULSERA_TOKEN=...
    const urlPrueba = String.fromEnvironment('PULSERA_URL');
    const tokenPrueba = String.fromEnvironment('PULSERA_TOKEN');
    if (urlPrueba.isNotEmpty) baseUrl = urlPrueba;
    if (tokenPrueba.isNotEmpty) token = tokenPrueba;
  }

  Future<void> save(String url, String tok) async {
    baseUrl = url.trim().replaceAll(RegExp(r'/+$'), '');
    token = tok.trim();
    final p = await SharedPreferences.getInstance();
    await p.setString('baseUrl', baseUrl);
    await p.setString('token', token);
    notifyListeners();
  }

  bool get configurado => baseUrl.startsWith('http') && token.isNotEmpty;
}

final config = AppConfig();

class ApiError implements Exception {
  final String message;
  final int? code;
  ApiError(this.message, [this.code]);
  @override
  String toString() => message;
}

class Api {
  static Future<dynamic> _get(String path, {bool auth = true}) async {
    final uri = Uri.parse('${config.baseUrl}$path');
    http.Response r;
    try {
      r = await http
          .get(uri, headers: auth ? {'X-Token': config.token} : {})
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      throw ApiError('No se pudo conectar con el servidor. Revisa la dirección y tu internet.');
    }
    return _revisar(r);
  }

  static dynamic _revisar(http.Response r) {
    if (r.statusCode == 401) throw ApiError('Token incorrecto. Revísalo en Ajustes.', 401);
    if (r.statusCode == 404) throw ApiError('El servidor no tiene esta función (¿falta actualizarlo?).', 404);
    if (r.statusCode != 200) {
      String det = '';
      try { det = ' ${jsonDecode(utf8.decode(r.bodyBytes))['detail']}'; } catch (_) {}
      throw ApiError('El servidor respondió ${r.statusCode}.$det', r.statusCode);
    }
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  static Future<dynamic> _post(String path, Map<String, dynamic> body) async {
    final uri = Uri.parse('${config.baseUrl}$path');
    http.Response r;
    try {
      r = await http
          .post(uri,
              headers: {'X-Token': config.token, 'Content-Type': 'application/json'},
              body: jsonEncode(body))
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      throw ApiError('No se pudo conectar con el servidor. Revisa la dirección y tu internet.');
    }
    return _revisar(r);
  }

  static Future<Map<String, dynamic>> health() async =>
      Map<String, dynamic>.from(await _get('/health', auth: false));

  static Future<Map<String, dynamic>> status() async =>
      Map<String, dynamic>.from(await _get('/status'));

  /// Promedios para las gráficas: las últimas [hours], o de [desde] a [hasta] (un día del calendario).
  static Future<List<Map<String, dynamic>>> history(double hours, {DateTime? desde, DateTime? hasta}) async {
    final q = desde != null && hasta != null
        ? 'start=${desde.millisecondsSinceEpoch / 1000}&end=${hasta.millisecondsSinceEpoch / 1000}'
        : 'hours=$hours';
    final d = await _get('/history?$q');
    return (d['points'] as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Future<List<Map<String, dynamic>>> messages({int limit = 80}) async {
    final d = await _get('/messages?limit=$limit') as List;
    return d.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Future<List<Map<String, dynamic>>> memories() async {
    final d = await _get('/memories') as List;
    return d.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  /// [tipos] = ['caida', 'bateria', ...]; [desde] = solo alertas a partir de esa fecha.
  static Future<List<Map<String, dynamic>>> alerts(
      {int sinceId = 0, int limit = 100, List<String>? tipos, DateTime? desde}) async {
    var q = 'since_id=$sinceId&limit=$limit';
    if (tipos != null && tipos.isNotEmpty) q += '&types=${tipos.join(',')}';
    if (desde != null) q += '&since_ts=${desde.millisecondsSinceEpoch / 1000}';
    final d = await _get('/alerts?$q') as List;
    return d.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  /// Alarmas de signos vitales (llegan por MQTT): [{id, ts, tipo, valor, mensaje}]
  static Future<List<Map<String, dynamic>>> alarms({int limit = 50}) async {
    final d = await _get('/alarms?limit=$limit') as List;
    return d.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  /// Pasos por día: {goal, days:[{date, steps}]}
  static Future<Map<String, dynamic>> steps({int days = 7}) async =>
      Map<String, dynamic>.from(await _get('/steps?days=$days'));

  static Future<int> setStepsGoal(int meta) async {
    final d = await _post('/settings', {'steps_goal': meta});
    return (d['steps_goal'] as num).toInt();
  }

  /// Registra el token de push (APNs) de este iPhone. Devuelve {ok, apns}.
  /// alertas / ia: qué push quiere recibir este iPhone.
  static Future<Map<String, dynamic>> registrarDispositivo(String token,
          {required bool alertas, required bool ia}) async =>
      Map<String, dynamic>.from(await _post(
          '/devices', {'token': token, 'platform': 'ios', 'alerts': alertas, 'ai': ia}));

  // ---------------- pendientes y hábitos
  static Future<Map<String, dynamic>> todos() async => Map<String, dynamic>.from(await _get('/todos'));

  static Future<void> agregarTodo(String texto, {required bool habito}) async =>
      _post('/todos', {'text': texto, 'kind': habito ? 'habit' : 'daily'});

  static Future<void> toggleTodo(int id) async => _post('/todos/$id/toggle', {});

  static Future<void> moverTodoAHoy(int id) async => _post('/todos/$id/move', {});

  static Future<void> borrarTodo(int id) async {
    final uri = Uri.parse('${config.baseUrl}/todos/$id');
    try {
      final r = await http.delete(uri, headers: {'X-Token': config.token}).timeout(const Duration(seconds: 20));
      _revisar(r);
    } on ApiError {
      rethrow;
    } catch (_) {
      throw ApiError('No se pudo conectar con el servidor.');
    }
  }

  static Future<List<Map<String, dynamic>>> historialTodos({int dias = 30}) async {
    final d = await _get('/todos/history?days=$dias');
    return (d['days'] as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  /// Tema de ntfy para recibir avisos con la app cerrada: {server, topic}
  static Future<Map<String, dynamic>> notifyInfo() async =>
      Map<String, dynamic>.from(await _get('/notify-info'));
}
