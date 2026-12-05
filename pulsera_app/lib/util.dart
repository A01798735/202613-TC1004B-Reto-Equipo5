/// Utilidades de formato (sin paquetes extra).
DateTime fromTs(num ts) =>
    DateTime.fromMillisecondsSinceEpoch((ts * 1000).round()).toLocal();

String dos(int n) => n.toString().padLeft(2, '0');

String hora(num ts) {
  final d = fromTs(ts);
  return '${dos(d.hour)}:${dos(d.minute)}';
}

String fechaHora(num ts) {
  final d = fromTs(ts);
  const meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
  return '${d.day} ${meses[d.month - 1]} ${dos(d.hour)}:${dos(d.minute)}';
}

String hace(num? ts) {
  if (ts == null) return 'sin datos';
  final s = DateTime.now().difference(fromTs(ts)).inSeconds;
  if (s < 60) return 'hace un momento';
  if (s < 3600) return 'hace ${s ~/ 60} min';
  if (s < 86400) return 'hace ${s ~/ 3600} h';
  return 'hace ${s ~/ 86400} d';
}

num? valor(Map<String, dynamic> st, String campo) {
  final v = st[campo];
  if (v is Map) return v['value'] as num?;
  return null;
}

num? ts(Map<String, dynamic> st, String campo) {
  final v = st[campo];
  if (v is Map) return v['ts'] as num?;
  return null;
}

const _dias = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
const _mesesLargos = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto',
  'septiembre', 'octubre', 'noviembre', 'diciembre'];

/// "martes 1 de diciembre"
String fechaLarga(DateTime d) => '${_dias[d.weekday - 1]} ${d.day} de ${_mesesLargos[d.month - 1]}';

/// Inicial del día: L M M J V S D
String inicialDia(DateTime d) => const ['L', 'M', 'M', 'J', 'V', 'S', 'D'][d.weekday - 1];

/// 12345 -> "12,345"
String miles(num n) {
  final s = n.round().abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// "Hoy", "Ayer" o "28 nov"
String etiquetaDia(DateTime d) {
  final hoy = DateTime.now();
  final a = DateTime(d.year, d.month, d.day);
  final h = DateTime(hoy.year, hoy.month, hoy.day);
  final dif = h.difference(a).inDays;
  if (dif == 0) return 'Hoy';
  if (dif == 1) return 'Ayer';
  return fechaHora(d.millisecondsSinceEpoch / 1000).split(' ').take(2).join(' ');
}
