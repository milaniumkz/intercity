import Flutter
import UIKit
import AuthenticationServices

func isInterCityRecoveryURL(_ url: URL) -> Bool {
  return (url.scheme == "com.milanium.intercity.recovery" && url.host == "complete") ||
    (url.scheme == "https" && url.host == "inter-city-pkzpps.firebaseapp.com" && url.path == "/recovery/complete")
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var authenticationSession: ASWebAuthenticationSession?
  private var authenticationChannel: FlutterMethodChannel?
  private var pendingRecoveryMode: String?
  private var referralChannel: FlutterMethodChannel?
  private var pendingReferralCode: String?

  @discardableResult
  func captureReferral(_ url: URL) -> Bool {
    guard url.scheme == "https", url.host == "intercity.89-207-255-27.sslip.io",
      url.user == nil, url.password == nil, url.port == nil else { return false }
    let components = url.pathComponents
    guard components.count == 3, components[1] == "ref",
      components[2].range(of: "^[A-Za-z0-9]{1,64}$", options: .regularExpression) != nil else { return false }
    let code = components[2]
    pendingReferralCode = code
    referralChannel?.invokeMethod("onReferral", arguments: code)
    return true
  }

  func captureRecoveryReturn(_ url: URL) {
    guard isInterCityRecoveryURL(url), let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
      let mode = items.first(where: { $0.name == "mode" })?.value,
      ["recover", "link"].contains(mode) else { return }
    pendingRecoveryMode = mode
    authenticationChannel?.invokeMethod("onReturn", arguments: mode)
  }
  override func application(_ application: UIApplication, open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    if isInterCityRecoveryURL(url) { captureRecoveryReturn(url); return true }
    return super.application(application, open: url, options: options)
  }
  override func application(_ application: UIApplication, continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
    if let url = userActivity.webpageURL {
      if isInterCityRecoveryURL(url) { captureRecoveryReturn(url); return true }
      if captureReferral(url) { return true }
    }
    return super.application(application, continue: userActivity, restorationHandler: restorationHandler)
  }
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let updateChannel = FlutterMethodChannel(
      name: "intercity/store_update",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    updateChannel.setMethodCallHandler { call, result in
      guard call.method == "installedVersion" else { result(FlutterMethodNotImplemented); return }
      result(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    }
    let referralChannel = FlutterMethodChannel(
      name: "intercity/referral_links",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    self.referralChannel = referralChannel
    referralChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "initialReferral" else { result(FlutterMethodNotImplemented); return }
      result(self?.pendingReferralCode)
      self?.pendingReferralCode = nil
    }
    let authenticationChannel = FlutterMethodChannel(
      name: "intercity/auth_session",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    self.authenticationChannel = authenticationChannel
    authenticationChannel.setMethodCallHandler { [weak self] call, result in
      if call.method == "getInitialReturn" {
        result(self?.pendingRecoveryMode)
        self?.pendingRecoveryMode = nil
        return
      }
      guard call.method == "open", let self = self,
        let args = call.arguments as? [String: Any], let raw = args["url"] as? String,
        let url = URL(string: raw), url.scheme == "https",
        ["accounts.google.com", "appleid.apple.com"].contains(url.host ?? "") else {
        result(FlutterError(code: "INVALID_URL", message: "Недопустимый адрес входа", details: nil))
        return
      }
      guard self.authenticationSession == nil else {
        result(FlutterError(code: "BUSY", message: "Подтверждение уже открыто", details: nil))
        return
      }
      let session = ASWebAuthenticationSession(url: url,
        callbackURLScheme: "com.milanium.intercity.recovery") { [weak self] callback, error in
        DispatchQueue.main.async {
          self?.authenticationSession = nil
          if error != nil || callback?.host != "complete" {
            result(FlutterError(code: "CANCELLED", message: "Подтверждение отменено", details: nil))
          } else { result(true) }
        }
      }
      session.presentationContextProvider = self
      session.prefersEphemeralWebBrowserSession = false
      self.authenticationSession = session
      if !session.start() {
        self.authenticationSession = nil
        result(FlutterError(code: "UNAVAILABLE", message: "Не удалось открыть подтверждение", details: nil))
      }
    }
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

extension AppDelegate: ASWebAuthenticationPresentationContextProviding {
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }.first { $0.isKeyWindow } ?? window ?? ASPresentationAnchor()
  }
}
