import 'dart:typed_data';

String toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Decodes lowercase hex that must represent exactly [length] bytes.
Uint8List fromHex(String text, int length) {
  if (text.length != length * 2 || !RegExp(r'^[0-9a-f]*$').hasMatch(text)) {
    throw FormatException('Expected $length bytes of lowercase hex');
  }
  return Uint8List.fromList([
    for (var i = 0; i < text.length; i += 2)
      int.parse(text.substring(i, i + 2), radix: 16),
  ]);
}
