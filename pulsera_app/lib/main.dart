import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'api.dart';
import 'bloqueo.dart';
import 'monitor.dart';
import 'notificaciones.dart';
import 'screens/alertas.dart';
import 'screens/conversacion.dart';
import 'screens/hoy.dart';
import 'screens/pendientes.dart';
import 'screens/tendencias.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.dark);
  await config.load();
  await Notificaciones.init();
  monitor.iniciar();
  bloqueo.iniciar(); // bloqueo de redes con chip NFC
  runApp(const PulseraApp());
}

class PulseraApp extends StatelessWidget {
  const PulseraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Pulsera IA',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.light,
      theme: temaPulsera(),
      // Español para el calendario y los textos del sistema (Copiar, Pegar...)
      locale: const Locale('es', 'MX'),
      supportedLocales: const [Locale('es', 'MX'), Locale('es'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const Raiz(),
    );
  }
}

class Raiz extends StatefulWidget {
  const Raiz({super.key});
  @override
  State<Raiz> createState() => _RaizState();
}

class _RaizState extends State<Raiz> {
  @override
  void initState() {
    super.initState();
    pestana.addListener(_cambio);
    monitor.addListener(_alertasVistas);
    // Pide permiso de notificaciones al abrir (iOS solo lo pregunta una vez).
    WidgetsBinding.instance.addPostFrameCallback((_) => Notificaciones.pedirPermiso());
  }

  @override
  void dispose() {
    pestana.removeListener(_cambio);
    monitor.removeListener(_alertasVistas);
    super.dispose();
  }

  // Si llegan alertas mientras se ve la pestaña Alertas, cuentan como vistas.
  void _alertasVistas() {
    if (pestana.value == 3) monitor.marcarAlertasLeidas();
  }

  void _cambio() {
    if (pestana.value == 3) monitor.marcarAlertasLeidas();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: pestana.value,
        children: const [
          HoyScreen(),
          PendientesScreen(),
          TendenciasScreen(),
          AlertasScreen(),
          ConversacionScreen(),
        ],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Pal.borde, width: 0.6))),
        child: ListenableBuilder(
          listenable: monitor,
          builder: (_, __) {
            final n = monitor.noLeidas;
            return NavigationBar(
              selectedIndex: pestana.value,
              onDestinationSelected: (v) => pestana.value = v,
              destinations: [
                const NavigationDestination(
                    icon: Icon(Icons.favorite_border_rounded),
                    selectedIcon: Icon(Icons.favorite_rounded),
                    label: 'Hoy'),
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: monitor.pendientesHoy > 0,
                    backgroundColor: Pal.texto2,
                    label: Text('${monitor.pendientesHoy}'),
                    child: const Icon(Icons.checklist_rounded),
                  ),
                  label: 'Pendientes',
                ),
                const NavigationDestination(icon: Icon(Icons.show_chart_rounded), label: 'Tendencias'),
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: n > 0,
                    backgroundColor: Pal.alerta,
                    label: Text('$n'),
                    child: const Icon(Icons.notifications_none_rounded),
                  ),
                  selectedIcon: Badge(
                    isLabelVisible: n > 0,
                    backgroundColor: Pal.alerta,
                    label: Text('$n'),
                    child: const Icon(Icons.notifications_rounded),
                  ),
                  label: 'Alertas',
                ),
                const NavigationDestination(
                    icon: Icon(Icons.chat_bubble_outline_rounded),
                    selectedIcon: Icon(Icons.chat_bubble_rounded),
                    label: 'Asistente'),
              ],
            );
          },
        ),
      ),
    );
  }
}
