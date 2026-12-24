import Flutter
import Photos
import UIKit
import UniformTypeIdentifiers

/// What the Dart code asks of iOS.
final class PlatformChannel {
  private let picker = FilePicker()
  private let background = BackgroundTime()

  static func register(with messenger: FlutterBinaryMessenger) {
    let platform = PlatformChannel()
    FlutterMethodChannel(name: "ferrydrop/platform", binaryMessenger: messenger)
      .setMethodCallHandler(platform.onCall)
  }

  private func onCall(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "deviceName":
      result(UIDevice.current.name)
    case "pickFiles":
      picker.pick(result)
    case "scanQrCode":
      QrScanner.scan(result)
    case "freeSpace":
      result(Self.freeSpace(at: call.arguments as? String ?? ""))
    case "startKeepingAwake":
      UIApplication.shared.isIdleTimerDisabled = true
      background.isWanted = true
      result(nil)
    case "stopKeepingAwake":
      UIApplication.shared.isIdleTimerDisabled = false
      background.isWanted = false
      result(nil)
    case "showInGallery":
      Self.moveToPhotos(call.arguments as? [String] ?? [])
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func freeSpace(at path: String) -> NSNumber? {
    // Includes space that iOS would free for something the user asked for.
    let key = URLResourceKey.volumeAvailableCapacityForImportantUsageKey
    let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [key])
    return values?.volumeAvailableCapacityForImportantUsage.map(NSNumber.init(value:))
  }

  /// Moves photos and videos to the Photos app. Whatever the user or Photos
  /// refuses stays in the Files app.
  private static func moveToPhotos(_ paths: [String]) {
    let media = paths.map(URL.init(fileURLWithPath:)).compactMap { url in
      resourceType(of: url).map { (url, $0) }
    }
    if media.isEmpty { return }
    PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
      guard status == .authorized || status == .limited else { return }
      // One at a time, so that a file Photos cannot read does not stop the rest.
      for (url, type) in media {
        try? PHPhotoLibrary.shared().performChangesAndWait {
          let options = PHAssetResourceCreationOptions()
          options.shouldMoveFile = true
          PHAssetCreationRequest.forAsset().addResource(with: type, fileURL: url, options: options)
        }
      }
    }
  }

  private static func resourceType(of url: URL) -> PHAssetResourceType? {
    guard let type = UTType(filenameExtension: url.pathExtension) else { return nil }
    if type.conforms(to: .image) { return .photo }
    if type.conforms(to: .movie) { return .video }
    return nil
  }
}

/// Asks iOS for a little more time when the user leaves the app during a
/// transfer. iOS usually allows about half a minute.
private final class BackgroundTime {
  var isWanted = false {
    didSet { if !isWanted { end() } }
  }
  private var task = UIBackgroundTaskIdentifier.invalid

  init() {
    let center = NotificationCenter.default
    center.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.begin() }
    center.addObserver(
      forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.end() }
  }

  private func begin() {
    guard isWanted, task == .invalid else { return }
    task = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() }
  }

  private func end() {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }
}

extension UIViewController {
  /// The screen on top, on which another can be shown.
  static var top: UIViewController? {
    var top = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .first(where: \.isKeyWindow)?
      .rootViewController
    while let next = top?.presentedViewController { top = next }
    return top
  }
}
