import 'package:flutter/material.dart';

import '../api.dart';
import '../monitor.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets.dart';

/// Icono y color de cada tipo de alerta.
(IconData, Color) estiloAlerta(String? tipo, String? nivel) {
  switch (tipo) {
    case 'caida':
      return (Icons.warning_rounded, Pal.alerta);
    case 'caida_cancelada':
      return (Icons.check_circle_outline_rounded, Pal.texto2);
    case 'hr_alta':
    case 'hr_baja':
      return (Icons.favorite, Pal.pulso);
    case 'spo2_baja':
      return (Icons.water_drop, Pal.oxigeno);
    case 'temp_alta':
      return (Icons.thermostat, Pal.temp);
    case 'bateria':
      return (Icons.battery_alert_rounded, Pal.aviso);
    case 'meta_pasos':
      return (Icons.directions_walk_rounded, Pal.pasos);
  }
  return (Icons.notifications_none_rounded, nivel == 'critical' ? Pal.alerta : Pal.marca);
}

const _tiposPorFiltro = {
  'Todas': <String>[],
  'Caídas': ['caida', 'caida_cancelada'],
  'Signos': ['hr_alta', 'hr_baja', 'spo2_baja', 'temp_alta'],
  'Batería': ['bateria'],
  'Metas': ['meta_pasos'],
};
const _periodos = {'Últimos 7 días': 7, 'Últimos 30 días': 30, 'Últimos 90 días': 90, 'Todo': 0};

class AlertasScreen extends StatefulWidget {
  const AlertasScreen({super.key});
  @override
  State<AlertasScreen> createState() => _AlertasScreenState();
}

class _AlertasScreenState extends State<AlertasScreen> {
  String _tipo = 'Todas';
  String _periodo = 'Últimos 30 días';
  List<Map<String, dynamic>>? _lista;
  String? _error;
  int _pedido = 0;
  int _ultimaVista = -1; // id de la alerta más nueva del monitor la última vez que cargamos

  @override
  void initState() {
    super.initState();
    monitor.addListener(_siHayNuevas);
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  @override
  void dispose() {
    monitor.removeListener(_siHayNuevas);
    super.dispose();
  }

  int get _maxMonitor => monitor.alertas.isEmpty ? 0 : (monitor.alertas.first['id'] as num).toInt();

  void _siHayNuevas() {
    if (_maxMonitor != _ultimaVista) _cargar();
  }

  Future<void> _cargar() async {
    final n = ++_pedido;
    _ultimaVista = _maxMonitor;
    final dias = _periodos[_periodo]!;
    final hoy = DateTime.now();
    try {
      final l = await Api.alerts(
        limit: 300,
        tipos: _tiposPorFiltro[_tipo],
        desde: dias == 0 ? null : DateTime(hoy.year, hoy.month, hoy.day - (dias - 1)),
      );
      if (!mounted || n != _pedido) return;
      l.sort((a, b) => (b['ts'] as num).compareTo(a['ts'] as num)); // la más reciente primero
      setState(() {
        _lista = l;
        _error = null;
      });
    } catch (e) {
      if (!mounted || n != _pedido) return;
      setState(() => _error = e.toString());
    }
  }

  void _filtro({String? tipo, String? periodo}) {
    setState(() {
      _tipo = tipo ?? _tipo;
      _periodo = periodo ?? _periodo;
      _lista = null;
    });
    _cargar();
  }

  @override
  Widget build(BuildContext context) {
    final lista = _lista;
    final grupos = <String, List<Map<String, dynamic>>>{};
    for (final a in lista ?? const <Map<String, dynamic>>[]) {
      grupos.putIfAbsent(etiquetaDia(fromTs(a['ts'] as num)), () => []).add(a);
    }
    final filtrado = _tipo != 'Todas' || _periodo != 'Todo';
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: () async {
          await monitor.refrescar();
          await _cargar();
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            const TituloPantalla('Alertas'),
            const SizedBox(height: 6),
            const Text(
              'Si la pulsera detecta una caída y no la cancelas en 15 segundos, te avisamos aquí '
              'y con una notificación urgente.',
              style: TextStyle(color: Pal.texto2, fontSize: 14, height: 1.35),
            ),
            const SizedBox(height: 14),
            Segmentos(
              opciones: _tiposPorFiltro.keys.toList(),
              actual: _tipo,
              onCambio: (v) => _filtro(tipo: v),
            ),
            const SizedBox(height: 4),
            Row(children: [
              MenuFiltro(
                opciones: _periodos.keys.toList(),
                actual: _periodo,
                icono: Icons.calendar_today_rounded,
                onCambio: (v) => _filtro(periodo: v),
              ),
              const Spacer(),
              if (lista != null)
                Text(lista.length == 1 ? '1 alerta' : '${lista.length} alertas',
                    style: const TextStyle(color: Pal.texto2, fontSize: 14)),
            ]),
            if (!monitor.alertasDisponibles)
              const Vacio(
                icono: Icons.cloud_sync_outlined,
                titulo: 'Falta actualizar el servidor',
                texto: 'Las alertas necesitan la versión nueva del servidor.',
              )
            else if (_error != null)
              AvisoError(_error!)
            else if (lista == null)
              const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
            else if (lista.isEmpty)
              Vacio(
                icono: Icons.verified_user_outlined,
                titulo: filtrado ? 'Nada con estos filtros' : 'Sin alertas',
                texto: filtrado
                    ? 'Prueba con otro tipo o con un periodo más largo.'
                    : 'Aquí aparecerán caídas, signos fuera de rango, batería baja y metas cumplidas.',
              )
            else
              for (final g in grupos.entries) ...[
                Seccion(g.key),
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    color: Pal.tarjeta,
                    child: Column(children: [
                      for (var i = 0; i < g.value.length; i++) ...[
                        if (i > 0) const Padding(padding: EdgeInsets.only(left: 52), child: Divider()),
                        _Fila(a: g.value[i]),
                      ],
                    ]),
                  ),
                ),
              ],
          ],
        ),
      ),
    );
  }
}

class _Fila extends StatelessWidget {
  final Map<String, dynamic> a;
  const _Fila({required this.a});

  @override
  Widget build(BuildContext context) {
    final (icono, color) = estiloAlerta(a['type'] as String?, a['level'] as String?);
    final critica = a['level'] == 'critical';
    final nueva = monitor.alertaNoVista(a) && a['level'] != 'info';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icono, size: 22, color: color)),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text('${a['title']}',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 16, color: critica ? Pal.alerta : Pal.texto)),
              ),
              if (nueva)
                Container(
                  margin: const EdgeInsets.only(right: 6),
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(color: Pal.oxigeno, shape: BoxShape.circle),
                ),
              Text(hora(a['ts'] as num), style: const TextStyle(color: Pal.texto2, fontSize: 14)),
            ]),
            const SizedBox(height: 2),
            Text('${a['body']}', style: const TextStyle(color: Pal.texto2, fontSize: 14, height: 1.3)),
          ]),
        ),
      ]),
    );
  }
}
