import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private let sperre = Sperre()

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    FlutterEventChannel(
      name: "schnapp/sperre",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ).setStreamHandler(sperre)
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
