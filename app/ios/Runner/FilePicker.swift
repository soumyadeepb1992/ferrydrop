import Flutter
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Lets the user choose photos, videos or files. Answers with the paths of
/// copies, because the originals can be in iCloud and iOS may take back access
/// to them. Copying takes no extra space where iOS can share the contents.
final class FilePicker: NSObject {
  private var result: FlutterResult?
  private var loading: Progress?
  private var isCancelled = false

  /// Emptied when the app starts, as no transfer continues after that.
  private static let folder = FileManager.default.temporaryDirectory
    .appendingPathComponent("picked", isDirectory: true)

  override init() {
    try? FileManager.default.removeItem(at: Self.folder)
  }

  func pick(_ result: @escaping FlutterResult) {
    guard self.result == nil, let top = UIViewController.top else {
      result(FlutterError(code: "busy", message: "A picker is already open", details: nil))
      return
    }
    self.result = result
    let choice = UIAlertController(
      title: "What do you want to send?", message: nil, preferredStyle: .alert)
    choice.addAction(
      UIAlertAction(title: "Photos and videos", style: .default) { [weak self] _ in
        self?.pickPhotos()
      })
    choice.addAction(
      UIAlertAction(title: "Files", style: .default) { [weak self] _ in self?.pickDocuments() })
    choice.addAction(
      UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in self?.finish([]) })
    top.present(choice, animated: true)
  }

  private func finish(_ files: [URL]) {
    result?(files.map(\.path))
    result = nil
  }

  private func show(_ controller: UIViewController) {
    guard let top = UIViewController.top else { return finish([]) }
    top.present(controller, animated: true)
  }

  /// Each file gets its own folder, so that two can have the same name.
  private static func newPlace(for name: String) throws -> URL {
    let place = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    return place.appendingPathComponent(name)
  }
}

// MARK: - Files

extension FilePicker: UIDocumentPickerDelegate {
  private func pickDocuments() {
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
    picker.allowsMultipleSelection = true
    picker.delegate = self
    // Swiping the sheet away would otherwise not count as cancelling.
    picker.presentationController?.delegate = self
    show(picker)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    finish(
      urls.compactMap { url in
        guard let place = try? Self.newPlace(for: url.lastPathComponent) else { return nil }
        do {
          try FileManager.default.moveItem(at: url, to: place)
          return place
        } catch {
          return nil
        }
      })
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish([])
  }
}

extension FilePicker: UIAdaptivePresentationControllerDelegate {
  func presentationControllerDidDismiss(_ controller: UIPresentationController) {
    finish([])
  }
}

// MARK: - Photos and videos

extension FilePicker: PHPickerViewControllerDelegate {
  /// iOS shows this picker itself, so the app needs no access to the library.
  private func pickPhotos() {
    var settings = PHPickerConfiguration()
    settings.selectionLimit = 0
    // The originals. Otherwise iOS may convert them.
    settings.preferredAssetRepresentationMode = .current
    let picker = PHPickerViewController(configuration: settings)
    picker.delegate = self
    picker.presentationController?.delegate = self
    show(picker)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true) { [weak self] in
      guard let self else { return }
      if results.isEmpty { return self.finish([]) }
      self.load(results.map(\.itemProvider))
    }
  }

  private func load(_ items: [NSItemProvider]) {
    isCancelled = false
    let alert = UIAlertController(
      title: "Getting \(items.count == 1 ? "1 item" : "\(items.count) items") ready",
      message: "Items that are only in iCloud are downloaded first.",
      preferredStyle: .alert)
    alert.addAction(
      UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in
        self?.isCancelled = true
        self?.loading?.cancel()
        self?.finish([])
      })
    UIViewController.top?.present(alert, animated: true)
    loadNext(of: items[...], loaded: [], alert: alert)
  }

  /// Loads one after another, because videos can be very large.
  private func loadNext(
    of items: ArraySlice<NSItemProvider>, loaded: [URL], failed: Int = 0,
    alert: UIAlertController
  ) {
    if isCancelled { return }
    guard let item = items.first else {
      alert.dismiss(animated: true) { [weak self] in
        self?.report(failed: failed, thenFinish: loaded)
      }
      return
    }
    let type =
      item.registeredTypeIdentifiers.first { identifier in
        guard let type = UTType(identifier) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie)
      } ?? UTType.data.identifier
    loading = item.loadFileRepresentation(forTypeIdentifier: type) { [weak self] url, _ in
      // iOS deletes the file when this function returns.
      var place: URL?
      if let url, let new = try? Self.newPlace(for: url.lastPathComponent),
        (try? FileManager.default.moveItem(at: url, to: new)) != nil
      {
        place = new
      }
      DispatchQueue.main.async {
        self?.loadNext(
          of: items.dropFirst(), loaded: loaded + (place.map { [$0] } ?? []),
          failed: failed + (place == nil ? 1 : 0), alert: alert)
      }
    }
  }

  private func report(failed: Int, thenFinish loaded: [URL]) {
    if failed == 0 { return finish(loaded) }
    let alert = UIAlertController(
      title: failed == 1 ? "1 item was left out" : "\(failed) items were left out",
      message: "iOS could not read them. They may need an internet connection to iCloud.",
      preferredStyle: .alert)
    alert.addAction(
      UIAlertAction(title: "OK", style: .default) { [weak self] _ in self?.finish(loaded) })
    show(alert)
  }
}
