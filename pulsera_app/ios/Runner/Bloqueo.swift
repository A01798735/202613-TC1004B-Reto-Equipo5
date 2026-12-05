// Bloqueo de redes con un chip NFC (estilo "Brick").
//  - Tiempo en pantalla de Apple (FamilyControls + ManagedSettings): eliges apps/categorías/sitios
//    y iOS les pone su pantalla de "restringido" mientras el bloqueo está activo.
//  - Chip NFC (CoreNFC): se vincula una vez (se guarda su número de serie) y después solo ese
//    chip activa o quita el bloqueo desde la app.
//  - Atajos: la acción "Alternar bloqueo de redes" sirve para la automatización NFC de iOS
//    (acercar el iPhone al chip sin abrir la app).
// Requiere iOS 16 y los entitlements family-controls y NFC (Runner.entitlements).

import AppIntents
import CoreNFC
import FamilyControls
import Flutter
import ManagedSettings
import SwiftUI
import UIKit

private let grupoBloqueo = "group.mx.tec.equipo5.pulseraApp"

@available(iOS 16.0, *)
final class Bloqueo {
  static let shared = Bloqueo()

  private let store = ManagedSettingsStore(named: ManagedSettingsStore.Name("pulsera"))
  private let d = UserDefaults(suiteName: grupoBloqueo) ?? .standard

  // MARK: estado guardado
  var seleccion: FamilyActivitySelection {
    get {
      guard let data = d.data(forKey: "bloqueo_seleccion"),
            let s = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) else {
        return FamilyActivitySelection()
      }
      return s
    }
    set {
      d.set(try? JSONEncoder().encode(newValue), forKey: "bloqueo_seleccion")
      if activo { aplicar(true) }        // si ya estaba bloqueado, se actualiza al momento
    }
  }
  var activo: Bool { d.bool(forKey: "bloqueo_activo") }
  var chip: String? { d.string(forKey: "bloqueo_chip") }
  var autorizado: Bool { AuthorizationCenter.shared.authorizationStatus == .approved }
  var tieneSeleccion: Bool {
    let s = seleccion
    return !(s.applicationTokens.isEmpty && s.categoryTokens.isEmpty && s.webDomainTokens.isEmpty)
  }

  /// Activa o quita la pantalla de "restringido" sobre lo elegido.
  func aplicar(_ bloquear: Bool) {
    if bloquear {
      let s = seleccion
      store.shield.applications = s.applicationTokens.isEmpty ? nil : s.applicationTokens
      store.shield.applicationCategories = s.categoryTokens.isEmpty ? nil : .specific(s.categoryTokens)
      store.shield.webDomains = s.webDomainTokens.isEmpty ? nil : s.webDomainTokens
      store.shield.webDomainCategories = s.categoryTokens.isEmpty ? nil : .specific(s.categoryTokens)
      if !activo { d.set(Date().timeIntervalSince1970, forKey: "bloqueo_desde") }
    } else {
      store.clearAllSettings()
      d.removeObject(forKey: "bloqueo_desde")
    }
    d.set(bloquear, forKey: "bloqueo_activo")
  }

  func estado() -> [String: Any] {
    let s = seleccion
    return [
      "soportado": true,
      "nfc": NFCTagReaderSession.readingAvailable,
      "autorizado": autorizado,
      "activo": activo,
      "desde": d.object(forKey: "bloqueo_desde") as Any,
      "apps": s.applicationTokens.count,
      "categorias": s.categoryTokens.count,
      "webs": s.webDomainTokens.count,
      "chip": chip != nil,
      "emergencias": d.integer(forKey: "bloqueo_emergencias"),
    ]
  }

  func emergencia() {
    d.set(d.integer(forKey: "bloqueo_emergencias") + 1, forKey: "bloqueo_emergencias")
    aplicar(false)
  }

  func guardarChip(_ id: String) { d.set(id, forKey: "bloqueo_chip") }
  func olvidarChip() { d.removeObject(forKey: "bloqueo_chip") }
}

// MARK: - Selector de apps (pantalla oficial de Apple)

@available(iOS 16.0, *)
struct SelectorBloqueo: View {
  @State var seleccion: FamilyActivitySelection
  let listo: (FamilyActivitySelection?) -> Void

  var body: some View {
    NavigationView {
      FamilyActivityPicker(selection: $seleccion)
        .navigationTitle("Qué bloquear")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { listo(nil) } }
          ToolbarItem(placement: .confirmationAction) { Button("Listo") { listo(seleccion) }.bold() }
        }
    }
  }
}

// MARK: - Lector NFC

/// Lee el número de serie del chip (NTAG, MIFARE, ISO 15693...). `decidir` recibe el número y
/// devuelve (ok, mensaje): el mensaje se muestra en la hoja de NFC de iOS al cerrar.
final class LectorNFC: NSObject, NFCTagReaderSessionDelegate {
  private var sesion: NFCTagReaderSession?
  private var decidir: ((String) -> (Bool, String))?
  private var terminar: ((String?, String?) -> Void)?   // (id, error)
  private var listo = false

  func leer(mensaje: String, decidir: @escaping (String) -> (Bool, String),
            terminar: @escaping (String?, String?) -> Void) {
    guard NFCTagReaderSession.readingAvailable else {
      terminar(nil, "Este iPhone no puede leer NFC.")
      return
    }
    self.decidir = decidir
    self.terminar = terminar
    listo = false
    sesion = NFCTagReaderSession(pollingOption: [.iso14443, .iso15693], delegate: self, queue: nil)
    sesion?.alertMessage = mensaje
    sesion?.begin()
  }

  func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

  func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
    guard let tag = tags.first else { return }
    if tags.count > 1 {
      session.alertMessage = "Hay más de un chip cerca. Acerca solo uno."
      session.restartPolling()
      return
    }
    session.connect(to: tag) { [weak self] error in
      guard let self else { return }
      if error != nil {
        session.alertMessage = "No se pudo leer. Vuelve a acercarlo."
        session.restartPolling()
        return
      }
      let id: Data
      switch tag {
      case .miFare(let t): id = t.identifier
      case .iso15693(let t): id = t.identifier
      case .iso7816(let t): id = t.identifier
      case .feliCa(let t): id = t.currentIDm
      @unknown default: id = Data()
      }
      let hex = id.map { String(format: "%02X", $0) }.joined()
      let (ok, msg) = self.decidir?(hex) ?? (false, "Error")
      self.listo = true
      if ok { session.alertMessage = msg; session.invalidate() } else { session.invalidate(errorMessage: msg) }
      DispatchQueue.main.async { self.terminar?(ok ? hex : nil, ok ? nil : msg); self.terminar = nil }
    }
  }

  func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
    sesion = nil
    guard !listo else { return }
    let cancelado = (error as? NFCReaderError)?.code == .readerSessionInvalidationErrorUserCanceled
    DispatchQueue.main.async {
      self.terminar?(nil, cancelado ? "cancelado" : error.localizedDescription)
      self.terminar = nil
    }
  }
}

// MARK: - Canal con Flutter ("pulsera/bloqueo")

final class CanalBloqueo {
  static let lector = LectorNFC()

  static func registrar(_ messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let canal = FlutterMethodChannel(name: "pulsera/bloqueo", binaryMessenger: messenger)
    canal.setMethodCallHandler { llamada, resultado in
      guard #available(iOS 16.0, *) else {
        resultado(["soportado": false])
        return
      }
      let b = Bloqueo.shared
      switch llamada.method {
      case "estado":
        resultado(b.estado())

      case "autorizar":
        Task { @MainActor in
          do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            resultado(b.estado())
          } catch {
            resultado(FlutterError(code: "permiso", message: error.localizedDescription, details: nil))
          }
        }

      case "elegir":
        guard let raiz = vistaArriba() else { resultado(b.estado()); return }
        var hosting: UIViewController?
        let vista = SelectorBloqueo(seleccion: b.seleccion) { nueva in
          if let nueva { b.seleccion = nueva }
          hosting?.dismiss(animated: true)
          resultado(b.estado())
        }
        hosting = UIHostingController(rootView: vista)
        raiz.present(hosting!, animated: true)

      case "vincular":
        lector.leer(mensaje: "Acerca la parte de arriba del iPhone al chip para vincularlo.",
                    decidir: { id in b.guardarChip(id); return (true, "Chip vinculado") },
                    terminar: { _, error in responder(resultado, b, error) })

      case "escanear":
        guard b.chip != nil else {
          resultado(FlutterError(code: "sin_chip", message: "Primero vincula tu chip.", details: nil)); return
        }
        guard b.autorizado, b.tieneSeleccion || b.activo else {
          resultado(FlutterError(code: "sin_config", message: "Da permiso y elige qué bloquear.", details: nil)); return
        }
        lector.leer(mensaje: b.activo ? "Acerca el iPhone al chip para desbloquear."
                                      : "Acerca el iPhone al chip para bloquear tus redes.",
                    decidir: { id in
                      guard id == b.chip else { return (false, "Ese no es tu chip.") }
                      b.aplicar(!b.activo)
                      return (true, b.activo ? "Redes bloqueadas" : "Redes desbloqueadas")
                    },
                    terminar: { _, error in responder(resultado, b, error) })

      case "emergencia":
        b.emergencia()
        resultado(b.estado())

      case "olvidarChip":
        b.olvidarChip()
        resultado(b.estado())

      case "abrirAtajos":
        if let url = URL(string: "shortcuts://") { UIApplication.shared.open(url) }
        resultado(nil)

      default:
        resultado(FlutterMethodNotImplemented)
      }
    }
    return canal
  }

  @available(iOS 16.0, *)
  private static func responder(_ r: FlutterResult, _ b: Bloqueo, _ error: String?) {
    if let error, error != "cancelado" {
      r(FlutterError(code: "nfc", message: error, details: nil))
    } else {
      r(b.estado())
    }
  }

  /// El controlador que está hasta arriba, para presentar el selector de Apple.
  private static func vistaArriba() -> UIViewController? {
    let ventana = UIApplication.shared.connectedScenes
      .compactMap { ($0 as? UIWindowScene)?.windows.first(where: \.isKeyWindow) }.first
    var vc = ventana?.rootViewController
    while let p = vc?.presentedViewController { vc = p }
    return vc
  }
}

// MARK: - Atajos (para la automatización NFC de iOS)

@available(iOS 16.0, *)
struct AlternarBloqueoIntent: AppIntent {
  static var title: LocalizedStringResource = "Alternar bloqueo de redes"
  static var description = IntentDescription("Bloquea o desbloquea las apps que elegiste en Pulsera IA.")
  static var openAppWhenRun = false

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let b = Bloqueo.shared
    guard b.autorizado else {
      return .result(dialog: "Abre Pulsera IA y da permiso de Tiempo en pantalla.")
    }
    guard b.tieneSeleccion || b.activo else {
      return .result(dialog: "Abre Pulsera IA y elige qué apps bloquear.")
    }
    b.aplicar(!b.activo)
    return .result(dialog: b.activo ? "Redes bloqueadas" : "Redes desbloqueadas")
  }
}

@available(iOS 16.0, *)
struct AtajosPulsera: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: AlternarBloqueoIntent(),
                phrases: ["Alternar bloqueo de redes en \(.applicationName)",
                          "Bloquear redes con \(.applicationName)"])
  }
}
