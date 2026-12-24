import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/secret_store.dart';

/// This device's keys, created the first time they are needed.
///
/// Does not try again by itself after a failure, because the user may first have
/// to unlock the system's storage.
final identityProvider = FutureProvider<DeviceIdentity>(retry: _never, (
  ref,
) async {
  const key = 'identity';
  final store = ref.watch(secretStoreProvider);
  if (await store.read(key) case final saved?) {
    final fields = jsonDecode(saved) as Map<String, Object?>;
    return DeviceIdentity(
      certificatePem: fields['certificate']! as String,
      privateKeyPem: fields['privateKey']! as String,
    );
  }
  final identity = await _generate();
  await store.write(
    key,
    jsonEncode({
      'certificate': identity.certificatePem,
      'privateKey': identity.privateKeyPem,
    }),
  );
  return identity;
});

/// On another thread, because it can take a second on an old phone.
Future<DeviceIdentity> _generate() => Isolate.run(DeviceIdentity.generate);

/// The devices that this one has paired with.
final pairedDevicesProvider =
    AsyncNotifierProvider<PairedDevicesNotifier, List<PairedDevice>>(
      PairedDevicesNotifier.new,
      retry: _never,
    );

Duration? _never(int attempts, Object error) => null;

class PairedDevicesNotifier extends AsyncNotifier<List<PairedDevice>>
    implements PairedDevices {
  static const _key = 'paired_devices';

  Future<void> _lastWrite = Future.value();

  @override
  Future<List<PairedDevice>> build() async {
    final saved = await ref.watch(secretStoreProvider).read(_key);
    if (saved == null) return const [];
    return [
      for (final device
          in (jsonDecode(saved) as List).cast<Map<String, Object?>>())
        PairedDevice(
          fingerprint: device['fingerprint']! as String,
          name: device['name']! as String,
          sharedKey: base64Decode(device['sharedKey']! as String),
        ),
    ];
  }

  @override
  Future<PairedDevice?> find(String fingerprint) async =>
      (await future).where((d) => d.fingerprint == fingerprint).firstOrNull;

  @override
  Future<void> save(PairedDevice device) async =>
      _write([..._without(await future, device.fingerprint), device]);

  /// Forgets a device. It must pair again before it can send anything.
  Future<void> remove(String fingerprint) async =>
      _write(_without(await future, fingerprint));

  static List<PairedDevice> _without(
    List<PairedDevice> devices,
    String fingerprint,
  ) => [
    for (final device in devices)
      if (device.fingerprint != fingerprint) device,
  ];

  /// Writes one after another, so that an older list cannot overwrite a newer.
  Future<void> _write(List<PairedDevice> devices) {
    state = AsyncData(devices);
    final store = ref.read(secretStoreProvider);
    final value = jsonEncode([
      for (final device in devices)
        {
          'fingerprint': device.fingerprint,
          'name': device.name,
          'sharedKey': base64Encode(device.sharedKey),
        },
    ]);
    final write = _lastWrite.then((_) => store.write(_key, value));
    _lastWrite = write.catchError((_) {});
    return write;
  }
}
