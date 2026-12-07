import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(_ application: UIApplication, open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    if url.scheme == "com.milanium.intercity.recovery" && url.host == "complete" { return true }
    return super.application(application, open: url, options: options)
  }
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "intercity/install_referrer",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "hasURLCandidate" else {
        result(FlutterMethodNotImplemented)
        return
      }
      if #available(iOS 15.0, *) {
        let urlPattern: PartialKeyPath<UIPasteboard.DetectedValues> = \.probableWebURL
        UIPasteboard.general.detectPatterns(for: [urlPattern], inItemSet: nil) { detection in
          DispatchQueue.main.async {
            switch detection {
            case .success(let patterns): result(patterns.contains { $0.contains(urlPattern) })
            case .failure(_): result(false)
            }
          }
        }
      } else {
        result(false)
      }
    }
  }
}
