import 'file_names.dart';
import 'protocol.dart';

/// One file in an offer.
class OfferedFile {
  OfferedFile(this.path, this.size, {this.modified});

  /// Safe folder names followed by a safe file name.
  final List<String> path;
  final int size;

  /// When the original last changed, if the sender said so.
  final DateTime? modified;

  String get name => path.last;
}

/// The files that a sender wants to send. Nothing in it is dangerous to use.
class TransferPlan {
  TransferPlan(this.files, {this.isMove = false});

  /// Throws a [FormatException] if the offer is malformed or unsafe.
  factory TransferPlan.fromJson(List<Object?> json, {bool isMove = false}) {
    if (json.isEmpty || json.length > maxFiles) {
      throw const FormatException('Too few or too many files');
    }
    var total = 0;
    final files = <OfferedFile>[];
    for (final entry in json) {
      if (entry is! Json) throw const FormatException('Invalid file');
      final size = entry.field<int>('size');
      if (size < 0 || size > _maxTotal - total) {
        throw const FormatException('Invalid file size');
      }
      total += size;
      files.add(
        OfferedFile(
          safeRelativePath(entry.field('path')),
          size,
          modified: switch (entry['modified']) {
            final int time when time > 0 && time < _maxTime =>
              DateTime.fromMillisecondsSinceEpoch(time),
            _ => null,
          },
        ),
      );
    }
    return TransferPlan(List.unmodifiable(files), isMove: isMove);
  }

  /// The largest whole number that every JSON reader handles exactly: 8192 TB.
  static const _maxTotal = 1 << 53;

  /// The year 2100, which every file system can store.
  static const _maxTime = 4102444800000;

  final List<OfferedFile> files;

  /// Whether this is a move to a new phone, where files go back to the folders
  /// they had and one unreadable file does not stop the rest.
  final bool isMove;

  late final int totalBytes = files.fold(0, (sum, file) => sum + file.size);
}
