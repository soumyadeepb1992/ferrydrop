import 'dart:io';

import 'package:path/path.dart' as p;

/// A file that can be sent.
class SendableFile {
  /// For content that is not an ordinary file, such as an Android document.
  ///
  /// [open] gives the content from byte `start` on, and can be called more than
  /// once.
  SendableFile({
    required this.path,
    required this.size,
    required this.open,
    this.modified,
  });

  /// Sends [file] under [path], or under its own name.
  static Future<SendableFile> fromFile(File file, {String? path}) async {
    final original = await file.stat();
    if (original.type != FileSystemEntityType.file) {
      throw FileSystemException('Not a file', file.path);
    }
    return SendableFile(
      path: path ?? p.basename(file.path),
      size: original.size,
      open: (start) async* {
        final current = await file.stat();
        if (current.size != original.size ||
            current.modified != original.modified) {
          throw FileSystemException('The file changed', file.path);
        }
        yield* file.openRead(start);
      },
    );
  }

  /// Every file in [folder] and its subfolders. Links are skipped, because they
  /// can lead outside the folder that the user chose.
  static Future<List<SendableFile>> fromFolder(Directory folder) async {
    final parent = folder.absolute.parent.path;
    return [
      await for (final entry in folder.absolute.list(
        recursive: true,
        followLinks: false,
      ))
        if (entry is File)
          await fromFile(
            entry,
            path: p.split(p.relative(entry.path, from: parent)).join('/'),
          ),
    ];
  }

  /// The name, after any folder names, separated by "/".
  final String path;
  final int size;

  /// When the file last changed. Only used for a move to a new phone.
  final DateTime? modified;
  final Stream<List<int>> Function(int start) open;
}
