import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'device_identity.dart';
import 'expiring.dart';
import 'hex.dart';
import 'incoming_transfer.dart';
import 'paired_device.dart';
import 'pairing.dart';
import 'protocol.dart';
import 'receiver_requests.dart';
import 'request_handling.dart';
import 'transfer_inbox.dart';

/// Waits for other devices to pair with this one and send it files.
class Receiver {
  Receiver({
    required this.identity,
    required this.deviceName,
    required this.pairedDevices,
    required this.destination,
    required this.onPairing,
    required this.onOffer,
    required this.onTransfer,
    required this.onText,
    this.freeSpace,
    this.phoneStorage,
    this.answerTimeout = const Duration(minutes: 2),
    this.idleTimeout = const Duration(minutes: 10),
  });

  final DeviceIdentity identity;

  /// The name that other devices see. It can change at any time.
  String deviceName;
  final PairedDevices pairedDevices;

  /// The folder for received files.
  final Directory destination;

  /// Returns true if the user confirmed that the codes match.
  final Future<bool> Function(PairingRequest request) onPairing;

  /// Returns true if the user accepted the files.
  final Future<bool> Function(IncomingOffer offer) onOffer;

  /// Called when an accepted transfer begins.
  final void Function(IncomingTransfer transfer) onTransfer;

  /// Called when a paired device sends a text or link.
  final void Function(String senderName, String text) onText;

  /// Returns the free bytes at [destination], or null if unknown.
  final Future<int?> Function()? freeSpace;

  /// See [TransferInbox.phoneStorage].
  final Directory? phoneStorage;

  /// How long the user has to answer a question.
  final Duration answerTimeout;

  /// How long a lost sender can take to return before its transfer ends.
  final Duration idleTimeout;

  static const _maxPending = 64;

  HttpServer? _server;
  ({Uint8List secret, DateTime expires})? _invite;
  Completer<void>? _pairingQuestion;
  final _pairings = Expiring<_PendingPairing>(_maxPending);
  final _challenges = Expiring<Uint8List>(_maxPending);
  final _sessions = Expiring<String>(_maxPending);
  late final _inbox = TransferInbox(
    destination: destination,
    onOffer: onOffer,
    onTransfer: onTransfer,
    freeSpace: freeSpace,
    answerTimeout: answerTimeout,
    idleTimeout: idleTimeout,
    keepsUnfinished: true,
    phoneStorage: phoneStorage,
  );

  /// The port that senders connect to. Only valid after [start].
  int get port => _server!.port;

  /// Starts listening. Port 0 picks any free port. Throws a [SocketException] if
  /// another program uses [port], and can then be called again.
  Future<void> start({int port = 0}) async {
    await _inbox.open();
    final HttpServer server;
    try {
      server = _server = await HttpServer.bindSecure(
        InternetAddress.anyIPv4,
        port,
        identity.securityContext,
      );
    } on SocketException {
      await _inbox.close();
      rethrow;
    }
    // Failed handshakes arrive as errors, and any device can cause one.
    server.listen(_handle, onError: (_) {});
  }

  /// Stops listening. Unfinished transfers can continue after the next start.
  Future<void> stop() async {
    _invite = null;
    withdraw(_pairingQuestion);
    await _inbox.close();
    await _server?.close(force: true);
    _server = null;
  }

  /// Creates the contents of a QR code. It works once, until it expires, or
  /// until the next call.
  ///
  /// [hosts] defaults to all of this device's IPv4 addresses.
  Future<PairingInvite> createInvite({
    List<String>? hosts,
    Duration lifetime = const Duration(minutes: 5),
  }) async {
    final addresses =
        hosts ??
        [
          for (final interface in await NetworkInterface.list(
            type: InternetAddressType.IPv4,
          ))
            for (final address in interface.addresses) address.address,
        ];
    final secret = newSecret();
    _invite = (secret: secret, expires: DateTime.now().add(lifetime));
    return PairingInvite(
      hosts: addresses.take(PairingInvite.maxHosts).toList(),
      port: port,
      fingerprint: identity.fingerprint,
      secret: secret,
    );
  }

  Future<void> _handle(HttpRequest request) => answerRequest(request, _answer);

  Future<(int, Json)> _answer(HttpRequest request) async {
    final path = request.uri.pathSegments;
    final post = request.method == 'POST';
    switch (path) {
      case ['v1', 'device'] when request.method == 'GET':
        return (HttpStatus.ok, {'name': deviceName});
      case ['v1', 'pair', 'start'] when post:
        return (HttpStatus.ok, _startPairing(await readSmallJson(request)));
      case ['v1', 'pair', 'reveal'] when post:
        return (
          HttpStatus.ok,
          await _finishPairing(await readSmallJson(request)),
        );
      case ['v1', 'pair', 'invite'] when post:
        return (
          HttpStatus.ok,
          await _pairByInvite(await readSmallJson(request)),
        );
      case ['v1', 'challenge'] when post:
        return (HttpStatus.ok, _createChallenge());
      case ['v1', 'session'] when post:
        return (
          HttpStatus.ok,
          await _createSession(await readSmallJson(request)),
        );
      case ['v1', 'text'] when post:
        final sender = await _authenticate(request);
        onText(sender.name, await readText(liveBody(request)));
        return (HttpStatus.ok, const <String, Object?>{});
      case ['v1', 'transfers', final id, ...final rest]:
        final sender = await _authenticate(request);
        return (
          HttpStatus.ok,
          await _inbox.answer(
            request,
            senderId: sender.fingerprint,
            senderName: sender.name,
            id: id,
            rest: rest,
          ),
        );
      default:
        return (
          HttpStatus.notFound,
          {'error': TransferFailure.incompatible.code},
        );
    }
  }

  // Pairing by comparing codes.

  Json _startPairing(Json message) {
    final initiator = message.field<String>('fingerprint');
    fromHex(initiator, 32);
    final nonce = newSecret();
    final id = toHex(newSecret());
    _pairings.add(
      id,
      _PendingPairing(
        initiator: initiator,
        name: cleanDeviceName(message.field('name')),
        commitment: fromHex(message.field('commitment'), 32),
        nonce: nonce,
      ),
      const Duration(seconds: 30),
    );
    return {'pairing': id, 'nonce': toHex(nonce), 'name': deviceName};
  }

  Future<Json> _finishPairing(Json message) async {
    final pairing = _pairings.remove(message.field('pairing'));
    if (pairing == null) {
      throw const TransferException(TransferFailure.outOfStep);
    }
    final sharedKey = fromHex(message.field('key'), secretLength);
    final initiatorNonce = fromHex(message.field('nonce'), secretLength);
    final commitment = pairingCommitment(
      initiator: pairing.initiator,
      sharedKey: sharedKey,
      nonce: initiatorNonce,
    );
    if (!constantTimeEquals(commitment, pairing.commitment)) {
      throw const FormatException('The commitment does not match');
    }
    if (_pairingQuestion != null) {
      throw const TransferException(TransferFailure.busy);
    }

    final question = _pairingQuestion = Completer<void>();
    try {
      final confirmed = await askUser(
        answerTimeout,
        question,
        (withdrawn) => onPairing(
          PairingRequest(
            deviceName: pairing.name,
            code: pairingCode(
              initiator: pairing.initiator,
              receiver: identity.fingerprint,
              sharedKey: sharedKey,
              initiatorNonce: initiatorNonce,
              receiverNonce: pairing.nonce,
            ),
            withdrawn: withdrawn,
          ),
        ),
      );
      if (!confirmed) throw const TransferException(TransferFailure.declined);
    } finally {
      _pairingQuestion = null;
    }
    await pairedDevices.save(
      PairedDevice(
        fingerprint: pairing.initiator,
        name: pairing.name,
        sharedKey: sharedKey,
      ),
    );
    return {};
  }

  // Pairing by scanning a QR code.

  Future<Json> _pairByInvite(Json message) async {
    final initiator = message.field<String>('fingerprint');
    final sharedKey = fromHex(message.field('key'), secretLength);
    final proof = fromHex(message.field('proof'), 32);
    final invite = _invite;
    if (invite == null ||
        DateTime.now().isAfter(invite.expires) ||
        !constantTimeEquals(
          proof,
          inviteProof(
            secret: invite.secret,
            initiator: initiator,
            receiver: identity.fingerprint,
            sharedKey: sharedKey,
          ),
        )) {
      throw const TransferException(TransferFailure.notPaired);
    }
    _invite = null;
    await pairedDevices.save(
      PairedDevice(
        fingerprint: initiator,
        name: message.field('name'),
        sharedKey: sharedKey,
      ),
    );
    return {'name': deviceName};
  }

  // Sessions.

  Json _createChallenge() {
    final challenge = newSecret();
    final id = toHex(challenge);
    _challenges.add(id, challenge, const Duration(minutes: 1));
    return {'challenge': id};
  }

  Future<Json> _createSession(Json message) async {
    final challenge = _challenges.remove(message.field('challenge'));
    final proof = fromHex(message.field('proof'), 32);
    final device = await pairedDevices.find(message.field('fingerprint'));
    if (challenge == null ||
        device == null ||
        !constantTimeEquals(
          proof,
          sessionProof(
            sharedKey: device.sharedKey,
            initiator: device.fingerprint,
            receiver: identity.fingerprint,
            challenge: challenge,
          ),
        )) {
      throw const TransferException(TransferFailure.notPaired);
    }
    final token = toHex(newSecret());
    _sessions.add(token, device.fingerprint, const Duration(hours: 24));
    return {'token': token};
  }

  Future<PairedDevice> _authenticate(HttpRequest request) async {
    final header = request.headers.value(HttpHeaders.authorizationHeader) ?? '';
    final fingerprint = header.startsWith('Bearer ')
        ? _sessions[header.substring(7)]
        : null;
    // The sender starts a new session when it hears "out of step".
    if (fingerprint == null) {
      throw const TransferException(TransferFailure.outOfStep);
    }
    // Looked up each time, so that removing a device takes effect at once.
    final device = await pairedDevices.find(fingerprint);
    if (device == null) {
      throw const TransferException(TransferFailure.notPaired);
    }
    return device;
  }
}

class _PendingPairing {
  _PendingPairing({
    required this.initiator,
    required this.name,
    required this.commitment,
    required this.nonce,
  });

  final String initiator;
  final String name;
  final Uint8List commitment;
  final Uint8List nonce;
}
