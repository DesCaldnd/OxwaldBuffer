import Flutter
import MetricKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let exporter = FileExporter()
  private let crashReports = CrashDiagnostics()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // MetricKit crash / hang diagnostics of previous runs (telemetry).
    crashReports.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "BufferFileExporter") {
      let channel = FlutterMethodChannel(
        name: "app.buffer/files", binaryMessenger: registrar.messenger())
      let exporter = self.exporter
      channel.setMethodCallHandler { call, result in exporter.handle(call, result: result) }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "BufferCrashReports") {
      let channel = FlutterMethodChannel(
        name: "app.buffer/crash", binaryMessenger: registrar.messenger())
      let reports = self.crashReports
      channel.setMethodCallHandler { call, result in reports.handle(call, result: result) }
    }
  }
}

/// Crash and hang reports of previous runs for the app's telemetry (channel
/// `app.buffer/crash`, lib/platform/crash_reports.dart). MetricKit (iOS 14+)
/// delivers MXCrashDiagnostic / MXHangDiagnostic payloads on a later launch;
/// their summaries (Mach exception, signal, termination reason, hang
/// duration, symbol-free call stack tree truncated to 16 KiB) are kept in a
/// small JSON file in Application Support (last 10) until Dart takes them:
///
/// - `takeDiagnostics` → `[{kind: "crash"|"hang", exceptionType,
///   exceptionCode, signal, terminationReason, hangDurationMs, callStack,
///   timestamp (ms), appVersion}]`, deleted once returned;
/// - `deviceModel` → hardware model, e.g. "iPhone15,2".
final class CrashDiagnostics: NSObject {
  static let maxEntries = 10
  static let maxStackBytes = 16 * 1024

  private let queue = DispatchQueue(label: "app.buffer.crash")
  private var subscriber: AnyObject?

  func start() {
    if #available(iOS 14.0, *) {
      let s = DiagnosticSubscriber(owner: self)
      MXMetricManager.shared.add(s)
      subscriber = s
    }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "takeDiagnostics":
      queue.async {
        let entries = self.read()
        if let url = self.fileURL() { try? FileManager.default.removeItem(at: url) }
        DispatchQueue.main.async { result(entries) }
      }
    case "deviceModel":
      result(CrashDiagnostics.machine())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func store(_ entries: [[String: Any]]) {
    if entries.isEmpty { return }
    queue.async {
      var all = self.read()
      all.append(contentsOf: entries)
      if all.count > CrashDiagnostics.maxEntries {
        all = Array(all.suffix(CrashDiagnostics.maxEntries))
      }
      guard let url = self.fileURL(),
        let data = try? JSONSerialization.data(withJSONObject: all)
      else { return }
      try? FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? data.write(to: url, options: .atomic)
    }
  }

  private func read() -> [[String: Any]] {
    guard let url = fileURL(), let data = try? Data(contentsOf: url),
      let v = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
    else { return [] }
    return v
  }

  private func fileURL() -> URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("buffer_crash_diagnostics.json")
  }

  static func truncated(_ data: Data) -> String {
    String(decoding: data.prefix(maxStackBytes), as: UTF8.self)
  }

  static func machine() -> String {
    var u = utsname()
    uname(&u)
    let s = withUnsafeBytes(of: &u.machine) { raw in
      String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
    return String(s.prefix(64))
  }
}

@available(iOS 14.0, *)
final class DiagnosticSubscriber: NSObject, MXMetricManagerSubscriber {
  private weak var owner: CrashDiagnostics?

  init(owner: CrashDiagnostics) {
    self.owner = owner
  }

  func didReceive(_ payloads: [MXDiagnosticPayload]) {
    var out: [[String: Any]] = []
    for p in payloads {
      let ts = Int64(p.timeStampBegin.timeIntervalSince1970 * 1000)
      for c in p.crashDiagnostics ?? [] {
        var e: [String: Any] = [
          "kind": "crash", "timestamp": ts, "appVersion": c.applicationVersion,
          "callStack": CrashDiagnostics.truncated(c.callStackTree.jsonRepresentation()),
        ]
        if let v = c.exceptionType { e["exceptionType"] = v.intValue }
        if let v = c.exceptionCode { e["exceptionCode"] = v.intValue }
        if let v = c.signal { e["signal"] = v.intValue }
        if let v = c.terminationReason { e["terminationReason"] = v }
        out.append(e)
      }
      for h in p.hangDiagnostics ?? [] {
        out.append([
          "kind": "hang", "timestamp": ts, "appVersion": h.applicationVersion,
          "hangDurationMs": h.hangDuration.converted(to: .milliseconds).value,
          "callStack": CrashDiagnostics.truncated(h.callStackTree.jsonRepresentation()),
        ])
      }
    }
    owner?.store(out)
  }
}

/// «Скачать в…» on iOS (channel `app.buffer/files`, method `saveAs`): hands
/// the downloaded file to the document picker in export mode, which MOVES it
/// to the chosen place — a 4 GiB file is never read into memory or copied.
final class FileExporter: NSObject, UIDocumentPickerDelegate {
  private var pending: FlutterResult?
  private var workDir: URL?

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "saveAs",
      let args = call.arguments as? [String: Any],
      let path = args["path"] as? String
    else {
      result(FlutterMethodNotImplemented)
      return
    }
    if pending != nil {
      result(FlutterError(code: "busy", message: "save dialog already open", details: nil))
      return
    }
    let src = URL(fileURLWithPath: path)
    let name = (args["name"] as? String) ?? src.lastPathComponent
    let fm = FileManager.default
    // The picker uses the URL's file name: give the file its final name in a
    // private folder first.
    let dir = src.deletingLastPathComponent()
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let named = dir.appendingPathComponent(name)
    do {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      try fm.moveItem(at: src, to: named)
    } catch {
      try? fm.removeItem(at: dir)
      result(FlutterError(code: "io", message: error.localizedDescription, details: nil))
      return
    }
    guard let presenter = FileExporter.topController() else {
      try? fm.removeItem(at: dir)
      result(FlutterError(code: "ui", message: "no view controller", details: nil))
      return
    }
    let picker: UIDocumentPickerViewController
    if #available(iOS 14.0, *) {
      picker = UIDocumentPickerViewController(forExporting: [named], asCopy: false)
    } else {
      picker = UIDocumentPickerViewController(url: named, in: .moveToService)
    }
    picker.delegate = self
    pending = result
    workDir = dir
    presenter.present(picker, animated: true)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    finish(!urls.isEmpty)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(false)
  }

  private func finish(_ saved: Bool) {
    if let dir = workDir { try? FileManager.default.removeItem(at: dir) }
    workDir = nil
    let r = pending
    pending = nil
    r?(saved)
  }

  private static func topController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let windows = scenes.flatMap { $0.windows }
    var vc = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
    while let p = vc?.presentedViewController { vc = p }
    return vc
  }
}
