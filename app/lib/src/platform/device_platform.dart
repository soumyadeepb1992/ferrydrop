import 'dart:io';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

final devicePlatformProvider = Provider<DevicePlatform>(
  (ref) => switch (defaultTargetPlatform) {
    TargetPlatform.android => const AndroidPlatform(),
    TargetPlatform.iOS => const IosPlatform(),
    _ => const DevicePlatform(),
  },
);

/// Shown when `receivedFilesFolder` fails.
const storageProblem =
    'FerryDrop cannot save files to Downloads. Allow it to use storage in the '
    'system settings, then try again.';

/// Shown when the system's storage for keys fails.
const secureStorageProblem =
    'FerryDrop cannot reach the place where this system keeps passwords. '
    'Unlock it, for example by signing in again, then try again.';

/// Runs the transfer engine. It starts when first needed.
final engineProvider = FutureProvider<BackgroundEngine>(
  (ref) => BackgroundEngine.start(
    setUp: ref.watch(devicePlatformProvider).engineSetUp,
  ),
);

/// What the app needs from the operating system. This version suits computers.
class DevicePlatform {
  const DevicePlatform();

  /// A name for this device until the user chooses one.
  Future<String> defaultDeviceName() async => Platform.localHostname;

  /// Lets the user choose files. Empty if they change their mind.
  Future<List<SendableFile>> pickFiles() async => [
    for (final file in await openFiles())
      await SendableFile.fromFile(File(file.path)),
  ];

  /// Whether this device has a camera that [scanQrCode] can use.
  bool get canScan => false;

  /// Shows the camera until it sees a QR code. Null if the user cancels.
  ///
  /// Throws a [PlatformException] if the camera does not work. Its code is
  /// `denied` if the user does not allow it.
  Future<String?> scanQrCode() => throw UnsupportedError('No camera');

  /// Where the user finds received files, to complete a sentence.
  String get savedPlace => 'in Downloads, under FerryDrop';

  /// Whether the system soon stops transfers when the app is not on the screen.
  bool get mustStayOnScreen => false;

  /// The folder for received files, asking for permission if necessary.
  ///
  /// Throws a [FileSystemException] if there is none or the user refuses.
  Future<Directory> receivedFilesFolder() async {
    final downloads = await getDownloadsDirectory();
    if (downloads == null) {
      throw const FileSystemException('There is no Downloads folder');
    }
    return Directory('${downloads.path}/FerryDrop').create(recursive: true);
  }

  /// Prepares the engine's isolate, where files are read.
  void Function()? get engineSetUp => null;

  /// The free bytes in [folder], or null if unknown. Also works in the engine's
  /// isolate.
  Future<int?> freeSpace(Directory folder) async => null;

  /// Keeps transfers running when the app is not on the screen.
  Future<void> startKeepingAwake() => WakelockPlus.enable();

  Future<void> stopKeepingAwake() => WakelockPlus.disable();

  /// Makes other apps, such as the photo gallery, notice new files.
  Future<void> showInGallery(List<File> files) async {}
}

const _platform = MethodChannel('ferrydrop/platform');

/// Lets the engine's isolate call the system's own code.
void Function() _allowPlatformCalls(RootIsolateToken token) =>
    () => BackgroundIsolateBinaryMessenger.ensureInitialized(token);

/// What the Kotlin and Swift code have in common.
abstract class _PhonePlatform extends DevicePlatform {
  const _PhonePlatform();

  @override
  Future<String> defaultDeviceName() async =>
      (await _platform.invokeMethod<String>('deviceName'))!;

  @override
  bool get canScan => true;

  @override
  Future<String?> scanQrCode() => _platform.invokeMethod('scanQrCode');

  @override
  void Function() get engineSetUp =>
      _allowPlatformCalls(RootIsolateToken.instance!);

  @override
  Future<void> startKeepingAwake() =>
      _platform.invokeMethod('startKeepingAwake');

  @override
  Future<void> stopKeepingAwake() => _platform.invokeMethod('stopKeepingAwake');

  @override
  Future<void> showInGallery(List<File> files) => _platform.invokeMethod(
    'showInGallery',
    [for (final file in files) file.path],
  );
}

class IosPlatform extends _PhonePlatform {
  const IosPlatform();

  @override
  Future<List<SendableFile>> pickFiles() async => [
    for (final path in (await _platform.invokeListMethod<String>('pickFiles'))!)
      await SendableFile.fromFile(File(path)),
  ];

  @override
  String get savedPlace => 'in Photos or in the Files app, under FerryDrop';

  @override
  bool get mustStayOnScreen => true;

  /// The Files app shows this folder under the app's name.
  @override
  Future<Directory> receivedFilesFolder() => getApplicationDocumentsDirectory();

  @override
  Future<int?> freeSpace(Directory folder) =>
      _platform.invokeMethod<int>('freeSpace', folder.path);
}

class AndroidPlatform extends _PhonePlatform {
  const AndroidPlatform();

  static const _files = MethodChannel('ferrydrop/files');

  @override
  Future<List<SendableFile>> pickFiles() async {
    final picked = await _platform.invokeListMethod<Map<Object?, Object?>>(
      'pickFiles',
    );
    return [
      for (final file in picked!)
        _sendable(
          file['uri']! as String,
          file['name']! as String,
          file['size']! as int,
        ),
    ];
  }

  // These two are static because the engine's isolate gets a copy of whatever
  // they refer to.
  static SendableFile _sendable(String uri, String name, int size) =>
      SendableFile(path: name, size: size, open: (start) => _read(uri, start));

  static Stream<List<int>> _read(String uri, int start) async* {
    try {
      final handle = await _files.invokeMethod<int>('open', {
        'uri': uri,
        'start': start,
      });
      try {
        while (true) {
          final piece = await _files.invokeMethod<Uint8List>('read', handle);
          if (piece == null) return;
          yield piece;
        }
      } finally {
        await _files.invokeMethod<void>('close', handle);
      }
    } on PlatformException catch (error) {
      throw FileSystemException(error.message ?? 'Could not read the file');
    }
  }

  @override
  Future<Directory> receivedFilesFolder() async {
    try {
      final downloads = await _platform.invokeMethod<String>('downloadsFolder');
      return await Directory('$downloads/FerryDrop').create(recursive: true);
    } on PlatformException catch (error) {
      throw FileSystemException(error.message ?? 'No permission');
    }
  }

  @override
  Future<int?> freeSpace(Directory folder) =>
      _files.invokeMethod<int>('freeSpace', folder.path);
}

/// For the engine. A function of its own, so that the engine's isolate copies
/// only these two objects.
Future<int?> Function() freeSpaceOf(
  DevicePlatform platform,
  Directory folder,
) =>
    () => platform.freeSpace(folder);
