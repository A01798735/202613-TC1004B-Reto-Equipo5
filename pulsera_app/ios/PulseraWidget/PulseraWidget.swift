// Widget de la pantalla de inicio: pendientes del día y hábitos.
// Lee del servidor cada ~15 min (o al instante cuando la app guarda datos nuevos)
// y permite marcar las casillas sin abrir la app (iOS 17+).

import AppIntents
import SwiftUI
import UIKit
import WidgetKit

private let grupo = "group.mx.tec.equipo5.pulseraApp"
private let verde = Color(red: 0.055, green: 0.486, blue: 0.4)

// MARK: - Datos

struct Tarea: Codable, Identifiable, Hashable {
  let id: Int
  let text: String
  var done: Bool
  let streak: Int?
}

struct Pendientes: Codable {
  let date: String
  var habits: [Tarea]
  var daily: [Tarea]
  var overdue: [Tarea]

  /// Lo que falta hoy primero, luego lo hecho.
  var porHacer: [Tarea] { (overdue + daily).sorted { !$0.done && $1.done } }
  var faltan: Int { overdue.count + daily.filter { !$0.done }.count }
  var habitosHechos: Int { habits.filter(\.done).count }

  static let ejemplo = Pendientes(
    date: "",
    habits: [Tarea(id: -1, text: "Tomar agua", done: true, streak: 4),
             Tarea(id: -2, text: "Leer 20 minutos", done: false, streak: 2)],
    daily: [Tarea(id: -3, text: "Comprar leche", done: false, streak: nil),
            Tarea(id: -4, text: "Llamar a mamá", done: false, streak: nil),
            Tarea(id: -5, text: "Pagar la luz", done: true, streak: nil)],
    overdue: [])
}

enum Almacen {
  static var defaults: UserDefaults? { UserDefaults(suiteName: grupo) }

  static func leer() -> Pendientes? {
    guard let s = defaults?.string(forKey: "todos_json"), let d = s.data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode(Pendientes.self, from: d)
  }

  static func guardar(_ p: Pendientes) {
    if let d = try? JSONEncoder().encode(p) { defaults?.set(String(data: d, encoding: .utf8), forKey: "todos_json") }
  }

  /// Llama al servidor con la dirección y el token que guardó la app.
  static func pedir(_ ruta: String, metodo: String = "GET") async -> Data? {
    guard let base = defaults?.string(forKey: "url"), let token = defaults?.string(forKey: "token"),
          let url = URL(string: base + ruta) else { return nil }
    var r = URLRequest(url: url)
    r.httpMethod = metodo
    r.timeoutInterval = 12
    r.setValue(token, forHTTPHeaderField: "X-Token")
    if metodo == "POST" {
      r.setValue("application/json", forHTTPHeaderField: "Content-Type")
      r.httpBody = Data("{}".utf8)
    }
    guard let (d, resp) = try? await URLSession.shared.data(for: r),
          (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
    return d
  }

  /// Datos frescos del servidor; si no hay internet, lo último guardado.
  static func actualizar() async -> Pendientes? {
    if let d = await pedir("/todos"), let p = try? JSONDecoder().decode(Pendientes.self, from: d) {
      guardar(p)
      return p
    }
    return leer()
  }
}

// MARK: - Marcar desde el widget

struct MarcarTarea: AppIntent {
  static var title: LocalizedStringResource = "Marcar pendiente"
  static var description = IntentDescription("Marca o desmarca un pendiente o hábito.")

  @Parameter(title: "ID") var id: Int

  init() {}
  init(id: Int) { self.id = id }

  func perform() async throws -> some IntentResult {
    // Cambio inmediato en lo guardado, para que el widget responda al toque
    if var p = Almacen.leer() {
      for i in p.daily.indices where p.daily[i].id == id { p.daily[i].done.toggle() }
      for i in p.overdue.indices where p.overdue[i].id == id { p.overdue[i].done.toggle() }
      for i in p.habits.indices where p.habits[i].id == id { p.habits[i].done.toggle() }
      Almacen.guardar(p)
    }
    if id > 0 {
      _ = await Almacen.pedir("/todos/\(id)/toggle", metodo: "POST")
      _ = await Almacen.actualizar()
    }
    return .result()
  }
}

// MARK: - Línea de tiempo

struct Entrada: TimelineEntry {
  let date: Date
  let datos: Pendientes?
}

struct Proveedor: TimelineProvider {
  func placeholder(in context: Context) -> Entrada { Entrada(date: .now, datos: .ejemplo) }

  func getSnapshot(in context: Context, completion: @escaping (Entrada) -> Void) {
    completion(Entrada(date: .now, datos: context.isPreview ? .ejemplo : (Almacen.leer() ?? .ejemplo)))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<Entrada>) -> Void) {
    Task {
      let p = await Almacen.actualizar()
      let siguiente = Date().addingTimeInterval(15 * 60)
      completion(Timeline(entries: [Entrada(date: .now, datos: p)], policy: .after(siguiente)))
    }
  }
}

// MARK: - Vistas

struct Casilla: View {
  let hecho: Bool
  var body: some View {
    Image(systemName: hecho ? "checkmark.circle.fill" : "circle")
      .font(.system(size: 17))
      .foregroundStyle(hecho ? verde : Color.secondary.opacity(0.6))
  }
}

struct FilaTarea: View {
  let tarea: Tarea
  var body: some View {
    HStack(spacing: 7) {
      Button(intent: MarcarTarea(id: tarea.id)) { Casilla(hecho: tarea.done) }
        .buttonStyle(.plain)
      Text(tarea.text)
        .font(.subheadline)
        .strikethrough(tarea.done, color: .secondary)
        .foregroundStyle(tarea.done ? .secondary : .primary)
        .lineLimit(1)
      Spacer(minLength: 0)
    }
  }
}

struct Columna: View {
  let titulo: String
  let detalle: String
  let tareas: [Tarea]
  let max: Int
  let vacio: String

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline) {
        Text(titulo).font(.footnote.weight(.semibold)).foregroundStyle(verde)
        Spacer()
        Text(detalle).font(.caption).foregroundStyle(.secondary)
      }
      if tareas.isEmpty {
        Text(vacio).font(.subheadline).foregroundStyle(.secondary)
      } else {
        ForEach(tareas.prefix(max)) { FilaTarea(tarea: $0) }
        if tareas.count > max {
          Text("y \(tareas.count - max) más").font(.caption).foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 0)
    }
  }
}

struct VistaWidget: View {
  @Environment(\.widgetFamily) var familia
  let entrada: Entrada

  var body: some View {
    let p = entrada.datos
    Group {
      if let p {
        switch familia {
        case .systemSmall:
          Columna(titulo: "Pendientes", detalle: "\(p.faltan)", tareas: p.porHacer, max: 4, vacio: "Nada por hoy")
        case .systemLarge:
          VStack(alignment: .leading, spacing: 14) {
            Columna(titulo: "Hoy", detalle: p.faltan == 0 ? "Listo" : "Faltan \(p.faltan)",
                    tareas: p.porHacer, max: 7, vacio: "Nada pendiente por hoy")
            Divider()
            Columna(titulo: "Hábitos", detalle: "\(p.habitosHechos) de \(p.habits.count)",
                    tareas: p.habits, max: 5, vacio: "Sin hábitos")
          }
        default:
          HStack(alignment: .top, spacing: 14) {
            Columna(titulo: "Hoy", detalle: p.faltan == 0 ? "Listo" : "Faltan \(p.faltan)",
                    tareas: p.porHacer, max: 4, vacio: "Nada por hoy")
            Columna(titulo: "Hábitos", detalle: "\(p.habitosHechos)/\(p.habits.count)",
                    tareas: p.habits, max: 4, vacio: "Sin hábitos")
          }
        }
      } else {
        VStack(alignment: .leading, spacing: 4) {
          Text("Pendientes").font(.footnote.weight(.semibold)).foregroundStyle(verde)
          Text("Abre la app Pulsera IA una vez para conectar el widget.")
            .font(.subheadline).foregroundStyle(.secondary)
          Spacer(minLength: 0)
        }
      }
    }
    .containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
  }
}

@main
struct PulseraWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "PulseraPendientes", provider: Proveedor()) { entrada in
      VistaWidget(entrada: entrada)
    }
    .configurationDisplayName("Pendientes")
    .description("Tus pendientes del día y tus hábitos. Toca una casilla para marcarla.")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}
