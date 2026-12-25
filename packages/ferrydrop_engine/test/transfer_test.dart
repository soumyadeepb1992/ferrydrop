import 'dart:async';
import 'dart:io';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:test/test.dart';

import 'support/devices.dart';

void main() {
  late TestReceiver bob;
  late TestSender alice;
  late PairedDevice device;

  Future<void> connect({
    Future<int?> Function()? freeSpace,
    Duration idleTimeout = const Duration(minutes: 10),
  }) async {
    bob = await TestReceiver.start(
      freeSpace: freeSpace,
      idleTimeout: idleTimeout,
    );
    alice = TestSender();
    device = await alice.pairWith(bob);
  }

  test('sends several files, a folder and an empty file', () async {
    await connect();
    late IncomingOffer offer;
    bob.onOffer = (o) async {
      offer = o;
      return true;
    };
    final photo = someBytes(300000);
    final transfer = alice.send(device, bob.receiver.port, [
      memoryFile('photo.jpg', photo),
      memoryFile('empty.txt', []),
      memoryFile('Trip/day 1/छुट्टी.txt', [1, 2, 3]),
    ]);
    await transfer.done;

    expect(offer.senderName, 'Alice');
    expect(offer.plan.files.map((f) => f.size), [300000, 0, 3]);
    expect(offer.plan.totalBytes, 300003);
    expect(transfer.sentBytes, transfer.totalBytes);

    final incoming = await bob.nextTransfer();
    expect(await incoming.done, hasLength(3));
    expect(incoming.receivedBytes, 300003);
    // Also proves that no temporary files are left.
    expect(bob.savedPaths, ['Trip/day 1/छुट्टी.txt', 'empty.txt', 'photo.jpg']);
    expect(bob.read('photo.jpg'), photo);
    expect(bob.read('Trip/day 1/छुट्टी.txt'), [1, 2, 3]);
  });

  test('sends a real folder from disk', () async {
    await connect();
    final folder = Directory('${(await tempFolder()).path}/Album');
    File('${folder.path}/a.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('one');
    File('${folder.path}/more/b.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('two');
    await alice
        .send(device, bob.receiver.port, await SendableFile.fromFolder(folder))
        .done;
    expect(bob.savedPaths, ['Album/a.txt', 'Album/more/b.txt']);
  });

  test('works in both directions after pairing once', () async {
    await connect();
    final aliceFolder = await tempFolder();
    final aliceReceiver = Receiver(
      identity: aliceIdentity,
      deviceName: 'Alice',
      pairedDevices: alice.paired,
      destination: aliceFolder,
      onPairing: (_) async => false,
      onOffer: (_) async => true,
      onTransfer: (_) {},
      onText: (_, _) {},
    );
    await aliceReceiver.start();
    addTearDown(aliceReceiver.stop);
    final back = Sender(
      identity: bobIdentity,
      deviceName: 'Bob',
      pairedDevices: bob.paired,
    );
    await back
        .send(
          host: '127.0.0.1',
          port: aliceReceiver.port,
          device: (await bob.paired.find(aliceIdentity.fingerprint))!,
          files: [
            memoryFile('hello.txt', [1]),
          ],
        )
        .done;
    expect(File('${aliceFolder.path}/hello.txt').existsSync(), isTrue);
  });

  test('sends a text or link', () async {
    await connect();
    Future<void> send(String text) => alice.sender.sendText(
      host: '127.0.0.1',
      port: bob.receiver.port,
      device: device,
      text: text,
    );
    await send('https://example.com/?q=छुट्टी\n🌴');
    expect(bob.texts, [('Alice', 'https://example.com/?q=छुट्टी\n🌴')]);
    await expectLater(send(' \n'), failsWith(TransferFailure.incompatible));
    expect(bob.texts, hasLength(1));
  });

  test('never uses a proxy', () async {
    await connect();
    await HttpOverrides.runWithHttpOverrides(
      () => alice.sender.identify(['127.0.0.1'], bob.receiver.port),
      _ProxyEverywhere(),
    );
  });

  test('finds out which device answers', () async {
    await connect();
    final peer = await alice.sender.identify([
      '127.0.0.9',
      '127.0.0.1',
    ], bob.receiver.port);
    expect(peer.fingerprint, bobIdentity.fingerprint);
    expect(peer.name, 'Bob');

    bob.receiver.deviceName = 'Robert';
    expect(
      (await alice.sender.identify(['127.0.0.1'], bob.receiver.port)).name,
      'Robert',
    );
    for (final hosts in [
      <String>[],
      ['127.0.0.1'],
    ]) {
      await expectLater(
        alice.sender.identify(hosts, 1),
        failsWith(TransferFailure.connectionLost),
      );
    }
  });

  test('a second receiver leaves unfinished files alone', () async {
    await connect();
    final transfer = alice.send(device, bob.receiver.port, [_endlessFile()]);
    final incoming = await bob.nextTransfer();
    await incoming.progress.firstWhere((bytes) => bytes > 200000);
    final second = Receiver(
      identity: aliceIdentity,
      deviceName: 'Browser',
      pairedDevices: InMemoryPairedDevices(),
      destination: bob.folder,
      onPairing: (_) async => false,
      onOffer: (_) async => false,
      onTransfer: (_) {},
      onText: (_, _) {},
    );
    await second.start();
    await second.stop();
    final received = incoming.receivedBytes;
    await incoming.progress.firstWhere((bytes) => bytes > received + 200000);
    expect(
      bob.savedPaths.where((path) => path.endsWith('/0.part')),
      hasLength(1),
    );
    await transfer.cancel();
  });

  test('never replaces an existing file', () async {
    await connect();
    File('${bob.folder.path}/a.txt').writeAsStringSync('keep me');
    await alice.send(device, bob.receiver.port, [
      memoryFile('a.txt', [1]),
      memoryFile('a.txt', [2]),
    ]).done;
    expect(bob.savedPaths, ['a (1).txt', 'a (2).txt', 'a.txt']);
    expect(File('${bob.folder.path}/a.txt').readAsStringSync(), 'keep me');
  });

  test('saves nothing when the receiver declines', () async {
    await connect();
    bob.onOffer = (_) async => false;
    final transfer = alice.send(device, bob.receiver.port, [
      memoryFile('a.txt', [1]),
    ]);
    await expectLater(transfer.done, failsWith(TransferFailure.declined));
    expect(bob.savedPaths, isEmpty);
  });

  test('refuses an offer that does not fit, without asking', () async {
    await connect(freeSpace: () async => 99);
    bob.onOffer = (_) async => fail('The user must not be asked');
    final transfer = alice.send(device, bob.receiver.port, [
      memoryFile('a.bin', someBytes(100)),
    ]);
    await expectLater(transfer.done, failsWith(TransferFailure.storageFull));
  });

  test('tells the sender when a file cannot be saved', () async {
    await connect();
    // A file where the transfer needs a folder.
    File('${bob.folder.path}/Trip').writeAsStringSync('in the way');
    final transfer = alice.send(device, bob.receiver.port, [
      memoryFile('Trip/a.txt', [1]),
    ]);
    await expectLater(transfer.done, failsWith(TransferFailure.storageFailed));
    expect(bob.savedPaths, ['Trip']);
  });

  test('refuses a device that is no longer paired', () async {
    await connect();
    final stranger = await TestReceiver.start();
    final transfer = alice.send(device, stranger.receiver.port, [
      memoryFile('a.txt', [1]),
    ]);
    await expectLater(transfer.done, failsWith(TransferFailure.notPaired));
  });

  group('cancelling', () {
    test('by the sender, before an answer, withdraws the question', () async {
      await connect();
      final asked = Completer<IncomingOffer>();
      bob.onOffer = (offer) {
        asked.complete(offer);
        return Completer<bool>().future;
      };
      final transfer = alice.send(device, bob.receiver.port, [
        memoryFile('a.txt', [1]),
      ]);
      final offer = await asked.future;
      await transfer.cancel();
      await offer.withdrawn;
      await expectLater(transfer.done, failsWith(TransferFailure.cancelled));
    });

    test('by the sender, part way, cleans up both devices', () async {
      await connect();
      final transfer = alice.send(device, bob.receiver.port, [_endlessFile()]);
      final incoming = await bob.nextTransfer();
      await incoming.progress.firstWhere((bytes) => bytes > 200000);
      await transfer.cancel();
      await expectLater(transfer.done, failsWith(TransferFailure.cancelled));
      await expectLater(incoming.done, failsWith(TransferFailure.cancelled));
      expect(bob.savedPaths, isEmpty);
    });

    test('by the receiver, part way, tells the sender', () async {
      await connect();
      final transfer = alice.send(device, bob.receiver.port, [_endlessFile()]);
      final incoming = await bob.nextTransfer();
      await incoming.progress.firstWhere((bytes) => bytes > 200000);
      await incoming.cancel();
      await expectLater(transfer.done, failsWith(TransferFailure.cancelled));
      expect(bob.savedPaths, isEmpty);
    });
  });

  group('on a bad connection', () {
    test('continues from the last received byte', () async {
      await connect();
      final network = await UnreliableNetwork.to(bob.receiver.port);
      final video = someBytes(8000000);
      var read = 0;
      final file = memoryFile('video.mp4', video);
      network.cutAfter = 5000000;
      final transfer = alice.send(device, network.port, [
        memoryFile('first.bin', someBytes(1000)),
        SendableFile(
          path: file.path,
          size: file.size,
          open: (start) {
            read++;
            return file.open(start);
          },
        ),
      ]);
      final incoming = await bob.nextTransfer();
      final counts = <int>[];
      incoming.progress.listen(counts.add);
      await transfer.done;

      expect(network.cuts, 1);
      expect(read, 2);
      expect(bob.read('video.mp4'), video);
      // Bytes sent twice would make the count go back.
      expect(counts, orderedEquals([...counts]..sort()));
      expect(counts.last, 8001000);
    });

    test('survives being cut again and again', () async {
      await connect();
      final network = await UnreliableNetwork.to(bob.receiver.port);
      final video = someBytes(12000000);
      final transfer = alice.send(device, network.port, [
        memoryFile('video.mp4', video),
      ]);
      final incoming = await bob.nextTransfer();
      var nextCut = 1000000;
      incoming.progress.listen((bytes) {
        if (bytes < nextCut) return;
        nextCut = bytes + 1000000;
        network.cuts++;
        network.dropConnections();
      });
      await transfer.done;
      expect(network.cuts, greaterThan(5));
      expect(bob.read('video.mp4'), video);
    });

    test('repeats an offer without asking twice', () async {
      await connect();
      final network = await UnreliableNetwork.to(bob.receiver.port);
      var questions = 0;
      bob.onOffer = (_) async {
        questions++;
        network.dropConnections();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return true;
      };
      await alice.send(device, network.port, [
        memoryFile('a.txt', [1]),
      ]).done;
      expect(questions, 1);
      expect(bob.savedPaths, ['a.txt']);
    });

    test('gives up when the other device is gone', () async {
      await connect();
      final network = await UnreliableNetwork.to(bob.receiver.port);
      final transfer = alice.send(device, network.port, [_endlessFile()]);
      final incoming = await bob.nextTransfer();
      await incoming.progress.firstWhere((bytes) => bytes > 200000);
      await network.close();
      await expectLater(
        transfer.done,
        failsWith(TransferFailure.connectionLost),
      );
    });

    test('the receiver stops waiting for a lost sender', () async {
      await connect(idleTimeout: const Duration(milliseconds: 400));
      final network = await UnreliableNetwork.to(bob.receiver.port);
      alice.send(device, network.port, [_endlessFile()]);
      final incoming = await bob.nextTransfer();
      await incoming.progress.firstWhere((bytes) => bytes > 200000);
      await network.close();
      await expectLater(
        incoming.done,
        failsWith(TransferFailure.connectionLost),
      );
      expect(bob.finishedPaths, isEmpty);
    });
  });

  group('when the original changes', () {
    test('during the transfer, saves nothing', () async {
      await connect();
      final transfer = alice.send(device, bob.receiver.port, [
        SendableFile(
          path: 'log.txt',
          size: 200000,
          open: (_) => Stream.value(someBytes(100000)),
        ),
      ]);
      await expectLater(
        transfer.done,
        failsWith(TransferFailure.sourceChanged),
      );
      expect(bob.savedPaths, isEmpty);
    });

    test('before the transfer, saves nothing', () async {
      await connect();
      final file = File('${(await tempFolder()).path}/notes.txt')
        ..writeAsStringSync('first');
      final sendable = await SendableFile.fromFile(file);
      file.writeAsStringSync('a longer second version');
      final transfer = alice.send(device, bob.receiver.port, [sendable]);
      await expectLater(
        transfer.done,
        failsWith(TransferFailure.sourceChanged),
      );
      expect(bob.savedPaths, isEmpty);
    });
  });

  test('clears files left behind by a crash', () async {
    await connect();
    await bob.receiver.stop();
    File('${bob.folder.path}/.ferrydrop-partial/old/0.part')
      ..createSync(recursive: true)
      ..writeAsStringSync('half a file');
    await bob.receiver.start();
    expect(bob.savedPaths, isEmpty);
  });
}

/// 100 GB of zeros, sent slowly enough to interrupt.
SendableFile _endlessFile() => SendableFile(
  path: 'endless.bin',
  size: 100 << 30,
  open: (_) async* {
    final chunk = List.filled(64 * 1024, 0);
    while (true) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      yield chunk;
    }
  },
);

/// Like a computer whose settings name a web proxy.
class _ProxyEverywhere extends HttpOverrides {
  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      'PROXY 127.0.0.1:1';
}
