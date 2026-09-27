import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let exporter = FileExporter()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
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
