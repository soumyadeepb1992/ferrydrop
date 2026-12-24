import 'dart:io';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

final devicePlatformProvider = Provider<DevicePlatform>(
  (ref) => defaultTargetPlatform == TargetPlatform.android
      ? AndroidPlatform()
      : const DevicePlatform(),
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

  /// The free bytes in [folder], or null if unknown.
  Future<int?> freeSpace(Directory folder) async => null;

  /// Keeps transfers running when the app is not on the screen.
  Future<void> startKeepingAwake() async {}

  Future<void> stopKeepingAwake() async {}

  /// Makes other apps, such as the photo gallery, notice new files.
  Future<void> showInGallery(List<File> files) async {}
}

class AndroidPlatform extends DevicePlatform {
  static const _platform = MethodChannel('ferrydrop/platform');
  static const _files = MethodChannel('ferrydrop/files');

  @override
  Future<String> defaultDeviceName() async =>
      (await _platform.invokeMethod<String>('deviceName'))!;

  @override
  Future<List<SendableFile>> pickFiles() async {
    final picked = await _platform.invokeListMethod<Map<Object?, Object?>>(
      'pickFiles',
    );
    return [
      for (final file in picked!)
        SendableFile(
          path: file['name']! as String,
          size: file['size']! as int,
          open: (start) => _read(file['uri']! as String, start),
        ),
    ];
  }

  Stream<List<int>> _read(String uri, int start) async* {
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
