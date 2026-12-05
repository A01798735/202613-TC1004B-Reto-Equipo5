import 'package:flutter/material.dart';

import '../bloqueo.dart';
import '../theme.dart';
import '../util.dart';

/// Bloqueo de redes con chip NFC: configurar (permiso, qué bloquear, chip) y escanear.
class BloqueoScreen extends StatefulWidget {
  const BloqueoScreen({super.key});
  @override
  State<BloqueoScreen> createState() => _BloqueoScreenState();
}

class _BloqueoScreenState extends State<BloqueoScreen> {
  @override
  void initState() {
    super.initState();
    bloqueo.cargar();
  }

  void _aviso(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _hacer(Future<String?> Function() accion) async {
    final error = await accion();
    if (error != null && mounted) _aviso(error);
  }

  Future<void> _emergencia() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('¿Desbloquear sin el chip?'),
        content: Text('Úsalo solo si de verdad lo necesitas. '
            'Llevas ${bloqueo.emergencias} desbloqueo(s) de emergencia.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            style: TextButton.styleFrom(foregroundColor: Pal.alerta),
            child: const Text('Desbloquear'),
          ),
        ],
      ),
    );
    if (ok == true) await _hacer(bloqueo.emergencia);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Pal.fondo,
        surfaceTintColor: Colors.transparent,
        title: const Text('Bloqueo de redes', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: ListenableBuilder(
        listenable: bloqueo,
        builder: (context, _) {
          final b = bloqueo;
          if (!b.soportado) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Text('El bloqueo de redes necesita un iPhone con iOS 16 o más nuevo.',
                  style: TextStyle(color: Pal.texto2, fontSize: 15)),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
            children: [
              _Estado(onEscanear: () => _hacer(b.escanear)),
              if (!b.nfc)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text('Este dispositivo no puede leer NFC (el simulador no tiene). Pruébalo en tu iPhone.',
                      style: TextStyle(color: Pal.aviso, fontSize: 13)),
                ),

              const Seccion('Configuración'),
              Panel(
                padding: EdgeInsets.zero,
                child: Column(children: [
                  _Paso(
                    numero: 1,
                    titulo: 'Permiso de Tiempo en pantalla',
                    detalle: b.autorizado ? 'Concedido' : 'Necesario para poder bloquear apps',
                    hecho: b.autorizado,
                    accion: b.autorizado ? null : 'Dar permiso',
                    onTap: b.autorizado ? null : () => _hacer(b.autorizar),
                  ),
                  const Padding(padding: EdgeInsets.only(left: 56), child: Divider()),
                  _Paso(
                    numero: 2,
                    titulo: 'Qué bloquear',
                    detalle: b.tieneSeleccion ? b.resumenSeleccion : 'Apps, categorías (como Redes sociales) o sitios',
                    hecho: b.tieneSeleccion,
                    accion: b.tieneSeleccion ? 'Cambiar' : 'Elegir',
                    onTap: b.autorizado ? () => _hacer(b.elegir) : null,
                  ),
                  const Padding(padding: EdgeInsets.only(left: 56), child: Divider()),
                  _Paso(
                    numero: 3,
                    titulo: 'Chip NFC',
                    detalle: b.chip ? 'Vinculado: solo este chip activa o quita el bloqueo' : 'Acerca tu chip una vez para vincularlo',
                    hecho: b.chip,
                    accion: b.chip ? 'Cambiar' : 'Vincular',
                    onTap: b.activo ? null : () => _hacer(b.vincular),
                  ),
                ]),
              ),
              if (b.activo && b.chip)
                const Padding(
                  padding: EdgeInsets.only(top: 8, left: 4),
                  child: Text('Para cambiar de chip, primero desbloquea.',
                      style: TextStyle(color: Pal.texto2, fontSize: 13)),
                ),

              const Seccion('Sin abrir la app'),
              Panel(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text(
                    'Haz que con solo acercar el iPhone al chip se active o se quite el bloqueo:',
                    style: TextStyle(fontSize: 15, height: 1.35),
                  ),
                  const SizedBox(height: 10),
                  for (final (i, t) in const [
                    'Abre la app Atajos → pestaña Automatización → Nueva automatización.',
                    'Elige NFC → Escanear y acerca tu chip. Ponle un nombre (por ejemplo, "Pulsera").',
                    'Marca "Ejecutar inmediatamente" → Siguiente.',
                    'Agrega la acción "Alternar bloqueo de redes" (de Pulsera IA) y guarda.',
                  ].indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(
                            width: 22,
                            child: Text('${i + 1}.',
                                style: const TextStyle(fontWeight: FontWeight.w600, color: Pal.marca))),
                        Expanded(child: Text(t, style: const TextStyle(fontSize: 14, height: 1.35))),
                      ]),
                    ),
                  const SizedBox(height: 4),
                  const Text(
                    'Ojo: el atajo también se puede correr a mano, así que es más cómodo pero menos estricto que escanear desde aquí.',
                    style: TextStyle(color: Pal.texto2, fontSize: 13, height: 1.3),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: b.abrirAtajos,
                    style: TextButton.styleFrom(foregroundColor: Pal.marca, padding: EdgeInsets.zero),
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    label: const Text('Abrir Atajos'),
                  ),
                ]),
              ),

              if (b.activo) ...[
                const Seccion('Emergencia'),
                Panel(
                  onTap: _emergencia,
                  child: Row(children: [
                    const Icon(Icons.lock_open_rounded, color: Pal.alerta),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Desbloquear sin el chip',
                            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: Pal.alerta)),
                        Text(b.emergencias == 0 ? 'Nunca lo has usado' : 'Usado ${b.emergencias} vez/veces',
                            style: const TextStyle(color: Pal.texto2, fontSize: 13)),
                      ]),
                    ),
                    const Icon(Icons.chevron_right_rounded, color: Pal.texto3),
                  ]),
                ),
              ],
              const SizedBox(height: 18),
              const Text(
                'El permiso se puede quitar en Ajustes del iPhone → Tiempo en pantalla. '
                'Las apps bloqueadas muestran la pantalla de "restringido" de iOS.',
                style: TextStyle(color: Pal.texto2, fontSize: 13, height: 1.35),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Tarjeta grande: estado y botón para escanear.
class _Estado extends StatelessWidget {
  final VoidCallback onEscanear;
  const _Estado({required this.onEscanear});

  @override
  Widget build(BuildContext context) {
    final b = bloqueo;
    final desde = b.desde;
    final color = b.activo ? Pal.marca : Pal.texto3;
    return Panel(
      child: Column(children: [
        const SizedBox(height: 6),
        Icon(b.activo ? Icons.lock_rounded : Icons.lock_open_rounded, size: 46, color: color),
        const SizedBox(height: 10),
        Text(b.activo ? 'Redes bloqueadas' : 'Redes libres',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          b.activo
              ? 'Desde ${desde == null ? '--' : hora(desde.millisecondsSinceEpoch / 1000)} · ${b.resumenSeleccion}'
              : b.listo
                  ? 'Acerca tu chip para bloquear ${b.resumenSeleccion.toLowerCase()}'
                  : 'Completa los 3 pasos de abajo',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Pal.texto2, fontSize: 14),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: FilledButton.icon(
            onPressed: b.listo && b.nfc && !b.trabajando ? onEscanear : null,
            style: FilledButton.styleFrom(
              backgroundColor: b.activo ? Pal.texto : Pal.marca,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.nfc_rounded),
            label: Text(b.activo ? 'Escanear chip para desbloquear' : 'Escanear chip para bloquear',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ),
      ]),
    );
  }
}

/// Un paso de la configuración: número (o palomita), título, detalle y acción.
class _Paso extends StatelessWidget {
  final int numero;
  final String titulo, detalle;
  final bool hecho;
  final String? accion;
  final VoidCallback? onTap;
  const _Paso({
    required this.numero,
    required this.titulo,
    required this.detalle,
    required this.hecho,
    this.accion,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: hecho ? Pal.marca : Pal.tarjeta2, shape: BoxShape.circle),
              child: hecho
                  ? const Icon(Icons.check_rounded, size: 18, color: Colors.white)
                  : Text('$numero', style: const TextStyle(fontWeight: FontWeight.w700, color: Pal.texto2)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(titulo, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                const SizedBox(height: 1),
                Text(detalle, style: const TextStyle(color: Pal.texto2, fontSize: 13, height: 1.3)),
              ]),
            ),
            if (accion != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(accion!,
                    style: TextStyle(
                        color: onTap == null ? Pal.texto3 : Pal.marca, fontWeight: FontWeight.w600, fontSize: 15)),
              ),
          ]),
        ),
      );
}
