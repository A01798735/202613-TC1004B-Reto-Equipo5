import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Bloqueo de redes con chip NFC (lado nativo: ios/Runner/Bloqueo.swift).
/// Tiempo en pantalla de Apple bloquea lo elegido; solo el chip vinculado lo activa o lo quita.
class BloqueoRedes extends ChangeNotifier with WidgetsBindingObserver {
  static const _canal = MethodChannel('pulsera/bloqueo');

  Map<String, dynamic> estado = const {};
  bool trabajando = false;

  bool get soportado => estado['soportado'] == true;
  bool get nfc => estado['nfc'] == true;
  bool get autorizado => estado['autorizado'] == true;
  bool get activo => estado['activo'] == true;
  bool get chip => estado['chip'] == true;
  int get apps => (estado['apps'] as num?)?.toInt() ?? 0;
  int get categorias => (estado['categorias'] as num?)?.toInt() ?? 0;
  int get webs => (estado['webs'] as num?)?.toInt() ?? 0;
  int get emergencias => (estado['emergencias'] as num?)?.toInt() ?? 0;
  bool get tieneSeleccion => apps + categorias + webs > 0;
  bool get listo => autorizado && tieneSeleccion && chip;
  DateTime? get desde {
    final d = estado['desde'];
    return d is num ? DateTime.fromMillisecondsSinceEpoch((d * 1000).round()) : null;
  }

  /// "3 apps, 1 categoría y 2 sitios"
  String get resumenSeleccion {
    String n(int v, String uno, String varios) => '$v ${v == 1 ? uno : varios}';
    final partes = [
      if (apps > 0) n(apps, 'app', 'apps'),
      if (categorias > 0) n(categorias, 'categoría', 'categorías'),
      if (webs > 0) n(webs, 'sitio', 'sitios'),
    ];
    if (partes.isEmpty) return 'Nada elegido';
    if (partes.length == 1) return partes.first;
    return '${partes.sublist(0, partes.length - 1).join(', ')} y ${partes.last}';
  }

  void iniciar() {
    WidgetsBinding.instance.addObserver(this);
    cargar();
  }

  /// El atajo de iOS puede cambiar el estado con la app cerrada: se relee al volver.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) cargar();
  }

  Future<void> cargar() async => _llamar('estado');

  Future<String?> autorizar() => _llamar('autorizar');
  Future<String?> elegir() => _llamar('elegir');
  Future<String?> vincular() => _llamar('vincular');
  Future<String?> escanear() => _llamar('escanear');
  Future<String?> emergencia() => _llamar('emergencia');
  Future<String?> olvidarChip() => _llamar('olvidarChip');
  Future<void> abrirAtajos() async {
    try {
      await _canal.invokeMethod('abrirAtajos');
    } catch (_) {}
  }

  /// Devuelve un mensaje de error (o null si salió bien).
  Future<String?> _llamar(String metodo) async {
    trabajando = true;
    notifyListeners();
    try {
      final r = await _canal.invokeMethod(metodo);
      if (r is Map) estado = Map<String, dynamic>.from(r);
      return null;
    } on PlatformException catch (e) {
      return e.message ?? 'No se pudo completar.';
    } on MissingPluginException {
      estado = const {'soportado': false}; // Android o versión sin el código nativo
      return null;
    } finally {
      trabajando = false;
      notifyListeners();
    }
  }
}

final bloqueo = BloqueoRedes();
