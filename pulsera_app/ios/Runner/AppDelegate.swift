import Flutter
import UIKit
import UserNotifications
import WidgetKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Canal con Dart para entregar el token de push (APNs).
  private var canalPush: FlutterMethodChannel?
  private var tokenPush: String?
  private var errorPush: String?
  /// Canal del bloqueo de redes con chip NFC (Bloqueo.swift).
  private var canalBloqueo: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Notificaciones: que se muestren aunque la app esté abierta
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    // Pide a Apple el token de push (no muestra nada al usuario; el permiso lo pide Dart)
    application.registerForRemoteNotifications()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PulseraPush") else { return }
    let canal = FlutterMethodChannel(name: "pulsera/push", binaryMessenger: registrar.messenger())
    canal.setMethodCallHandler { [weak self] llamada, resultado in
      switch llamada.method {
      case "token":
        resultado(["token": self?.tokenPush as Any, "error": self?.errorPush as Any])
      default:
        resultado(FlutterMethodNotImplemented)
      }
    }
    canalPush = canal
    canalBloqueo = CanalBloqueo.registrar(registrar.messenger())

    // Widget: la app guarda aquí los pendientes (App Group) y se refresca el widget
    let canalWidget = FlutterMethodChannel(name: "pulsera/widget", binaryMessenger: registrar.messenger())
    canalWidget.setMethodCallHandler { llamada, resultado in
      guard llamada.method == "guardar", let a = llamada.arguments as? [String: Any] else {
        resultado(FlutterMethodNotImplemented)
        return
      }
      let d = UserDefaults(suiteName: "group.mx.tec.equipo5.pulseraApp")
      let json = a["json"] as? String
      let cambio = d?.string(forKey: "todos_json") != json
      d?.set(json, forKey: "todos_json")
      d?.set(a["url"] as? String, forKey: "url")
      d?.set(a["token"] as? String, forKey: "token")
      if cambio, #available(iOS 14.0, *) { WidgetCenter.shared.reloadAllTimelines() }
      resultado(nil)
    }
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    let token = deviceToken.map { String(format: "%02x", $0) }.joined()
    tokenPush = token
    errorPush = nil
    canalPush?.invokeMethod("token", arguments: token)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    errorPush = error.localizedDescription
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  /// Con la app abierta: los push del servidor también se muestran como banner.
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if notification.request.trigger is UNPushNotificationTrigger {
      if #available(iOS 14.0, *) {
        completionHandler([.banner, .list, .sound])
      } else {
        completionHandler([.alert, .sound])
      }
      return
    }
    super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
  }
}
