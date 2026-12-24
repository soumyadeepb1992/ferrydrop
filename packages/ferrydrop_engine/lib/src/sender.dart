import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'device_identity.dart';
import 'hex.dart';
import 'paired_device.dart';
import 'pairing.dart';
import 'peer_connection.dart';
import 'protocol.dart';
import 'random_bytes.dart';
import 'sendable_file.dart';
import 'sha256_builder.dart';

/// A device that answered at an address.
typedef FoundPeer = ({String host, int port, String fingerprint, String name});

/// Pairs with other devices and sends them files.
class Sender {
  Sender({
    required this.identity,
    required this.deviceName,
    required this.pairedDevices,
    this.retryDelay = const Duration(seconds: 1),
  });

  final DeviceIdentity identity;
  final String deviceName;
  final PairedDevices pairedDevices;

  /// The wait after a lost connection. It doubles after each failed attempt.
  final Duration retryDelay;

  /// Pairs with the device that showed [invite] as a QR code.
  Future<PairedDevice> pairWithInvite(PairingInvite invite) async {
    final sharedKey = newSecret();
    var failure = const TransferException(TransferFailure.connectionLost);
    for (final host in invite.hosts) {
      final connection = PeerConnection(
        host,
        invite.port,
        fingerprint: invite.fingerprint,
      );
      try {
        final answer = await connection.send(
          'POST',
          'pair/invite',
          json: {
            'fingerprint': identity.fingerprint,
            'name': deviceName,
            'key': toHex(sharedKey),
            'proof': toHex(
              inviteProof(
                secret: invite.secret,
                initiator: identity.fingerprint,
                receiver: invite.fingerprint,
                sharedKey: sharedKey,
              ),
            ),
          },
        );
        final device = PairedDevice(
          fingerprint: invite.fingerprint,
          name: _nameIn(answer),
          sharedKey: sharedKey,
        );
        await pairedDevices.save(device);
        return device;
      } on TransferException catch (error) {
        failure = error;
        // Another address of the same device may still work.
        final tryNext =
            error.failure == TransferFailure.connectionLost ||
            error.failure == TransferFailure.wrongDevice;
        if (!tryNext) rethrow;
      } finally {
        connection.close();
      }
    }
    throw failure;
  }

  /// Finds the first of [hosts] that answers, and which device is there.
  ///
  /// The name proves nothing. The fingerprint does, but only once a later
  /// connection insists on it.
  Future<FoundPeer> identify(List<String> hosts, int port) async {
    if (hosts.isEmpty) {
      throw const TransferException(TransferFailure.connectionLost);
    }
    final connections = [for (final host in hosts) PeerConnection(host, port)];
    final found = Completer<FoundPeer>();
    var left = connections.length;
    for (final connection in connections) {
      unawaited(
        connection
            .send('GET', 'device', timeout: const Duration(seconds: 5))
            .then((answer) {
              final peer = (
                host: connection.host,
                port: port,
                fingerprint: connection.fingerprint,
                name: cleanDeviceName(_nameIn(answer)),
              );
              if (!found.isCompleted) found.complete(peer);
            })
            .onError<TransferException>((error, _) {
              left--;
              if (left == 0 && !found.isCompleted) found.completeError(error);
            }),
      );
    }
    try {
      return await found.future;
    } finally {
      for (final connection in connections) {
        connection.close();
      }
    }
  }

  /// Starts pairing with a device whose identity is not known yet. Show the
  /// returned code, and confirm only if the other screen shows the same one.
  Future<PairingAttempt> pair(String host, int port) async {
    final connection = PeerConnection(host, port);
    try {
      final sharedKey = newSecret();
      final nonce = newSecret();
      final answer = await connection.send(
        'POST',
        'pair/start',
        json: {
          'fingerprint': identity.fingerprint,
          'name': deviceName,
          'commitment': toHex(
            pairingCommitment(
              initiator: identity.fingerprint,
              sharedKey: sharedKey,
              nonce: nonce,
            ),
          ),
        },
      );
      final code = pairingCode(
        initiator: identity.fingerprint,
        receiver: connection.fingerprint,
        sharedKey: sharedKey,
        initiatorNonce: nonce,
        receiverNonce: _secretIn(answer, 'nonce'),
      );
      final device = PairedDevice(
        fingerprint: connection.fingerprint,
        name: _nameIn(answer),
        sharedKey: sharedKey,
      );
      final accepted = connection.send(
        'POST',
        'pair/reveal',
        json: {
          'pairing': answer['pairing'],
          'key': toHex(sharedKey),
          'nonce': toHex(nonce),
        },
        timeout: _answerTimeout,
      );
      return PairingAttempt._(
        code,
        device,
        accepted,
        connection,
        pairedDevices,
      );
    } on Exception {
      connection.close();
      rethrow;
    }
  }

  /// Whether [device] still remembers the pairing.
  Future<bool> isPaired({
    required String host,
    required int port,
    required PairedDevice device,
  }) async {
    final connection = PeerConnection(
      host,
      port,
      fingerprint: device.fingerprint,
    );
    try {
      await _logIn(connection, device);
      return true;
    } on TransferException catch (error) {
      if (error.failure == TransferFailure.notPaired) return false;
      rethrow;
    } finally {
      connection.close();
    }
  }

  /// Offers [files] to a paired [device] and sends them once accepted.
  OutgoingTransfer send({
    required String host,
    required int port,
    required PairedDevice device,
    required List<SendableFile> files,
  }) => OutgoingTransfer._(this, host, port, device, files).._start();

  /// Sends a text or link to a paired [device].
  Future<void> sendText({
    required String host,
    required int port,
    required PairedDevice device,
    required String text,
  }) async {
    final connection = PeerConnection(
      host,
      port,
      fingerprint: device.fingerprint,
    );
    try {
      await _logIn(connection, device);
      await connection.send('POST', 'text', json: {'text': text});
    } finally {
      connection.close();
    }
  }

  /// Proves to the receiver that this is the device it paired with.
  Future<void> _logIn(PeerConnection connection, PairedDevice device) async {
    final answer = await connection.send('POST', 'challenge');
    final challenge = _secretIn(answer, 'challenge');
    final session = await connection.send(
      'POST',
      'session',
      json: {
        'fingerprint': identity.fingerprint,
        'challenge': toHex(challenge),
        'proof': toHex(
          sessionProof(
            sharedKey: device.sharedKey,
            initiator: identity.fingerprint,
            receiver: device.fingerprint,
            challenge: challenge,
          ),
        ),
      },
    );
    connection.token = toHex(_secretIn(session, 'token'));
  }

  // Longer than the receiver allows, so that its answer always wins.
  static const _answerTimeout = Duration(minutes: 3);
}

String _nameIn(Json answer) => switch (answer['name']) {
  final String name => name,
  _ => throw const TransferException(TransferFailure.incompatible),
};

Uint8List _secretIn(Json answer, String field) {
  try {
    return fromHex(answer.field(field), secretLength);
  } on FormatException {
    throw const TransferException(TransferFailure.incompatible);
  }
}

/// A pairing that is waiting for both people to compare codes.
class PairingAttempt {
  PairingAttempt._(
    this.code,
    this._device,
    this._accepted,
    this._connection,
    this._pairedDevices,
  ) {
    _accepted.ignore();
  }

  /// Six digits, which the other device must also show.
  final String code;

  final PairedDevice _device;
  final Future<Json> _accepted;
  final PeerConnection _connection;
  final PairedDevices _pairedDevices;

  String get deviceName => _device.name;

  /// Call when the user says that the codes match. Waits for the other person
  /// to do the same.
  Future<PairedDevice> confirm() async {
    try {
      await _accepted;
    } finally {
      _connection.close();
    }
    await _pairedDevices.save(_device);
    return _device;
  }

  /// Call when the user says that the codes differ, or gives up.
  void cancel() => _connection.close();
}

/// A transfer to another device.
class OutgoingTransfer {
  OutgoingTransfer._(
    this._sender,
    this._host,
    this._port,
    this.device,
    this.files,
  ) {
    _done.future.ignore();
  }

  static const _maxAttempts = 5;

  final Sender _sender;
  final String _host;
  final int _port;
  final PairedDevice device;
  final List<SendableFile> files;

  final _id = toHex(randomBytes(16));
  final _progress = StreamController<int>.broadcast();
  final _done = Completer<void>();
  final _cancelled = Completer<void>();
  late PeerConnection _connection = _connect();
  int _sentBytes = 0;
  bool _isAccepted = false;

  late final int totalBytes = files.fold(0, (sum, file) => sum + file.size);

  int get sentBytes => _sentBytes;

  /// Whether the other person has accepted the files.
  bool get isAccepted => _isAccepted;

  /// Emits [sentBytes] every time it changes, which can be thousands of times a
  /// second. It goes back when data was lost and has to be sent again.
  Stream<int> get progress => _progress.stream;

  /// Completes when the receiver has verified and saved every file. Fails with
  /// a [TransferException] if the transfer stops early.
  Future<void> get done => _done.future;

  /// Stops the transfer on both devices.
  Future<void> cancel() async {
    if (_done.isCompleted || _cancelled.isCompleted) return;
    _cancelled.complete();
    _connection.close();
    try {
      await done;
    } on TransferException {
      // Expected.
    }
  }

  PeerConnection _connect() =>
      PeerConnection(_host, _port, fingerprint: device.fingerprint);

  Future<void> _start() async {
    try {
      await _sendWithRetries();
      _done.complete();
    } on TransferException catch (error) {
      await _tellReceiver();
      _done.completeError(
        _cancelled.isCompleted
            ? const TransferException(TransferFailure.cancelled)
            : error,
      );
    } finally {
      _connection.close();
      await _progress.close();
    }
  }

  Future<void> _sendWithRetries() async {
    var attempts = 0;
    var furthest = 0;
    while (true) {
      try {
        if (_connection.token == null) {
          await _sender._logIn(_connection, device);
        }
        if (!_isAccepted) {
          await _offer();
          _isAccepted = true;
        }
        return await _sendFiles();
      } on TransferException catch (error) {
        final canRetry =
            error.failure == TransferFailure.connectionLost ||
            error.failure == TransferFailure.outOfStep;
        if (_cancelled.isCompleted || !canRetry) rethrow;
        if (_sentBytes > furthest) {
          furthest = _sentBytes;
          attempts = 0;
        }
        if (++attempts >= _maxAttempts) rethrow;
        _connection.close();
        await Future.any([
          Future<void>.delayed(_sender.retryDelay * pow(2, attempts - 1)),
          _cancelled.future,
        ]);
        if (_cancelled.isCompleted) rethrow;
        _connection = _connect();
      }
    }
  }

  Future<void> _offer() => _connection.send(
    'PUT',
    'transfers/$_id',
    json: {
      'files': [
        for (final file in files) {'path': file.path, 'size': file.size},
      ],
    },
    timeout: Sender._answerTimeout,
  );

  Future<void> _sendFiles() async {
    final status = await _connection.send('GET', 'transfers/$_id');
    final states = status['files'];
    if (states is! List<Object?> || states.length != files.length) {
      throw const TransferException(TransferFailure.incompatible);
    }
    final received = [
      for (final (index, state) in states.indexed)
        switch (state) {
          {'received': final int count, 'done': final bool isDone}
              when count >= 0 && count <= files[index].size =>
            (count, isDone),
          _ => throw const TransferException(TransferFailure.incompatible),
        },
    ];
    _report(received.fold(0, (sum, state) => sum + state.$1));
    for (final (index, (count, isDone)) in received.indexed) {
      if (!isDone) await _sendFile(index, count);
    }
  }

  Future<void> _sendFile(int index, int offset) async {
    final checksum = Sha256Builder();
    final reader = _FileReader(files[index], offset, checksum, (count) {
      _report(_sentBytes + count);
    });
    final remaining = files[index].size - offset;
    try {
      if (remaining == 0) {
        await reader.read().drain<void>();
      } else {
        await _connection.send(
          'PUT',
          'transfers/$_id/files/$index?offset=$offset',
          body: reader.read(),
          length: remaining,
        );
      }
    } on Exception {
      if (reader.hasFailed) {
        throw const TransferException(TransferFailure.sourceChanged);
      }
      rethrow;
    }
    await _connection.send(
      'POST',
      'transfers/$_id/files/$index/finish',
      json: {'sha256': checksum.close()},
    );
  }

  void _report(int sentBytes) {
    if (sentBytes == _sentBytes) return;
    _sentBytes = sentBytes;
    if (!_progress.isClosed) _progress.add(sentBytes);
  }

  /// Lets the receiver clean up at once instead of waiting for a timeout.
  Future<void> _tellReceiver() async {
    _connection.close();
    _connection = _connect();
    try {
      await _sender._logIn(_connection, device);
      await _connection.send('DELETE', 'transfers/$_id');
    } on TransferException {
      // The receiver is gone, or has already ended the transfer.
    }
  }
}

/// Reads a whole file for its checksum, but passes on only what the receiver
/// does not have yet.
class _FileReader {
  _FileReader(this._file, this._offset, this._checksum, this._onSent);

  final SendableFile _file;
  final int _offset;
  final Sha256Builder _checksum;
  final void Function(int count) _onSent;

  /// True if the file could not be read, or no longer has the offered size.
  bool hasFailed = false;

  Stream<List<int>> read() async* {
    var position = 0;
    final chunks = StreamIterator(_file.open(0));
    try {
      while (await _next(chunks)) {
        final chunk = chunks.current;
        final start = position;
        position += chunk.length;
        if (position > _file.size) _fail();
        _checksum.add(chunk);
        if (position <= _offset) continue;
        final fresh = start >= _offset ? chunk : chunk.sublist(_offset - start);
        yield fresh;
        _onSent(fresh.length);
      }
      if (position != _file.size) _fail();
    } finally {
      await chunks.cancel();
    }
  }

  Future<bool> _next(StreamIterator<List<int>> chunks) async {
    try {
      return await chunks.moveNext();
    } on Exception {
      _fail();
    }
  }

  Never _fail() {
    hasFailed = true;
    throw const TransferException(TransferFailure.sourceChanged);
  }
}
