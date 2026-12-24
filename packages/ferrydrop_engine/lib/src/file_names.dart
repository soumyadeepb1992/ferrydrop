import 'dart:convert';

/// Longest name [safeFileName] returns, in UTF-8 bytes.
///
/// Most file systems allow 255. The rest is headroom for the " (2)" that
/// [availableFileName] adds and for the suffix of a partly received file.
const maxFileNameBytes = 230;

const _fallbackName = 'file';

/// Characters that Windows forbids, control characters, and the invisible
/// direction marks that can make "gpj.exe" display as "exe.jpg".
final _forbidden = RegExp(
  r'[<>:"|?*\x00-\x1F\x7F-\x9F\u200E\u200F\u202A-\u202E\u2066-\u2069]',
);

/// Device names that Windows reserves, with or without an extension.
final _reservedOnWindows = RegExp(
  r'^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³])\s*(\.|$)',
  caseSensitive: false,
);

/// Turns a name chosen by the sending device into one that is safe to create
/// on any platform. Any folders in [untrusted] are dropped.
String safeFileName(String untrusted) =>
    _safeSegment(untrusted.split(RegExp(r'[/\\]')).last);

/// Turns a relative path chosen by the sending device into safe segments,
/// for receiving a folder.
///
/// Throws a [FormatException] if the path is empty, is absolute or tries to leave the
/// destination folder. An honest sender never produces such a path, so the
/// transfer should be refused rather than repaired.
List<String> safeRelativePath(String untrusted) {
  final segments = untrusted.split(RegExp(r'[/\\]'));
  final isAbsolute =
      segments.first.isEmpty || RegExp(r'^[A-Za-z]:').hasMatch(untrusted);
  // Windows ignores trailing dots and spaces, so ".. " also means "..".
  final escapes = segments.any((s) => RegExp(r'^\s*\.\.[. ]*$').hasMatch(s));
  final safe = [
    for (final segment in segments)
      if (segment.isNotEmpty && segment != '.') _safeSegment(segment),
  ];
  if (isAbsolute || escapes || safe.isEmpty) {
    throw FormatException('Unsafe path from sender', untrusted);
  }
  return safe;
}

/// Returns [name], or "name (1).ext", "name (2).ext" and so on until [isTaken]
/// returns false, so that a received file never replaces an existing one.
String availableFileName(String name, bool Function(String name) isTaken) {
  if (!isTaken(name)) return name;
  final (stem, extension) = _splitExtension(name);
  for (var i = 1; ; i++) {
    final candidate = '$stem ($i)$extension';
    if (!isTaken(candidate)) return candidate;
  }
}

String _safeSegment(String segment) {
  var name = _trim(segment.replaceAll(_forbidden, '_'));
  if (name.isEmpty) return _fallbackName;
  if (_reservedOnWindows.hasMatch(name)) name = '_$name';
  return _shorten(name);
}

/// Windows drops trailing dots and spaces, which would make two different
/// names refer to the same file.
String _trim(String name) =>
    name.trimLeft().replaceFirst(RegExp(r'[.\s]+$'), '');

String _shorten(String name) {
  if (utf8.encode(name).length <= maxFileNameBytes) return name;
  var (stem, extension) = _splitExtension(name);
  // An "extension" this long is really part of the name.
  if (utf8.encode(extension).length > 32) (stem, extension) = (name, '');

  final budget = maxFileNameBytes - utf8.encode(extension).length;
  final kept = StringBuffer();
  var used = 0;
  // Go by code point so that a multi-byte character is never cut in half.
  for (final rune in stem.runes) {
    final character = String.fromCharCode(rune);
    used += utf8.encode(character).length;
    if (used > budget) break;
    kept.write(character);
  }
  return _trim('$kept$extension');
}

(String stem, String extension) _splitExtension(String name) {
  final dot = name.lastIndexOf('.');
  // A leading dot marks a hidden file, not an extension.
  return dot <= 0 ? (name, '') : (name.substring(0, dot), name.substring(dot));
}
