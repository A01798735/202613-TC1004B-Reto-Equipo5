// Algunas tarjetas leen el monitor directamente y NO deben ser const (si no, no se redibujan).
// ignore_for_file: prefer_const_constructors_in_immutables
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../monitor.dart';
import '../notificaciones.dart';
import '../theme.dart';
import '../util.dart';
import 'alarmas.dart';

class AjustesScreen extends StatefulWidget {
  const AjustesScreen({super.key});
  @override
  State<AjustesScreen> createState() => _AjustesScreenState();
}

class _AjustesScreenState extends State<AjustesScreen> {
  late final _url = TextEditingController(text: config.baseUrl);
  late final _token = TextEditingController(text: config.token);
  bool _verToken = false;
  String? _resultado;
  bool _ok = false;
  bool _probando = false;
  late int _meta = monitor.metaPasos;
  bool _guardandoMeta = false;
  String? _ntfyTopic;
  String? _ntfyServer;

  @override
  void initState() {
    super.initState();
    Api.notifyInfo().then((d) {
      if (!mounted) return;
      setState(() {
        _ntfyTopic = d['topic'] as String?;
        _ntfyServer = d['server'] as String?;
      });
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  void _aviso(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _guardarYProbar() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _probando = true;
      _resultado = null;
    });
    await config.save(_url.text, _token.text);
    try {
      final h = await Api.health();
      await Api.status(); // también valida el token
      setState(() {
        _ok = true;
        _resultado = 'Conectado · IA: ${h['ia'] == true ? 'sí' : 'no'} · Avisos ntfy: ${h['ntfy'] == true ? 'sí' : 'no'}';
      });
    } catch (e) {
      setState(() {
        _ok = false;
        _resultado = e.toString();
      });
    } finally {
      setState(() => _probando = false);
    }
  }

  Future<void> _restaurar() async {
    _url.text = AppConfig.defaultUrl;
    _token.text = AppConfig.defaultToken;
    await _guardarYProbar();
  }

  Future<void> _guardarMeta() async {
    setState(() => _guardandoMeta = true);
    try {
      await monitor.cambiarMeta(_meta);
      _aviso('Meta guardada: ${miles(_meta)} pasos');
    } catch (e) {
      _aviso(e.toString());
    } finally {
      if (mounted) setState(() => _guardandoMeta = false);
    }
  }

  Future<void> _probarNotificacion() async {
    final ok = await Notificaciones.pedirPermiso();
    if (!ok) {
      _aviso('Activa las notificaciones de "Pulsera IA" en Ajustes del iPhone > Notificaciones.');
      return;
    }
    await Notificaciones.mostrar(999999, 'Notificación de prueba', 'Así se verán las alertas de tu pulsera.');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Pal.fondo,
        surfaceTintColor: Colors.transparent,
        title: const Text('Ajustes', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: ListenableBuilder(
        listenable: monitor,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
          children: [
            // ---------------- Notificaciones
            const Seccion('Notificaciones'),
            Panel(
              padding: EdgeInsets.zero,
              child: Column(children: [
                _Interruptor(
                  icono: Icons.warning_rounded,
                  color: Pal.alerta,
                  titulo: 'Alertas de salud y caídas',
                  sub: 'Caídas, pulso, oxígeno, batería y metas',
                  valor: monitor.notifAlertas,
                  onCambio: (v) {
                    monitor.setNotif(alertas: v);
                    if (v) Notificaciones.pedirPermiso();
                  },
                ),
                const Padding(padding: EdgeInsets.only(left: 60), child: Divider()),
                _Interruptor(
                  icono: Icons.auto_awesome_rounded,
                  color: Pal.marca,
                  titulo: 'Respuestas del asistente',
                  sub: 'Cuando la IA contesta lo que preguntaste',
                  valor: monitor.notifIA,
                  onCambio: (v) {
                    monitor.setNotif(ia: v);
                    if (v) Notificaciones.pedirPermiso();
                  },
                ),
                const Padding(padding: EdgeInsets.only(left: 60), child: Divider()),
                _Fila(
                  icono: Icons.history_rounded,
                  color: Pal.alerta,
                  titulo: 'Historial de alarmas',
                  onTap: () => Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => const AlarmasScreen())),
                ),
                const Padding(padding: EdgeInsets.only(left: 60), child: Divider()),
                _Fila(
                  icono: Icons.notifications_active_rounded,
                  color: Pal.aviso,
                  titulo: 'Enviar notificación de prueba',
                  onTap: _probarNotificacion,
                ),
              ]),
            ),
            const SizedBox(height: 12),
            _EstadoPush(),
            const SizedBox(height: 12),
            _TarjetaNtfy(topic: _ntfyTopic, server: _ntfyServer, onCopiado: () => _aviso('Tema copiado')),

            // ---------------- Actividad
            const Seccion('Actividad'),
            Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Row(children: [
                  Icon(Icons.flag_rounded, color: Pal.pasos, size: 20),
                  SizedBox(width: 8),
                  Text('Meta diaria de pasos', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                ]),
                const SizedBox(height: 14),
                Row(children: [
                  _BotonRedondo(Icons.remove_rounded,
                      () => setState(() => _meta = (_meta - 500).clamp(500, 100000))),
                  Expanded(
                    child: Column(children: [
                      Text(miles(_meta),
                          style: const TextStyle(
                              fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -0.6, fontFeatures: tabular)),
                      const Text('pasos al día', style: TextStyle(color: Pal.texto2, fontSize: 13)),
                    ]),
                  ),
                  _BotonRedondo(Icons.add_rounded,
                      () => setState(() => _meta = (_meta + 500).clamp(500, 100000))),
                ]),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: _guardandoMeta || _meta == monitor.metaPasos ? null : _guardarMeta,
                  child: Text(_guardandoMeta ? 'Guardando…' : 'Guardar meta'),
                ),
              ]),
            ),

            // ---------------- Servidor
            const Seccion('Servidor'),
            Panel(
              child: Column(children: [
                TextField(
                  controller: _url,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Dirección del servidor'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _token,
                  obscureText: !_verToken,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Token (API_TOKEN)',
                    suffixIcon: IconButton(
                      icon: Icon(_verToken ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                          color: Pal.texto2),
                      onPressed: () => setState(() => _verToken = !_verToken),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: _probando ? null : _guardarYProbar,
                  icon: _probando
                      ? const SizedBox(
                          width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                      : const Icon(Icons.wifi_tethering_rounded),
                  label: const Text('Guardar y probar conexión'),
                ),
                TextButton(
                  onPressed: _probando ? null : _restaurar,
                  child: const Text('Restaurar valores de fábrica', style: TextStyle(color: Pal.texto2)),
                ),
                if (_resultado != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(_ok ? Icons.check_circle : Icons.error_outline, size: 18, color: _ok ? Pal.marca : Pal.alerta),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_resultado!, style: const TextStyle(fontSize: 14))),
                    ]),
                  ),
              ]),
            ),
            const SizedBox(height: 28),
            const Center(
              child: Text('Pulsera IA · Equipo 5 · TC1004B',
                  style: TextStyle(color: Pal.texto3, fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Interruptor extends StatelessWidget {
  final IconData icono;
  final Color color;
  final String titulo, sub;
  final bool valor;
  final ValueChanged<bool> onCambio;
  const _Interruptor({
    required this.icono,
    required this.color,
    required this.titulo,
    required this.sub,
    required this.valor,
    required this.onCambio,
  });
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(children: [
          _IconoCuadro(icono, color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(titulo, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
              Text(sub, style: const TextStyle(color: Pal.texto2, fontSize: 12.5)),
            ]),
          ),
          Switch(value: valor, onChanged: onCambio),
        ]),
      );
}

class _Fila extends StatelessWidget {
  final IconData icono;
  final Color color;
  final String titulo;
  final VoidCallback onTap;
  const _Fila({required this.icono, required this.color, required this.titulo, required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          child: Row(children: [
            _IconoCuadro(icono, color),
            const SizedBox(width: 12),
            Expanded(child: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15))),
            const Icon(Icons.chevron_right_rounded, color: Pal.texto3),
          ]),
        ),
      );
}

class _IconoCuadro extends StatelessWidget {
  final IconData icono;
  final Color color;
  const _IconoCuadro(this.icono, this.color);
  @override
  Widget build(BuildContext context) => Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7)),
        child: Icon(icono, size: 18, color: Colors.white),
      );
}

class _BotonRedondo extends StatelessWidget {
  final IconData icono;
  final VoidCallback onTap;
  const _BotonRedondo(this.icono, this.onTap);
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 46,
          height: 46,
          decoration: const BoxDecoration(color: Pal.tarjeta2, shape: BoxShape.circle),
          child: Icon(icono, color: Pal.pasos),
        ),
      );
}

/// Explica cómo recibir avisos con la app cerrada (ntfy).
class _TarjetaNtfy extends StatelessWidget {
  final String? topic, server;
  final VoidCallback onCopiado;
  const _TarjetaNtfy({this.topic, this.server, required this.onCopiado});

  @override
  Widget build(BuildContext context) => Panel(
        color: Pal.tarjeta,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            Icon(Icons.phonelink_ring_rounded, color: Pal.oxigeno, size: 20),
            SizedBox(width: 8),
            Expanded(
              child: Text('Avisos para familiares (ntfy)',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            ),
          ]),
          const SizedBox(height: 8),
          const Text(
            'Otra persona (un familiar o quien te cuide) puede recibir las caídas y alertas en su '
            'teléfono: que instale la app gratuita "ntfy" y se suscriba a este tema:',
            style: TextStyle(color: Pal.texto2, fontSize: 13, height: 1.35),
          ),
          const SizedBox(height: 12),
          if (topic == null)
            const Text('(El servidor aún no comparte el tema: actualízalo.)',
                style: TextStyle(color: Pal.texto3, fontSize: 12.5))
          else
            GestureDetector(
              onTap: () {
                Clipboard.setData(ClipboardData(text: topic!));
                onCopiado();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: Pal.tarjeta2, borderRadius: BorderRadius.circular(10)),
                child: Row(children: [
                  Expanded(
                    child: Text(topic!,
                        style: const TextStyle(fontSize: 13.5, color: Pal.texto)),
                  ),
                  const Icon(Icons.copy_rounded, size: 18, color: Pal.texto2),
                ]),
              ),
            ),
          if (server != null && !server!.contains('ntfy.sh')) ...[
            const SizedBox(height: 6),
            Text('Servidor: $server', style: const TextStyle(color: Pal.texto3, fontSize: 12)),
          ],
        ]),
      );
}

/// Estado de las notificaciones push de Apple (llegan aunque la app esté cerrada).
class _EstadoPush extends StatelessWidget {
  _EstadoPush(); // sin const: debe redibujarse cuando cambia el monitor

  @override
  Widget build(BuildContext context) {
    final (IconData icono, Color color, String titulo, String texto) = monitor.pushActivo
        ? (Icons.check_circle_rounded, Pal.marca, 'Push de Apple activas',
            'Las alertas y respuestas llegan al instante aunque la app esté cerrada. '
                'Las caídas llegan como aviso urgente.')
        : monitor.pushServidor == false
            ? (Icons.cloud_off_rounded, Pal.aviso, 'Push sin configurar en el servidor',
                'Faltan APNS_KEY, APNS_KEY_ID y APNS_TEAM_ID en el servidor. Mientras tanto, la app '
                    'avisa solo cuando está abierta.')
            : monitor.pushToken == null
                ? (Icons.hourglass_empty_rounded, Pal.texto2, 'Push no disponible',
                    monitor.pushError ??
                        'Este dispositivo no recibió token de Apple (en el simulador es normal).')
                : (Icons.sync_problem_rounded, Pal.aviso, 'Push pendiente',
                    'Este iPhone aún no se registra en el servidor (¿falta actualizarlo?).');
    return Panel(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icono, color: color, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titulo, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: color)),
            const SizedBox(height: 3),
            Text(texto, style: const TextStyle(color: Pal.texto2, fontSize: 13, height: 1.35)),
          ]),
        ),
      ]),
    );
  }
}
