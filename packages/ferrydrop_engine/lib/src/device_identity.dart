import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:pointycastle/export.dart';

import 'hex.dart';
import 'random_bytes.dart';

/// This device's private key and self-signed certificate.
///
/// Create it once with [DeviceIdentity.generate] and keep [privateKeyPem] in the
/// platform's secure storage. Other devices recognise this one by its
/// [fingerprint].
class DeviceIdentity {
  factory DeviceIdentity({
    required String certificatePem,
    required String privateKeyPem,
  }) => DeviceIdentity._(
    certificatePem,
    privateKeyPem,
    fingerprintOf(_fromPem(certificatePem)),
  );

  DeviceIdentity._(this.certificatePem, this.privateKeyPem, this.fingerprint);

  factory DeviceIdentity.generate() => _generate(
    // Peers check the fingerprint, not the dates, so that a device with a wrong
    // clock can still connect.
    from: DateTime.utc(2020),
    to: DateTime.utc(2100),
  );

  /// Creates a short-lived certificate for browsers, which, unlike the app,
  /// look at its dates and at the [addresses] it is for. They still show a
  /// warning, because no certificate authority has signed it.
  factory DeviceIdentity.forBrowser(List<InternetAddress> addresses) {
    final now = DateTime.now().toUtc();
    return _generate(
      from: now.subtract(const Duration(days: 1)),
      to: now.add(const Duration(days: 7)),
      addresses: addresses,
    );
  }

  static DeviceIdentity _generate({
    required DateTime from,
    required DateTime to,
    List<InternetAddress> addresses = const [],
  }) {
    final curve = ECCurve_secp256r1();
    final random = FortunaRandom()..seed(KeyParameter(randomBytes(32)));
    final keys =
        (ECKeyGenerator()..init(
              ParametersWithRandom(ECKeyGeneratorParameters(curve), random),
            ))
            .generateKeyPair();
    final public = keys.publicKey.Q!.getEncoded(false);
    return DeviceIdentity(
      certificatePem: _toPem(
        'CERTIFICATE',
        _certificate(keys, public, random, from, to, addresses),
      ),
      privateKeyPem: _toPem('PRIVATE KEY', _pkcs8(keys.privateKey, public)),
    );
  }

  final String certificatePem;
  final String privateKeyPem;

  /// SHA-256 of the certificate, in lowercase hex.
  final String fingerprint;

  SecurityContext get securityContext => SecurityContext()
    ..useCertificateChainBytes(utf8.encode(certificatePem))
    ..usePrivateKeyBytes(utf8.encode(privateKeyPem));
}

String fingerprintOf(List<int> certificateDer) =>
    toHex(sha256.convert(certificateDer).bytes);

String _toPem(String label, List<int> der) {
  final text = base64.encode(der);
  final lines = [
    for (var i = 0; i < text.length; i += 64)
      text.substring(i, i + 64 > text.length ? text.length : i + 64),
  ];
  return '-----BEGIN $label-----\n${lines.join('\n')}\n-----END $label-----\n';
}

Uint8List _fromPem(String pem) => base64.decode(
  pem.split('\n').where((line) => !line.startsWith('-----')).join().trim(),
);

// The rest of this file writes the DER encoding of an X.509 certificate
// (RFC 5280) and of a PKCS #8 private key (RFC 5958). The object identifiers
// are constants, so they are stored already encoded.

const _ecPublicKey = [0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01];
const _p256 = [0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07];
const _ecdsaSha256 = [0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 2];
const _commonName = [0x06, 0x03, 0x55, 0x04, 0x03];
const _extendedKeyUsage = [0x06, 0x03, 0x55, 0x1D, 0x25];
const _subjectAlternativeName = [0x06, 0x03, 0x55, 0x1D, 0x11];
const _serverAuthentication = [6, 8, 0x2B, 6, 1, 5, 5, 7, 3, 1];

Uint8List _der(int tag, List<List<int>> parts) {
  final length = parts.fold(0, (sum, part) => sum + part.length);
  final out = BytesBuilder()..addByte(tag);
  if (length < 0x80) {
    out.addByte(length);
  } else if (length < 0x100) {
    out.add([0x81, length]);
  } else {
    out.add([0x82, length >> 8, length & 0xFF]);
  }
  parts.forEach(out.add);
  return out.takeBytes();
}

Uint8List _sequence(List<List<int>> parts) => _der(0x30, parts);

Uint8List _bitString(List<int> bytes) => _der(0x03, [
  [0],
  bytes,
]);

Uint8List _integer(BigInt value) {
  var hex = value.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  // A leading zero keeps a value with its top bit set from reading as negative.
  if (int.parse(hex[0], radix: 16) >= 8) hex = '00$hex';
  return _der(0x02, [fromHex(hex, hex.length ~/ 2)]);
}

Uint8List _certificate(
  AsymmetricKeyPair<ECPublicKey, ECPrivateKey> keys,
  Uint8List public,
  SecureRandom random,
  DateTime from,
  DateTime to,
  List<InternetAddress> addresses,
) {
  final algorithm = _sequence([_ecdsaSha256]);
  // The same for every device, because anyone on the network can read it.
  final name = _sequence([
    _der(0x31, [
      _sequence([
        _commonName,
        _der(0x0C, [utf8.encode('FerryDrop')]),
      ]),
    ]),
  ]);
  final body = _sequence([
    _der(0xA0, [_integer(BigInt.two)]), // X.509 version 3
    _integer(BigInt.parse(toHex(randomBytes(15)), radix: 16) + BigInt.one),
    algorithm,
    name,
    _sequence([_time(from), _time(to)]),
    name,
    _sequence([
      _sequence([_ecPublicKey, _p256]),
      _bitString(public),
    ]),
    if (addresses.isNotEmpty) _browserExtensions(addresses),
  ]);

  final signer = ECDSASigner(SHA256Digest())
    ..init(
      true,
      ParametersWithRandom(
        PrivateKeyParameter<ECPrivateKey>(keys.privateKey),
        random,
      ),
    );
  final signature = signer.generateSignature(body) as ECSignature;
  return _sequence([
    body,
    algorithm,
    _bitString(_sequence([_integer(signature.r), _integer(signature.s)])),
  ]);
}

/// Dates before 2050 must use the short form, and later ones the long form.
Uint8List _time(DateTime time) {
  final digits = time.toIso8601String().replaceAll(RegExp('[^0-9]'), '');
  return time.year < 2050
      ? _der(0x17, [ascii.encode('${digits.substring(2, 14)}Z')])
      : _der(0x18, [ascii.encode('${digits.substring(0, 14)}Z')]);
}

Uint8List _browserExtensions(List<InternetAddress> addresses) => _der(0xA3, [
  _sequence([
    _sequence([
      _extendedKeyUsage,
      _der(0x04, [
        _sequence([_serverAuthentication]),
      ]),
    ]),
    _sequence([
      _subjectAlternativeName,
      _der(0x04, [
        _sequence([
          for (final address in addresses) _der(0x87, [address.rawAddress]),
        ]),
      ]),
    ]),
  ]),
]);

Uint8List _pkcs8(ECPrivateKey key, Uint8List public) {
  final secret = fromHex(key.d!.toRadixString(16).padLeft(64, '0'), 32);
  return _sequence([
    _integer(BigInt.zero),
    _sequence([_ecPublicKey, _p256]),
    _der(0x04, [
      _sequence([
        _integer(BigInt.one),
        _der(0x04, [secret]),
        _der(0xA1, [_bitString(public)]),
      ]),
    ]),
  ]);
}
