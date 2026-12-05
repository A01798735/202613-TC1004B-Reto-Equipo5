import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import '../monitor.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets.dart';

class _Serie {
  final String campo, titulo, unidad;
  final Color color;
  final int dec;
  final IconData icono;
  const _Serie(this.campo, this.titulo, this.unidad, this.color, this.dec, this.icono);
}

const _series = [
  _Serie('hr', 'Pulso', 'bpm', Pal.pulso, 0, Icons.favorite_rounded),
  _Serie('spo2', 'Oxígeno', '%', Pal.oxigeno, 0, Icons.water_drop_rounded),
  _Serie('temp', 'Temperatura', '°C', Pal.temp, 1, Icons.thermostat_rounded),
  _Serie('mov', 'Movimiento', 'mg', Pal.mov, 0, Icons.bolt_rounded),
  _Serie('bat', 'Batería', '%', Pal.bateria, 0, Icons.battery_5_bar_rounded),
];

class TendenciasScreen extends StatefulWidget {
  const TendenciasScreen({super.key});
  @override
  State<TendenciasScreen> createState() => _TendenciasScreenState();
}

DateTime _inicioDia(DateTime d) => DateTime(d.year, d.month, d.day);

class _TendenciasScreenState extends State<TendenciasScreen> {
  static const _rangos = {'1H': 1.0, '6H': 6.0, '24H': 24.0, '7D': 168.0, '30D': 720.0, 'Día': 24.0};
  String _rango = '6H';
  DateTime _dia = _inicioDia(DateTime.now());
  Set<String> _ocultas = {};
  List<Map<String, dynamic>>? _pts;
  double _x0 = 0, _x1 = 0; // inicio y fin de la gráfica (epoch en segundos)
  String? _error;
  int _pedido = 0; // descarta respuestas viejas si cambias de filtro rápido

  @override
  void initState() {
    super.initState();
    config.addListener(_cargar);
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() => _ocultas = (p.getStringList('graficas_ocultas') ?? []).toSet());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  @override
  void dispose() {
    config.removeListener(_cargar);
    super.dispose();
  }

  bool get _esHoy => _dia == _inicioDia(DateTime.now());

  Future<void> _cargar() async {
    if (!mounted) return;
    final n = ++_pedido;
    final porDia = _rango == 'Día';
    final ahora = DateTime.now();
    final desde = porDia ? _dia : ahora.subtract(Duration(minutes: (_rangos[_rango]! * 60).round()));
    final hasta = porDia ? DateTime(_dia.year, _dia.month, _dia.day + 1) : ahora;
    setState(() => _pts = null);
    try {
      final p = await Api.history(_rangos[_rango]!, desde: porDia ? desde : null, hasta: porDia ? hasta : null);
      if (!mounted || n != _pedido) return;
      setState(() {
        _pts = p;
        _x0 = desde.millisecondsSinceEpoch / 1000;
        _x1 = hasta.millisecondsSinceEpoch / 1000;
        _error = null;
      });
    } catch (e) {
      if (!mounted || n != _pedido) return;
      setState(() => _error = e.toString());
    }
  }

  void _moverDia(int dias) {
    final d = DateTime(_dia.year, _dia.month, _dia.day + dias);
    if (d.isAfter(DateTime.now())) return;
    setState(() => _dia = d);
    _cargar();
  }

  Future<void> _abrirCalendario() async {
    final d = await elegirDia(context, _dia);
    if (d == null || !mounted) return;
    setState(() => _dia = _inicioDia(d));
    _cargar();
  }

  Future<void> _guardarOcultas() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('graficas_ocultas', _ocultas.toList());
  }

  void _elegirGraficas() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Pal.fondo,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setHoja) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Gráficas que quieres ver', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  color: Pal.tarjeta,
                  child: Column(children: [
                    for (var i = 0; i < _series.length; i++) ...[
                      if (i > 0) const Padding(padding: EdgeInsets.only(left: 52), child: Divider()),
                      ListTile(
                        leading: Icon(_series[i].icono, color: _series[i].color),
                        title: Text(_series[i].titulo),
                        trailing: _ocultas.contains(_series[i].campo)
                            ? null
                            : const Icon(Icons.check_rounded, color: Pal.marca),
                        onTap: () {
                          final c = _series[i].campo;
                          setState(() => _ocultas.contains(c) ? _ocultas.remove(c) : _ocultas.add(c));
                          setHoja(() {});
                          _guardarOcultas();
                        },
                      ),
                    ],
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _navegadorDia(List<Map<String, dynamic>>? pts) {
    final e = etiquetaDia(_dia);
    final f = fechaLarga(_dia);
    final titulo = (e == 'Hoy' || e == 'Ayer') ? '$e, $f' : f[0].toUpperCase() + f.substring(1);
    final pasos = pts?.fold<num>(0, (a, p) => a + ((p['steps'] as num?) ?? 0)) ?? 0;
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Row(children: [
        IconButton(
            onPressed: () => _moverDia(-1),
            icon: const Icon(Icons.chevron_left_rounded, color: Pal.marca, size: 28)),
        Expanded(
          child: GestureDetector(
            onTap: _abrirCalendario,
            behavior: HitTestBehavior.opaque,
            child: Column(children: [
              Text(titulo,
                  textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(pts == null ? 'Toca para elegir otro día' : '${miles(pasos)} pasos · toca para elegir otro día',
                  style: const TextStyle(fontSize: 12, color: Pal.texto2)),
            ]),
          ),
        ),
        IconButton(
            onPressed: _esHoy ? null : () => _moverDia(1),
            icon: Icon(Icons.chevron_right_rounded, color: _esHoy ? Pal.texto3 : Pal.marca, size: 28)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pts = _pts;
    final visibles = _series.where((s) => !_ocultas.contains(s.campo)).toList();
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([_cargar(), monitor.refrescar(todo: true)]);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            const TituloPantalla('Tendencias'),
            const SizedBox(height: 14),
            ListenableBuilder(
              listenable: monitor,
              builder: (_, __) => monitor.semana == null
                  ? const SizedBox.shrink()
                  : _PasosPanel(semana: monitor.semana!),
            ),
            Seccion('Signos',
                accion: TextButton.icon(
                  onPressed: _elegirGraficas,
                  style: TextButton.styleFrom(foregroundColor: Pal.marca, padding: EdgeInsets.zero),
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: Text(visibles.length == _series.length
                      ? 'Elegir gráficas'
                      : '${visibles.length} de ${_series.length} gráficas'),
                )),
            Segmentos(
              opciones: _rangos.keys.toList(),
              actual: _rango,
              onCambio: (v) {
                setState(() => _rango = v);
                _cargar();
              },
            ),
            const SizedBox(height: 12),
            if (_rango == 'Día') ...[_navegadorDia(pts), const SizedBox(height: 12)],
            if (_error != null) AvisoError(_error!),
            if (pts == null && _error == null)
              const Padding(
                  padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
            if (pts != null && pts.isEmpty)
              Vacio(
                icono: Icons.show_chart_rounded,
                titulo: _rango == 'Día' ? 'Sin datos ese día' : 'Sin datos en este rango',
                texto: _rango == 'Día'
                    ? 'La pulsera no mandó lecturas ese día. Prueba con otro.'
                    : 'Prende la pulsera y espera alrededor de un minuto.',
              ),
            if (pts != null && pts.isNotEmpty && visibles.isEmpty)
              const Vacio(
                icono: Icons.tune_rounded,
                titulo: 'Ninguna gráfica elegida',
                texto: 'Toca "Elegir gráficas" para mostrar al menos una.',
              ),
            if (pts != null && pts.isNotEmpty)
              for (final s in visibles) _Grafica(serie: s, pts: pts, x0: _x0, x1: _x1),
          ],
        ),
      ),
    );
  }
}

/// Barras de pasos por día (7 o 30 días) con línea de meta.
class _PasosPanel extends StatefulWidget {
  final Map<String, dynamic> semana;
  const _PasosPanel({required this.semana});
  @override
  State<_PasosPanel> createState() => _PasosPanelState();
}

class _PasosPanelState extends State<_PasosPanel> {
  String _periodo = '7 días';
  Map<String, dynamic>? _mes;

  Future<void> _cambiar(String v) async {
    setState(() => _periodo = v);
    if (v == '30 días') {
      try {
        final m = await Api.steps(days: 30);
        if (mounted) setState(() => _mes = m);
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final datos = _periodo == '30 días' && _mes != null ? _mes! : widget.semana;
    final dias = (datos['days'] as List).cast<Map>();
    final n = dias.length;
    final meta = (datos['goal'] as num?)?.toDouble() ?? 8000;
    final valores = dias.map((d) => (d['steps'] as num).toDouble()).toList();
    final total = valores.fold<double>(0, (a, b) => a + b);
    final prom = valores.isEmpty ? 0 : total / valores.length;
    final cumplidos = valores.where((v) => v >= meta).length;
    final maxY = math.max(meta * 1.15, valores.fold<double>(0, math.max) * 1.1);

    return Panel(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.directions_walk_rounded, size: 18, color: Pal.pasos),
          const SizedBox(width: 6),
          const Text('Pasos', style: TextStyle(fontWeight: FontWeight.w600, color: Pal.pasos)),
          const Spacer(),
          MenuFiltro(opciones: const ['7 días', '30 días'], actual: _periodo, onCambio: _cambiar),
        ]),
        const SizedBox(height: 4),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          ValorGrande(miles(prom), 'pasos al día en promedio', tam: 28),
        ]),
        const SizedBox(height: 4),
        Row(children: [
          Container(width: 14, height: 0, decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Pal.texto2, width: 1.5)))),
          const SizedBox(width: 6),
          Text('Meta ${miles(meta)} pasos',
              style: const TextStyle(color: Pal.texto2, fontSize: 12, fontWeight: FontWeight.w600)),
          const Spacer(),
          Text('Cumplida $cumplidos de $n · total ${miles(total)}',
              style: const TextStyle(color: Pal.texto2, fontSize: 12)),
        ]),
        const SizedBox(height: 14),
        SizedBox(
          height: 150,
          child: BarChart(
            BarChartData(
              maxY: maxY,
              minY: 0,
              alignment: BarChartAlignment.spaceAround,
              borderData: FlBorderData(show: false),
              gridData: const FlGridData(show: false),
              extraLinesData: ExtraLinesData(horizontalLines: [
                HorizontalLine(y: meta, color: Pal.texto2, strokeWidth: 1, dashArray: [4, 4]),
              ]),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 22,
                    getTitlesWidget: (v, _) {
                      final i = v.toInt();
                      if (i < 0 || i >= n) return const SizedBox.shrink();
                      final esHoy = i == n - 1;
                      final fecha = DateTime.parse(dias[i]['date'] as String);
                      // 7 días: inicial (L M M...); 30 días: número del día cada 5
                      if (n > 7 && (n - 1 - i) % 5 != 0) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(n > 7 ? '${fecha.day}' : inicialDia(fecha),
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: esHoy ? FontWeight.w700 : FontWeight.w400,
                                color: esHoy ? Pal.texto : Pal.texto2)),
                      );
                    },
                  ),
                ),
              ),
              barTouchData: BarTouchData(
                touchTooltipData: BarTouchTooltipData(
                  getTooltipColor: (_) => Pal.texto,
                  getTooltipItem: (g, _, r, __) {
                    final f = DateTime.parse(dias[g.x]['date'] as String);
                    return BarTooltipItem(
                      '${miles(r.toY)} pasos\n',
                      const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12),
                      children: [
                        TextSpan(
                            text: etiquetaDia(f),
                            style: const TextStyle(color: Color(0xFFD1D1D6), fontWeight: FontWeight.w500, fontSize: 11)),
                      ],
                    );
                  },
                ),
              ),
              barGroups: [
                for (var i = 0; i < n; i++)
                  BarChartGroupData(x: i, barRods: [
                    BarChartRodData(
                      toY: valores[i],
                      width: n > 7 ? 6 : 16,
                      borderRadius: BorderRadius.circular(n > 7 ? 2 : 4),
                      color: valores[i] >= meta ? Pal.pasos : Pal.pasos.withAlpha(90),
                    ),
                  ]),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}

class _Grafica extends StatelessWidget {
  final _Serie serie;
  final List<Map<String, dynamic>> pts;
  final double x0, x1; // inicio y fin del eje X (epoch en segundos)
  const _Grafica({required this.serie, required this.pts, required this.x0, required this.x1});

  @override
  Widget build(BuildContext context) {
    final ahora = x1;
    final horas = (x1 - x0) / 3600;

    // Huecos (nullSpot) cuando falta el dato o hay un salto grande en el tiempo.
    final spots = <FlSpot>[];
    double? ultimoT;
    final paso = pts.length > 1
        ? ((pts.last['t'] as num) - (pts.first['t'] as num)) / (pts.length - 1)
        : 60.0;
    final valores = <double>[];
    for (final p in pts) {
      final t = (p['t'] as num).toDouble();
      final v = (p[serie.campo] as num?)?.toDouble();
      if (ultimoT != null && t - ultimoT > paso * 3 + 120) spots.add(FlSpot.nullSpot);
      if (v == null) {
        spots.add(FlSpot.nullSpot);
      } else {
        spots.add(FlSpot(t, v));
        valores.add(v);
      }
      ultimoT = t;
    }
    while (spots.isNotEmpty && spots.first.isNull()) {
      spots.removeAt(0);
    }

    final encabezado = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(serie.icono, size: 17, color: serie.color),
      const SizedBox(width: 6),
      Text(serie.titulo, style: TextStyle(fontWeight: FontWeight.w600, color: serie.color)),
      const Spacer(),
    ]);

    if (valores.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            encabezado,
            const SizedBox(height: 10),
            Text('Sin datos de ${serie.titulo.toLowerCase()} en este rango',
                style: const TextStyle(color: Pal.texto2, fontSize: 14)),
          ]),
        ),
      );
    }

    final lo = valores.reduce(math.min);
    final hi = valores.reduce(math.max);
    final prom = valores.reduce((a, b) => a + b) / valores.length;
    var minY = lo, maxY = hi;
    final margen = ((maxY - minY) * 0.2).clamp(1.0, double.infinity);
    minY = (minY - margen).floorToDouble();
    maxY = (maxY + margen).ceilToDouble();
    if (serie.campo == 'spo2' || serie.campo == 'bat') maxY = maxY.clamp(0.0, 100.0);
    if (serie.campo == 'mov' || serie.campo == 'bat') minY = minY.clamp(0.0, double.infinity);
    final rangoX = ahora - x0;

    String f(double v) => v.toStringAsFixed(serie.dec);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          encabezado,
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            ValorGrande(f(valores.last), serie.unidad, tam: 28),
            const Spacer(),
            _MiniStat('Mín', f(lo)),
            const SizedBox(width: 14),
            _MiniStat('Prom', f(prom)),
            const SizedBox(width: 14),
            _MiniStat('Máx', f(hi)),
          ]),
          const SizedBox(height: 14),
          SizedBox(
            height: 140,
            child: LineChart(
              LineChartData(
                minX: x0,
                maxX: ahora,
                minY: minY,
                maxY: maxY,
                clipData: const FlClipData.all(),
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  getDrawingHorizontalLine: (_) => const FlLine(color: Pal.borde, strokeWidth: 0.8),
                ),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 34,
                      getTitlesWidget: (v, meta) {
                        if (v == meta.min || v == meta.max) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text(v.toStringAsFixed(serie.dec == 1 && (maxY - minY) < 5 ? 1 : 0),
                              style: const TextStyle(fontSize: 10, color: Pal.texto3)),
                        );
                      },
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      interval: rangoX / 4,
                      getTitlesWidget: (v, meta) {
                        if (v == meta.min || v == meta.max) return const SizedBox.shrink();
                        final etiqueta = horas > 24 ? fechaHora(v).split(' ').take(2).join(' ') : hora(v);
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(etiqueta, style: const TextStyle(fontSize: 10, color: Pal.texto3)),
                        );
                      },
                    ),
                  ),
                ),
                extraLinesData: ExtraLinesData(horizontalLines: [
                  HorizontalLine(y: prom, color: serie.color.withAlpha(90), strokeWidth: 1, dashArray: [3, 4]),
                ]),
                lineTouchData: LineTouchData(
                  getTouchedSpotIndicator: (bar, idx) => idx
                      .map((_) => TouchedSpotIndicatorData(
                            FlLine(color: serie.color.withAlpha(120), strokeWidth: 1),
                            FlDotData(
                              getDotPainter: (_, __, ___, ____) => FlDotCirclePainter(
                                  radius: 4, color: serie.color, strokeWidth: 2, strokeColor: Colors.white),
                            ),
                          ))
                      .toList(),
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipColor: (_) => Pal.texto,
                    getTooltipItems: (toques) => toques
                        .map((s) => LineTooltipItem(
                              '${s.y.toStringAsFixed(serie.dec)} ${serie.unidad}\n',
                              const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                              children: [
                                TextSpan(
                                    text: horas > 24 ? fechaHora(s.x) : hora(s.x),
                                    style: const TextStyle(
                                        color: Color(0xFFD1D1D6), fontWeight: FontWeight.w500, fontSize: 11)),
                              ],
                            ))
                        .toList(),
                  ),
                ),
                lineBarsData: [
                  LineChartBarData(
                    spots: spots,
                    isCurved: true,
                    preventCurveOverShooting: true,
                    color: serie.color,
                    barWidth: 2,
                    isStrokeCapRound: true,
                    dotData: FlDotData(show: valores.length < 3),
                    belowBarData: BarAreaData(show: false),
                  ),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String t, v;
  const _MiniStat(this.t, this.v);
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text(t, style: const TextStyle(fontSize: 12, color: Pal.texto2)),
        Text(v, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, fontFeatures: tabular)),
      ]);
}
