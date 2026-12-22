import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var secureScreen: SecureScreen?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "KrushchatSecureScreen") {
      secureScreen = SecureScreen(messenger: registrar.messenger())
    }
  }
}

/// Screens showing secrets (recovery key, restore) turn this on. iOS can't
/// block screenshots, so: cover the app-switcher snapshot, report screen
/// recording / mirroring, and report screenshots so the screen can warn.
/// See lib/utils/secure_screen.dart.
final class SecureScreen: NSObject {
  private let channel: FlutterMethodChannel
  private var secure = false
  private var cover: UIView?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "krushchat/secure_screen", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "setSecure":
        self.secure = (call.arguments as? Bool) ?? false
        if !self.secure { self.removeCover() }
        result(self.secure && self.isCaptured())
      case "copySensitive":
        // Local only: not sent to the user's other devices (Universal
        // Clipboard). Expires on its own, even if the app is closed.
        let args = call.arguments as? [String: Any]
        let text = args?["text"] as? String ?? ""
        let seconds = args?["expiresInSeconds"] as? Double ?? 60
        UIPasteboard.general.setItems(
          [["public.utf8-plain-text": text]],
          options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(seconds)])
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(willResignActive),
                       name: UIApplication.willResignActiveNotification, object: nil)
    center.addObserver(self, selector: #selector(didBecomeActive),
                       name: UIApplication.didBecomeActiveNotification, object: nil)
    center.addObserver(self, selector: #selector(captureChanged),
                       name: UIScreen.capturedDidChangeNotification, object: nil)
    center.addObserver(self, selector: #selector(screenshotTaken),
                       name: UIApplication.userDidTakeScreenshotNotification, object: nil)
  }

  private func isCaptured() -> Bool {
    if #available(iOS 17.0, *) {
      return UIApplication.shared.connectedScenes.contains { scene in
        (scene as? UIWindowScene)?.traitCollection.sceneCaptureState == .active
      }
    }
    return UIScreen.main.isCaptured
  }

  private func keyWindow() -> UIWindow? {
    UIApplication.shared.connectedScenes
      .compactMap { ($0 as? UIWindowScene)?.windows }
      .flatMap { $0 }
      .first { $0.isKeyWindow }
  }

  @objc private func willResignActive() {
    guard secure, cover == nil, let window = keyWindow() else { return }
    let view = UIView(frame: window.bounds)
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.backgroundColor = .systemBackground
    let lock = UIImageView(image: UIImage(systemName: "lock.fill"))
    lock.tintColor = .secondaryLabel
    lock.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(lock)
    NSLayoutConstraint.activate([
      lock.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      lock.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      lock.widthAnchor.constraint(equalToConstant: 36),
      lock.heightAnchor.constraint(equalToConstant: 44),
    ])
    window.addSubview(view)
    cover = view
  }

  @objc private func didBecomeActive() {
    removeCover()
  }

  private func removeCover() {
    cover?.removeFromSuperview()
    cover = nil
  }

  @objc private func captureChanged() {
    guard secure else { return }
    channel.invokeMethod("captureChanged", arguments: isCaptured())
  }

  @objc private func screenshotTaken() {
    guard secure else { return }
    channel.invokeMethod("screenshot", arguments: nil)
  }
}
