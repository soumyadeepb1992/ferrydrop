import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'browser_page.dart';
import 'browser_server.dart';
import 'device_identity.dart';
import 'hex.dart';
import 'incoming_transfer.dart';
import 'paired_device.dart';
import 'pairing.dart';
import 'protocol.dart';
import 'receiver_requests.dart';
import 'request_handling.dart';
import 'sendable_file.dart';
import 'transfer_inbox.dart';
import 'zip_stream.dart';

/// How a browser can connect. It works once, for a limited time.
class BrowserInvite {
  BrowserInvite._(this.urls, this.code, this._token, this._expires);

  /// The addresses to type, most likely first.
  final List<String> urls;

  /// Six digits to type on the page.
  final String code;
  final String _token;
  final DateTime _expires;

  /// For a QR code. It includes a secret, so there is nothing left to type. The
  /// secret follows a "#", which keeps it out of requests and server logs.
  String get link => '${urls.first}/#$_token';
}

/// Exchanges files with a browser on a device that does not have the app.
class BrowserShare {
  BrowserShare({
    required this.deviceName,
    required Directory destination,
    required Future<bool> Function(IncomingOffer offer) onOffer,
    required void Function(IncomingTransfer transfer) onTransfer,
    required this.onText,
    required this.onChange,
    Future<int?> Function()? freeSpace,
    this.inviteLifetime = const Duration(minutes: 10),
  }) : _inbox = TransferInbox(
         destination: destination,
         onOffer: onOffer,
         onTransfer: onTransfer,
         freeSpace: freeSpace,
         answerTimeout: const Duration(minutes: 2),
         idleTimeout: const Duration(minutes: 10),
       );

  final String deviceName;

  /// Called when the browser sends a text or link.
  final void Function(String senderName, String text) onText;

  /// Called when [invite], [browserName] or [sentBytes] may have changed. This
  /// can be thousands of times a second.
  final void Function() onChange;
  final Duration inviteLifetime;

  /// The port to prefer, because people may have to type it.
  static const preferredPort = 8443;
  static const _maxWrongCodes = 5;
  static const _cookie = 'ferrydrop';

  final TransferInbox _inbox;
  final _files = <String, SendableFile>{};
  final _sentBytes = <String, int>{};
  final _texts = <String, String>{};

  late HttpServer _server;
  late List<InternetAddress> _addresses;
  late DeviceIdentity _identity;
  BrowserInvite? _invite;
  Timer? _inviteTimer;
  int _wrongCodes = 0;
  int _downloads = 0;
  String? _session;

  /// How to connect, or null once a browser has, or the invite has ended.
  BrowserInvite? get invite => _invite;

  /// The connected browser, such as "Safari on iPhone".
  String? get browserName => _browserName;
  String? _browserName;

  /// The certificate's SHA-256 fingerprint, which a careful user can compare
  /// with the one that the browser shows.
  String get fingerprint => _identity.fingerprint;

  /// The files that the browser can download, by ID.
  Map<String, SendableFile> get files => Map.unmodifiable(_files);

  /// The texts that the browser shows, by ID.
  Map<String, String> get texts => Map.unmodifiable(_texts);

  /// How far the browser has got with downloading a file.
  int sentBytes(String fileId) => _sentBytes[fileId] ?? 0;

  /// Starts serving the page on [addresses], or on this device's own addresses.
  ///
  /// Throws a [SocketException] if the device is not on a network.
  Future<void> start({List<InternetAddress>? addresses, int? port}) async {
    final found = _addresses = addresses ?? await localAddresses();
    if (found.isEmpty) throw const SocketException('Not on a network');
    _identity = await _createIdentity(found);
    await _inbox.open();
    _server = await _bind(port);
    _server.listen(
      (request) => answerRequest(request, _answer),
      // Failed handshakes arrive here. The certificate warning causes some.
      onError: (_) {},
    );
    createInvite();
  }

  /// Creates a key in the background, because it could freeze the screen for a
  /// moment. This is static so that nothing else is copied there.
  static Future<DeviceIdentity> _createIdentity(
    List<InternetAddress> addresses,
  ) async {
    final (certificate, key) = await Isolate.run(() {
      final identity = DeviceIdentity.forBrowser(addresses);
      return (identity.certificatePem, identity.privateKeyPem);
    });
    return DeviceIdentity(certificatePem: certificate, privateKeyPem: key);
  }

  Future<HttpServer> _bind(int? port) async {
    Future<HttpServer> bind(int port) =>
        bindBrowserServer(port, _identity.securityContext);
    if (port != null) return bind(port);
    try {
      return await bind(preferredPort);
    } on SocketException {
      return bind(0);
    }
  }

  Future<void> stop() async {
    _inviteTimer?.cancel();
    _invite = null;
    _session = null;
    await _inbox.close();
    await _server.close(force: true);
  }

  /// Lets a new browser connect. The one that was connected stays connected
  /// until then.
  void createInvite() {
    _wrongCodes = 0;
    final code = '${Random.secure().nextInt(1000000)}'.padLeft(6, '0');
    _invite = BrowserInvite._(
      [
        for (final address in _addresses)
          'https://${address.address}:${_server.port}',
      ],
      code,
      toHex(newSecret()),
      DateTime.now().add(inviteLifetime),
    );
    _inviteTimer?.cancel();
    _inviteTimer = Timer(inviteLifetime, _endInvite);
    onChange();
  }

  void _endInvite() {
    _inviteTimer?.cancel();
    _invite = null;
    onChange();
  }

  void addFiles(Iterable<SendableFile> files) {
    for (final file in files) {
      _files[toHex(newSecret())] = file;
    }
    onChange();
  }

  void addText(String text) {
    _texts[toHex(newSecret())] = text;
    onChange();
  }

  void removeText(String id) {
    _texts.remove(id);
    onChange();
  }

  void removeFile(String id) {
    _files.remove(id);
    _sentBytes.remove(id);
    onChange();
  }

  Future<(int, Json)?> _answer(HttpRequest request) async {
    _setSecurityHeaders(request.response.headers);
    final path = request.uri.pathSegments;
    if (request.method == 'GET' && path.isEmpty) {
      await _sendPage(request.response);
      return null;
    }
    if (path.isEmpty || path.first != 'api') {
      return (
        HttpStatus.notFound,
        {'error': TransferFailure.incompatible.code},
      );
    }
    // Browsers do not let one site send this header to another, so a page the
    // user has open elsewhere cannot act through their session.
    if (request.method != 'GET' &&
        request.headers.value('x-ferrydrop') != '1') {
      throw const TransferException(TransferFailure.notPaired);
    }
    if (request.method == 'POST' && path.length == 2 && path[1] == 'connect') {
      return (HttpStatus.ok, await _connect(request));
    }

    final session = _authenticate(request);
    switch (path) {
      case ['api', 'files'] when request.method == 'GET':
        return (HttpStatus.ok, _listFiles());
      case ['api', 'all-files'] when request.method == 'GET':
        await _sendAllFiles(request.response);
        return null;
      case ['api', 'files', final id] when request.method == 'GET':
        await _sendFile(request, id);
        return null;
      case ['api', 'text'] when request.method == 'POST':
        onText(_browserName!, await readText(liveBody(request)));
        return (HttpStatus.ok, const <String, Object?>{});
      case ['api', 'transfers', final id, ...final rest]:
        return (
          HttpStatus.ok,
          await _inbox.answer(
            request,
            senderId: session,
            senderName: _browserName!,
            id: id,
            rest: rest,
          ),
        );
      default:
        throw const FormatException('Unknown request');
    }
  }

  static void _setSecurityHeaders(HttpHeaders headers) => headers
    ..set('X-Content-Type-Options', 'nosniff')
    ..set('Referrer-Policy', 'no-referrer')
    ..set('Cache-Control', 'no-store')
    ..set('Cross-Origin-Resource-Policy', 'same-origin');

  Future<void> _sendPage(HttpResponse response) {
    final nonce = toHex(newSecret());
    response.headers
      ..contentType = ContentType.html
      ..set(
        'Content-Security-Policy',
        "default-src 'none'; connect-src 'self'; "
            "script-src 'nonce-$nonce'; style-src 'nonce-$nonce'; "
            "base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
      );
    response.write(browserPage(nonce));
    return response.close();
  }

  Future<Json> _connect(HttpRequest request) async {
    final message = await readSmallJson(request);
    final secret = message.field<String>('secret');
    final invite = _invite;
    if (invite == null || DateTime.now().isAfter(invite._expires)) {
      throw const TransferException(TransferFailure.outOfStep);
    }
    final isRight =
        constantTimeEquals(secret.codeUnits, invite.code.codeUnits) ||
        constantTimeEquals(secret.codeUnits, invite._token.codeUnits);
    if (!isRight) {
      // Six digits are only safe if nobody can try them all.
      if (++_wrongCodes >= _maxWrongCodes) _endInvite();
      throw const TransferException(TransferFailure.declined);
    }
    final session = _session = toHex(newSecret());
    _browserName = _describe(
      request.headers.value(HttpHeaders.userAgentHeader) ?? '',
    );
    request.response.cookies.add(
      Cookie(_cookie, session)
        ..httpOnly = true
        ..secure = true
        ..sameSite = SameSite.strict
        ..path = '/api',
    );
    _endInvite();
    return {'name': deviceName};
  }

  String _authenticate(HttpRequest request) {
    final session = _session;
    final isKnown =
        session != null &&
        request.cookies.any(
          (cookie) =>
              cookie.name == _cookie &&
              constantTimeEquals(cookie.value.codeUnits, session.codeUnits),
        );
    if (!isKnown) throw const TransferException(TransferFailure.notPaired);
    return session;
  }

  Json _listFiles() => {
    'name': deviceName,
    // The page keeps its device awake while this is true.
    'isDownloading': _downloads > 0,
    'texts': [..._texts.values],
    'files': [
      for (final MapEntry(key: id, value: file) in _files.entries)
        {'id': id, 'name': file.path, 'size': file.size},
    ],
  };

  Future<void> _sendFile(HttpRequest request, String id) async {
    final file = _files[id];
    final response = request.response;
    if (file == null) {
      return response.sendJson({
        'error': TransferFailure.cancelled.code,
      }, status: HttpStatus.notFound);
    }
    // Browsers use this to continue an interrupted download.
    final range = RegExp(r'^bytes=(\d{1,16})-(\d{0,16})$')
        .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
    var start = 0;
    var end = file.size;
    if (range != null) {
      start = int.parse(range[1]!);
      if (range[2]!.isNotEmpty) end = min(end, int.parse(range[2]!) + 1);
      if (start >= end) {
        response
          ..statusCode = HttpStatus.requestedRangeNotSatisfiable
          ..headers.set(HttpHeaders.contentRangeHeader, 'bytes */${file.size}');
        return response.close();
      }
      response
        ..statusCode = HttpStatus.partialContent
        ..headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-${end - 1}/${file.size}',
        );
    }
    response.headers
      ..contentType = ContentType.binary
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set(HttpHeaders.etagHeader, '"$id"');
    await _download(
      response,
      file.path.split('/').last,
      end - start,
      end > start ? _read(id, file, start, end) : const Stream.empty(),
    );
  }

  /// Sends every file as one zip file. An iPhone would otherwise ask about each
  /// file, and browsers cannot save several files in one go.
  Future<void> _sendAllFiles(HttpResponse response) {
    final zip = ZipStream([
      for (final MapEntry(key: id, value: file) in _files.entries)
        (
          path: file.path,
          size: file.size,
          modified: file.modified,
          open: () => _read(id, file, 0, file.size),
        ),
    ]);
    response.headers
      ..contentType = ContentType('application', 'zip')
      ..set(HttpHeaders.acceptRangesHeader, 'none');
    return _download(response, 'FerryDrop.zip', zip.length, zip.read());
  }

  Future<void> _download(
    HttpResponse response,
    String name,
    int length,
    Stream<List<int>> content,
  ) async {
    final encoded = Uri.encodeComponent(name).replaceAll("'", '%27');
    response
      ..bufferOutput = false
      ..contentLength = length
      ..headers.set(
        'Content-Disposition',
        "attachment; filename*=UTF-8''$encoded",
      );
    _downloads++;
    try {
      await response.addStream(content);
      await response.close();
    } finally {
      _downloads--;
    }
  }

  Stream<List<int>> _read(
    String id,
    SendableFile file,
    int start,
    int end,
  ) async* {
    var position = start;
    await for (var chunk in file.open(start)) {
      if (chunk.length > end - position) {
        chunk = chunk.sublist(0, end - position);
      }
      yield chunk;
      position += chunk.length;
      if (_files.containsKey(id)) _sentBytes[id] = position;
      onChange();
      if (position == end) return;
    }
  }

  /// A name such as "Safari on iPhone". The browser chooses what it says about
  /// itself, so only known words are used.
  static String _describe(String userAgent) {
    String? find(Map<String, String> names) => names.entries
        .where((entry) => userAgent.contains(entry.key))
        .firstOrNull
        ?.value;
    // Order matters, because browsers also mention the ones they imitate.
    final browser = find(const {
      'Edg': 'Edge',
      'OPR/': 'Opera',
      'SamsungBrowser': 'Samsung Internet',
      'Firefox': 'Firefox',
      'FxiOS': 'Firefox',
      'CriOS': 'Chrome',
      'Chrome': 'Chrome',
      'Safari': 'Safari',
    });
    final system = find(const {
      'iPhone': 'iPhone',
      'iPad': 'iPad',
      'Android': 'Android',
      'Windows': 'Windows',
      'Macintosh': 'Mac',
      'CrOS': 'Chromebook',
      'Linux': 'Linux',
    });
    return cleanDeviceName(
      '${browser ?? 'Browser'}${system == null ? '' : ' on $system'}',
    );
  }
}

/// This device's addresses on local networks, most likely first.
Future<List<InternetAddress>> localAddresses() async {
  bool isPrivate(InternetAddress address) => switch (address.rawAddress) {
    [10, ...] || [192, 168, ...] => true,
    [172, final second, ...] => second >= 16 && second < 32,
    _ => false,
  };
  // Mobile data and VPNs also use private addresses, but nobody nearby can
  // reach this device through them.
  final unreachable = RegExp(
    r'^(rmnet|ccmni|pdp|tun|utun|ppp|docker|veth|br-)',
  );
  final likely = RegExp(r'^(wlan|swlan|ap|en|wl|wi-?fi)', caseSensitive: false);
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  final usable = [
    for (final interface in interfaces)
      if (!unreachable.hasMatch(interface.name))
        for (final address in interface.addresses)
          if (isPrivate(address)) (likely.hasMatch(interface.name), address),
  ];
  return [
    for (final (isLikely, address) in usable)
      if (isLikely) address,
    for (final (isLikely, address) in usable)
      if (!isLikely) address,
  ];
}
