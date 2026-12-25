import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:ferrydrop_engine/src/hex.dart';
import 'package:ferrydrop_engine/src/pairing.dart';
import 'package:ferrydrop_engine/src/peer_connection.dart';
import 'package:ferrydrop_engine/src/protocol.dart';
import 'package:test/test.dart';

import 'support/devices.dart';

const _id = '00112233445566778899aabbccddeeff';

void main() {
  late TestReceiver bob;
  late PeerConnection connection;
  late PairedDevice device;

  Future<Json> logIn({List<int>? sharedKey, String? receiver}) async {
    final challenge = await connection.send('POST', 'challenge');
    return connection.send(
      'POST',
      'session',
      json: {
        'fingerprint': aliceIdentity.fingerprint,
        'challenge': challenge['challenge'],
        'proof': toHex(
          sessionProof(
            sharedKey: sharedKey ?? device.sharedKey,
            initiator: aliceIdentity.fingerprint,
            receiver: receiver ?? bobIdentity.fingerprint,
            challenge: fromHex(challenge['challenge']! as String, 32),
          ),
        ),
      },
    );
  }

  Future<Json> offer(List<Object?> files, {String id = _id}) =>
      connection.send('PUT', 'transfers/$id', json: {'files': files});

  Future<Json> upload(List<int> bytes, {int index = 0, int offset = 0}) =>
      connection.send(
        'PUT',
        'transfers/$_id/files/$index?offset=$offset',
        body: Stream.value(bytes),
        length: bytes.length,
      );

  setUp(() async {
    bob = await TestReceiver.start();
    device = await TestSender().pairWith(bob);
    connection = PeerConnection('127.0.0.1', bob.receiver.port);
    addTearDown(connection.close);
    connection.token = (await logIn())['token']! as String;
  });

  test('cannot log in with the wrong key', () {
    expect(logIn(sharedKey: newSecret()), failsWith(TransferFailure.notPaired));
  });

  test('cannot reuse a proof meant for another device', () {
    expect(
      logIn(receiver: aliceIdentity.fingerprint),
      failsWith(TransferFailure.notPaired),
    );
  });

  test('cannot replay a challenge', () async {
    final challenge = await connection.send('POST', 'challenge');
    final message = {
      'fingerprint': aliceIdentity.fingerprint,
      'challenge': challenge['challenge'],
      'proof': toHex(
        sessionProof(
          sharedKey: device.sharedKey,
          initiator: aliceIdentity.fingerprint,
          receiver: bobIdentity.fingerprint,
          challenge: fromHex(challenge['challenge']! as String, 32),
        ),
      ),
    };
    await connection.send('POST', 'session', json: message);
    await expectLater(
      connection.send('POST', 'session', json: message),
      failsWith(TransferFailure.notPaired),
    );
  });

  test('cannot offer anything without logging in', () async {
    bob.onOffer = (_) async => fail('The user must not be asked');
    connection.token = null;
    await expectLater(
      offer([
        {'path': 'a', 'size': 1},
      ]),
      failsWith(TransferFailure.outOfStep),
    );
  });

  for (final (reason, files) in <(String, List<Object?>)>[
    ('no files', []),
    ('a path that leaves the folder', _one('../../.bashrc', 1)),
    ('an absolute path', _one('/etc/passwd', 1)),
    ('a negative size', _one('a', -1)),
    ('a size that is not a whole number', _one('a', 1.5)),
    ('a total that overflows', [..._one('a', 1 << 53), ..._one('b', 1)]),
    ('too many files', List.filled(maxFiles + 1, _one('a', 0).single)),
    ('an entry that is not a file', [7]),
  ]) {
    test('cannot offer $reason', () async {
      bob.onOffer = (_) async => fail('The user must not be asked');
      await expectLater(offer(files), failsWith(TransferFailure.incompatible));
    });
  }

  test('cannot send more than it offered, or skip ahead', () async {
    await offer(_one('a.txt', 3));
    for (final attempt in [
      () => upload([1, 2, 3, 4]),
      () => upload([1], index: 1),
      () => upload([3], offset: 2),
    ]) {
      await expectLater(attempt(), throwsA(isA<TransferException>()));
    }
    Future<Object?> files() async =>
        (await connection.send('GET', 'transfers/$_id'))['files'];
    expect(await files(), [
      {'received': 0, 'done': false},
    ]);

    // Sending in pieces is fine, but not going past the end.
    await upload([1, 2]);
    await expectLater(
      upload([3, 4], offset: 2),
      throwsA(isA<TransferException>()),
    );
    expect(await files(), [
      {'received': 2, 'done': false},
    ]);
  });

  test('cannot finish a file that is damaged or incomplete', () async {
    Future<Json> finish(String checksum) => connection.send(
      'POST',
      'transfers/$_id/files/0/finish',
      json: {'sha256': checksum},
    );
    final checksum = toHex(sha256.convert([1, 2, 3]).bytes);
    await offer(_one('a.txt', 3));
    await expectLater(finish(checksum), failsWith(TransferFailure.outOfStep));
    await upload([1, 2, 9]);
    await expectLater(finish(checksum), failsWith(TransferFailure.corrupted));
    expect(bob.finishedPaths, isEmpty);

    await upload([1, 2, 3]);
    await finish(checksum);
    await finish(checksum); // Repeating it must not save a second copy.
    expect(bob.savedPaths, ['a.txt']);
  });

  test('learns that the disk is full', () async {
    await offer(_one('a.txt', 3));
    // Linux fails every write to /dev/full as if the disk were full.
    final partial = Directory('${bob.folder.path}/.ferrydrop-partial')
        .listSync()
        .single;
    Link('${partial.path}/0.part').createSync('/dev/full');
    await expectLater(upload([1, 2, 3]), throwsA(isA<TransferException>()));
    await expectLater(
      connection.send('GET', 'transfers/$_id'),
      failsWith(TransferFailure.storageFull),
    );
    expect(bob.finishedPaths, isEmpty);
  }, testOn: 'linux');

  test('cannot reach the transfer of another device', () async {
    await offer(_one('a.txt', 3));
    final other = PairedDevice(
      fingerprint: 'ab' * 32,
      name: 'Carol',
      sharedKey: newSecret(),
    );
    await bob.paired.save(other);
    final challenge = await connection.send('POST', 'challenge');
    final session = await connection.send(
      'POST',
      'session',
      json: {
        'fingerprint': other.fingerprint,
        'challenge': challenge['challenge'],
        'proof': toHex(
          sessionProof(
            sharedKey: other.sharedKey,
            initiator: other.fingerprint,
            receiver: bobIdentity.fingerprint,
            challenge: fromHex(challenge['challenge']! as String, 32),
          ),
        ),
      },
    );
    connection.token = session['token']! as String;
    await expectLater(
      connection.send('GET', 'transfers/$_id'),
      failsWith(TransferFailure.unknownTransfer),
    );
    await connection.send('DELETE', 'transfers/$_id');
    expect((await bob.nextTransfer()).receivedBytes, 0);
    await expectLater(offer(_one('b.txt', 1)), failsWith(TransferFailure.busy));
  });

  test('cannot crash the receiver with malformed requests', () async {
    Future<int?> raw(String method, String path, String body) async {
      final socket = await SecureSocket.connect(
        '127.0.0.1',
        bob.receiver.port,
        onBadCertificate: (_) => true,
      );
      socket.write(
        '$method $path HTTP/1.1\r\nHost: x\r\nConnection: close\r\n'
        'Content-Length: ${body.length}\r\n\r\n$body',
      );
      final answer = await utf8.decodeStream(socket);
      await socket.close();
      // Dart may hang up instead of answering a request it did not read fully.
      return answer.isEmpty ? null : int.parse(answer.split(' ')[1]);
    }

    expect(await raw('POST', '/v1/session', '{'), 400);
    expect(await raw('POST', '/v1/session', '[]'), 400);
    expect(await raw('POST', '/v1/session', '{"challenge":3}'), 400);
    expect(await raw('POST', '/v1/pair/start', '[' * 16000), 400);
    expect(
      await raw('POST', '/v1/pair/start', 'x' * 20000),
      anyOf(400, isNull),
    );
    expect(await raw('GET', '/v1/%zz', ''), anyOf(400, 404, isNull));
    expect(await raw('GET', '/v1/%ff', ''), anyOf(400, 404, isNull));
    expect(await raw('GET', '/', ''), 404);

    final plain = await Socket.connect('127.0.0.1', bob.receiver.port);
    plain.write('not encrypted\r\n\r\n');
    await plain.drain<void>().catchError((_) {});
    plain.destroy();

    await logIn();
  });
}

List<Object?> _one(String path, Object size) => [
  {'path': path, 'size': size},
];
