import 'dart:async';
import 'dart:io';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/devices.dart';

/// Transfers that continue after an interruption that a few quick retries
/// cannot bridge.
void main() {
  late TestReceiver bob;
  late TestSender alice;
  late PairedDevice device;
  late List<IncomingOffer> offers;

  Future<void> connect({
    Future<int?> Function()? freeSpace,
    Duration idleTimeout = const Duration(minutes: 10),
  }) async {
    bob = await TestReceiver.start(
      freeSpace: freeSpace,
      idleTimeout: idleTimeout,
    );
    offers = [];
    bob.onOffer = (offer) async {
      offers.add(offer);
      return true;
    };
    alice = TestSender();
    device = await alice.pairWith(bob);
  }

  /// Sends [files] and closes the sending app after at least [bytes].
  Future<OutgoingTransfer> interrupt(
    List<SendableFile> files, {
    required int bytes,
  }) async {
    final network = await UnreliableNetwork.to(bob.receiver.port);
    final gone = TestSender(patience: Duration.zero);
    final transfer = gone.send(device, network.port, files);
    final incoming = await bob.nextTransfer();
    await incoming.progress.firstWhere((count) => count >= bytes);
    await network.close();
    await expectLater(transfer.done, failsWith(TransferFailure.connectionLost));
    return transfer;
  }

  /// The receiving app is closed and opened again.
  Future<void> restartReceiver() async {
    await bob.receiver.stop();
    await bob.receiver.start();
  }

  final video = someBytes(6000000);
  final song = someBytes(300000, seed: 2);
  List<SendableFile> files() => [
    memoryFile('song.mp3', song),
    memoryFile('video.mp4', video),
  ];

  test('waits for a device that is away for longer', () async {
    await connect();
    final network = await UnreliableNetwork.to(bob.receiver.port);
    alice = TestSender(patience: const Duration(seconds: 30));
    final transfer = alice.send(device, network.port, files());
    final incoming = await bob.nextTransfer();
    await incoming.progress.firstWhere((bytes) => bytes > 1000000);
    await network.close();
    // More than five attempts.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(transfer.isReconnecting, isTrue);
    await UnreliableNetwork.to(bob.receiver.port, ownPort: network.port);
    await transfer.done;
    expect(transfer.isReconnecting, isFalse);
    expect(bob.read('video.mp4'), video);
    expect(offers, hasLength(1));
  });

  test('finds a device that returns with another address', () async {
    await connect();
    final network = await UnreliableNetwork.to(bob.receiver.port);
    alice = TestSender(
      patience: const Duration(seconds: 30),
      locate: (wanted) async {
        expect(wanted, device);
        return (host: '127.0.0.1', port: bob.receiver.port);
      },
    );
    final transfer = alice.send(device, network.port, files());
    final incoming = await bob.nextTransfer();
    await incoming.progress.firstWhere((bytes) => bytes > 1000000);
    await network.close();
    await transfer.done;
    expect(bob.read('video.mp4'), video);
  });

  test('continues by itself after the receiving app restarts', () async {
    await connect();
    final network = await UnreliableNetwork.to(bob.receiver.port);
    alice = TestSender(
      patience: const Duration(seconds: 30),
      locate: (_) async => (host: '127.0.0.1', port: bob.receiver.port),
    );
    final transfer = alice.send(device, network.port, files());
    final first = await bob.nextTransfer();
    await first.progress.firstWhere((bytes) => bytes > 2000000);
    final stopped = expectLater(
      first.done,
      failsWith(TransferFailure.connectionLost),
    );
    await restartReceiver();
    await stopped;

    final second = await bob.nextTransfer();
    expect(second.id, first.id);
    expect(second.resumedBytes, greaterThan(2000000));
    expect(second.resumedBytes, first.receivedBytes);
    final saved = await second.done;
    await transfer.done;
    expect(offers, hasLength(1), reason: 'the user already said yes');
    expect(bob.savedPaths, ['song.mp3', 'video.mp4']);
    expect(bob.read('video.mp4'), video);
    expect(saved.map((f) => p.basename(f.path)), ['song.mp3', 'video.mp4']);
  });

  test('continues when the user tries again', () async {
    await connect();
    final failed = await interrupt(files(), bytes: 2000000);
    final again = alice.send(device, bob.receiver.port, files(), id: failed.id);
    await again.done;
    expect(offers, hasLength(1));
    expect(again.resumedBytes, greaterThanOrEqualTo(2000000));
    expect(bob.read('video.mp4'), video);
    expect(bob.savedPaths, ['song.mp3', 'video.mp4']);
  });

  test('continues when both apps were closed and the same files are picked '
      'again', () async {
    await connect();
    await interrupt(files(), bytes: 2000000);
    await restartReceiver();
    final again = alice.send(device, bob.receiver.port, files());
    await again.done;
    // A new transfer, so the user is asked, and told how much is already here.
    expect(offers, hasLength(2));
    expect(offers.last.receivedBytes, greaterThanOrEqualTo(2000000));
    expect(again.resumedBytes, offers.last.receivedBytes);
    expect(bob.savedPaths, ['song.mp3', 'video.mp4']);
    expect(bob.read('video.mp4'), video);
  });

  test('sends a file again if the original changed since', () async {
    await connect();
    await interrupt(files(), bytes: 2000000);
    await restartReceiver();
    final newSong = someBytes(song.length, seed: 3);
    final newVideo = someBytes(video.length, seed: 4);
    await alice.send(device, bob.receiver.port, [
      memoryFile('song.mp3', newSong),
      memoryFile('video.mp4', newVideo),
    ]).done;
    expect(bob.savedPaths, ['song (1).mp3', 'song.mp3', 'video.mp4']);
    expect(bob.read('song.mp3'), song);
    expect(bob.read('song (1).mp3'), newSong);
    expect(bob.read('video.mp4'), newVideo);
  });

  test('sends a saved file again if it was changed or deleted', () async {
    await connect();
    await interrupt(files(), bytes: 2000000);
    await restartReceiver();
    File(p.join(bob.folder.path, 'song.mp3')).deleteSync();
    await alice.send(device, bob.receiver.port, files()).done;
    expect(bob.savedPaths, ['song.mp3', 'video.mp4']);
    expect(bob.read('song.mp3'), song);
  });

  test('survives a damaged record', () async {
    await connect();
    await interrupt(files(), bytes: 2000000);
    await bob.receiver.stop();
    final record = bob.folder
        .listSync(recursive: true)
        .whereType<File>()
        .singleWhere((file) => file.path.endsWith('progress.jsonl'));
    record.writeAsStringSync(
      '\n{"file":0,"path":"/etc/hostname","sha256":"","modified":0}'
      '\n{"file":"x"}\n[]\n{"id":"ab',
      mode: FileMode.append,
    );
    await bob.receiver.start();
    await alice.send(device, bob.receiver.port, files()).done;
    expect(bob.read('song.mp3'), song);
    expect(bob.read('video.mp4'), video);
  });

  test('cancelling leaves nothing to continue', () async {
    await connect();
    final transfer = alice.send(device, bob.receiver.port, files());
    final incoming = await bob.nextTransfer();
    await incoming.progress.firstWhere((bytes) => bytes > 1000000);
    await incoming.cancel();
    await expectLater(transfer.done, failsWith(TransferFailure.cancelled));
    expect(bob.savedPaths, ['song.mp3']);
    // Not asked again either.
    await expectLater(
      alice.send(device, bob.receiver.port, files(), id: transfer.id).done,
      failsWith(TransferFailure.cancelled),
    );
    expect(offers, hasLength(1));
  });

  test('another device cannot continue the transfer', () async {
    await connect();
    final failed = await interrupt(files(), bytes: 2000000);
    await restartReceiver();
    final eve = _Eve();
    final evesDevice = await eve.pairWith(bob);
    final transfer = eve.send(evesDevice, bob.receiver.port, files(), failed);
    await transfer.done;
    expect(offers, hasLength(2));
    expect(offers.last.receivedBytes, 0);
    expect(transfer.resumedBytes, 0);
  });

  test('sends the same files twice at the same time', () async {
    await connect();
    final transfers = [
      for (var i = 0; i < 2; i++)
        TestSender().send(device, bob.receiver.port, files()),
    ];
    // One question at a time for each device, so one of them may be refused.
    final results = await Future.wait([
      for (final transfer in transfers)
        transfer.done.then(
          (_) => 'done',
          onError: (Object error) => (error as TransferException).failure.name,
        ),
    ]);
    expect(results, contains('done'));
    expect(results, everyElement(isIn(['done', 'busy'])));
    expect(bob.read('video.mp4'), video);
  });

  test('deletes unfinished transfers after a week', () async {
    await connect();
    await interrupt(files(), bytes: 2000000);
    await bob.receiver.stop();
    final old = DateTime.now().subtract(const Duration(days: 8));
    final leftovers =
        Directory(p.join(bob.folder.path, '.ferrydrop-partial'))
                .listSync()
                .single
            as Directory;
    for (final file in leftovers.listSync().cast<File>()) {
      file.setLastModifiedSync(old);
    }
    await Process.run('touch', ['-d', old.toIso8601String(), leftovers.path]);
    await bob.receiver.start();
    expect(leftovers.existsSync(), isFalse);
  }, testOn: 'linux || mac-os');

  test('deletes unfinished transfers when space runs out', () async {
    var free = 100000000;
    await connect(freeSpace: () async => free);
    await interrupt(files(), bytes: 2000000);
    // The folder that still held the unfinished video is gone afterwards.
    Directory partials() =>
        Directory(p.join(bob.folder.path, '.ferrydrop-partial'));
    expect(partials().listSync(), hasLength(1));
    await restartReceiver();
    free = 5000;
    await expectLater(
      alice.send(device, bob.receiver.port, [
        memoryFile('big.bin', someBytes(9000)),
      ]).done,
      failsWith(TransferFailure.storageFull),
    );
    expect(partials().listSync(), isEmpty);
  });
}

/// A device other than Alice.
class _Eve {
  final _sender = Sender(
    identity: eveIdentity,
    deviceName: 'Eve',
    pairedDevices: InMemoryPairedDevices(),
  );

  Future<PairedDevice> pairWith(TestReceiver other) async => _sender
      .pairWithInvite(await other.receiver.createInvite(hosts: ['127.0.0.1']));

  OutgoingTransfer send(
    PairedDevice device,
    int port,
    List<SendableFile> files,
    OutgoingTransfer stolen,
  ) => _sender.send(
    host: '127.0.0.1',
    port: port,
    device: device,
    files: files,
    id: stolen.id,
  );
}
