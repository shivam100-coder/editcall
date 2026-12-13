import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, UIDocumentPickerDelegate {
  private var pending: FlutterResult?
  private var exportURL: URL?
  override func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    let vc = window!.rootViewController as! FlutterViewController
    FlutterMethodChannel(name: "nova/device", binaryMessenger: vc.binaryMessenger).setMethodCallHandler { [weak self] call, result in
      guard let self = self, self.pending == nil else {result(FlutterError(code:"busy",message:"Busy",details:nil));return}
      do {
        switch call.method {
        case "dir":
          let url = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
          result(url.path)
        case "dial":
          guard let number = call.arguments as? String, let url = URL(string:"tel:"+number) else {result(false);return}
          UIApplication.shared.open(url,options:[:]) { ok in result(ok) }
        case "save","open":
          let picker: UIDocumentPickerViewController
          if let data = call.arguments as? String {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("NovaCall-\(UUID().uuidString).nova")
            try data.write(to:url,atomically:true,encoding:.utf8)
            self.exportURL = url
            picker = UIDocumentPickerViewController(forExporting:[url], asCopy:true)
          } else { picker = UIDocumentPickerViewController(forOpeningContentTypes:[.data],asCopy:true) }
          self.pending = result
          picker.delegate = self
          vc.present(picker,animated:true)
        default: result(FlutterMethodNotImplemented)
        }
      } catch {result(FlutterError(code:"io",message:"Storage error",details:nil))}
    }
    return super.application(application,didFinishLaunchingWithOptions:options)
  }
  private func complete(_ value:Any?) {
    if let file = exportURL {try? FileManager.default.removeItem(at:file)}
    exportURL = nil
    let callback = pending
    pending = nil
    callback?(value)
  }
  func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController){complete(nil)}
  func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]){
    guard let file = urls.first else {complete(nil);return}
    if exportURL != nil {complete(true);return}
    defer {try? FileManager.default.removeItem(at:file)}
    do {
      guard let size = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize, size <= 8000000 else {throw CocoaError(.fileReadTooLarge)}
      complete(try String(contentsOf:file,encoding:.utf8))
    } catch {complete(FlutterError(code:"io",message:"Cannot open file or over 8 MB",details:nil))}
  }
}
