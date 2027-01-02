import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private let sperre = Sperre()
  private let antwort = Antwort()

  /// Firebase hands on taps on push messages, but not what was written in them.
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if response.notification.request.trigger is UNPushNotificationTrigger,
      let text = response as? UNTextInputNotificationResponse
    {
      antwort.geschrieben(text.userText, zu: response.notification.request.content.userInfo)
    }
    super.userNotificationCenter(
      center, didReceive: response, withCompletionHandler: completionHandler)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    FlutterEventChannel(
      name: "schnapp/sperre",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ).setStreamHandler(sperre)
    antwort.verbinden(engineBridge.applicationRegistrar.messenger())
  }
}

/// Reports whether the phone is locked: once at the start, then at every change. iOS says so only
/// on phones with a passcode, some seconds after locking.
class Sperre: NSObject, FlutterStreamHandler {
  private var beobachter: [NSObjectProtocol] = []

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    _ = onCancel(withArguments: nil)
    let melden = { (gesperrt: Bool) in
      events(["gesperrt": gesperrt, "zeit": Int64(Date().timeIntervalSince1970 * 1000)])
    }
    let zentrale = NotificationCenter.default
    beobachter = [
      zentrale.addObserver(
        forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
        object: nil, queue: .main
      ) { _ in melden(true) },
      zentrale.addObserver(
        forName: UIApplication.protectedDataDidBecomeAvailableNotification,
        object: nil, queue: .main
      ) { _ in melden(false) },
    ]
    melden(!UIApplication.shared.isProtectedDataAvailable)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    beobachter.forEach { NotificationCenter.default.removeObserver($0) }
    beobachter = []
    return nil
  }
}

/// Text written in a notification, for `ausgabe.dart`: waits here until the app asks for it.
class Antwort {
  private var kanal: FlutterMethodChannel?
  private var bereit = false
  private var wartet: [String: Any]?

  func verbinden(_ bote: FlutterBinaryMessenger) {
    let kanal = FlutterMethodChannel(name: "schnapp/antwort", binaryMessenger: bote)
    kanal.setMethodCallHandler { [weak self] ruf, ergebnis in
      if ruf.method == "gezeigt" {
        UNUserNotificationCenter.current().getDeliveredNotifications { liste in
          let pushs = liste.filter { $0.request.trigger is UNPushNotificationTrigger }
          let daten = pushs.map { push -> [String: String] in
            let info = push.request.content.userInfo
            var werte: [String: String] = [:]
            for name in ["spiel", "nr", "marke"] {
              if let wert = info[name] as? String { werte[name] = wert }
            }
            return werte
          }
          DispatchQueue.main.async { ergebnis(daten) }
        }
        return
      }
      guard ruf.method == "abholen" else { return ergebnis(FlutterMethodNotImplemented) }
      self?.bereit = true
      ergebnis(self?.wartet)
      self?.wartet = nil
    }
    self.kanal = kanal
  }

  func geschrieben(_ text: String, zu daten: [AnyHashable: Any]) {
    let nachricht: [String: Any] = [
      "text": text,
      "daten": ["spiel": daten["spiel"] as? String ?? "", "nr": daten["nr"] as? String ?? ""],
    ]
    if bereit, let kanal {
      kanal.invokeMethod("geschrieben", arguments: nachricht)
    } else {
      wartet = nachricht
    }
  }
}
