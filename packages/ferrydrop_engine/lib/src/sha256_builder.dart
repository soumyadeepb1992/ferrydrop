import 'package:crypto/crypto.dart';

import 'hex.dart';

/// Computes a SHA-256 checksum from data that arrives in pieces.
class Sha256Builder {
  final _result = _DigestSink();
  late final _input = sha256.startChunkedConversion(_result);

  void add(List<int> bytes) => _input.add(bytes);

  /// Ends the input and returns the checksum in lowercase hex.
  String close() {
    _input.close();
    return toHex(_result.digest!.bytes);
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) => digest = data;

  @override
  void close() {}
}
