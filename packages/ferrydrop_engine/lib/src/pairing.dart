import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'hex.dart';
import 'random_bytes.dart';

/// Length of every key, nonce, challenge and secret in the protocol, in bytes.
const secretLength = 32;

/// What a QR code tells another device, so that it can pair by scanning.
class PairingInvite {
  PairingInvite({
    required this.hosts,
    required this.port,
    required this.fingerprint,
    required this.secret,
  });

  /// Reads the text of a scanned QR code.
  ///
  /// Throws a [FormatException] if it is not a FerryDrop invite.
  factory PairingInvite.parse(String text) {
    final uri = Uri.parse(text);
    final hosts = uri.queryParametersAll['h'] ?? const [];
    final port = int.tryParse(uri.queryParameters['p'] ?? '') ?? 0;
    if (uri.scheme != 'ferrydrop' ||
        uri.host != 'pair' ||
        hosts.isEmpty ||
        hosts.length > maxHosts ||
        !hosts.every(_isIPv4) ||
        port < 1 ||
        port > 65535) {
      throw const FormatException('Not a FerryDrop code');
    }
    final fingerprint = uri.queryParameters['f'] ?? '';
    fromHex(fingerprint, 32);
    return PairingInvite(
      hosts: hosts,
      port: port,
      fingerprint: fingerprint,
      secret: fromHex(uri.queryParameters['s'] ?? '', secretLength),
    );
  }

  /// Anyone can make a QR code, so it must not lead to a website or make this
  /// device try a long list of addresses.
  static const maxHosts = 8;

  static bool _isIPv4(String host) =>
      InternetAddress.tryParse(host)?.type == InternetAddressType.IPv4;

  /// The addresses to try. A laptop can have several.
  final List<String> hosts;
  final int port;
  final String fingerprint;
  final Uint8List secret;

  @override
  String toString() => Uri(
    scheme: 'ferrydrop',
    host: 'pair',
    queryParameters: {
      'h': hosts,
      'p': '$port',
      'f': fingerprint,
      's': toHex(secret),
    },
  ).toString();
}

/// Fixes the initiator's values before it sees the receiver's nonce, so that an
/// attacker cannot search for values that produce a matching code.
Uint8List pairingCommitment({
  required String initiator,
  required List<int> sharedKey,
  required List<int> nonce,
}) => _hash('ferrydrop-commit-1', [fromHex(initiator, 32), sharedKey, nonce]);

/// The six digits that both screens show.
String pairingCode({
  required String initiator,
  required String receiver,
  required List<int> sharedKey,
  required List<int> initiatorNonce,
  required List<int> receiverNonce,
}) {
  final hash = _hash('ferrydrop-code-1', [
    fromHex(initiator, 32),
    fromHex(receiver, 32),
    sharedKey,
    initiatorNonce,
    receiverNonce,
  ]);
  // Six bytes, so that no code is noticeably more likely than another.
  final number = hash.take(6).fold(0, (value, byte) => value << 8 | byte);
  return '${number % 1000000}'.padLeft(6, '0');
}

/// Proves that the initiator read [secret] from the receiver's QR code.
Uint8List inviteProof({
  required List<int> secret,
  required String initiator,
  required String receiver,
  required List<int> sharedKey,
}) => _hmac(secret, 'ferrydrop-invite-1', [
  fromHex(initiator, 32),
  fromHex(receiver, 32),
  sharedKey,
]);

/// Proves that a paired device is the one connecting. Naming [receiver] stops
/// the proof from being passed on to a different device.
Uint8List sessionProof({
  required List<int> sharedKey,
  required String initiator,
  required String receiver,
  required List<int> challenge,
}) => _hmac(sharedKey, 'ferrydrop-session-1', [
  fromHex(initiator, 32),
  fromHex(receiver, 32),
  challenge,
]);

/// Compares without revealing, through timing, how much of a guess was right.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}

Uint8List newSecret() => randomBytes(secretLength);

// Each part has a fixed length and each label is used for one purpose, so no two
// different inputs can produce the same bytes.
List<int> _join(String label, List<List<int>> parts) {
  assert(parts.every((part) => part.length == 32));
  return [...ascii.encode(label), for (final part in parts) ...part];
}

Uint8List _hash(String label, List<List<int>> parts) =>
    Uint8List.fromList(sha256.convert(_join(label, parts)).bytes);

Uint8List _hmac(List<int> key, String label, List<List<int>> parts) =>
    Uint8List.fromList(Hmac(sha256, key).convert(_join(label, parts)).bytes);
