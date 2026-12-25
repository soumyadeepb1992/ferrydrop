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

/// Where a device can be reached.
typedef PeerAddress = ({String host, int port});

/// For [Sender.send].
String newTransferId() => toHex(randomBytes(16));

/// Pairs with other devices and sends them files.
class Sender {
  Sender({
    required this.identity,
    required this.deviceName,
    required this.pairedDevices,
    this.locate,
    this.retryDelay = const Duration(seconds: 1),
    this.patience = const Duration(minutes: 10),
  });

  final DeviceIdentity identity;
  final String deviceName;
  final PairedDevices pairedDevices;

  /// Finds a device again after the connection was lost, because it can get
  /// another address when it returns. Null if it cannot be found.
  final Future<PeerAddress?> Function(PairedDevice device)? locate;

  /// How long a transfer waits for the other device to return.
  final Duration patience;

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
  ///
  /// With the [id] of a transfer that lost its connection, it continues where
  /// that one stopped, without asking the other person again.
  ///
  /// With [isMove], the files go to the folders they had, and files that cannot
  /// be read are skipped.
  OutgoingTransfer send({
    required String host,
    required int port,
    required PairedDevice device,
    required List<SendableFile> files,
    String? id,
    bool isMove = false,
  }) => OutgoingTransfer._(
    this,
    host,
    port,
    device,
    files,
    id ?? newTransferId(),
    isMove,
  ).._start();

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
    this.id,
    this._isMove,
  ) {
    _done.future.ignore();
  }

  static const _maxAttempts = 5;
  static const _maxRetryDelay = Duration(seconds: 10);

  final Sender _sender;
  String _host;
  int _port;
  final PairedDevice device;
  final List<SendableFile> files;

  /// Identifies the transfer to the receiver.
  final String id;
  final bool _isMove;
  int _skippedFiles = 0;

  /// How many files of a move could not be read.
  int get skippedFiles => _skippedFiles;

  final _progress = StreamController<int>.broadcast();
  final _done = Completer<void>();
  final _cancelled = Completer<void>();
  late PeerConnection _connection = _connect();
  int _sentBytes = 0;
  int _resumedBytes = 0;
  bool _isAccepted = false;

  /// Whether the receiver still has to be told what this transfer is.
  bool _needsOffer = true;
  bool _isReconnecting = false;

  /// Whether the current connection has delivered anything.
  bool _hasMoved = false;

  late final int totalBytes = files.fold(0, (sum, file) => sum + file.size);

  int get sentBytes => _sentBytes;

  /// Whether the other person has accepted the files.
  bool get isAccepted => _isAccepted;

  /// The part of [sentBytes] that the receiver already had from an earlier
  /// attempt.
  int get resumedBytes => _resumedBytes;

  /// Whether the connection was lost and the transfer is trying to continue.
  bool get isReconnecting => _isReconnecting;

  /// Emits [sentBytes] every time it changes, which can be thousands of times a
  /// second. It goes back when data was lost and has to be sent again. Also
  /// emits when [isAccepted] or [isReconnecting] changes.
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
      // After a lost connection, the receiver keeps what it has, so that the
      // user can try again.
      if (_cancelled.isCompleted ||
          error.failure != TransferFailure.connectionLost) {
        await _tellReceiver();
      }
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
    final waiting = Stopwatch();
    while (true) {
      _hasMoved = false;
      try {
        if (_connection.token == null) {
          await _sender._logIn(_connection, device);
        }
        if (_needsOffer) {
          await _offer();
          _needsOffer = false;
          _isAccepted = true;
        }
        return await _sendFiles();
      } on TransferException catch (error) {
        if (_cancelled.isCompleted) rethrow;
        if (_sentBytes > furthest) {
          furthest = _sentBytes;
          attempts = 0;
        }
        attempts++;
        if (_hasMoved) waiting.reset();
        waiting.start();
        final canRetry = switch (error.failure) {
          TransferFailure.outOfStep => attempts < _maxAttempts,
          TransferFailure.unknownTransfer =>
            _needsOffer = attempts < _maxAttempts,
          TransferFailure.connectionLost when !_isAccepted =>
            attempts < _maxAttempts,
          // Another device can get the address while this one is away.
          TransferFailure.connectionLost || TransferFailure.wrongDevice
              when _isAccepted =>
            waiting.elapsed < _sender.patience,
          _ => false,
        };
        if (!canRetry) rethrow;
        _connection.close();
        _setReconnecting(true);
        await _pause(attempts);
        if (attempts > 1) await _locate();
        if (_cancelled.isCompleted) rethrow;
        _connection = _connect();
      }
    }
  }

  /// Waits longer after each failed attempt.
  Future<void> _pause(int attempts) {
    final delay = _sender.retryDelay * pow(2, min(attempts, 10) - 1);
    return Future.any([
      Future<void>.delayed(delay < _maxRetryDelay ? delay : _maxRetryDelay),
      _cancelled.future,
    ]);
  }

  Future<void> _locate() async {
    final locate = _sender.locate;
    if (locate == null) return;
    try {
      final found = await Future.any([
        locate(device),
        _cancelled.future.then((_) => null),
      ]);
      if (found == null) return;
      _host = found.host;
      _port = found.port;
    } on Exception {
      // The old address may still work.
    }
  }

  void _setReconnecting(bool isReconnecting) {
    if (_isReconnecting == isReconnecting) return;
    _isReconnecting = isReconnecting;
    if (!_progress.isClosed) _progress.add(_sentBytes);
  }

  Future<void> _offer() => _connection.send(
    'PUT',
    'transfers/$id',
    json: {
      'files': [
        for (final file in files)
          {
            'path': file.path,
            'size': file.size,
            if (_isMove) 'modified': ?file.modified?.millisecondsSinceEpoch,
          },
      ],
      if (_isMove) 'move': true,
    },
    timeout: Sender._answerTimeout,
  );

  Future<void> _sendFiles() async {
    final status = await _askStatus();
    _setReconnecting(false);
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
    final total = received.fold(0, (sum, state) => sum + state.$1);
    if (_sentBytes == 0) _resumedBytes = total;
    _report(total);
    for (final (index, (count, isDone)) in received.indexed) {
      if (!isDone) await _sendFile(index, count);
    }
  }

  Future<Json> _askStatus() async {
    while (true) {
      try {
        return await _connection.send('GET', 'transfers/$id');
      } on TransferException catch (error) {
        // The receiver is checking what it already has.
        if (error.failure != TransferFailure.busy) rethrow;
        await _pause(1);
        if (_cancelled.isCompleted) rethrow;
      }
    }
  }

  Future<void> _sendFile(int index, int offset) async {
    final before = _sentBytes;
    try {
      await _sendWholeFile(index, offset);
    } on TransferException catch (error) {
      if (!_isMove || error.failure != TransferFailure.sourceChanged) rethrow;
      // Something is always changing on a phone. The rest can still move.
      await _connection.send('POST', 'transfers/$id/files/$index/skip');
      _skippedFiles++;
      _report(before - offset);
    }
  }

  Future<void> _sendWholeFile(int index, int offset) async {
    final checksum = Sha256Builder();
    final reader = _FileReader(files[index], offset, checksum, (count) {
      _hasMoved = true;
      _report(_sentBytes + count);
    });
    final remaining = files[index].size - offset;
    try {
      // Before the request, which would time out while a large file is read.
      await reader.skip(() => _cancelled.isCompleted);
      if (remaining == 0) {
        await reader.read().drain<void>();
      } else {
        await _connection.send(
          'PUT',
          'transfers/$id/files/$index?offset=$offset',
          body: reader.read(),
          length: remaining,
        );
      }
    } on Exception {
      if (reader.hasFailed) {
        throw const TransferException(TransferFailure.sourceChanged);
      }
      rethrow;
    } finally {
      await reader.close();
    }
    await _connection.send(
      'POST',
      'transfers/$id/files/$index/finish',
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
      await _connection.send('DELETE', 'transfers/$id');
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

  late final _chunks = StreamIterator(_file.open(0));
  int _position = 0;

  /// What was read beyond the offset while skipping.
  List<int> _extra = const [];

  /// Reads the part that the receiver already has.
  Future<void> skip(bool Function() isCancelled) async {
    while (_position < _offset) {
      if (isCancelled()) {
        throw const TransferException(TransferFailure.cancelled);
      }
      if (!await _next()) _fail();
      final chunk = _chunks.current;
      final excess = _position - _offset;
      if (excess > 0) _extra = chunk.sublist(chunk.length - excess);
    }
  }

  /// Reads the rest.
  Stream<List<int>> read() async* {
    if (_extra.isNotEmpty) {
      yield _extra;
      _onSent(_extra.length);
    }
    while (await _next()) {
      yield _chunks.current;
      _onSent(_chunks.current.length);
    }
    if (_position != _file.size && !_isClosed) _fail();
  }

  bool _isClosed = false;

  Future<void> close() {
    _isClosed = true;
    return _chunks.cancel();
  }

  Future<bool> _next() async {
    try {
      if (!await _chunks.moveNext()) return false;
    } on Exception {
      _fail();
    }
    _position += _chunks.current.length;
    if (_position > _file.size) _fail();
    _checksum.add(_chunks.current);
    return true;
  }

  Never _fail() {
    hasFailed = true;
    throw const TransferException(TransferFailure.sourceChanged);
  }
}
