import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'identity.dart';

final discoveryProvider = Provider((ref) => const Discovery());

/// The other devices that have FerryDrop open on this network. Searches only
/// while something watches it.
final nearbyDevicesProvider = StreamProvider.autoDispose<List<NearbyDevice>>((
  ref,
) async* {
  final self = await ref.watch(identityProvider.future);
  yield* ref
      .watch(discoveryProvider)
      .find()
      .map(
        (devices) => [
          for (final device in devices)
            if (!device.isOwnedBy(self.fingerprint)) device,
        ]..sort((a, b) => a.name.compareTo(b.name)),
      );
});

/// What a device announces. Anyone on the network can announce anything, so it
/// only says where to look. Pairing proves who is there.
class NearbyDevice {
  const NearbyDevice({
    required this.id,
    required this.name,
    required this.addresses,
    required this.port,
  });

  /// The device that shows [invite] as a QR code.
  NearbyDevice.fromInvite(PairingInvite invite, {required this.name})
    : id = idOf(invite.fingerprint),
      addresses = invite.hosts,
      port = invite.port;

  /// The start of the device's fingerprint.
  static String idOf(String fingerprint) => fingerprint.substring(0, 16);

  final String id;
  final String name;
  final List<String> addresses;
  final int port;

  bool isOwnedBy(String fingerprint) => id == idOf(fingerprint);
}

/// Finds and announces devices with mDNS, also called Bonjour.
class Discovery {
  const Discovery();

  static const _type = '_ferrydrop._tcp';
  static const _maxAddresses = 8;

  Stream<List<NearbyDevice>> find() {
    final found = <String, NearbyDevice>{};
    final search = BonsoirDiscovery(type: _type, printLogs: false);
    late final StreamController<List<NearbyDevice>> devices;

    void onEvent(BonsoirDiscoveryEvent event) {
      switch (event) {
        case BonsoirDiscoveryServiceFoundEvent(:final service):
          search.serviceResolver.resolveService(service);
        case BonsoirDiscoveryServiceResolvedEvent(:final service) ||
            BonsoirDiscoveryServiceUpdatedEvent(:final service):
          final device = _parse(service);
          if (device == null) return;
          found[service.name] = device;
        case BonsoirDiscoveryServiceLostEvent(:final service):
          found.remove(service.name);
        default:
          return;
      }
      // By ID, because a device can appear twice after it restarts.
      devices.add({for (final d in found.values) d.id: d}.values.toList());
    }

    Future<void> start() async {
      try {
        await search.initialize();
        search.eventStream!.listen(onEvent, onError: devices.addError);
        await search.start();
        devices.add(const []);
      } on Exception catch (error, stack) {
        devices.addError(error, stack);
      }
    }

    devices = StreamController(
      onListen: start,
      onCancel: () => _ignoreFailure(search.stop),
    );
    return devices.stream;
  }

  static NearbyDevice? _parse(BonsoirService service) {
    final BonsoirService(:attributes, :hostAddresses, :port) = service;
    final id = attributes['id'] ?? '';
    // Some systems report only an IPv6 address, so devices also announce their
    // IPv4 ones.
    final addresses = {
      ...?attributes['ip']?.split(','),
      ...hostAddresses,
    }.where(_isIPv4).take(_maxAddresses).toList();
    if (!RegExp(r'^[0-9a-f]{16}$').hasMatch(id) ||
        addresses.isEmpty ||
        port < 1 ||
        port > 65535) {
      return null;
    }
    return NearbyDevice(
      id: id,
      name: cleanDeviceName(attributes['name'] ?? ''),
      addresses: addresses,
      port: port,
    );
  }

  static bool _isIPv4(String address) =>
      InternetAddress.tryParse(address)?.type == InternetAddressType.IPv4;

  /// Lets other devices find this one until the returned function is called.
  Future<Future<void> Function()> announce(NearbyDevice device) async {
    final broadcast = BonsoirBroadcast(
      printLogs: false,
      service: BonsoirService(
        name: 'FerryDrop ${device.id}',
        type: _type,
        port: device.port,
        attributes: {
          'v': '1',
          'id': device.id,
          'name': device.name,
          'ip': device.addresses.take(_maxAddresses).join(','),
        },
      ),
    );
    await broadcast.initialize();
    await broadcast.start();
    return () => _ignoreFailure(broadcast.stop);
  }

  static Future<void> _ignoreFailure(Future<void> Function() stop) async {
    try {
      await stop();
    } on Exception catch (error) {
      debugPrint('Could not stop looking for devices: $error');
    }
  }
}
