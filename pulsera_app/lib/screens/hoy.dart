// Algunas tarjetas leen el monitor directamente y NO deben ser const (si no, no se redibujan).
// ignore_for_file: prefer_const_constructors_in_immutables
import 'package:flutter/material.dart';

import '../bloqueo.dart';
import '../monitor.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets.dart';
import 'ajustes.dart';
import 'alarmas.dart';
import 'bloqueo.dart';

/// Pantalla principal: actividad del día, pendientes y signos vitales.
class HoyScreen extends StatelessWidget {
  const HoyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: monitor,
      builder: (context, _) {
        final st = monitor.status;
        return SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: () => monitor.refrescar(todo: true),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              children: [
                TituloPantalla(
                  'Hoy',
                  subtitulo: _capital(fechaLarga(DateTime.now())),
                  acciones: [
                    BotonIcono(Icons.settings_outlined,
                        tooltip: 'Ajustes',
                        onTap: () => Navigator.of(context)
                            .push(MaterialPageRoute(builder: (_) => const AjustesScreen()))),
                  ],
                ),
                _EstadoPulsera(st: st),
                _AvisoAlarma(),
                if (monitor.error != null) ...[
                  const SizedBox(height: 12),
                  AvisoError(monitor.error!),
                ],
                if (st == null && monitor.error == null)
                  const Padding(padding: EdgeInsets.all(60), child: Center(child: CircularProgressIndicator()))
                else if (st != null) ...[
                  _AvisoAlerta(),
                  const SizedBox(height: 14),
                  _Actividad(),
                  _ResumenPendientes(),
                  _TarjetaBloqueo(),
                  const Seccion('Signos vitales'),
                  _Vitales(st: st),
                  const Seccion('Últimas 24 horas'),
                  _Resumen24h(st: st),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  static String _capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

// ---------------------------------------------------------------- estado de la pulsera
class _EstadoPulsera extends StatelessWidget {
  final Map<String, dynamic>? st;
  const _EstadoPulsera({this.st});

  @override
  Widget build(BuildContext context) {
    final last = st?['last_seen'] as num?;
    final enLinea = last != null && DateTime.now().difference(fromTs(last)).inMinutes < 3;
    final bat = valor(st ?? {}, 'bat')?.toDouble();
    final colorBat = bat == null
        ? Pal.texto3
        : bat < 20
            ? Pal.alerta
            : Pal.texto2;
    final iconoBat = bat == null
        ? Icons.battery_unknown_rounded
        : bat < 20
            ? Icons.battery_alert_rounded
            : bat < 50
                ? Icons.battery_3_bar_rounded
                : bat < 80
                    ? Icons.battery_5_bar_rounded
                    : Icons.battery_full_rounded;
    final texto = last == null
        ? 'La pulsera aún no envía datos'
        : enLinea
            ? 'Pulsera conectada'
            : 'Sin conexión · último dato ${hace(last)}';
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(children: [
        Icon(Icons.watch_outlined, size: 16, color: enLinea ? Pal.marca : Pal.texto2),
        const SizedBox(width: 5),
        Expanded(
          child: Text(texto,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: enLinea ? Pal.marca : Pal.texto2)),
        ),
        if (bat != null) ...[
          Icon(iconoBat, size: 17, color: colorBat),
          const SizedBox(width: 2),
          Text('${bat.toStringAsFixed(0)} %', style: TextStyle(fontSize: 14, color: colorBat)),
        ],
      ]),
    );
  }
}

// ---------------------------------------------------------------- aviso de alerta reciente
class _AvisoAlerta extends StatelessWidget {
  // Sin const: lee el estado del monitor, debe redibujarse con cada cambio.
  _AvisoAlerta();

  @override
  Widget build(BuildContext context) {
    final a = monitor.status?['last_alert'];
    if (a is! Map) return const SizedBox.shrink();
    final alerta = Map<String, dynamic>.from(a);
    final nivel = alerta['level'];
    final ts = alerta['ts'] as num;
    final reciente = DateTime.now().difference(fromTs(ts)).inHours < 6;
    if (!reciente || nivel == 'info' || nivel == 'success' || !monitor.alertaNoVista(alerta)) {
      return const SizedBox.shrink();
    }
    final c = nivel == 'critical' ? Pal.alerta : Pal.aviso;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Panel(
        onTap: () => pestana.value = 3,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(nivel == 'critical' ? Icons.warning_rounded : Icons.error_outline_rounded, color: c, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${alerta['title']}',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16, color: c)),
              const SizedBox(height: 2),
              Text('${alerta['body']}',
                  maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, height: 1.3)),
              const SizedBox(height: 4),
              Text(hace(ts), style: const TextStyle(color: Pal.texto2, fontSize: 13)),
            ]),
          ),
          const Icon(Icons.chevron_right_rounded, color: Pal.texto3),
        ]),
      ),
    );
  }
}

/// Bloqueo de redes con chip NFC: estado y acceso rápido para escanear.
class _TarjetaBloqueo extends StatelessWidget {
  _TarjetaBloqueo(); // sin const: lee el estado del bloqueo

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: bloqueo,
      builder: (context, _) {
        final b = bloqueo;
        if (!b.soportado) return const SizedBox.shrink();
        Future<void> abrir() =>
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BloqueoScreen()));
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Panel(
            onTap: abrir,
            child: Row(children: [
              Icon(b.activo ? Icons.lock_rounded : Icons.lock_open_rounded,
                  color: b.activo ? Pal.marca : Pal.texto3, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Bloqueo de redes', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                  const SizedBox(height: 2),
                  Text(
                    !b.listo
                        ? 'Configúralo con tu chip NFC'
                        : b.activo
                            ? 'Activo · ${b.resumenSeleccion}'
                            : 'Apagado',
                    style: TextStyle(color: b.activo ? Pal.marca : Pal.texto2, fontSize: 14),
                  ),
                ]),
              ),
              if (b.listo && b.nfc)
                TextButton.icon(
                  onPressed: b.trabajando
                      ? null
                      : () async {
                          final e = await b.escanear();
                          if (e != null && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e)));
                          }
                        },
                  style: TextButton.styleFrom(foregroundColor: Pal.marca),
                  icon: const Icon(Icons.nfc_rounded, size: 18),
                  label: const Text('Escanear'),
                )
              else
                const Icon(Icons.chevron_right_rounded, color: Pal.texto3),
            ]),
          ),
        );
      },
    );
  }
}

/// Aviso rojo si hubo una alarma de signos vitales en los últimos 15 min.
class _AvisoAlarma extends StatelessWidget {
  _AvisoAlarma(); // sin const: lee el monitor

  @override
  Widget build(BuildContext context) {
    final a = monitor.alarmaReciente;
    if (a == null) return const SizedBox.shrink();
    final (titulo, icono) = estiloAlarma(a['tipo'] as String?);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: GestureDetector(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AlarmasScreen())),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Pal.alerta, borderRadius: BorderRadius.circular(16)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icono, color: Colors.white, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Alarma: $titulo',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: Colors.white)),
                const SizedBox(height: 2),
                Text('${a['mensaje']}',
                    style: const TextStyle(fontSize: 14, height: 1.3, color: Colors.white)),
                const SizedBox(height: 4),
                Text(hace(a['ts'] as num),
                    style: const TextStyle(fontSize: 13, color: Color(0xE6FFFFFF))),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded, color: Colors.white),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- actividad (anillo de pasos)
class _Actividad extends StatelessWidget {
  _Actividad(); // sin const (ver arriba)

  @override
  Widget build(BuildContext context) {
    final pasos = monitor.stepsHoy;
    final meta = monitor.metaPasos;
    final p = meta > 0 ? pasos / meta : 0.0;
    final km = pasos * 0.00075; // zancada promedio ~75 cm
    final kcal = pasos * 0.04;  // ~0.04 kcal por paso
    final sinPodometro = monitor.status?['steps_today'] == null;

    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.directions_walk_rounded, color: Pal.pasos, size: 18),
          const SizedBox(width: 4),
          const Text('Actividad', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Pal.pasos)),
          const Spacer(),
          if (p >= 1) const Estado('Meta cumplida', color: Pal.pasos, icono: Icons.check_circle_rounded),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Anillo(
            progreso: p,
            tam: 128,
            grosor: 14,
            centro: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(miles(pasos),
                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -0.6, fontFeatures: tabular)),
              const Text('pasos', style: TextStyle(color: Pal.texto2, fontSize: 13)),
            ]),
          ),
          const SizedBox(width: 22),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _Dato('Meta', '${(p * 100).clamp(0, 999).toStringAsFixed(0)} %', 'de ${miles(meta)}'),
              const SizedBox(height: 10),
              _Dato('Distancia', km.toStringAsFixed(km < 10 ? 2 : 1), 'km'),
              const SizedBox(height: 10),
              _Dato('Energía', kcal.toStringAsFixed(0), 'kcal'),
            ]),
          ),
        ]),
        if (monitor.semana != null) ...[
          const SizedBox(height: 16),
          const Divider(),
          const SizedBox(height: 12),
          _SemanaMini(semana: monitor.semana!, meta: meta),
        ],
        if (sinPodometro) ...[
          const SizedBox(height: 12),
          const Text('El servidor todavía no reporta pasos. Sube la versión nueva del servidor y del firmware.',
              style: TextStyle(color: Pal.texto2, fontSize: 13)),
        ],
      ]),
    );
  }
}

class _Dato extends StatelessWidget {
  final String titulo, valor, unidad;
  const _Dato(this.titulo, this.valor, this.unidad);
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(titulo, style: const TextStyle(fontSize: 13, color: Pal.texto2)),
        ValorGrande(valor, unidad, tam: 20),
      ]);
}

/// Barras de los últimos 7 días.
class _SemanaMini extends StatelessWidget {
  final Map<String, dynamic> semana;
  final int meta;
  const _SemanaMini({required this.semana, required this.meta});

  @override
  Widget build(BuildContext context) {
    final dias = (semana['days'] as List).cast<Map>();
    final maxV = dias.fold<double>(
        meta.toDouble(), (m, d) => (d['steps'] as num) > m ? (d['steps'] as num).toDouble() : m);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < dias.length; i++)
          Expanded(
            child: Builder(builder: (_) {
              final d = dias[i];
              final v = (d['steps'] as num).toDouble();
              final esHoy = i == dias.length - 1;
              return Column(children: [
                Container(
                  height: 40,
                  alignment: Alignment.bottomCenter,
                  child: FractionallySizedBox(
                    heightFactor: maxV == 0 ? 0.05 : (v / maxV).clamp(0.05, 1.0),
                    child: Container(
                      width: 12,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(3),
                        color: v >= meta ? Pal.pasos : Pal.pasos.withAlpha(90),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                Text(inicialDia(DateTime.parse(d['date'] as String)),
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: esHoy ? FontWeight.w700 : FontWeight.w400,
                        color: esHoy ? Pal.texto : Pal.texto2)),
              ]);
            }),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------- pendientes (resumen)
class _ResumenPendientes extends StatelessWidget {
  _ResumenPendientes(); // sin const (ver arriba)

  @override
  Widget build(BuildContext context) {
    final t = monitor.todos;
    if (t == null) return const SizedBox.shrink();
    final faltan = [
      ...(t['overdue'] as List).cast<Map>(),
      ...(t['daily'] as List).cast<Map>().where((d) => d['done'] != true),
    ];
    final habitos = (t['habits'] as List).cast<Map>();
    final hHechos = habitos.where((h) => h['done'] == true).length;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Panel(
        onTap: () => pestana.value = 1,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.checklist_rounded, color: Pal.marca, size: 18),
            const SizedBox(width: 4),
            const Text('Pendientes', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Pal.marca)),
            const Spacer(),
            Text(habitos.isEmpty ? '' : 'Hábitos $hHechos de ${habitos.length}',
                style: const TextStyle(color: Pal.texto2, fontSize: 13)),
            const Icon(Icons.chevron_right_rounded, color: Pal.texto3, size: 20),
          ]),
          const SizedBox(height: 8),
          if (faltan.isEmpty)
            const Text('Nada pendiente por hoy', style: TextStyle(fontSize: 15, color: Pal.texto2))
          else
            for (final f in faltan.take(3))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(color: Pal.texto3, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text('${f['text']}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15))),
                ]),
              ),
          if (faltan.length > 3)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('y ${faltan.length - 3} más', style: const TextStyle(color: Pal.texto2, fontSize: 13)),
            ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- signos vitales
class _Vitales extends StatelessWidget {
  final Map<String, dynamic> st;
  const _Vitales({required this.st});

  List<double?> _serie(String campo) => monitor.historia6h.map((p) => (p[campo] as num?)?.toDouble()).toList();

  @override
  Widget build(BuildContext context) {
    final hr = valor(st, 'hr');
    final spo2 = valor(st, 'spo2');
    final temp = valor(st, 'temp');
    final mov = valor(st, 'mov');

    (String, Color) estHr() {
      if (hr == null) return ('Sin lectura', Pal.texto2);
      if (hr < 50) return ('Bajo', Pal.aviso);
      if (hr > 100) return ('Elevado', Pal.alerta);
      return ('Normal', Pal.texto2);
    }

    (String, Color) estSpo2() {
      if (spo2 == null) return ('Sin lectura', Pal.texto2);
      if (spo2 < 90) return ('Bajo', Pal.alerta);
      if (spo2 < 95) return ('Aceptable', Pal.aviso);
      return ('Normal', Pal.texto2);
    }

    (String, Color) estTemp() {
      if (temp == null) return ('Sin lectura', Pal.texto2);
      if (temp > 37.5) return ('Alta', Pal.alerta);
      if (temp < 30) return ('Baja', Pal.aviso);
      return ('Normal', Pal.texto2);
    }

    (String, Color) estMov() {
      if (mov == null) return ('Sin lectura', Pal.texto2);
      if (mov < 30) return ('En reposo', Pal.texto2);
      if (mov < 150) return ('Ligero', Pal.texto2);
      return ('Activo', Pal.texto2);
    }

    final tiles = [
      _Tile(titulo: 'Pulso', icono: Latido(bpm: hr?.round()), color: Pal.pulso, valor: hr?.toStringAsFixed(0),
          unidad: 'bpm', estado: estHr(), ts: ts(st, 'hr'), serie: _serie('hr')),
      _Tile(
          titulo: 'Oxígeno',
          icono: const Icon(Icons.water_drop, size: 15, color: Pal.oxigeno),
          color: Pal.oxigeno,
          valor: spo2?.toStringAsFixed(0),
          unidad: '%',
          estado: estSpo2(),
          ts: ts(st, 'spo2'),
          serie: _serie('spo2')),
      _Tile(
          titulo: 'Temperatura',
          icono: const Icon(Icons.thermostat, size: 16, color: Pal.temp),
          color: Pal.temp,
          valor: temp?.toStringAsFixed(1),
          unidad: '°C',
          estado: estTemp(),
          ts: ts(st, 'temp'),
          serie: _serie('temp')),
      _Tile(
          titulo: 'Movimiento',
          icono: const Icon(Icons.directions_run, size: 16, color: Pal.mov),
          color: Pal.mov,
          valor: mov?.toStringAsFixed(0),
          unidad: 'mg',
          estado: estMov(),
          ts: ts(st, 'mov'),
          serie: _serie('mov')),
    ];
    return Column(children: [
      Row(children: [Expanded(child: tiles[0]), const SizedBox(width: 10), Expanded(child: tiles[1])]),
      const SizedBox(height: 10),
      Row(children: [Expanded(child: tiles[2]), const SizedBox(width: 10), Expanded(child: tiles[3])]),
    ]);
  }
}

class _Tile extends StatelessWidget {
  final String titulo;
  final Widget icono;
  final Color color;
  final String? valor;
  final String unidad;
  final (String, Color) estado;
  final num? ts;
  final List<double?> serie;
  const _Tile({
    required this.titulo,
    required this.icono,
    required this.color,
    required this.valor,
    required this.unidad,
    required this.estado,
    required this.ts,
    required this.serie,
  });

  @override
  Widget build(BuildContext context) {
    final viejo = ts == null || DateTime.now().difference(fromTs(ts!)).inMinutes > 10;
    return Panel(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          icono,
          const SizedBox(width: 5),
          Expanded(
            child: Text(titulo,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 14)),
          ),
        ]),
        const SizedBox(height: 8),
        ValorGrande(valor ?? '--', unidad, tam: 28, color: viejo && valor != null ? Pal.texto2 : Pal.texto),
        const SizedBox(height: 2),
        Text(viejo && valor != null ? hace(ts) : estado.$1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: viejo ? Pal.texto2 : estado.$2)),
        const SizedBox(height: 10),
        Sparkline(valores: serie, color: color),
      ]),
    );
  }
}

// ---------------------------------------------------------------- resumen 24 h
class _Resumen24h extends StatelessWidget {
  final Map<String, dynamic> st;
  const _Resumen24h({required this.st});

  String _n(dynamic v, [int dec = 0]) => v == null ? '--' : (v as num).toStringAsFixed(dec);

  @override
  Widget build(BuildContext context) {
    final d = Map<String, dynamic>.from(st['last24h'] ?? {});
    Widget fila(String t, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(children: [
            Text(t, style: const TextStyle(fontSize: 15)),
            const Spacer(),
            Text(v, style: const TextStyle(fontSize: 15, color: Pal.texto2, fontFeatures: tabular)),
          ]),
        );
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: Column(children: [
        fila('Pulso (mín · prom · máx)', '${_n(d['hr_min'])} · ${_n(d['hr_avg'])} · ${_n(d['hr_max'])} bpm'),
        const Divider(),
        fila('Oxígeno más bajo', '${_n(d['spo2_min'])} %'),
        const Divider(),
        fila('Temperatura promedio', '${_n(d['temp_avg'], 1)} °C'),
        const Divider(),
        fila('Conversaciones con la IA', '${st['messages'] ?? 0}'),
      ]),
    );
  }
}
