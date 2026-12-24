import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'device_identity.dart';
import 'protocol.dart';

/// Talks to one receiver, refusing any device with a different certificate.
class PeerConnection {
  /// Without a [fingerprint], the first certificate seen becomes the only one
  /// accepted. That is safe only while pairing, which verifies it.
  PeerConnection(this.host, this.port, {this._fingerprint}) {
    _client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = const Duration(seconds: 5)
      ..autoUncompress = false
      // Files go straight to the other device, even on a computer that uses a
      // proxy for the web.
      ..findProxy = null
      // Always called, because no certificate authority is trusted.
      ..badCertificateCallback = (certificate, _, _) {
        final actual = fingerprintOf(certificate.der);
        _fingerprint ??= actual;
        _isWrongDevice = actual != _fingerprint;
        return !_isWrongDevice;
      };
  }

  final String host;
  final int port;
  late final HttpClient _client;
  String? _fingerprint;
  bool _isWrongDevice = false;
  bool _isClosed = false;

  /// Sent with every request, once known.
  String? token;

  /// The receiver's identity. Only valid after a successful request.
  String get fingerprint => _fingerprint!;

  /// Sends a request and returns the answer. The [body] is either JSON or, with
  /// a [length], raw data.
  ///
  /// Every failure is reported as a [TransferException].
  Future<Json> send(
    String method,
    String path, {
    Json? json,
    Stream<List<int>>? body,
    int length = 0,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (_isClosed) {
      throw const TransferException(TransferFailure.connectionLost);
    }
    try {
      final request = await _client.openUrl(
        method,
        Uri.parse('https://$host:$port/v1/$path'),
      );
      // The same errors also arrive through the calls below.
      request.done.ignore();
      if (token case final token?) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        request.contentLength = length;
        await request.addStream(_watch(body, request, timeout));
      } else if (json != null) {
        final bytes = utf8.encode(jsonEncode(json));
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close().timeout(
        timeout,
        onTimeout: () {
          request.abort();
          throw TimeoutException(null);
        },
      );
      final answer = await readJson(response, limit: maxOfferMessage);
      if (response.statusCode == HttpStatus.ok) return answer;
      throw TransferException(TransferFailure.fromCode(answer['error']));
    } on IOException {
      throw TransferException(
        _isWrongDevice
            ? TransferFailure.wrongDevice
            : TransferFailure.connectionLost,
      );
    } on TimeoutException {
      throw const TransferException(TransferFailure.connectionLost);
    } on FormatException {
      throw const TransferException(TransferFailure.incompatible);
    }
  }

  /// Aborts [request] if the network stops accepting data. Without this, a
  /// device that leaves the Wi-Fi could stall a transfer for many minutes.
  Stream<List<int>> _watch(
    Stream<List<int>> body,
    HttpClientRequest request,
    Duration timeout,
  ) async* {
    Timer start() => Timer(
      timeout,
      () => request.abort(const SocketException('The connection stalled')),
    );
    var timer = start();
    try {
      await for (final chunk in body) {
        timer.cancel();
        timer = start();
        yield chunk;
      }
    } finally {
      timer.cancel();
    }
  }

  void close() {
    _isClosed = true;
    _client.close(force: true);
  }
}
