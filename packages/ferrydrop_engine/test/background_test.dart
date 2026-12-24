import 'dart:async';
import 'dart:io';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:test/test.dart';

import 'support/devices.dart';

/// Runs both devices in other isolates, as the app does.
void main() {
  late BackgroundEngine engine;
  late BackgroundReceiver receiver;
  late BackgroundSender sender;
  late Directory folder;
  late InMemoryPairedDevices bobsDevices;
  late StreamController<Object> events;
  late StreamIterator<Object> next;
  late Future<bool> Function(IncomingOffer) onOffer;

  Future<T> event<T>() async {
    expect(await next.moveNext(), isTrue);
    return next.current as T;
  }

  setUp(() async {
    folder = await tempFolder();
    events = StreamController();
    next = StreamIterator(events.stream);
    onOffer = (_) async => true;
    engine = await BackgroundEngine.start();
    receiver = await (await BackgroundEngine.start()).startReceiver(
      identity: bobIdentity,
      deviceName: 'Bob',
      pairedDevices: bobsDevices = InMemoryPairedDevices(),
      destination: folder,
      preferredPort: 0,
      onPairing: (request) async {
        events.add(request);
        return true;
      },
      onOffer: (offer) => onOffer(offer),
      onTransfer: events.add,
      onText: (sender, text) => events.add((sender, text)),
      freeSpace: () async => 1000000,
    );
    addTearDown(() => receiver.stop());
    sender = engine.sender(
      identity: aliceIdentity,
      deviceName: 'Alice',
      pairedDevices: InMemoryPairedDevices(),
    );
  });

  Future<PairedDevice> pair() async {
    final attempt = await sender.pair('127.0.0.1', receiver.port);
    final request = await event<PairingRequest>();
    expect(request.code, attempt.code);
    return attempt.confirm();
  }

  Future<OutgoingTransfer> send(
    PairedDevice device,
    List<SendableFile> files,
  ) => sender.send(
    host: '127.0.0.1',
    port: receiver.port,
    device: device,
    files: files,
  );

  test('pairs, then sends files and texts', () async {
    final device = await pair();
    expect(await bobsDevices.find(aliceIdentity.fingerprint), isNotNull);

    await receiver.rename('Robert');
    final peer = await sender.identify(['127.0.0.1'], receiver.port);
    expect((peer.name, peer.fingerprint), ('Robert', bobIdentity.fingerprint));
    expect(
      await sender.isPaired(host: peer.host, port: peer.port, device: device),
      isTrue,
    );

    final source = File('${(await tempFolder()).path}/a.bin')
      ..writeAsBytesSync(someBytes(300000));
    final transfer = await send(device, [
      await SendableFile.fromFile(source),
      memoryFile('b.txt', [1, 2]),
    ]);
    final incoming = await event<IncomingTransfer>();
    expect((incoming.senderName, incoming.plan.totalBytes), ('Alice', 300002));
    await transfer.done;
    expect(transfer.isAccepted, isTrue);
    expect(transfer.sentBytes, 300002);
    expect(await incoming.done, hasLength(2));
    expect(incoming.receivedBytes, 300002);
    expect(
      File('${folder.path}/a.bin').readAsBytesSync(),
      source.readAsBytesSync(),
    );

    await sender.sendText(
      host: '127.0.0.1',
      port: receiver.port,
      device: device,
      text: 'hi',
    );
    expect(await event<(String, String)>(), ('Alice', 'hi'));
  });

  test('pairs with a QR code', () async {
    final invite = await receiver.createInvite(['127.0.0.1']);
    final device = await sender.pairWithInvite(PairingInvite.parse('$invite'));
    expect(
      await sender.isPaired(
        host: '127.0.0.1',
        port: receiver.port,
        device: device,
      ),
      isTrue,
    );
    await expectLater(
      sender.pairWithInvite(invite),
      failsWith(TransferFailure.notPaired),
    );
  });

  test('knows whether it can be reached', () async {
    expect(await receiver.isReachable(), isTrue);
    await receiver.stop();
    expect(await receiver.isReachable(), isFalse);
  });

  test('passes on failures', () async {
    await expectLater(
      sender.identify(['127.0.0.1'], 1),
      failsWith(TransferFailure.connectionLost),
    );
    final device = await pair();
    final tooBig = await send(device, [memoryFile('a', someBytes(1000001))]);
    await expectLater(tooBig.done, failsWith(TransferFailure.storageFull));
    onOffer = (_) async => false;
    final declined = await send(device, [
      memoryFile('a', [1]),
    ]);
    await expectLater(declined.done, failsWith(TransferFailure.declined));
    expect(declined.isAccepted, isFalse);
  });

  test('withdraws a question when the sender cancels', () async {
    final device = await pair();
    final asked = Completer<IncomingOffer>();
    onOffer = (offer) async {
      asked.complete(offer);
      await offer.withdrawn;
      return false;
    };
    final transfer = await send(device, [
      memoryFile('a', [1]),
    ]);
    final offer = await asked.future;
    await transfer.cancel();
    await offer.withdrawn;
    await expectLater(transfer.done, failsWith(TransferFailure.cancelled));
  });

  test('either side can cancel', () async {
    final device = await pair();
    final transfer = await send(device, [_endless()]);
    final incoming = await event<IncomingTransfer>();
    await transfer.progress.firstWhere((bytes) => bytes > 0);
    await incoming.cancel();
    await expectLater(transfer.done, failsWith(TransferFailure.cancelled));
    await expectLater(incoming.done, failsWith(TransferFailure.cancelled));
  });

  test('shares with a browser', () async {
    final states = StreamController<BrowserShareState>();
    final changes = StreamIterator(states.stream);
    final share = await engine.startBrowserShare(
      deviceName: 'Alice',
      destination: await tempFolder(),
      addresses: [InternetAddress.loopbackIPv4],
      onOffer: (_) async => true,
      onTransfer: (_) {},
      onText: (_, _) {},
      onChange: states.add,
    );
    await changes.moveNext();
    expect(changes.current.invite!.code, hasLength(6));
    await share.addFiles([
      memoryFile('a.txt', [1]),
    ]);
    await share.addText('hello');
    await changes.moveNext();
    expect(changes.current.files.single.name, 'a.txt');
    expect(changes.current.texts.values, ['hello']);
    await share.stop();

    await expectLater(
      engine.startBrowserShare(
        deviceName: 'Alice',
        destination: await tempFolder(),
        addresses: [],
        onOffer: (_) async => true,
        onTransfer: (_) {},
        onText: (_, _) {},
        onChange: (_) {},
      ),
      throwsA(isA<SocketException>()),
    );
  });
}

/// Small enough to be accepted, but it never arrives completely.
SendableFile _endless() => SendableFile(
  path: 'slow',
  size: 900000,
  open: (_) async* {
    for (var i = 0; i < 1000; i++) {
      yield List.filled(100, 0);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  },
);
