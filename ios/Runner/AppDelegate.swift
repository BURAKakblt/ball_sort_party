import AVFoundation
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

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
#if ISOLATED_AD_TEST
    if let diagnosticsRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "NativeAdDiagnostics"
    ) {
      let diagnostics = FlutterMethodChannel(
        name: "ball_sort_party/native_ad_diagnostics",
        binaryMessenger: diagnosticsRegistrar.messenger()
      )
      diagnostics.setMethodCallHandler { call, result in
        guard call.method == "presenterInfo" else {
          result(FlutterMethodNotImplemented)
          return
        }
        DispatchQueue.main.async {
          result(self.presenterInfo())
        }
      }
    }
#endif
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "GaplessMusicPlugin") {
      GaplessMusicPlugin.register(with: registrar)
    }
  }

#if ISOLATED_AD_TEST
  /// Read-only presenter diagnostics used by the isolated test app. It does
  /// not expose credentials or user data and does not present anything.
  private func presenterInfo() -> [String: Any] {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let activeScene = scenes.first { $0.activationState == .foregroundActive }
    let windows = activeScene?.windows ?? []
    let keyWindow = windows.first { $0.isKeyWindow }
    let root = keyWindow?.rootViewController ?? window?.rootViewController
    var top = root
    while let presented = top?.presentedViewController, !presented.isBeingDismissed {
      top = presented
    }
    if let navigation = top as? UINavigationController {
      top = navigation.visibleViewController
    } else if let tab = top as? UITabBarController {
      top = tab.selectedViewController
    }
    return [
      "applicationState": UIApplication.shared.applicationState.rawValue,
      "sceneActivationState": activeScene?.activationState.rawValue ?? -1,
      "sceneCount": scenes.count,
      "keyWindow": keyWindow != nil,
      "rootViewController": root.map { String(describing: type(of: $0)) } ?? "none",
      "topViewController": top.map { String(describing: type(of: $0)) } ?? "none",
      "presentedViewController": root?.presentedViewController.map {
        String(describing: type(of: $0))
      } ?? "none",
    ]
  }
#endif
}

/// Gapless background-music loop for iOS.
///
/// audioplayers loops on iOS by waiting for AVPlayerItemDidPlayToEndTime and
/// then seeking back to 0, which leaves an audible gap at every loop point.
/// AVAudioPlayer with numberOfLoops = -1 loops PCM audio sample-accurately
/// inside the audio engine, with no round trip. The shared AVAudioSession
/// (ambient category, configured from Dart) is respected.
final class GaplessMusicPlugin: NSObject, FlutterPlugin {
  private let registrar: FlutterPluginRegistrar
  private var player: AVAudioPlayer?

  init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "ball_sort_party/gapless_music",
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(GaplessMusicPlugin(registrar: registrar), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "start":
      guard let asset = args["asset"] as? String else { return result(false) }
      let key = registrar.lookupKey(forAsset: asset)
      guard let path = Bundle.main.path(forResource: key, ofType: nil) else { return result(false) }
      do {
        player?.stop()
        let p = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
        p.numberOfLoops = -1
        p.volume = Float(args["volume"] as? Double ?? 1)
        p.prepareToPlay()
        p.play()
        player = p
        result(true)
      } catch {
        result(false)
      }
    case "setVolume":
      player?.volume = Float(args["volume"] as? Double ?? 1)
      result(nil)
    case "pause":
      player?.pause()
      result(nil)
    case "resume":
      player?.play()
      result(nil)
    case "stop":
      player?.stop()
      player = nil
      result(nil)
    case "seek":  // diagnostics: jump close to the loop point
      player?.currentTime = args["seconds"] as? Double ?? 0
      result(nil)
    case "status":
      result([
        "playing": player?.isPlaying ?? false,
        "position": player?.currentTime ?? 0,
        "duration": player?.duration ?? 0,
        "loops": player?.numberOfLoops ?? 0,
      ])
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
