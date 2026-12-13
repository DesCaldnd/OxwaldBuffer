import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var launchLinks: LaunchLinks?
  private var crashReports: CrashDiagnostics?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // buffer:// connect links (Info.plist CFBundleURLTypes). Registered
    // before the app finishes launching, so the link that started the app
    // is not lost.
    let links = LaunchLinks(messenger: flutterViewController.engine.binaryMessenger)
    (NSApp.delegate as? FlutterAppDelegate)?.addApplicationLifecycleDelegate(links)
    launchLinks = links

    // Crash / hang reports of previous runs for telemetry (AppDelegate.swift).
    crashReports = CrashDiagnostics(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

/// Channel `app.buffer/launch` (lib/platform/launch_intents.dart), links
/// only: queued until Dart calls `ready`, then sent as `intent`
/// `{type: "link", url}`. Quick actions are Android-only.
class LaunchLinks: NSObject, FlutterAppLifecycleDelegate {
  private let channel: FlutterMethodChannel
  private var ready = false
  private var pending: [String] = []

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app.buffer/launch", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "ready":
        result(nil)
        self?.ready = true
        self?.flush()
      case "openPass":
        let app = URL(fileURLWithPath: "/Applications/OxwaldPass.app", isDirectory: true)
        guard let raw = call.arguments as? String, let url = URL(string: raw),
          url.scheme == "oxwald-pass", url.host == "sso", url.path == "/start",
          app.resolvingSymlinksInPath().path == app.path,
          Bundle(url: app)?.bundleIdentifier == "ru.oxwald.pass"
        else {
          result(false)
          return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) {
          running, error in
          DispatchQueue.main.async { result(running != nil && error == nil) }
        }
      case "finishAction":
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func handleOpen(_ urls: [URL]) -> Bool {
    let links = urls.filter {
      $0.scheme?.lowercased() == "buffer" || $0.scheme?.lowercased() == "oxwald-buffer"
    }
    if links.isEmpty { return false }
    // Only the latest link matters.
    pending.append(contentsOf: links.map { $0.absoluteString })
    flush()
    // Dart shows the window (it may be hidden in the tray).
    NSApp.activate(ignoringOtherApps: true)
    return true
  }

  private func flush() {
    guard ready else { return }
    let urls = pending
    pending = []
    for url in urls {
      channel.invokeMethod("intent", arguments: ["type": "link", "url": url])
    }
  }
}
