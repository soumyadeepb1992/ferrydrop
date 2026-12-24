import AVFoundation
import Flutter
import UIKit

/// Shows the camera until it sees a QR code or the user cancels. Pictures never
/// leave this screen.
final class QrScanner: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
  private let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "ferrydrop.camera")
  private lazy var preview = AVCaptureVideoPreviewLayer(session: session)
  private var result: FlutterResult?

  static func scan(_ result: @escaping FlutterResult) {
    guard let camera = AVCaptureDevice.default(for: .video) else {
      result(FlutterError(code: "unavailable", message: "There is no camera", details: nil))
      return
    }
    AVCaptureDevice.requestAccess(for: .video) { isAllowed in
      DispatchQueue.main.async {
        guard isAllowed else {
          result(FlutterError(code: "denied", message: "The camera is not allowed", details: nil))
          return
        }
        let scanner = QrScanner()
        guard let top = UIViewController.top, scanner.use(camera) else {
          result(FlutterError(code: "unavailable", message: "The camera failed", details: nil))
          return
        }
        scanner.result = result
        scanner.modalPresentationStyle = .fullScreen
        top.present(scanner, animated: true)
      }
    }
  }

  private func use(_ camera: AVCaptureDevice) -> Bool {
    let output = AVCaptureMetadataOutput()
    guard let input = try? AVCaptureDeviceInput(device: camera),
      session.canAddInput(input), session.canAddOutput(output)
    else { return false }
    session.addInput(input)
    session.addOutput(output)
    guard output.availableMetadataObjectTypes.contains(.qr) else { return false }
    output.setMetadataObjectsDelegate(self, queue: .main)
    output.metadataObjectTypes = [.qr]
    return true
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    preview.videoGravity = .resizeAspectFill
    view.layer.addSublayer(preview)

    let hint = UILabel()
    hint.text = "On the other device, open Receive and choose Show a QR code."
    hint.textColor = .white
    hint.numberOfLines = 0
    hint.textAlignment = .center
    hint.font = .preferredFont(forTextStyle: .body)
    hint.adjustsFontForContentSizeCategory = true

    var style = UIButton.Configuration.filled()
    style.title = "Cancel"
    style.buttonSize = .large
    let cancel = UIButton(
      configuration: style,
      primaryAction: UIAction { [weak self] _ in self?.finish(nil) })

    let column = UIStackView(arrangedSubviews: [hint, cancel])
    column.axis = .vertical
    column.alignment = .center
    column.spacing = 16
    column.isLayoutMarginsRelativeArrangement = true
    column.layoutMargins = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
    column.backgroundColor = UIColor.black.withAlphaComponent(0.6)
    column.layer.cornerRadius = 16
    column.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(column)
    let safe = view.safeAreaLayoutGuide
    let width = column.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -32)
    width.priority = .defaultHigh
    NSLayoutConstraint.activate([
      column.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
      column.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16),
      column.widthAnchor.constraint(lessThanOrEqualToConstant: 480),
      width,
    ])
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    preview.frame = view.bounds
    guard let connection = preview.connection, connection.isVideoOrientationSupported else {
      return
    }
    connection.videoOrientation =
      switch view.window?.windowScene?.interfaceOrientation {
      case .landscapeLeft: .landscapeLeft
      case .landscapeRight: .landscapeRight
      case .portraitUpsideDown: .portraitUpsideDown
      default: .portrait
      }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // Starting the camera takes a moment, and would freeze the screen.
    queue.async { [session] in session.startRunning() }
  }

  func metadataOutput(
    _ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    let code = objects.first as? AVMetadataMachineReadableCodeObject
    if let text = code?.stringValue { finish(text) }
  }

  private func finish(_ text: String?) {
    guard let result else { return }
    self.result = nil
    queue.async { [session] in session.stopRunning() }
    dismiss(animated: true) { result(text) }
  }
}
