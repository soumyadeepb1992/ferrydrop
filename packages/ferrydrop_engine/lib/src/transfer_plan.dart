import 'file_names.dart';
import 'protocol.dart';

/// One file in an offer.
class OfferedFile {
  OfferedFile(this.path, this.size);

  /// Safe folder names followed by a safe file name.
  final List<String> path;
  final int size;

  String get name => path.last;
}

/// The files that a sender wants to send. Nothing in it is dangerous to use.
class TransferPlan {
  TransferPlan(this.files);

  /// Throws a [FormatException] if the offer is malformed or unsafe.
  factory TransferPlan.fromJson(List<Object?> json) {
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
      files.add(OfferedFile(safeRelativePath(entry.field('path')), size));
    }
    return TransferPlan(List.unmodifiable(files));
  }

  /// The largest whole number that every JSON reader handles exactly: 8192 TB.
  static const _maxTotal = 1 << 53;

  final List<OfferedFile> files;

  late final int totalBytes = files.fold(0, (sum, file) => sum + file.size);
}
