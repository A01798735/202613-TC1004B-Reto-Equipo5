import 'package:flutter/material.dart';

/// Sistema de diseño: claro, sobrio, colores sólidos (inspirado en Salud y Recordatorios de iOS).
class Pal {
  static const fondo = Color(0xFFF2F2F7);
  static const tarjeta = Color(0xFFFFFFFF);
  static const tarjeta2 = Color(0xFFEDEDF0); // campos, controles segmentados
  static const borde = Color(0xFFE3E3E8);
  static const texto = Color(0xFF1C1C1E);
  static const texto2 = Color(0xFF6E6E73);
  static const texto3 = Color(0xFFAEAEB2);

  static const marca = Color(0xFF0E7C66);  // verde petróleo
  static const pulso = Color(0xFFE0393E);
  static const oxigeno = Color(0xFF1E78D7);
  static const temp = Color(0xFFDD7700);
  static const pasos = Color(0xFF2E9E4F);
  static const mov = Color(0xFF7D4CDB);
  static const bateria = Color(0xFF2E9E4F);
  static const alerta = Color(0xFFD93025);
  static const aviso = Color(0xFFB7791F);
}

const tabular = [FontFeature.tabularFigures()];

ThemeData temaPulsera() {
  final base = ThemeData(
    brightness: Brightness.light,
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: Pal.marca).copyWith(
      primary: Pal.marca,
      onPrimary: Colors.white,
      surface: Pal.fondo,
      onSurface: Pal.texto,
      surfaceContainerHighest: Pal.tarjeta2,
      error: Pal.alerta,
    ),
    scaffoldBackgroundColor: Pal.fondo,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: Pal.texto, displayColor: Pal.texto),
    dividerTheme: const DividerThemeData(color: Pal.borde, thickness: 0.6, space: 0.6),
    appBarTheme: const AppBarTheme(
      backgroundColor: Pal.fondo,
      surfaceTintColor: Colors.transparent,
      foregroundColor: Pal.texto,
      elevation: 0,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Pal.tarjeta,
      indicatorColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      height: 62,
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            color: s.contains(WidgetState.selected) ? Pal.marca : Pal.texto2,
          )),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            size: 25,
            color: s.contains(WidgetState.selected) ? Pal.marca : Pal.texto2,
          )),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: Pal.tarjeta2,
      border: UnderlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)), borderSide: BorderSide.none),
      focusedBorder: UnderlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
          borderSide: BorderSide(color: Pal.marca, width: 2)),
      labelStyle: TextStyle(color: Pal.texto2),
      floatingLabelStyle: TextStyle(color: Pal.marca),
      hintStyle: TextStyle(color: Pal.texto3),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Pal.marca,
        foregroundColor: Colors.white,
        disabledBackgroundColor: Pal.tarjeta2,
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: Pal.marca),
    ),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Pal.marca : Pal.tarjeta2),
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: Pal.texto,
      contentTextStyle: TextStyle(color: Colors.white),
      behavior: SnackBarBehavior.floating,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Pal.marca),
  );
}

/// Tarjeta base de toda la app: blanca, sin sombra ni degradado.
class Panel extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final Color? color;
  final VoidCallback? onTap;
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final caja = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? Pal.tarjeta,
        borderRadius: BorderRadius.circular(14),
      ),
      child: child,
    );
    if (onTap == null) return caja;
    return GestureDetector(onTap: onTap, behavior: HitTestBehavior.opaque, child: caja);
  }
}

/// Encabezado de sección (como en Salud: negritas, sin mayúsculas).
class Seccion extends StatelessWidget {
  final String texto;
  final Widget? accion;
  const Seccion(this.texto, {super.key, this.accion});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 24, 2, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(texto, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const Spacer(),
          if (accion != null) accion!,
        ]),
      );
}

/// Título grande de cada pestaña (estilo iOS).
class TituloPantalla extends StatelessWidget {
  final String titulo;
  final String? subtitulo;
  final List<Widget> acciones;
  const TituloPantalla(this.titulo, {super.key, this.subtitulo, this.acciones = const []});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 8, 0, 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (subtitulo != null)
                Text(subtitulo!, style: const TextStyle(fontSize: 15, color: Pal.texto2)),
              Text(titulo,
                  style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -0.6)),
            ]),
          ),
          ...acciones,
        ]),
      );
}

/// Estado en texto plano con color (sin fondo).
class Estado extends StatelessWidget {
  final String texto;
  final Color color;
  final IconData? icono;
  const Estado(this.texto, {super.key, required this.color, this.icono});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        if (icono != null) ...[Icon(icono, size: 15, color: color), const SizedBox(width: 4)],
        Text(texto, style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13)),
      ]);
}

/// Botón de icono para encabezados.
class BotonIcono extends StatelessWidget {
  final IconData icono;
  final VoidCallback onTap;
  final String? tooltip;
  const BotonIcono(this.icono, {super.key, required this.onTap, this.tooltip});
  @override
  Widget build(BuildContext context) => IconButton(
        onPressed: onTap,
        tooltip: tooltip,
        icon: Icon(icono, size: 24, color: Pal.marca),
      );
}

/// Control segmentado tipo iOS.
class Segmentos extends StatelessWidget {
  final List<String> opciones;
  final String actual;
  final ValueChanged<String> onCambio;
  const Segmentos({super.key, required this.opciones, required this.actual, required this.onCambio});

  @override
  Widget build(BuildContext context) => Container(
        height: 34,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(color: Pal.tarjeta2, borderRadius: BorderRadius.circular(9)),
        child: Row(children: [
          for (final o in opciones)
            Expanded(
              child: GestureDetector(
                onTap: () => onCambio(o),
                behavior: HitTestBehavior.opaque,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: o == actual ? Pal.tarjeta : Colors.transparent,
                    borderRadius: BorderRadius.circular(7),
                    boxShadow: o == actual
                        ? const [BoxShadow(color: Color(0x14000000), blurRadius: 3, offset: Offset(0, 1))]
                        : null,
                  ),
                  child: Text(o,
                      style: TextStyle(
                          fontWeight: o == actual ? FontWeight.w600 : FontWeight.w500,
                          fontSize: 13,
                          color: Pal.texto)),
                ),
              ),
            ),
        ]),
      );
}

/// Filtro de texto con menú (estilo botón desplegable de iOS): "Últimos 30 días ⌄".
class MenuFiltro extends StatelessWidget {
  final List<String> opciones;
  final String actual;
  final ValueChanged<String> onCambio;
  final IconData? icono;
  const MenuFiltro(
      {super.key, required this.opciones, required this.actual, required this.onCambio, this.icono});

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
        initialValue: actual,
        onSelected: onCambio,
        color: Pal.tarjeta,
        elevation: 6,
        position: PopupMenuPosition.under,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        itemBuilder: (_) => [
          for (final o in opciones)
            PopupMenuItem(
              value: o,
              height: 42,
              child: Row(children: [
                SizedBox(
                    width: 26,
                    child: o == actual ? const Icon(Icons.check_rounded, size: 18, color: Pal.marca) : null),
                Text(o, style: const TextStyle(fontSize: 15, color: Pal.texto)),
              ]),
            ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icono != null) ...[Icon(icono, size: 17, color: Pal.marca), const SizedBox(width: 5)],
            Text(actual, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: Pal.marca)),
            const SizedBox(width: 2),
            const Icon(Icons.unfold_more_rounded, size: 17, color: Pal.marca),
          ]),
        ),
      );
}

/// Elegir un día con el calendario (en español), sin pasar de hoy.
Future<DateTime?> elegirDia(BuildContext context, DateTime actual) {
  final hoy = DateTime.now();
  return showDatePicker(
    context: context,
    initialDate: actual,
    firstDate: DateTime(2025, 1, 1),
    lastDate: DateTime(hoy.year, hoy.month, hoy.day),
    helpText: 'Elige un día',
    cancelText: 'Cancelar',
    confirmText: 'Listo',
    builder: (context, child) => Theme(
      data: Theme.of(context).copyWith(
        colorScheme: Theme.of(context).colorScheme.copyWith(primary: Pal.marca, onPrimary: Colors.white),
        datePickerTheme: const DatePickerThemeData(backgroundColor: Pal.tarjeta, headerBackgroundColor: Pal.tarjeta,
            headerForegroundColor: Pal.texto),
      ),
      child: child!,
    ),
  );
}
