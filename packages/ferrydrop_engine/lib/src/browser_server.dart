import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Starts an HTTPS server that also answers browsers that connect without
/// encryption, by sending them to the encrypted page. This happens when someone
/// types the address without "https://". Otherwise they would only see that the
/// connection failed.
Future<HttpServer> bindBrowserServer(int port, SecurityContext context) async {
  final server = await ServerSocket.bind(InternetAddress.anyIPv4, port);
  return HttpServer.listenOn(_SecureSockets(server, context));
}

/// The encrypted connections of [_server].
class _SecureSockets extends StreamView<Socket> implements ServerSocket {
  factory _SecureSockets(ServerSocket server, SecurityContext context) {
    final secured = StreamController<Socket>();
    server.listen((socket) async {
      try {
        final secure = await _secure(socket, context);
        if (secure == null) return;
        if (secured.isClosed) {
          secure.destroy();
        } else {
          secured.add(secure);
        }
      } on Exception {
        // A browser hangs up here when it first sees the certificate.
        socket.destroy();
      }
    }, onDone: secured.close);
    return _SecureSockets._(server, secured.stream);
  }

  _SecureSockets._(this._server, super.stream);

  final ServerSocket _server;

  @override
  InternetAddress get address => _server.address;

  @override
  int get port => _server.port;

  @override
  Future<ServerSocket> close() => _server.close();

  static const _firstByteTimeout = Duration(seconds: 10);

  /// Every encrypted connection starts with this byte, and no HTTP request does.
  static const _tlsHandshake = 0x16;

  static Future<Socket?> _secure(Socket socket, SecurityContext context) async {
    final first = Completer<List<int>>();
    late final StreamSubscription<List<int>> subscription;
    subscription = socket.listen(
      (data) {
        // The secure socket, or the redirect, takes over from here.
        subscription.pause();
        first.complete(data);
      },
      onError: (Object _) {
        if (!first.isCompleted) first.complete(const []);
      },
      onDone: () {
        if (!first.isCompleted) first.complete(const []);
      },
    );
    final data = await first.future.timeout(
      _firstByteTimeout,
      onTimeout: () => const [],
    );
    if (data.isEmpty) {
      socket.destroy();
      return null;
    }
    if (data.first == _tlsHandshake) {
      return SecureSocket.secureServer(socket, context, bufferedData: data);
    }
    // The address that was typed, since this device can have several.
    final host = RegExp(
      r'^host: *([0-9.]+:[0-9]+)\r?$',
      caseSensitive: false,
      multiLine: true,
    ).firstMatch(latin1.decode(data))?[1];
    if (host == null) {
      socket.destroy();
      return null;
    }
    socket.add(
      ascii.encode(
        'HTTP/1.1 307 Temporary Redirect\r\n'
        'Location: https://$host/\r\n'
        'Content-Length: 0\r\n'
        'Connection: close\r\n\r\n',
      ),
    );
    await socket.flush();
    await socket.close();
    socket.destroy();
    return null;
  }
}
