import Flutter
import LocalAuthentication
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SaySoAppLock") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "com.kiazzen.sayso/device", binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "authenticate" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let context = LAContext()
      guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
        result(FlutterError(code: "NO_LOCK", message: "Set up a device passcode first.", details: nil))
        return
      }
      context.evaluatePolicy(
        .deviceOwnerAuthentication, localizedReason: "Verify your identity for SaySo"
      ) { authenticated, _ in
        DispatchQueue.main.async { result(authenticated) }
      }
    }
  }
}
