import 'dart:io';
import 'dart:math';

import 'package:ferrydrop/src/history/history.dart';
import 'package:ferrydrop/src/move/move_items.dart';
import 'package:ferrydrop/src/nearby/app_receiver.dart';
import 'package:ferrydrop/src/nearby/connect_dialog.dart';
import 'package:ferrydrop/src/nearby/discovery.dart';
import 'package:ferrydrop/src/nearby/identity.dart';
import 'package:ferrydrop/src/platform/device_platform.dart';
import 'package:ferrydrop/src/platform/secret_store.dart';
import 'package:ferrydrop/src/questions/questions.dart';
import 'package:ferrydrop/src/settings/device_name_provider.dart';
import 'package:ferrydrop/src/settings/theme_mode_provider.dart';
import 'package:ferrydrop/src/sharing/browser_session.dart';
import 'package:ferrydrop/src/texts/received_texts.dart';
import 'package:ferrydrop/src/transfers/transfers.dart';
import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/app.dart';

/// One copy of the app without its screens.
class _Device {
  _Device(this.container, this.platform, this.historyStore);

  static Future<_Device> start(
    FakeDiscovery discovery,
    SecretStore secrets,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final folder = await Directory.systemTemp.createTemp('ferrydrop_app_test');
    addTearDown(() => folder.delete(recursive: true));
    final platform = FakePlatform(folder);
    final historyStore = InMemoryHistoryStore();
    final container = ProviderContainer(
      overrides: [
        preferencesProvider.overrideWithValue(
          await SharedPreferencesWithCache.create(
            cacheOptions: const SharedPreferencesWithCacheOptions(),
          ),
        ),
        devicePlatformProvider.overrideWithValue(platform),
        secretStoreProvider.overrideWithValue(secrets),
        historyStoreProvider.overrideWithValue(historyStore),
        discoveryProvider.overrideWithValue(discovery),
        localAddressesProvider.overrideWithValue(
          () async => [InternetAddress.loopbackIPv4],
        ),
      ],
    );
    addTearDown(container.dispose);
    final device = _Device(container, platform, historyStore);
    container
      ..listen(appReceiverProvider, (_, _) {})
      ..listen(nearbyDevicesProvider, (_, _) {})
      ..listen(pairedDevicesProvider, (_, _) {})
      ..listen(transfersProvider, (_, _) {})
      ..listen(historyProvider, (_, _) {})
      ..listen(receivedTextsProvider, (_, _) {})
      ..listen(questionProvider, (_, _) {});
    return device;
  }

  final ProviderContainer container;
  final FakePlatform platform;
  final InMemoryHistoryStore historyStore;

  List<HistoryEntry> get history =>
      container.read(historyProvider).value ?? const [];

  AppReceiverNotifier get receiver =>
      container.read(appReceiverProvider.notifier);

  Future<T> until<T>(T? Function() read) async {
    while (true) {
      if (read() case final value?) return value;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<ReceiverOn> ready() => until(
    () => switch (container.read(appReceiverProvider)) {
      final ReceiverOn on => on,
      _ => null,
    },
  );

  Future<NearbyDevice> findOther() =>
      until(() => container.read(nearbyDevicesProvider).value?.firstOrNull);

  Future<Question> question() => until(() => container.read(questionProvider));

  void answer(Question question, {required bool accept}) => container
      .read(questionProvider.notifier)
      .answer(question, accept: accept);
}

SendableFile _slowFile(Uint8List bytes) => SendableFile(
  path: 'big.bin',
  size: bytes.length,
  open: (start) async* {
    for (var i = start; i < bytes.length; i += 65536) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      yield bytes.sublist(i, min(i + 65536, bytes.length));
    }
  },
);

void main() {
  late FakeDiscovery discovery;
  late _Device anna;
  late _Device ben;

  setUp(() async {
    discovery = FakeDiscovery();
    anna = await _Device.start(discovery, InMemorySecretStore());
    ben = await _Device.start(discovery, InMemorySecretStore());
    await anna.ready();
    await ben.ready();
  });

  /// Pairs Anna's device with Ben's, and returns how she can reach him.
  Future<(BackgroundSender, FoundPeer, PairedDevice)> pair() async {
    final sender = await anna.container.read(senderProvider.future);
    final target = await anna.findOther();
    final found = await sender.identify(target.addresses, target.port);
    expect(target.isOwnedBy(found.fingerprint), isTrue);
    final attempt = await sender.pair(found.host, found.port);
    final question = await ben.question() as PairingQuestion;
    expect(question.request.code, attempt.code);
    ben.answer(question, accept: true);
    return (sender, found, await attempt.confirm());
  }

  test('find each other, pair, and exchange files and texts', () async {
    expect(discovery.announced, hasLength(2));
    final (sender, peer, device) = await pair();

    final transfer = await sender.send(
      host: peer.host,
      port: peer.port,
      device: device,
      files: [
        SendableFile(
          path: 'a.txt',
          size: 3,
          open: (start) => Stream.value([1, 2, 3].sublist(start)),
        ),
      ],
    );
    Transfer sent() => anna.container.read(transfersProvider).single;
    anna.container.read(transfersProvider.notifier).trackOutgoing(transfer);
    expect(sent().state, TransferState.waiting);
    expect(anna.platform.isAwake, isTrue);
    expect(ben.platform.isAwake, isFalse);

    ben.answer(await ben.question(), accept: true);
    await anna.until(() => sent().isRunning ? null : true);
    expect(sent().state, TransferState.done);
    final received = await ben.until(
      () => ben.container
          .read(transfersProvider)
          .where((t) => !t.isRunning)
          .firstOrNull,
    );
    expect(received.state, TransferState.done);
    expect(File('${ben.platform.folder!.path}/a.txt').readAsBytesSync(), [
      1,
      2,
      3,
    ]);
    expect(anna.platform.isAwake, isFalse);
    expect(ben.platform.isAwake, isFalse);

    // Pairing once is enough for the other direction too.
    final back = await ben.container.read(senderProvider.future);
    final target = await ben.findOther();
    final annasDevice = ben.container.read(pairedDevicesProvider).value!.single;
    expect(annasDevice.fingerprint, startsWith(target.id));
    await back.sendText(
      host: target.addresses.first,
      port: target.port,
      device: annasDevice,
      text: 'https://example.com',
    );
    expect(
      anna.container.read(receivedTextsProvider).single.text,
      'https://example.com',
    );
  });

  test('continue after an interruption, and remember the transfer', () async {
    final (sender, peer, device) = await pair();
    final bytes = Uint8List(3000000);
    final id = newTransferId();
    Future<OutgoingTransfer> send() => sender.send(
      host: peer.host,
      port: peer.port,
      device: device,
      files: [_slowFile(bytes)],
      id: id,
    );
    anna.container
        .read(transfersProvider.notifier)
        .trackOutgoing(await send(), sendAgain: send);
    ben.answer(await ben.question(), accept: true);
    Transfer sent() => anna.container.read(transfersProvider).single;
    Transfer received() => ben.container.read(transfersProvider).single;
    await anna.until(() => sent().movedBytes > 500000 ? true : null);
    expect(anna.history.single.state, HistoryState.running);

    // Ben's app closes for a moment. Anna's waits and continues by itself.
    await ben.receiver.setVisible(false);
    expect(received().failure, TransferFailure.connectionLost);
    await ben.until(
      () => ben.history.single.state == HistoryState.stopped ? true : null,
    );
    await anna.until(() => sent().isInterrupted ? true : null);
    await ben.receiver.setVisible(true);
    await ben.until(() => received().isRunning ? true : null);
    expect(ben.container.read(questionProvider), isNull);
    expect(received().resumedBytes, greaterThan(500000 - 256 * 1024));

    // It is one transfer everywhere, although it was interrupted.
    await anna.until(
      () => anna.history.single.state == HistoryState.done ? true : null,
    );
    await ben.until(
      () => ben.history.single.state == HistoryState.done ? true : null,
    );
    expect(sent().state, TransferState.done);
    final path = '${ben.platform.folder!.path}/big.bin';
    expect(received().paths, [path]);
    expect(ben.history.single.paths, [path]);
    expect(File(path).lengthSync(), bytes.length);
    expect(anna.history.single.paths, isEmpty);
    expect(ben.historyStore.text, contains('big.bin'));
  });

  test('move files to a new phone', () async {
    // Before the receiver starts, which reads it once.
    ben.platform.canMove = true;
    await ben.receiver.setVisible(false);
    await ben.receiver.setVisible(true);
    final (sender, peer, device) = await pair();
    SendableFile file(String path) => SendableFile(
      path: path,
      size: 3,
      modified: DateTime(2024),
      open: (start) => Stream.value([1, 2, 3].sublist(start)),
    );
    final transfer = await sender.send(
      host: peer.host,
      port: peer.port,
      device: device,
      files: [
        ...filesToMove([
          ItemReady([file('DCIM/Camera/1.jpg')]),
          ItemReady([file('DCIM/Camera/1.jpg'), file('Notes/a.txt')]),
          ItemReady([file('Contacts.vcf')], contacts: 2),
        ]),
        SendableFile(
          path: 'DCIM/gone.jpg',
          size: 1,
          open: (_) => const Stream.empty(),
        ),
      ],
      isMove: true,
    );
    anna.container
        .read(transfersProvider.notifier)
        .trackOutgoing(transfer, isMove: true);
    final question = await ben.question() as OfferQuestion;
    expect(question.offer.plan.isMove, isTrue);
    expect(question.offer.plan.files, hasLength(4));
    ben.answer(question, accept: true);
    for (final phone in [anna, ben]) {
      final moved = await phone.until(
        () => phone.container
            .read(transfersProvider)
            .where((t) => !t.isRunning)
            .firstOrNull,
      );
      expect(moved.state, TransferState.done);
      expect(moved.isMove, isTrue);
      expect(moved.skippedFiles, 1);
    }
    final folder = ben.platform.folder!.path;
    expect(File('$folder/phone/DCIM/Camera/1.jpg').existsSync(), isTrue);
    expect(File('$folder/phone/Documents/Notes/a.txt').existsSync(), isTrue);
    expect(File('$folder/Contacts.vcf').existsSync(), isTrue);
  });

  test('pairs with a QR code, without a question', () async {
    final invite = PairingInvite.parse((await ben.receiver.createInvite())!);
    expect(invite.hosts, ['127.0.0.1']);
    final sender = await anna.container.read(senderProvider.future);
    final device = await sender.pairWithInvite(invite);
    expect(ben.container.read(questionProvider), isNull);
    expect(ben.container.read(pairedDevicesProvider).value, hasLength(1));
    expect(
      anna.container.read(pairedDevicesProvider).value!.single.fingerprint,
      device.fingerprint,
    );
    await ben.receiver.setVisible(false);
    expect(await ben.receiver.createInvite(), isNull);
  });

  test('says when the other person declines', () async {
    final (sender, peer, device) = await pair();
    anna.container
        .read(transfersProvider.notifier)
        .trackOutgoing(
          await sender.send(
            host: peer.host,
            port: peer.port,
            device: device,
            files: [
              SendableFile(
                path: 'a',
                size: 0,
                open: (_) => const Stream.empty(),
              ),
            ],
          ),
        );
    ben.answer(await ben.question(), accept: false);
    final stopped = await anna.until(
      () => anna.container
          .read(transfersProvider)
          .where((t) => !t.isRunning)
          .firstOrNull,
    );
    expect(stopped.failure, TransferFailure.declined);
    expect(ben.container.read(transfersProvider), isEmpty);
  });

  test('a forgotten device must pair again', () async {
    final (sender, peer, device) = await pair();
    Future<bool> isPaired() =>
        sender.isPaired(host: peer.host, port: peer.port, device: device);
    expect(await isPaired(), isTrue);
    final paired = ben.container.read(pairedDevicesProvider.notifier);
    final annasDevice = ben.container.read(pairedDevicesProvider).value!.single;
    await paired.remove(annasDevice.fingerprint);
    expect(await isPaired(), isFalse);
  });

  test('announces a new name, and can hide', () async {
    ben.container.read(deviceNameProvider.notifier).rename('Ben');
    await anna.until(
      () => discovery.announced.any((d) => d.name == 'Ben') ? true : null,
    );
    await ben.receiver.setVisible(false);
    expect(ben.container.read(appReceiverProvider), isA<ReceiverOff>());
    expect(discovery.announced, hasLength(1));
    await ben.receiver.setVisible(true);
    expect(discovery.announced, hasLength(2));
  });

  test('remembers its keys and pairings after a restart', () async {
    final secrets = InMemorySecretStore();
    Future<(String, int)> restart() async {
      final device = await _Device.start(FakeDiscovery(), secrets);
      await device.ready();
      final identity = await device.container.read(identityProvider.future);
      final paired = await device.container.read(pairedDevicesProvider.future);
      return (identity.fingerprint, paired.length);
    }

    final (fingerprint, none) = await restart();
    expect(none, 0);
    final device = await _Device.start(FakeDiscovery(), secrets);
    await device.ready();
    await device.container
        .read(pairedDevicesProvider.notifier)
        .save(
          PairedDevice(
            fingerprint: 'ab' * 32,
            name: 'Phone',
            sharedKey: Uint8List(32),
          ),
        );
    expect(await restart(), (fingerprint, 1));
  });

  test('explains when keys cannot be stored, and can try again', () async {
    final secrets = _LockedSecretStore();
    final device = await _Device.start(FakeDiscovery(), secrets);
    final off = await device.until(
      () => switch (device.container.read(appReceiverProvider)) {
        final ReceiverOff off => off,
        _ => null,
      },
    );
    expect(off.problem, secureStorageProblem);
    secrets.isLocked = false;
    await device.receiver.setVisible(true);
    expect(device.container.read(appReceiverProvider), isA<ReceiverOn>());
  });
}

class _LockedSecretStore extends InMemorySecretStore {
  bool isLocked = true;

  @override
  Future<String?> read(String key) =>
      isLocked ? throw PlatformException(code: 'locked') : super.read(key);
}
