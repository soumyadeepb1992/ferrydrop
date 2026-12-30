import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'file_names.dart';

/// A file to put in a [ZipStream].
typedef ZipEntry = ({
  String path,
  int size,
  DateTime? modified,
  Stream<List<int>> Function() open,
});

/// Makes a zip file while it is being sent, so that it is never stored.
///
/// The files are not compressed. Photos and videos already are, and it makes
/// [length] known in advance, so that a browser can show its progress. They are
/// still written as "deflate" data, in blocks that say that they are not
/// compressed: only that way does a program that unpacks while downloading know
/// where a file ends. The checksum follows each file, because it is not known
/// earlier.
class ZipStream {
  ZipStream(Iterable<ZipEntry> entries) {
    final taken = <String>{};
    var offset = 0;
    for (final entry in entries) {
      final slash = entry.path.lastIndexOf('/') + 1;
      final folder = entry.path.substring(0, slash);
      final name = availableFileName(
        entry.path.substring(slash),
        // Most systems do not tell capitals apart.
        (name) => taken.contains('$folder$name'.toLowerCase()),
      );
      taken.add('$folder$name'.toLowerCase());
      final file = _ZipFile(entry, utf8.encode('$folder$name'), offset);
      _files.add(file);
      offset += file.length;
    }
    _directoryStart = offset;
    for (final file in _files) {
      offset += file.directoryEntry().length;
    }
    _directorySize = offset - _directoryStart;
    length = offset + _end().length;
  }

  final _files = <_ZipFile>[];
  late final int _directoryStart;
  late final int _directorySize;

  /// The size of the whole zip file.
  late final int length;

  /// The zip file. Fails with a [FormatException] if a file no longer has the
  /// size that it had.
  Stream<List<int>> read() async* {
    for (final file in _files) {
      yield* file.read();
    }
    for (final file in _files) {
      yield file.directoryEntry();
    }
    yield _end();
  }

  Uint8List _end() {
    final needs64 =
        _files.length >= 0xffff ||
        _directorySize >= _limit ||
        _directoryStart >= _limit;
    final bytes = _Bytes();
    if (needs64) {
      bytes
        ..number(4, 0x06064b50)
        ..number(8, 44)
        ..number(2, 45)
        ..number(2, 45)
        ..number(4, 0)
        ..number(4, 0)
        ..number(8, _files.length)
        ..number(8, _files.length)
        ..number(8, _directorySize)
        ..number(8, _directoryStart)
        ..number(4, 0x07064b50)
        ..number(4, 0)
        ..number(8, _directoryStart + _directorySize)
        ..number(4, 1);
    }
    final count = needs64 ? 0xffff : _files.length;
    bytes
      ..number(4, 0x06054b50)
      ..number(2, 0)
      ..number(2, 0)
      ..number(2, count)
      ..number(2, count)
      ..number(4, needs64 ? _limit : _directorySize)
      ..number(4, needs64 ? _limit : _directoryStart)
      ..number(2, 0);
    return bytes.take();
  }
}

/// From this size on, a zip file needs its 64-bit fields.
const _limit = 0xffffffff;

class _ZipFile {
  _ZipFile(this.entry, this.name, this.offset);

  /// The most that one block can hold.
  static const _maxBlock = 0xffff;

  final ZipEntry entry;
  final List<int> name;
  final int offset;
  int _checksum = 0;

  /// The size with the five bytes before each block. An empty file has one.
  late final int _packedSize =
      entry.size + max(1, (entry.size / _maxBlock).ceil()) * 5;
  late final bool _isLarge = _packedSize >= _limit;

  int get length => _localHeader().length + _packedSize + _descriptor().length;

  Stream<List<int>> read() async* {
    yield _localHeader();
    final checksum = Crc32();
    var left = entry.size;
    var leftInBlock = 0;
    if (left == 0) yield _blockHeader(0, isLast: true);
    if (left > 0) {
      await for (var chunk in entry.open()) {
        if (chunk.length > left) throw const FormatException('The file grew');
        checksum.add(chunk);
        while (chunk.isNotEmpty) {
          if (leftInBlock == 0) {
            leftInBlock = min(left, _maxBlock);
            yield _blockHeader(leftInBlock, isLast: leftInBlock == left);
          }
          final count = min(chunk.length, leftInBlock);
          yield count == chunk.length ? chunk : chunk.sublist(0, count);
          chunk = count == chunk.length ? const [] : chunk.sublist(count);
          leftInBlock -= count;
          left -= count;
        }
      }
    }
    if (left != 0) throw const FormatException('The file became shorter');
    _checksum = checksum.value;
    yield _descriptor();
  }

  static Uint8List _blockHeader(int size, {required bool isLast}) =>
      (_Bytes()
            ..number(1, isLast ? 1 : 0)
            ..number(2, size)
            ..number(2, size ^ 0xffff))
          .take();

  /// What the local header and the directory have in common.
  void _addDescription(_Bytes bytes, {required bool needs64}) {
    // MS-DOS times start in 1980 and have no time zone.
    final time = (entry.modified ?? DateTime.now()).toLocal();
    final isValid = time.year >= 1980 && time.year < 2108;
    bytes
      ..number(2, needs64 ? 45 : 20)
      // The checksum comes later, and the name is in UTF-8.
      ..number(2, 1 << 3 | 1 << 11)
      ..number(2, 8)
      ..number(
        2,
        isValid ? time.hour << 11 | time.minute << 5 | time.second ~/ 2 : 0,
      )
      ..number(
        2,
        isValid ? (time.year - 1980) << 9 | time.month << 5 | time.day : 33,
      );
  }

  Uint8List _localHeader() {
    final bytes = _Bytes()..number(4, 0x04034b50);
    _addDescription(bytes, needs64: _isLarge);
    bytes
      ..number(4, 0)
      ..number(4, _isLarge ? _limit : 0)
      ..number(4, _isLarge ? _limit : 0)
      ..number(2, name.length)
      ..number(2, _isLarge ? 20 : 0)
      ..add(name);
    if (_isLarge) {
      // Says that the sizes after the file have 64 bits.
      bytes
        ..number(2, 1)
        ..number(2, 16)
        ..number(8, 0)
        ..number(8, 0);
    }
    return bytes.take();
  }

  Uint8List _descriptor() {
    final width = _isLarge ? 8 : 4;
    return (_Bytes()
          ..number(4, 0x08074b50)
          ..number(4, _checksum)
          ..number(width, _packedSize)
          ..number(width, entry.size))
        .take();
  }

  Uint8List directoryEntry() {
    final isFar = offset >= _limit;
    final bytes = _Bytes()
      ..number(4, 0x02014b50)
      // Made by version 4.5 for Unix, which sets the permissions below.
      ..number(2, 3 << 8 | 45);
    _addDescription(bytes, needs64: _isLarge || isFar);
    final extra = (_isLarge ? 16 : 0) + (isFar ? 8 : 0);
    bytes
      ..number(4, _checksum)
      ..number(4, _isLarge ? _limit : _packedSize)
      ..number(4, _isLarge ? _limit : entry.size)
      ..number(2, name.length)
      ..number(2, extra == 0 ? 0 : extra + 4)
      ..number(2, 0)
      ..number(2, 0)
      ..number(2, 0)
      // An ordinary file that its owner can change.
      ..number(4, 0x81a4 << 16)
      ..number(4, isFar ? _limit : offset)
      ..add(name);
    if (extra > 0) {
      bytes
        ..number(2, 1)
        ..number(2, extra);
      if (_isLarge) {
        bytes
          ..number(8, entry.size)
          ..number(8, _packedSize);
      }
      if (isFar) bytes.number(8, offset);
    }
    return bytes.take();
  }
}

class _Bytes {
  final _builder = BytesBuilder();

  void add(List<int> bytes) => _builder.add(bytes);

  /// Adds [value] in [width] bytes, lowest first.
  void number(int width, int value) {
    for (var i = 0; i < width; i++) {
      _builder.addByte(value >> 8 * i & 0xff);
    }
  }

  Uint8List take() => _builder.takeBytes();
}

/// The checksum that zip files use.
class Crc32 {
  /// The second to fourth part handle four bytes at once.
  static final _table = () {
    final table = Uint32List(1024);
    for (var i = 0; i < 1024; i++) {
      var value = i < 256 ? i : table[i - 256];
      for (var bit = 0; i < 256 && bit < 8; bit++) {
        value = value.isOdd ? value >> 1 ^ 0xedb88320 : value >> 1;
      }
      table[i] = i < 256 ? value : table[value & 0xff] ^ value >> 8;
    }
    return table;
  }();

  int _state = 0xffffffff;

  int get value => _state ^ 0xffffffff;

  void add(List<int> data) {
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    final table = _table;
    var state = _state;
    var i = 0;
    for (final end = bytes.length - 3; i < end; i += 4) {
      state ^=
          bytes[i] |
          bytes[i + 1] << 8 |
          bytes[i + 2] << 16 |
          bytes[i + 3] << 24;
      state =
          table[768 + (state & 0xff)] ^
          table[512 + (state >> 8 & 0xff)] ^
          table[256 + (state >> 16 & 0xff)] ^
          table[state >> 24];
    }
    for (; i < bytes.length; i++) {
      state = table[(state ^ bytes[i]) & 0xff] ^ state >> 8;
    }
    _state = state;
  }
}
