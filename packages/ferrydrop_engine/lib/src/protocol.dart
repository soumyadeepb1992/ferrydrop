import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Why a pairing or transfer stopped.
enum TransferFailure {
  /// The other person said no.
  declined('declined'),

  /// Either person cancelled.
  cancelled('cancelled'),

  /// The devices must pair, or pair again.
  notPaired('not_paired'),

  /// The device at this address is not the expected one.
  wrongDevice('wrong_device'),

  /// The other device could not be reached, or the connection was lost.
  connectionLost('connection_lost'),

  /// The receiving device does not have enough free space.
  storageFull('storage_full'),

  /// The receiving device could not save a file.
  storageFailed('storage_failed'),

  /// A file changed or became unreadable while it was being sent.
  sourceChanged('source_changed'),

  /// A file arrived damaged. Encryption already detects damage on the network,
  /// so this points to a fault in one of the devices.
  corrupted('corrupted'),

  /// The other device is dealing with another request.
  busy('busy'),

  /// Continuing from this position is not possible. The sender asks for the
  /// current position and tries again.
  outOfStep('out_of_step'),

  /// The receiver does not know this transfer, usually because its app was
  /// restarted. The sender offers the files again.
  unknownTransfer('unknown_transfer'),

  /// The devices do not understand each other, usually because one needs an
  /// update.
  incompatible('incompatible');

  const TransferFailure(this.code);

  /// The name used on the network. Do not change it.
  final String code;

  static TransferFailure fromCode(Object? code) => values.firstWhere(
    (failure) => failure.code == code,
    orElse: () => incompatible,
  );
}

class TransferException implements Exception {
  const TransferException(this.failure);

  final TransferFailure failure;

  @override
  String toString() => 'TransferException: ${failure.name}';
}

/// Largest request without a file, except for an offer.
const maxSmallMessage = 16 * 1024;

/// Largest text or link that can be sent on its own, in bytes. Longer ones are
/// better sent as a file.
const maxTextMessage = 256 * 1024;

/// Largest offer. Enough for [maxFiles] files with long names.
const maxOfferMessage = 24 * 1024 * 1024;

/// Most files in one transfer.
const maxFiles = 50000;

typedef Json = Map<String, Object?>;

/// Reads a JSON object of at most [limit] bytes.
///
/// Throws a [FormatException] if it is too large or is not a JSON object.
Future<Json> readJson(Stream<List<int>> body, {required int limit}) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in body) {
    bytes.add(chunk);
    if (bytes.length > limit) throw const FormatException('Message too large');
  }
  final Object? decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
  if (decoded is! Json) throw const FormatException('Expected an object');
  return decoded;
}

extension JsonFields on Json {
  /// Throws a [FormatException] if the field is missing or has another type.
  T field<T extends Object>(String name) => switch (this[name]) {
    final T value => value,
    _ => throw FormatException('Missing or invalid "$name"'),
  };
}

/// Reads a text that was sent on its own.
///
/// Throws a [FormatException] if there is none or it is too long.
Future<String> readText(Stream<List<int>> body) async {
  final message = await readJson(body, limit: maxTextMessage);
  final text = message.field<String>('text');
  if (text.trim().isEmpty) throw const FormatException('Empty text');
  return text;
}

extension JsonResponse on HttpResponse {
  Future<void> sendJson(Json body, {int status = HttpStatus.ok}) {
    statusCode = status;
    headers.contentType = ContentType.json;
    write(jsonEncode(body));
    return close();
  }
}
