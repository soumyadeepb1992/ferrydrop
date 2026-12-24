import 'dart:async';
import 'dart:io';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/device_platform.dart';
import '../questions/questions.dart';
import '../settings/device_name_provider.dart';
import '../settings/theme_mode_provider.dart';
import '../sharing/browser_session.dart';
import '../texts/received_texts.dart';
import '../transfers/transfers.dart';
import 'discovery.dart';
import 'identity.dart';

/// Receives from other copies of FerryDrop while the app is open.
final appReceiverProvider =
    NotifierProvider<AppReceiverNotifier, ReceiverStatus>(
      AppReceiverNotifier.new,
    );

/// Tried first, so that people rarely have to type a port.
const preferredAppPort = 47653;

sealed class ReceiverStatus {
  const ReceiverStatus();
}

class ReceiverOff extends ReceiverStatus {
  const ReceiverOff({this.problem});

  /// Why it could not start, or null if the user turned it off.
  final String? problem;
}

class ReceiverStarting extends ReceiverStatus {
  const ReceiverStarting();
}

class ReceiverOn extends ReceiverStatus {
  const ReceiverOn({
    required this.addresses,
    required this.port,
    this.isAnnounced = true,
  });

  /// Empty when the device is not on a network.
  final List<String> addresses;
  final int port;

  /// False if this system cannot announce the device to others.
  final bool isAnnounced;
}

class AppReceiverNotifier extends Notifier<ReceiverStatus> {
  static const _key = 'visible_nearby';
  static const _addressCheck = Duration(seconds: 10);

  BackgroundReceiver? _receiver;
  String _name = '';
  String _id = '';
  Future<void> Function()? _stopAnnouncing;
  Timer? _addressTimer;
  List<String> _addresses = const [];

  /// Starting, stopping and announcing take a while, so they wait their turn.
  Future<void> _lastTask = Future.value();

  @override
  ReceiverStatus build() {
    ref
      ..onDispose(() {
        _addressTimer?.cancel();
        unawaited(_stopAnnouncing?.call());
        unawaited(_receiver?.stop());
      })
      ..listen(deviceNameProvider, (_, name) {
        final receiver = _receiver;
        final newName = name.value;
        if (receiver == null || newName == null || newName == _name) return;
        _name = newName;
        unawaited(
          _inOrder(() async {
            await receiver.rename(newName);
            await _announce();
          }),
        );
      });
    final isVisible = ref.watch(preferencesProvider).getBool(_key) ?? true;
    if (!isVisible) return const ReceiverOff();
    unawaited(_inOrder(_start));
    return const ReceiverStarting();
  }

  /// Turns receiving on or off, and remembers the choice.
  Future<void> setVisible(bool isVisible) {
    unawaited(ref.read(preferencesProvider).setBool(_key, isVisible));
    return _inOrder(isVisible ? _start : _stop);
  }

  Future<void> _inOrder(Future<void> Function() task) =>
      _lastTask = _lastTask.then((_) async {
        if (ref.mounted) await task();
      });

  Future<void> _start() async {
    if (_receiver != null) return;
    state = const ReceiverStarting();
    // Otherwise trying again would only repeat the saved error.
    if (ref.read(identityProvider).hasError) ref.invalidate(identityProvider);
    if (ref.read(pairedDevicesProvider).hasError) {
      ref.invalidate(pairedDevicesProvider);
    }
    try {
      final platform = ref.read(devicePlatformProvider);
      final questions = ref.read(questionProvider.notifier);
      final folder = await platform.receivedFilesFolder();
      // The next two fail if the system cannot keep keys safe.
      final identity = await ref.read(identityProvider.future);
      await ref.read(pairedDevicesProvider.future);
      _id = NearbyDevice.idOf(identity.fingerprint);
      _name = await ref.read(deviceNameProvider.future);
      final engine = await ref.read(engineProvider.future);
      final receiver = await engine.startReceiver(
        identity: identity,
        pairedDevices: ref.read(pairedDevicesProvider.notifier),
        deviceName: _name,
        destination: folder,
        preferredPort: preferredAppPort,
        onPairing: (request) => questions.ask(PairingQuestion(request)),
        onOffer: (offer) => questions.ask(OfferQuestion(offer)),
        onTransfer: ref.read(transfersProvider.notifier).trackIncoming,
        onText: ref.read(receivedTextsProvider.notifier).add,
        freeSpace: freeSpaceOf(platform, folder),
      );
      if (!ref.mounted) return await receiver.stop();
      _receiver = receiver;
      _addresses = await _findAddresses();
      await _announce();
      _addressTimer = Timer.periodic(_addressCheck, (_) => _checkAddresses());
    } on FileSystemException {
      state = const ReceiverOff(problem: storageProblem);
    } on PlatformException catch (error) {
      debugPrint('Secure storage failed: $error');
      state = const ReceiverOff(problem: secureStorageProblem);
    } on SocketException {
      state = const ReceiverOff(
        problem: 'This device does not let FerryDrop receive files.',
      );
    }
  }

  Future<void> _stop() async {
    _addressTimer?.cancel();
    await _stopAnnouncing?.call();
    _stopAnnouncing = null;
    await _receiver?.stop();
    _receiver = null;
    if (ref.mounted) state = const ReceiverOff();
  }

  /// Creates the text of a QR code that pairs another device with this one. Null
  /// if this device is not receiving.
  Future<String?> createInvite() async =>
      (await _receiver?.createInvite(_addresses))?.toString();

  /// iOS can close the connections of an app that was in the background, without
  /// telling it. Starts again if that happened.
  Future<void> checkAfterBackground() => _inOrder(() async {
    final receiver = _receiver;
    if (receiver == null) return;
    if (await receiver.isReachable()) {
      await _announce();
    } else {
      await _stop();
      await _start();
    }
  });

  Future<List<String>> _findAddresses() async => [
    for (final address in await ref.read(localAddressesProvider)())
      address.address,
  ];

  /// Notices when the device joins another network.
  Future<void> _checkAddresses() async {
    final addresses = await _findAddresses();
    if (!ref.mounted || listEquals(addresses, _addresses)) return;
    _addresses = addresses;
    await _inOrder(_announce);
  }

  Future<void> _announce() async {
    final receiver = _receiver;
    if (receiver == null) return;
    await _stopAnnouncing?.call();
    _stopAnnouncing = null;
    var isAnnounced = true;
    if (_addresses.isNotEmpty) {
      try {
        _stopAnnouncing = await ref
            .read(discoveryProvider)
            .announce(
              NearbyDevice(
                id: _id,
                name: _name,
                addresses: _addresses,
                port: receiver.port,
              ),
            );
      } on Exception catch (error) {
        debugPrint('Could not announce this device: $error');
        isAnnounced = false;
      }
    }
    if (!ref.mounted) return await _stopAnnouncing?.call();
    state = ReceiverOn(
      addresses: _addresses,
      port: receiver.port,
      isAnnounced: isAnnounced,
    );
  }
}
