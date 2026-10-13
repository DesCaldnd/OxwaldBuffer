import Cocoa
import FlutterMacOS
import MetricKit

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

/// Crash and hang reports of previous runs for the app's telemetry (channel
/// `app.buffer/crash`, lib/platform/crash_reports.dart). MetricKit (macOS
/// 12+) delivers MXCrashDiagnostic / MXHangDiagnostic payloads on a later
/// launch; their summaries (Mach exception, signal, termination reason, hang
/// duration, symbol-free call stack tree truncated to 16 KiB) are kept in a
/// small JSON file in Application Support (last 10) until Dart takes them:
///
/// - `takeDiagnostics` → `[{kind: "crash"|"hang", exceptionType,
///   exceptionCode, signal, terminationReason, hangDurationMs, callStack,
///   timestamp (ms), appVersion}]`, deleted once returned (always empty
///   below macOS 12);
/// - `deviceModel` → hardware model, e.g. "MacBookPro18,3".
final class CrashDiagnostics: NSObject {
  static let maxEntries = 10
  static let maxStackBytes = 16 * 1024

  private let queue = DispatchQueue(label: "app.buffer.crash")
  private let channel: FlutterMethodChannel
  private var subscriber: AnyObject?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app.buffer/crash", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call, result: result)
    }
    if #available(macOS 12.0, *) {
      let s = DiagnosticSubscriber(owner: self)
      MXMetricManager.shared.add(s)
      subscriber = s
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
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
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
      .first
    let dir = base?.appendingPathComponent(Bundle.main.bundleIdentifier ?? "buffer_app")
    return dir?.appendingPathComponent("buffer_crash_diagnostics.json")
  }

  static func truncated(_ data: Data) -> String {
    String(decoding: data.prefix(maxStackBytes), as: UTF8.self)
  }

  static func machine() -> String {
    var size = 0
    guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return "" }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctlbyname("hw.model", &buf, &size, nil, 0) == 0 else { return "" }
    let s = String(decoding: buf.prefix(while: { $0 != 0 }), as: UTF8.self)
    return String(s.prefix(64))
  }
}

@available(macOS 12.0, *)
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
