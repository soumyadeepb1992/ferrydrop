import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'transfer_plan.dart';

/// A file that arrived and was verified before its transfer was interrupted.
typedef SavedFile = ({String path, String sha256, int modified});

/// What a folder of half-received files says about the transfer it belongs to,
/// so that the transfer can continue after the app has been closed.
///
/// The file has one line for each event. Adding a line is quick however many
/// files there are, and a crash can damage only the last one.
class UnfinishedTransfer {
  UnfinishedTransfer._(this.folder, this._places);

  static const _fileName = 'progress.jsonl';

  /// The same files from the same sender always get the same name, so the
  /// transfer can also continue if the user picks them again.
  static String folderName(String senderId, TransferPlan plan) =>
      '${sha256.convert(utf8.encode(jsonEncode([
        senderId,
        if (plan.isMove) 'move',
        for (final file in plan.files) [file.path, file.size],
      ])))}';

  final Directory folder;

  /// The folders where received files can be.
  final List<Directory> _places;

  /// The ID of the transfer that the user last accepted.
  String? id;
  final saved = <int, SavedFile>{};

  File get _file => File(p.join(folder.path, _fileName));

  /// Reads what is known. Finds nothing if the transfer is new.
  static Future<UnfinishedTransfer> open(
    Directory folder,
    List<Directory> places,
  ) async {
    final transfer = UnfinishedTransfer._(folder, places);
    try {
      const LineSplitter()
          .convert(await transfer._file.readAsString())
          .forEach(transfer._read);
    } on FileSystemException {
      // New, or unreadable, which is the same as new.
    }
    return transfer;
  }

  void _read(String line) {
    try {
      switch (jsonDecode(line)) {
        case {'id': final String id}:
          this.id = id;
        case {
              'file': final int index,
              'path': final String path,
              'sha256': final String sha256,
              'modified': final int modified,
            }
            // Other programs can write here too.
            when _places.any((place) => p.isWithin(place.path, path)):
          saved[index] = (path: path, sha256: sha256, modified: modified);
      }
    } on FormatException {
      // Cut short by a crash.
    }
  }

  Future<void> accept(String id) async {
    this.id = id;
    await folder.create(recursive: true);
    await _add({'id': id});
  }

  Future<void> addSaved(int index, File file, String sha256) async => _add({
    'file': index,
    'path': file.path,
    'sha256': sha256,
    'modified': (await file.lastModified()).millisecondsSinceEpoch,
  });

  // Starts with a line break, in case a crash cut the last line short.
  Future<void> _add(Map<String, Object> line) => _file.writeAsString(
    '\n${jsonEncode(line)}',
    mode: FileMode.append,
    flush: true,
  );

  /// The saved copy of file [index], if it is still there and unchanged.
  Future<SavedFile?> findSaved(int index, OfferedFile offer) async {
    final file = saved[index];
    if (file == null) return null;
    final stat = await File(file.path).stat();
    final isSame =
        stat.type == FileSystemEntityType.file &&
        stat.size == offer.size &&
        stat.modified.millisecondsSinceEpoch == file.modified;
    return isSame ? file : null;
  }

  /// When anything in [folder] last changed.
  static Future<DateTime> lastChange(Directory folder) async {
    var latest = (await folder.stat()).modified;
    await for (final entry in folder.list(followLinks: false)) {
      final modified = (await entry.stat()).modified;
      if (modified.isAfter(latest)) latest = modified;
    }
    return latest;
  }
}
