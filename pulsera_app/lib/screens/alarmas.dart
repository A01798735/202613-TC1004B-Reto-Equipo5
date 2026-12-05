import 'package:flutter/material.dart';

import '../api.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets.dart';

/// Título e icono de cada tipo de alarma (las genera el servidor con los datos de MQTT).
(String, IconData) estiloAlarma(String? tipo) {
  switch (tipo) {
    case 'spo2_baja':
      return ('Oxígeno bajo', Icons.water_drop);
    case 'hr_baja':
      return ('Pulso bajo', Icons.favorite);
    case 'hr_alta':
      return ('Pulso alto', Icons.favorite);
    case 'temp_baja':
      return ('Temperatura baja', Icons.thermostat);
    case 'temp_alta':
      return ('Temperatura alta', Icons.thermostat);
    case 'bateria_baja':
      return ('Batería baja', Icons.battery_alert_rounded);
    case 'desconectada':
      return ('Pulsera desconectada', Icons.wifi_off_rounded);
  }
  return ('Alarma', Icons.warning_rounded);
}

/// Historial de alarmas de signos vitales (GET /alarms).
class AlarmasScreen extends StatefulWidget {
  const AlarmasScreen({super.key});
  @override
  State<AlarmasScreen> createState() => _AlarmasScreenState();
}

class _AlarmasScreenState extends State<AlarmasScreen> {
  List<Map<String, dynamic>>? _lista;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final l = await Api.alarms(limit: 200);
      if (!mounted) return;
      setState(() {
        _lista = l;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final lista = _lista;
    final grupos = <String, List<Map<String, dynamic>>>{};
    for (final a in lista ?? const <Map<String, dynamic>>[]) {
      grupos.putIfAbsent(etiquetaDia(fromTs(a['ts'] as num)), () => []).add(a);
    }
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Pal.fondo,
        surfaceTintColor: Colors.transparent,
        title: const Text('Historial de alarmas', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: RefreshIndicator(
        onRefresh: _cargar,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
          children: [
            const Text(
              'Se crean cuando un signo sale de rango en 3 lecturas seguidas (SpO₂ menor a 95 %, '
              'pulso fuera de 60 a 100, temperatura fuera de 36.1 a 37.2 °C, batería menor a 20 %) '
              'o cuando la pulsera se desconecta.',
              style: TextStyle(color: Pal.texto2, fontSize: 14, height: 1.35),
            ),
            if (_error != null)
              AvisoError(_error!)
            else if (lista == null)
              const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
            else if (lista.isEmpty)
              const Vacio(
                icono: Icons.verified_user_outlined,
                titulo: 'Sin alarmas',
                texto: 'Aquí aparecerán las alarmas de signos vitales.',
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
                        _FilaAlarma(a: g.value[i]),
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

class _FilaAlarma extends StatelessWidget {
  final Map<String, dynamic> a;
  const _FilaAlarma({required this.a});

  @override
  Widget build(BuildContext context) {
    final (titulo, icono) = estiloAlarma(a['tipo'] as String?);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icono, size: 22, color: Pal.alerta)),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
              ),
              Text(hora(a['ts'] as num), style: const TextStyle(color: Pal.texto2, fontSize: 14)),
            ]),
            const SizedBox(height: 2),
            Text('${a['mensaje']}', style: const TextStyle(color: Pal.texto2, fontSize: 14, height: 1.3)),
          ]),
        ),
      ]),
    );
  }
}
