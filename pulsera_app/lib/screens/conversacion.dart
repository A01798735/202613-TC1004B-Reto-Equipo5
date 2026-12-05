import 'package:flutter/material.dart';

import '../api.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets.dart';

class ConversacionScreen extends StatefulWidget {
  const ConversacionScreen({super.key});
  @override
  State<ConversacionScreen> createState() => _ConversacionScreenState();
}

class _ConversacionScreenState extends State<ConversacionScreen> {
  List<Map<String, dynamic>>? _msgs;
  String? _error;

  @override
  void initState() {
    super.initState();
    config.addListener(_cargar);
    _cargar();
  }

  @override
  void dispose() {
    config.removeListener(_cargar);
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final m = await Api.messages(limit: 100);
      if (!mounted) return;
      setState(() {
        _msgs = m;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  void _verRecuerdos() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Pal.fondo,
      builder: (_) => const _Recuerdos(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final msgs = _msgs;
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
            child: TituloPantalla('Asistente', acciones: [
              BotonIcono(Icons.bookmark_border_rounded, tooltip: 'Recuerdos', onTap: _verRecuerdos),
            ]),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _cargar,
              child: Builder(builder: (_) {
                if (_error != null && msgs == null) {
                  return ListView(padding: const EdgeInsets.all(16), children: [AvisoError(_error!)]);
                }
                if (msgs == null) return const Center(child: CircularProgressIndicator());
                if (msgs.isEmpty) {
                  return ListView(children: const [
                    Vacio(
                      icono: Icons.mic_none_rounded,
                      titulo: 'Habla con tu pulsera',
                      texto: 'Mantén presionado el botón de la pulsera, haz tu pregunta y suéltalo.',
                    ),
                  ]);
                }
                final lista = msgs.reversed.toList(); // más reciente abajo (lista invertida)
                return ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 20),
                  itemCount: lista.length,
                  itemBuilder: (_, i) {
                    final m = lista[i];
                    final anterior = i + 1 < lista.length ? lista[i + 1] : null; // más viejo
                    final t = m['ts'] as num?;
                    final t2 = anterior?['ts'] as num?;
                    final nuevoDia =
                        t != null && (t2 == null || etiquetaDia(fromTs(t)) != etiquetaDia(fromTs(t2)));
                    return Column(children: [
                      if (nuevoDia)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text('${etiquetaDia(fromTs(t))} ${hora(t)}',
                              style: const TextStyle(fontSize: 12, color: Pal.texto2)),
                        ),
                      _Burbuja(m: m),
                    ]);
                  },
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}

class _Burbuja extends StatelessWidget {
  final Map<String, dynamic> m;
  const _Burbuja({required this.m});
  @override
  Widget build(BuildContext context) {
    final yo = m['role'] == 'user';
    final texto = '${m['content'] ?? ''}'.trim();
    final vacio = texto.isEmpty;
    final pendiente = !yo && texto.startsWith('Anotado:');
    return Align(
      alignment: yo ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.76),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            color: yo ? Pal.marca : Pal.tarjeta,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (pendiente)
              const Padding(
                padding: EdgeInsets.only(bottom: 3),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.checklist_rounded, size: 14, color: Pal.marca),
                  SizedBox(width: 4),
                  Text('Pendientes', style: TextStyle(fontSize: 12, color: Pal.marca, fontWeight: FontWeight.w600)),
                ]),
              ),
            if (vacio)
              Text(yo ? 'No se escuchó nada' : '(sin respuesta)',
                  style: TextStyle(
                      color: yo ? Colors.white.withAlpha(200) : Pal.texto2,
                      fontSize: 15,
                      fontStyle: FontStyle.italic))
            else
              SelectableText(texto,
                  style: TextStyle(color: yo ? Colors.white : Pal.texto, fontSize: 16, height: 1.3)),
          ]),
        ),
      ),
    );
  }
}

class _Recuerdos extends StatefulWidget {
  const _Recuerdos();
  @override
  State<_Recuerdos> createState() => _RecuerdosState();
}

class _RecuerdosState extends State<_Recuerdos> {
  late final Future<List<Map<String, dynamic>>> _f = Api.memories();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.6,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Lo que la IA recuerda de ti', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 20)),
          const SizedBox(height: 4),
          const Text('Dile «recuerda que…» (por ejemplo, tu comida favorita) y lo guardará aquí. '
              'Para pendientes empieza con «recordar…».',
              style: TextStyle(color: Pal.texto2, height: 1.3)),
          const SizedBox(height: 12),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _f,
              builder: (_, snap) {
                if (snap.hasError) return AvisoError('${snap.error}');
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final r = snap.data!;
                if (r.isEmpty) {
                  return const Text('Aún no hay recuerdos guardados.', style: TextStyle(color: Pal.texto2));
                }
                return ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    color: Pal.tarjeta,
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: r.length,
                      separatorBuilder: (_, __) => const Padding(padding: EdgeInsets.only(left: 16), child: Divider()),
                      itemBuilder: (_, i) => Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${r[i]['text'] ?? ''}', style: const TextStyle(fontSize: 16)),
                          if (r[i]['ts'] != null)
                            Text(fechaHora(r[i]['ts'] as num), style: const TextStyle(color: Pal.texto2, fontSize: 13)),
                        ]),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}
