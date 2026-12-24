import 'dart:async';
import 'dart:io';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:ferrydrop_engine/src/hex.dart';
import 'package:ferrydrop_engine/src/pairing.dart';
import 'package:ferrydrop_engine/src/peer_connection.dart';
import 'package:test/test.dart';

import 'support/devices.dart';

void main() {
  group('DeviceIdentity', () {
    test('survives being saved and loaded', () {
      final loaded = DeviceIdentity(
        certificatePem: aliceIdentity.certificatePem,
        privateKeyPem: aliceIdentity.privateKeyPem,
      );
      expect(loaded.fingerprint, aliceIdentity.fingerprint);
      expect(loaded.securityContext, isNotNull);
    });

    test('is different for every device', () {
      expect(aliceIdentity.fingerprint, isNot(bobIdentity.fingerprint));
    });

    test('has a certificate that OpenSSL accepts', () async {
      final folder = await tempFolder();
      final certificate = File('${folder.path}/cert.pem')
        ..writeAsStringSync(aliceIdentity.certificatePem);
      final verify = await Process.run('openssl', [
        'verify',
        '-check_ss_sig',
        '-CAfile',
        certificate.path,
        certificate.path,
      ]);
      expect(verify.exitCode, 0, reason: '${verify.stderr}');
    }, testOn: 'linux');
  });

  group('with a QR code', () {
    test('both devices remember each other', () async {
      final bob = await TestReceiver.start();
      final alice = TestSender();
      final device = await alice.pairWith(bob);

      expect(device.name, 'Bob');
      expect(device.fingerprint, bobIdentity.fingerprint);
      final saved = await bob.paired.find(aliceIdentity.fingerprint);
      expect(saved!.name, 'Alice');
      expect(saved.sharedKey, device.sharedKey);
      expect(await alice.paired.find(bobIdentity.fingerprint), same(device));
    });

    test('the code survives being turned into text', () async {
      final bob = await TestReceiver.start();
      final invite = await bob.receiver.createInvite(
        hosts: ['192.168.1.20', '10.0.0.5'],
      );
      final parsed = PairingInvite.parse('$invite');
      expect(parsed.hosts, invite.hosts);
      expect(parsed.port, bob.receiver.port);
      expect(parsed.fingerprint, bobIdentity.fingerprint);
      expect(parsed.secret, invite.secret);
    });

    test('refuses text that is not an invite', () {
      final rest = 'f=${'00' * 32}&s=${'00' * 32}';
      expect(
        PairingInvite.parse('ferrydrop://pair?h=10.0.0.1&p=80&$rest').hosts,
        ['10.0.0.1'],
      );
      for (final text in [
        '',
        'https://example.com',
        'ferrydrop://pair',
        'ferrydrop://pair?h=10.0.0.1&p=99999&f=00&s=00',
        'ferrydrop://pair?h=10.0.0.1&p=80&f=00&s=00',
        // Addresses that a device nearby cannot have.
        'ferrydrop://pair?h=example.com&p=80&$rest',
        'ferrydrop://pair?${'h=10.0.0.1&' * 9}p=80&$rest',
      ]) {
        expect(() => PairingInvite.parse(text), throwsFormatException);
      }
    });

    test('works only once', () async {
      final bob = await TestReceiver.start();
      final invite = await bob.receiver.createInvite(hosts: ['127.0.0.1']);
      await TestSender().sender.pairWithInvite(invite);
      expect(
        TestSender().sender.pairWithInvite(invite),
        failsWith(TransferFailure.notPaired),
      );
    });

    test('expires', () async {
      final bob = await TestReceiver.start();
      final invite = await bob.receiver.createInvite(
        hosts: ['127.0.0.1'],
        lifetime: Duration.zero,
      );
      await expectLater(
        TestSender().sender.pairWithInvite(invite),
        failsWith(TransferFailure.notPaired),
      );
    });

    test('refuses a device with another certificate', () async {
      final bob = await TestReceiver.start();
      final real = await bob.receiver.createInvite(hosts: ['127.0.0.1']);
      final other = PairingInvite(
        hosts: real.hosts,
        port: real.port,
        fingerprint: aliceIdentity.fingerprint,
        secret: real.secret,
      );
      await expectLater(
        TestSender().sender.pairWithInvite(other),
        failsWith(TransferFailure.wrongDevice),
      );
    });
  });

  group('by comparing codes', () {
    test('both screens show the same code, then both remember', () async {
      final bob = await TestReceiver.start();
      final shown = Completer<PairingRequest>();
      bob.onPairing = (request) async {
        shown.complete(request);
        return true;
      };
      final alice = TestSender();
      final attempt = await alice.sender.pair('127.0.0.1', bob.receiver.port);
      final request = await shown.future;

      expect(attempt.code, matches(r'^\d{6}$'));
      expect(request.code, attempt.code);
      expect(request.deviceName, 'Alice');
      expect(attempt.deviceName, 'Bob');
      expect(await alice.paired.find(bobIdentity.fingerprint), isNull);

      await attempt.confirm();
      expect(await alice.paired.find(bobIdentity.fingerprint), isNotNull);
      expect(await bob.paired.find(aliceIdentity.fingerprint), isNotNull);
    });

    test('nothing is saved if the receiver says no', () async {
      final bob = await TestReceiver.start();
      bob.onPairing = (_) async => false;
      final alice = TestSender();
      final attempt = await alice.sender.pair('127.0.0.1', bob.receiver.port);
      await expectLater(attempt.confirm(), failsWith(TransferFailure.declined));
      expect(await alice.paired.find(bobIdentity.fingerprint), isNull);
      expect(await bob.paired.find(aliceIdentity.fingerprint), isNull);
    });

    test('a question that nobody answers goes away', () async {
      final bob = await TestReceiver.start(
        answerTimeout: const Duration(milliseconds: 50),
      );
      final withdrawn = Completer<void>();
      bob.onPairing = (request) {
        withdrawn.complete(request.withdrawn);
        return Completer<bool>().future;
      };
      final attempt = await TestSender().sender.pair(
        '127.0.0.1',
        bob.receiver.port,
      );
      await expectLater(attempt.confirm(), failsWith(TransferFailure.declined));
      await withdrawn.future;
    });

    test('refuses an initiator that changes its mind', () async {
      final bob = await TestReceiver.start();
      bob.onPairing = (_) async => fail('The user must not be asked');
      final connection = PeerConnection('127.0.0.1', bob.receiver.port);
      addTearDown(connection.close);
      final commitment = pairingCommitment(
        initiator: aliceIdentity.fingerprint,
        sharedKey: newSecret(),
        nonce: newSecret(),
      );
      final started = await connection.send(
        'POST',
        'pair/start',
        json: {
          'fingerprint': aliceIdentity.fingerprint,
          'name': 'Mallory',
          'commitment': toHex(commitment),
        },
      );
      await expectLater(
        connection.send(
          'POST',
          'pair/reveal',
          json: {
            'pairing': started['pairing'],
            'key': toHex(newSecret()),
            'nonce': toHex(newSecret()),
          },
        ),
        failsWith(TransferFailure.incompatible),
      );
    });

    test('a different receiver certificate gives a different code', () {
      final key = newSecret(), a = newSecret(), b = newSecret();
      String codeFor(String receiver) => pairingCode(
        initiator: aliceIdentity.fingerprint,
        receiver: receiver,
        sharedKey: key,
        initiatorNonce: a,
        receiverNonce: b,
      );
      // Equal by chance once in a million runs.
      expect(
        codeFor(bobIdentity.fingerprint),
        isNot(codeFor(aliceIdentity.fingerprint)),
      );
    });
  });

  test('cleanDeviceName makes hostile names safe to show', () {
    expect(cleanDeviceName('  Dana’s\n phone 📱 '), 'Dana’s phone 📱');
    expect(cleanDeviceName('a\u202Eb'), 'a b');
    expect(cleanDeviceName('\u200B'), 'Unknown device');
    expect(cleanDeviceName('📱' * 100).runes.length, 40);
  });
}
