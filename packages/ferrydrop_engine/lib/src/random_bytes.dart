import 'dart:math';
import 'dart:typed_data';

final _random = Random.secure();

/// Unpredictable bytes from the operating system, for keys and secrets.
Uint8List randomBytes(int length) => Uint8List.fromList(
  List.generate(length, (_) => _random.nextInt(256), growable: false),
);
