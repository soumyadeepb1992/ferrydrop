import 'dart:typed_data';

/// A device that this one has paired with.
class PairedDevice {
  PairedDevice({
    required this.fingerprint,
    required String name,
    required this.sharedKey,
  }) : name = cleanDeviceName(name);

  /// The device's identity. See `DeviceIdentity.fingerprint`.
  final String fingerprint;

  /// The name that the device gave itself. It proves nothing about who it is.
  final String name;

  /// Proves each device to the other. Keep it in secure storage.
  final Uint8List sharedKey;
}

/// Where the engine looks up and saves paired devices.
abstract interface class PairedDevices {
  Future<PairedDevice?> find(String fingerprint);

  /// Saves [device], replacing any earlier pairing with the same fingerprint.
  Future<void> save(PairedDevice device);
}

/// Forgets every pairing when the program ends.
class InMemoryPairedDevices implements PairedDevices {
  final _devices = <String, PairedDevice>{};

  @override
  Future<PairedDevice?> find(String fingerprint) async => _devices[fingerprint];

  @override
  Future<void> save(PairedDevice device) async =>
      _devices[device.fingerprint] = device;
}

/// Makes a name from another device safe to show: one line, without invisible
/// characters, and at most 40 characters long.
String cleanDeviceName(String untrusted) {
  final visible = untrusted
      .replaceAll(
        RegExp(r'[\x00-\x1F\x7F-\x9F\u200B-\u200F\u2028-\u202E\u2060-\u2069]'),
        ' ',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (visible.isEmpty) return 'Unknown device';
  return String.fromCharCodes(visible.runes.take(40)).trim();
}
