import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'device_identity.dart';
import 'hex.dart';
import 'incoming_transfer.dart';
import 'paired_device.dart';
import 'pairing.dart';
import 'protocol.dart';
import 'receiver_requests.dart';
import 'transfer_plan.dart';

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
    this.freeSpace,
    this.answerTimeout = const Duration(minutes: 2),
    this.idleTimeout = const Duration(minutes: 10),
  });

  final DeviceIdentity identity;
  final String deviceName;
  final PairedDevices pairedDevices;

  /// The folder for received files.
  final Directory destination;

  /// Returns true if the user confirmed that the codes match.
  final Future<bool> Function(PairingRequest request) onPairing;

  /// Returns true if the user accepted the files.
  final Future<bool> Function(IncomingOffer offer) onOffer;

  /// Called when an accepted transfer begins.
  final void Function(IncomingTransfer transfer) onTransfer;

  /// Returns the free bytes at [destination], or null if unknown.
  final Future<int?> Function()? freeSpace;

  /// How long the user has to answer a question.
  final Duration answerTimeout;

  /// How long a lost sender can take to return before its transfer ends.
  final Duration idleTimeout;

  static const _maxPending = 64;

  HttpServer? _server;
  Timer? _sweeper;
  ({Uint8List secret, DateTime expires})? _invite;
  Completer<void>? _pairingQuestion;
  final _pairings = _Expiring<_PendingPairing>(_maxPending);
  final _challenges = _Expiring<Uint8List>(_maxPending);
  final _sessions = _Expiring<String>(_maxPending);
  final _offers = <String, _PendingOffer>{};
  final _transfers = <String, IncomingTransferWriter>{};

  Directory get _partials =>
      Directory(p.join(destination.path, '.ferrydrop-partial'));

  /// The port that senders connect to. Only valid after [start].
  int get port => _server!.port;

  /// Starts listening. Port 0 picks any free port.
  Future<void> start({int port = 0}) async {
    if (await _partials.exists()) await _partials.delete(recursive: true);
    final server = _server = await HttpServer.bindSecure(
      InternetAddress.anyIPv4,
      port,
      identity.securityContext,
    );
    _sweeper = Timer.periodic(idleTimeout ~/ 4, (_) => _endIdleTransfers());
    // Failed handshakes arrive as errors, and any device can cause one.
    server.listen(_handle, onError: (_) {});
  }

  /// Stops listening and cancels unfinished transfers.
  Future<void> stop() async {
    _sweeper?.cancel();
    _invite = null;
    _withdraw(_pairingQuestion);
    for (final offer in _offers.values.toList()) {
      _withdraw(offer.withdrawn);
    }
    for (final transfer in _transfers.values.toList()) {
      await transfer.cancel();
    }
    _transfers.clear();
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
      hosts: addresses,
      port: port,
      fingerprint: identity.fingerprint,
      secret: secret,
    );
  }

  void _endIdleTransfers() {
    final limit = DateTime.now().subtract(idleTimeout);
    _transfers.removeWhere((_, transfer) {
      if (transfer.lastActivity.isAfter(limit)) return false;
      unawaited(transfer.stop(TransferFailure.connectionLost));
      return true;
    });
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final (status, body) = await _answer(request);
      await request.response.sendJson(body, status: status);
    } catch (error) {
      // Errors are caught too, because a hostile request must never stop the app.
      // The connection itself may be what failed.
      request.response.done.ignore();
      try {
        if (_isUpload(request)) {
          // The sender does not look for an answer until it has sent everything,
          // which could be gigabytes. Hanging up stops it at once, and it then
          // asks for the status to learn what went wrong.
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.destroy();
        } else {
          await _sendError(request.response, error);
        }
      } catch (_) {
        // The connection is already gone, so there is nobody left to tell.
      }
    }
  }

  static bool _isUpload(HttpRequest request) =>
      request.method == 'PUT' && request.uri.path.contains('/files/');

  Future<void> _sendError(HttpResponse response, Object error) {
    final (status, failure) = switch (error) {
      TransferException(:final failure) => (_statusOf(failure), failure),
      FormatException() => (
        HttpStatus.badRequest,
        TransferFailure.incompatible,
      ),
      FileSystemException() => (
        HttpStatus.insufficientStorage,
        _failureOf(error),
      ),
      _ => (HttpStatus.badRequest, TransferFailure.connectionLost),
    };
    return response.sendJson({'error': failure.code}, status: status);
  }

  static TransferFailure _failureOf(FileSystemException error) {
    final code = error.osError?.errorCode;
    final isFull = Platform.isWindows ? code == 39 || code == 112 : code == 28;
    return isFull ? TransferFailure.storageFull : TransferFailure.storageFailed;
  }

  static int _statusOf(TransferFailure failure) => switch (failure) {
    TransferFailure.declined => HttpStatus.forbidden,
    TransferFailure.notPaired => HttpStatus.unauthorized,
    TransferFailure.outOfStep => HttpStatus.conflict,
    TransferFailure.cancelled => HttpStatus.gone,
    TransferFailure.busy => HttpStatus.tooManyRequests,
    TransferFailure.storageFull => HttpStatus.insufficientStorage,
    TransferFailure.corrupted => HttpStatus.unprocessableEntity,
    _ => HttpStatus.badRequest,
  };

  Future<(int, Json)> _answer(HttpRequest request) async {
    final path = request.uri.pathSegments;
    final post = request.method == 'POST';
    switch (path) {
      case ['v1', 'pair', 'start'] when post:
        return (HttpStatus.ok, _startPairing(await _small(request)));
      case ['v1', 'pair', 'reveal'] when post:
        return (HttpStatus.ok, await _finishPairing(await _small(request)));
      case ['v1', 'pair', 'invite'] when post:
        return (HttpStatus.ok, await _pairByInvite(await _small(request)));
      case ['v1', 'challenge'] when post:
        return (HttpStatus.ok, _createChallenge());
      case ['v1', 'session'] when post:
        return (HttpStatus.ok, await _createSession(await _small(request)));
      case ['v1', 'transfers', final id, ...final rest]:
        final sender = await _authenticate(request);
        return (
          HttpStatus.ok,
          await _answerTransfer(request, sender, id, rest),
        );
      default:
        return (
          HttpStatus.notFound,
          {'error': TransferFailure.incompatible.code},
        );
    }
  }

  Future<Json> _small(HttpRequest request) =>
      readJson(_live(request), limit: maxSmallMessage);

  /// Gives up on a sender that has stopped sending without disconnecting.
  Stream<List<int>> _live(HttpRequest request) => request.timeout(
    const Duration(seconds: 30),
    onTimeout: (sink) => sink
      ..addError(const TransferException(TransferFailure.connectionLost))
      ..close(),
  );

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
      final confirmed = await _ask(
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

  // Transfers.

  Future<Json> _answerTransfer(
    HttpRequest request,
    PairedDevice sender,
    String id,
    List<String> rest,
  ) async {
    if (request.method == 'PUT' && rest.isEmpty) {
      return _receiveOffer(request, sender, id);
    }
    if (request.method == 'DELETE' && rest.isEmpty) {
      final offer = _offers[id];
      if (offer?.sender == sender.fingerprint) _withdraw(offer!.withdrawn);
      final transfer = _transfers[id];
      if (transfer?.sender.fingerprint == sender.fingerprint) {
        await transfer!.cancel();
      }
      return {};
    }

    final transfer = _transfers[id];
    if (transfer == null || transfer.sender.fingerprint != sender.fingerprint) {
      throw const TransferException(TransferFailure.cancelled);
    }
    switch ((request.method, rest)) {
      case ('GET', []):
        return {'files': await transfer.status()};
      case ('PUT', ['files', final fileIndex]):
        final index = _index(fileIndex);
        final offset = _index(request.uri.queryParameters['offset'] ?? '');
        final files = transfer.plan.files;
        // The server never passes on more than contentLength bytes, so a sender
        // cannot exceed the size that the user agreed to.
        if (index >= files.length ||
            request.contentLength != files[index].size - offset) {
          throw const FormatException('Unexpected length');
        }
        try {
          await transfer.write(index, offset, _live(request));
        } on FileSystemException catch (error) {
          await transfer.stop(_failureOf(error));
          rethrow;
        }
        return {};
      case ('POST', ['files', final fileIndex, 'finish']):
        final message = await _small(request);
        await transfer.finish(_index(fileIndex), message.field('sha256'));
        return {};
      default:
        throw const FormatException('Unknown request');
    }
  }

  static int _index(String text) {
    final value = RegExp(r'^\d+$').hasMatch(text) ? int.tryParse(text) : null;
    return value ?? (throw const FormatException('Expected a number'));
  }

  Future<Json> _receiveOffer(
    HttpRequest request,
    PairedDevice sender,
    String id,
  ) async {
    fromHex(id, 16);
    final message = await readJson(_live(request), limit: maxOfferMessage);
    final plan = TransferPlan.fromJson(message.field('files'));

    // A sender that lost the connection repeats its offer with the same ID.
    final running = _transfers[id];
    if (running != null) {
      if (running.sender.fingerprint == sender.fingerprint) return {};
      throw const TransferException(TransferFailure.busy);
    }
    var offer = _offers[id];
    if (offer == null) {
      if (_offers.values.any((o) => o.sender == sender.fingerprint)) {
        throw const TransferException(TransferFailure.busy);
      }
      offer = _PendingOffer(sender.fingerprint);
      _offers[id] = offer;
      offer.accepted = _considerOffer(
        id,
        offer,
        sender,
        plan,
      ).whenComplete(() => _offers.remove(id));
    } else if (offer.sender != sender.fingerprint) {
      throw const TransferException(TransferFailure.busy);
    }
    await offer.accepted;
    return {};
  }

  Future<void> _considerOffer(
    String id,
    _PendingOffer offer,
    PairedDevice sender,
    TransferPlan plan,
  ) async {
    await _checkSpace(plan);
    final accepted = await _ask(
      offer.withdrawn,
      (withdrawn) => onOffer(
        IncomingOffer(sender: sender, plan: plan, withdrawn: withdrawn),
      ),
    );
    if (!accepted) throw const TransferException(TransferFailure.declined);
    // Other transfers may have used the space while the user was deciding.
    await _checkSpace(plan);
    final transfer = IncomingTransferWriter(
      sender: sender,
      plan: plan,
      destination: destination,
      partial: Directory(p.join(_partials.path, id)),
    );
    _transfers[id] = transfer;
    onTransfer(transfer);
  }

  Future<void> _checkSpace(TransferPlan plan) async {
    final free = await freeSpace?.call();
    if (free == null) return;
    final promised = _transfers.values
        .where((transfer) => !transfer.isStopped)
        .fold(0, (sum, t) => sum + t.plan.totalBytes - t.receivedBytes);
    if (plan.totalBytes > free - promised) {
      throw const TransferException(TransferFailure.storageFull);
    }
  }

  /// Asks the user a question, treating silence or withdrawal as a no.
  Future<bool> _ask(
    Completer<void> withdrawn,
    Future<bool> Function(Future<void> withdrawn) question,
  ) async {
    final answer = await Future.any([
      question(withdrawn.future),
      withdrawn.future.then((_) => false),
    ]).timeout(answerTimeout, onTimeout: () => false);
    _withdraw(withdrawn);
    return answer;
  }

  static void _withdraw(Completer<void>? question) {
    if (question != null && !question.isCompleted) question.complete();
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

class _PendingOffer {
  _PendingOffer(this.sender);

  final String sender;
  final withdrawn = Completer<void>();
  late final Future<void> accepted;
}

/// A small map whose entries expire. The oldest entry makes room for a new one,
/// so another device cannot fill this one's memory.
class _Expiring<T> {
  _Expiring(this._capacity);

  final int _capacity;
  final _entries = <String, (T, DateTime)>{};

  void add(String key, T value, Duration lifetime) {
    if (_entries.length >= _capacity) _entries.remove(_entries.keys.first);
    _entries[key] = (value, DateTime.now().add(lifetime));
  }

  T? operator [](String key) => switch (_entries[key]) {
    (final value, final expires) when DateTime.now().isBefore(expires) => value,
    _ => null,
  };

  T? remove(String key) {
    final value = this[key];
    _entries.remove(key);
    return value;
  }
}
