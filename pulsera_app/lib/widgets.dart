import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme.dart';

/// Anillo de progreso de un solo color (como los anillos de Actividad).
class Anillo extends StatelessWidget {
  final double progreso; // 0..1 (puede pasar de 1)
  final double tam;
  final double grosor;
  final Color color;
  final Widget? centro;
  const Anillo({
    super.key,
    required this.progreso,
    this.tam = 140,
    this.grosor = 14,
    this.color = Pal.pasos,
    this.centro,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        width: tam,
        height: tam,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: progreso),
          duration: const Duration(milliseconds: 900),
          curve: Curves.easeOutCubic,
          builder: (_, v, hijo) => CustomPaint(painter: _AnilloPainter(v, grosor, color), child: hijo),
          child: Center(child: centro),
        ),
      );
}

class _AnilloPainter extends CustomPainter {
  final double v, grosor;
  final Color color;
  _AnilloPainter(this.v, this.grosor, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = (size.shortestSide - grosor) / 2;
    final rect = Rect.fromCircle(center: c, radius: r);
    final trazo = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = grosor
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(c, r, Paint()
      ..color = color.withAlpha(38)
      ..style = PaintingStyle.stroke
      ..strokeWidth = grosor);
    if (v <= 0.001) return;
    canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * math.min(v, 0.9999), false, trazo..color = color);
    if (v > 1) {
      // segunda vuelta un poco más oscura
      final hsl = HSLColor.fromColor(color);
      canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * math.min(v - 1, 0.9999), false,
          trazo..color = hsl.withLightness((hsl.lightness - 0.12).clamp(0, 1)).toColor());
    }
  }

  @override
  bool shouldRepaint(_AnilloPainter o) => o.v != v || o.color != color;
}

/// Mini-gráfica de línea (sin relleno) para las tarjetas de signos.
class Sparkline extends StatelessWidget {
  final List<double?> valores;
  final Color color;
  final double alto;
  const Sparkline({super.key, required this.valores, required this.color, this.alto = 30});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: alto,
        width: double.infinity,
        child: CustomPaint(painter: _SparkPainter(valores, color)),
      );
}

class _SparkPainter extends CustomPainter {
  final List<double?> vs;
  final Color color;
  _SparkPainter(this.vs, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final validos = vs.whereType<double>().toList();
    if (validos.length < 2) {
      final y = size.height * 0.6;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), Paint()
        ..color = Pal.borde
        ..strokeWidth = 1.2);
      return;
    }
    var lo = validos.reduce(math.min), hi = validos.reduce(math.max);
    if (hi - lo < 1e-6) {
      lo -= 1;
      hi += 1;
    }
    final n = vs.length;
    final linea = Path();
    var abierto = false;
    Offset? ultimo;
    for (var i = 0; i < n; i++) {
      final v = vs[i];
      if (v == null) continue;
      final p = Offset(n == 1 ? 0 : i / (n - 1) * size.width,
          size.height - 2 - (v - lo) / (hi - lo) * (size.height - 4));
      abierto ? linea.lineTo(p.dx, p.dy) : linea.moveTo(p.dx, p.dy);
      abierto = true;
      ultimo = p;
    }
    canvas.drawPath(linea, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeJoin = StrokeJoin.round);
    if (ultimo != null) canvas.drawCircle(ultimo, 2.8, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SparkPainter o) => o.vs != vs || o.color != color;
}

/// Icono que late al ritmo del pulso.
class Latido extends StatefulWidget {
  final int? bpm;
  final double tam;
  final Color color;
  const Latido({super.key, this.bpm, this.tam = 16, this.color = Pal.pulso});
  @override
  State<Latido> createState() => _LatidoState();
}

class _LatidoState extends State<Latido> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    _configurar();
  }

  @override
  void didUpdateWidget(Latido old) {
    super.didUpdateWidget(old);
    if (old.bpm != widget.bpm) _configurar();
  }

  void _configurar() {
    final bpm = widget.bpm;
    if (bpm == null || bpm < 30) {
      _c.stop();
      _c.value = 0;
      return;
    }
    _c.duration = Duration(milliseconds: (60000 / bpm.clamp(30, 200)).round());
    _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, __) {
          final t = _c.value;
          final s = t < 0.14 ? 1 + 0.16 * math.sin(t / 0.14 * math.pi) : 1.0;
          return Transform.scale(scale: s, child: Icon(Icons.favorite, size: widget.tam, color: widget.color));
        },
      );
}

/// Valor grande + unidad, con números tabulares.
class ValorGrande extends StatelessWidget {
  final String valor;
  final String unidad;
  final double tam;
  final Color color;
  const ValorGrande(this.valor, this.unidad, {super.key, this.tam = 30, this.color = Pal.texto});
  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(valor,
              style: TextStyle(
                  fontSize: tam,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.5,
                  height: 1.1,
                  color: color,
                  fontFeatures: tabular)),
          if (unidad.isNotEmpty) ...[
            const SizedBox(width: 3),
            Text(unidad, style: TextStyle(fontSize: tam * 0.5, fontWeight: FontWeight.w500, color: Pal.texto2)),
          ],
        ],
      );
}

/// Estado vacío con icono.
class Vacio extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final String? texto;
  final Color color;
  const Vacio({super.key, required this.icono, required this.titulo, this.texto, this.color = Pal.texto3});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
        child: Column(children: [
          Icon(icono, size: 44, color: color),
          const SizedBox(height: 12),
          Text(titulo, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          if (texto != null) ...[
            const SizedBox(height: 6),
            Text(texto!, textAlign: TextAlign.center, style: const TextStyle(color: Pal.texto2, height: 1.35)),
          ],
        ]),
      );
}

/// Aviso de error compacto.
class AvisoError extends StatelessWidget {
  final String texto;
  const AvisoError(this.texto, {super.key});
  @override
  Widget build(BuildContext context) => Panel(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          const Icon(Icons.wifi_off_rounded, color: Pal.alerta, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(texto, style: const TextStyle(fontSize: 14))),
        ]),
      );
}

/// Casilla redonda tipo Recordatorios.
class Casilla extends StatelessWidget {
  final bool marcada;
  final Color color;
  final VoidCallback onTap;
  const Casilla({super.key, required this.marcada, required this.onTap, this.color = Pal.marca});
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: marcada ? color : Colors.transparent,
              border: Border.all(color: marcada ? color : Pal.texto3, width: 1.6),
            ),
            child: marcada ? const Icon(Icons.check_rounded, size: 16, color: Colors.white) : null,
          ),
        ),
      );
}
