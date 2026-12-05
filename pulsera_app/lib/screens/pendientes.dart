import 'package:flutter/material.dart';

import '../api.dart';
import '../monitor.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets.dart';

/// Pendientes del día, hábitos permanentes y registro de lo que se hizo.
class PendientesScreen extends StatefulWidget {
  const PendientesScreen({super.key});
  @override
  State<PendientesScreen> createState() => _PendientesScreenState();
}

class _PendientesScreenState extends State<PendientesScreen> {
  String _vista = 'Hoy';
  final _nuevo = TextEditingController();
  final _foco = FocusNode();
  List<Map<String, dynamic>>? _registro;
  String? _errorRegistro;
  static const _periodosRegistro = {'Últimos 7 días': 7, 'Últimos 30 días': 30, 'Últimos 90 días': 90};
  static const _vistasRegistro = ['Pendientes y hábitos', 'Solo pendientes', 'Solo hábitos', 'Lo que faltó'];
  String _periodoRegistro = 'Últimos 30 días';
  String _verRegistro = 'Pendientes y hábitos';

  @override
  void dispose() {
    _nuevo.dispose();
    _foco.dispose();
    super.dispose();
  }

  void _aviso(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _agregar() async {
    final t = _nuevo.text.trim();
    if (t.isEmpty) return;
    _nuevo.clear();
    try {
      await Api.agregarTodo(t, habito: _vista == 'Hábitos');
      await monitor.cargarTodos();
      monitor.refrescar();
    } catch (e) {
      _aviso(e.toString());
    }
  }

  Future<void> _borrar(Map<String, dynamic> t) async {
    try {
      await Api.borrarTodo((t['id'] as num).toInt());
      await monitor.cargarTodos();
      monitor.refrescar();
    } catch (e) {
      _aviso(e.toString());
    }
  }

  Future<void> _aHoy(Map<String, dynamic> t) async {
    try {
      await Api.moverTodoAHoy((t['id'] as num).toInt());
      await monitor.cargarTodos();
      monitor.refrescar();
    } catch (e) {
      _aviso(e.toString());
    }
  }

  Future<void> _cargarRegistro() async {
    try {
      final r = await Api.historialTodos(dias: _periodosRegistro[_periodoRegistro]!);
      if (!mounted) return;
      setState(() {
        _registro = r;
        _errorRegistro = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorRegistro = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: monitor,
      builder: (context, _) {
        final t = monitor.todos;
        return SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: () async {
              await monitor.cargarTodos();
              if (_vista == 'Registro') await _cargarRegistro();
              monitor.refrescar();
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              children: [
                const TituloPantalla('Pendientes'),
                const SizedBox(height: 10),
                Segmentos(
                  opciones: const ['Hoy', 'Hábitos', 'Registro'],
                  actual: _vista,
                  onCambio: (v) {
                    setState(() => _vista = v);
                    if (v == 'Registro') _cargarRegistro();
                  },
                ),
                const SizedBox(height: 14),
                if (!monitor.todosDisponibles)
                  const Vacio(
                    icono: Icons.cloud_sync_outlined,
                    titulo: 'Falta actualizar el servidor',
                    texto: 'Los pendientes necesitan la versión nueva del servidor.',
                  )
                else if (t == null)
                  const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
                else if (_vista == 'Hoy')
                  ..._hoy(t)
                else if (_vista == 'Hábitos')
                  ..._habitos(t)
                else
                  ..._vistaRegistro(),
              ],
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------- Hoy
  List<Widget> _hoy(Map<String, dynamic> t) {
    final diarios = (t['daily'] as List).cast<Map<String, dynamic>>();
    final atrasados = (t['overdue'] as List).cast<Map<String, dynamic>>();
    final hechos = diarios.where((d) => d['done'] == true).length;
    return [
      if (diarios.isNotEmpty) ...[
        Text('$hechos de ${diarios.length} hechos', style: const TextStyle(color: Pal.texto2, fontSize: 14)),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: diarios.isEmpty ? 0 : hechos / diarios.length,
            minHeight: 5,
            backgroundColor: Pal.tarjeta2,
          ),
        ),
        const SizedBox(height: 14),
      ],
      _Lista(
        items: diarios,
        vacio: 'Nada pendiente para hoy',
        onToggle: monitor.toggleTodo,
        onBorrar: _borrar,
        pie: _CampoNuevo(controller: _nuevo, foco: _foco, hint: 'Nuevo pendiente', onEnviar: _agregar),
      ),
      if (atrasados.isNotEmpty) ...[
        const Seccion('De días anteriores'),
        _Lista(
          items: atrasados,
          onToggle: monitor.toggleTodo,
          onBorrar: _borrar,
          detalle: (d) => _diaCorto(d['day'] as String),
          accion: (d) => TextButton(onPressed: () => _aHoy(d), child: const Text('Pasar a hoy')),
        ),
      ],
      const SizedBox(height: 18),
      const _ConsejoVoz(),
    ];
  }

  // ---------------------------------------------------------------- Hábitos
  List<Widget> _habitos(Map<String, dynamic> t) {
    final habitos = (t['habits'] as List).cast<Map<String, dynamic>>();
    final hechos = habitos.where((h) => h['done'] == true).length;
    return [
      if (habitos.isNotEmpty) ...[
        Text('Hoy: $hechos de ${habitos.length}', style: const TextStyle(color: Pal.texto2, fontSize: 14)),
        const SizedBox(height: 10),
      ],
      _Lista(
        items: habitos,
        vacio: 'Aún no tienes hábitos',
        onToggle: monitor.toggleTodo,
        onBorrar: _borrar,
        detalle: (h) {
          final r = (h['streak'] as num?)?.toInt() ?? 0;
          return r == 0 ? null : '$r ${r == 1 ? 'día' : 'días'} seguidos';
        },
        pie: _CampoNuevo(controller: _nuevo, foco: _foco, hint: 'Nuevo hábito', onEnviar: _agregar),
      ),
      const SizedBox(height: 10),
      const Text('Los hábitos se repiten todos los días y se reinician a medianoche.',
          style: TextStyle(color: Pal.texto2, fontSize: 13)),
    ];
  }

  // ---------------------------------------------------------------- Registro
  List<Widget> _vistaRegistro() {
    final r = _registro;
    final filtros = Row(children: [
      MenuFiltro(
        opciones: _periodosRegistro.keys.toList(),
        actual: _periodoRegistro,
        icono: Icons.calendar_today_rounded,
        onCambio: (v) {
          setState(() {
            _periodoRegistro = v;
            _registro = null;
          });
          _cargarRegistro();
        },
      ),
      const Spacer(),
      MenuFiltro(
        opciones: _vistasRegistro,
        actual: _verRegistro,
        onCambio: (v) => setState(() => _verRegistro = v),
      ),
    ]);
    if (_errorRegistro != null) return [filtros, AvisoError(_errorRegistro!)];
    if (r == null) {
      return [filtros, const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))];
    }

    // Aplica el filtro de "qué ver" a cada día y quita los días que quedan vacíos.
    final verDiarios = _verRegistro != 'Solo hábitos';
    final verHabitos = _verRegistro != 'Solo pendientes';
    final soloFaltantes = _verRegistro == 'Lo que faltó';
    List<Map> filtra(List l) =>
        l.cast<Map>().where((it) => !soloFaltantes || it['done'] != true).toList();
    final dias = <Map<String, dynamic>>[];
    var dTot = 0, dHechos = 0, hTot = 0, hHechos = 0, diasCompletos = 0;
    for (final dia in r) {
      final diarios = (dia['daily'] as List).cast<Map>();
      final habitos = (dia['habits'] as List).cast<Map>();
      if (verDiarios) {
        dTot += diarios.length;
        dHechos += diarios.where((x) => x['done'] == true).length;
      }
      if (verHabitos) {
        hTot += habitos.length;
        hHechos += habitos.where((x) => x['done'] == true).length;
      }
      final d = {
        'date': dia['date'],
        'daily': verDiarios ? filtra(diarios) : <Map>[],
        'habits': verHabitos ? filtra(habitos) : <Map>[],
      };
      final todos = [...(verDiarios ? diarios : const []), ...(verHabitos ? habitos : const [])];
      if (todos.isNotEmpty && todos.every((x) => x['done'] == true)) diasCompletos++;
      if ((d['daily'] as List).isNotEmpty || (d['habits'] as List).isNotEmpty) dias.add(d);
    }

    String pct(int a, int b) => b == 0 ? '--' : '${(a * 100 / b).round()} %';
    final resumen = Panel(
      child: Row(children: [
        if (verDiarios)
          Expanded(child: _DatoRegistro('Pendientes', pct(dHechos, dTot), '$dHechos de $dTot hechos')),
        if (verHabitos)
          Expanded(child: _DatoRegistro('Hábitos', pct(hHechos, hTot), '$hHechos de $hTot cumplidos')),
        Expanded(child: _DatoRegistro('Días completos', '$diasCompletos', 'de ${r.length} con algo')),
      ]),
    );

    return [
      filtros,
      const SizedBox(height: 6),
      if (r.isNotEmpty) resumen,
      if (r.isEmpty)
        const Vacio(icono: Icons.history_rounded, titulo: 'Sin registro todavía')
      else if (dias.isEmpty)
        Vacio(
          icono: soloFaltantes ? Icons.celebration_outlined : Icons.history_rounded,
          titulo: soloFaltantes ? 'No faltó nada' : 'Nada con este filtro',
          texto: soloFaltantes ? 'Cumpliste todo en este periodo.' : 'Prueba con otro periodo.',
        )
      else
        for (final dia in dias) ...[
          Seccion(_tituloDia(dia['date'] as String)),
          _DiaRegistro(dia: dia, faltantes: soloFaltantes),
        ],
    ];
  }

  static String _diaCorto(String iso) {
    final d = DateTime.parse(iso);
    return etiquetaDia(d);
  }

  static String _tituloDia(String iso) {
    final d = DateTime.parse(iso);
    final e = etiquetaDia(d);
    if (e == 'Hoy' || e == 'Ayer') return e;
    final f = fechaLarga(d);
    return f[0].toUpperCase() + f.substring(1);
  }
}

/// Lista blanca con casillas (estilo Recordatorios). Deslizar a la izquierda = quitar.
class _Lista extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  final String? vacio;
  final void Function(Map<String, dynamic>) onToggle;
  final void Function(Map<String, dynamic>) onBorrar;
  final String? Function(Map<String, dynamic>)? detalle;
  final Widget Function(Map<String, dynamic>)? accion;
  final Widget? pie;
  const _Lista({
    required this.items,
    required this.onToggle,
    required this.onBorrar,
    this.vacio,
    this.detalle,
    this.accion,
    this.pie,
  });

  @override
  Widget build(BuildContext context) {
    final filas = <Widget>[];
    for (final it in items) {
      if (filas.isNotEmpty) filas.add(const Padding(padding: EdgeInsets.only(left: 50), child: Divider()));
      final hecho = it['done'] == true;
      final sub = detalle?.call(it);
      filas.add(Dismissible(
        key: ValueKey('todo-${it['id']}'),
        direction: DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          color: Pal.alerta,
          child: const Text('Quitar', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        ),
        onDismissed: (_) => onBorrar(it),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
          child: Row(children: [
            Casilla(marcada: hecho, onTap: () => onToggle(it)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${it['text']}',
                    style: TextStyle(
                      fontSize: 16,
                      color: hecho ? Pal.texto2 : Pal.texto,
                      decoration: hecho ? TextDecoration.lineThrough : null,
                      decorationColor: Pal.texto3,
                    )),
                if (sub != null) Text(sub, style: const TextStyle(fontSize: 13, color: Pal.texto2)),
              ]),
            ),
            if (accion != null) accion!(it),
          ]),
        ),
      ));
    }
    if (items.isEmpty && vacio != null) {
      filas.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Text(vacio!, style: const TextStyle(color: Pal.texto2, fontSize: 15)),
      ));
    }
    if (pie != null) {
      filas.add(const Divider());
      filas.add(pie!);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(color: Pal.tarjeta, child: Column(children: filas)),
    );
  }
}

class _CampoNuevo extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode foco;
  final String hint;
  final VoidCallback onEnviar;
  const _CampoNuevo({required this.controller, required this.foco, required this.hint, required this.onEnviar});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 2, 6, 2),
        child: Row(children: [
          const Icon(Icons.add_circle, color: Pal.marca, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: foco,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => onEnviar(),
              style: const TextStyle(fontSize: 16),
              decoration: InputDecoration(
                hintText: hint,
                filled: false,
                border: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
            ),
          ),
        ]),
      );
}

class _ConsejoVoz extends StatelessWidget {
  const _ConsejoVoz();
  @override
  Widget build(BuildContext context) => const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.mic_none_rounded, size: 18, color: Pal.texto2),
        SizedBox(width: 8),
        Expanded(
          child: Text(
            'Desde la pulsera: mantén el botón y di «recordar comprar leche» o '
            '«recordar tomar agua todos los días».',
            style: TextStyle(color: Pal.texto2, fontSize: 13, height: 1.35),
          ),
        ),
      ]);
}

/// Un día del registro: qué se hizo y qué no.
class _DiaRegistro extends StatelessWidget {
  final Map<String, dynamic> dia;
  final bool faltantes; // true = solo trae lo que no se hizo
  const _DiaRegistro({required this.dia, this.faltantes = false});

  @override
  Widget build(BuildContext context) {
    final diarios = (dia['daily'] as List).cast<Map>();
    final habitos = (dia['habits'] as List).cast<Map>();
    Widget fila(Map it) {
      final ok = it['done'] == true;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Icon(ok ? Icons.check_circle : Icons.radio_button_unchecked,
              size: 19, color: ok ? Pal.marca : Pal.texto3),
          const SizedBox(width: 10),
          Expanded(
            child: Text('${it['text']}', style: TextStyle(fontSize: 15, color: ok ? Pal.texto : Pal.texto2)),
          ),
        ]),
      );
    }

    final dHechos = diarios.where((d) => d['done'] == true).length;
    final hHechos = habitos.where((h) => h['done'] == true).length;
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          faltantes
              ? 'Faltó: ${[
                  if (diarios.isNotEmpty) diarios.length == 1 ? '1 pendiente' : '${diarios.length} pendientes',
                  if (habitos.isNotEmpty) habitos.length == 1 ? '1 hábito' : '${habitos.length} hábitos',
                ].join(' y ')}'
              : [
                  if (diarios.isNotEmpty) '$dHechos de ${diarios.length} pendientes',
                  if (habitos.isNotEmpty) '$hHechos de ${habitos.length} hábitos',
                ].join(' · '),
          style: const TextStyle(color: Pal.texto2, fontSize: 13),
        ),
        const SizedBox(height: 6),
        for (final d in diarios) fila(d),
        if (diarios.isNotEmpty && habitos.isNotEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Divider()),
        for (final h in habitos) fila(h),
      ]),
    );
  }
}

/// Un número del resumen del registro: "Pendientes 80 % / 8 de 10 hechos".
class _DatoRegistro extends StatelessWidget {
  final String titulo, valor, detalle;
  const _DatoRegistro(this.titulo, this.valor, this.detalle);
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(titulo, style: const TextStyle(fontSize: 13, color: Pal.texto2)),
        const SizedBox(height: 2),
        Text(valor, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, fontFeatures: tabular)),
        Text(detalle, style: const TextStyle(fontSize: 12, color: Pal.texto2)),
      ]);
}
