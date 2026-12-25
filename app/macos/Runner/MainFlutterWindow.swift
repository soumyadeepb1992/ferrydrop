import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    openFiles(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  /// Lets the Dart code open received files. It checks their kind first.
  private func openFiles(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "ferrydrop/files", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard let path = call.arguments as? String else {
        return result(FlutterMethodNotImplemented)
      }
      let file = URL(fileURLWithPath: path)
      switch call.method {
      case "open":
        result(NSWorkspace.shared.open(file))
      case "show":
        NSWorkspace.shared.activateFileViewerSelecting([file])
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
