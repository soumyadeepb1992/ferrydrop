import 'dart:io';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/devices.dart';

void main() {
  late Directory phone;
  late TestReceiver bob;
  late TestSender alice;
  late PairedDevice device;
  final taken = DateTime(2024, 5, 17, 9, 30);

  setUp(() async {
    phone = await tempFolder();
    bob = await TestReceiver.start(phoneStorage: phone);
    alice = TestSender();
    device = await alice.pairWith(bob);
  });

  SendableFile file(String path, List<int> bytes, {DateTime? modified}) =>
      SendableFile(
        path: path,
        size: bytes.length,
        modified: modified ?? taken,
        open: memoryFile(path, bytes).open,
      );

  /// Everything on the new phone, outside the FerryDrop folder.
  List<String> onPhone() => [
    for (final entry in phone.listSync(recursive: true))
      if (entry is File)
        p.split(p.relative(entry.path, from: phone.path)).join('/'),
  ]..sort();

  OutgoingTransfer move(List<SendableFile> files) =>
      alice.send(device, bob.receiver.port, files, isMove: true);

  final photo = someBytes(5000);
  final film = someBytes(300000, seed: 2);

  test('puts files back in their folders, with their dates', () async {
    final transfer = move([
      file('DCIM/Camera/IMG_1.jpg', photo),
      file('Movies/Trip/film.mp4', film),
      file('Contacts.vcf', [1, 2]),
    ]);
    final incoming = await bob.nextTransfer();
    expect(incoming.plan.isMove, isTrue);
    await transfer.done;
    expect(onPhone(), ['DCIM/Camera/IMG_1.jpg', 'Movies/Trip/film.mp4']);
    final moved = File(p.join(phone.path, 'DCIM/Camera/IMG_1.jpg'));
    expect(moved.readAsBytesSync(), photo);
    expect(moved.lastModifiedSync(), taken);
    expect(bob.savedPaths, ['Contacts.vcf']);
    expect((await incoming.done), hasLength(3));
  });

  test('moves only what is new the second time', () async {
    await move([file('DCIM/Camera/1.jpg', photo)]).done;
    await bob.nextTransfer();
    late IncomingOffer offer;
    bob.onOffer = (o) async {
      offer = o;
      return true;
    };
    final again = move([
      SendableFile(
        path: 'DCIM/Camera/1.jpg',
        size: photo.length,
        modified: taken,
        open: (_) => throw StateError('Read again'),
      ),
      file('DCIM/Camera/2.jpg', film),
    ]);
    await again.done;
    expect(offer.receivedBytes, photo.length);
    expect(again.resumedBytes, photo.length);
    expect(onPhone(), ['DCIM/Camera/1.jpg', 'DCIM/Camera/2.jpg']);

    // Nothing at all is new.
    await bob.nextTransfer();
    await move([file('DCIM/Camera/1.jpg', photo)]).done;
    expect(await (await bob.nextTransfer()).done, hasLength(1));
  });

  test('keeps both files if another one has the same name', () async {
    File(p.join(phone.path, 'DCIM/Camera/1.jpg'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1]);
    await move([file('DCIM/Camera/1.jpg', photo)]).done;
    expect(onPhone(), ['DCIM/Camera/1 (1).jpg', 'DCIM/Camera/1.jpg']);
    expect(File(p.join(phone.path, 'DCIM/Camera/1.jpg')).lengthSync(), 1);
  });

  test('finds files again that could not go where they belong', () async {
    // The name is taken in one folder, and the other cannot be created.
    File(p.join(phone.path, 'DCIM/1.jpg'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1]);
    File(p.join(phone.path, 'Movies')).writeAsBytesSync([1]);
    final files = [
      file('DCIM/1.jpg', photo),
      file('Movies/film.mp4', film),
      file('Other/x.jpg', photo),
    ];
    for (final resumed in [0, 2 * photo.length + film.length]) {
      final transfer = move(files);
      await transfer.done;
      expect(transfer.resumedBytes, resumed);
      expect(onPhone(), ['DCIM/1 (1).jpg', 'DCIM/1.jpg', 'Movies']);
      expect(
        bob.savedPaths,
        unorderedEquals(['Movies/film.mp4', 'Other/x.jpg']),
      );
    }
  });

  test('goes on without files that cannot be read', () async {
    final transfer = move([
      file('DCIM/1.jpg', photo),
      SendableFile(
        path: 'DCIM/gone.jpg',
        size: 200000,
        open: (_) async* {
          yield film.sublist(0, 100000);
          throw const FileSystemException('Deleted');
        },
      ),
      SendableFile(
        path: 'DCIM/shorter.jpg',
        size: 9000,
        open: (_) => Stream.value(photo),
      ),
      file('DCIM/2.jpg', film),
    ]);
    final incoming = await bob.nextTransfer();
    await transfer.done;
    expect(transfer.skippedFiles, 2);
    expect(await incoming.done, hasLength(2));
    expect(incoming.skippedFiles, 2);
    expect(onPhone(), ['DCIM/1.jpg', 'DCIM/2.jpg']);
    expect(transfer.sentBytes, photo.length + film.length);
    expect(incoming.receivedBytes, photo.length + film.length);
    expect(bob.savedPaths, isEmpty);
  });

  test('a hostile sender cannot choose any other folder', () async {
    await move([
      file('Android/data/app/x.jpg', photo),
      file('DCIM/.nomedia', [1]),
      file('DCIM/.hidden/x.jpg', photo),
      file('x.jpg', photo),
    ]).done;
    expect(onPhone(), isEmpty);
    expect(bob.savedPaths, hasLength(4));
    for (final path in ['DCIM/../../x.jpg', '/etc/x.jpg']) {
      await expectLater(
        move([file(path, photo)]).done,
        failsWith(TransferFailure.incompatible),
        reason: path,
      );
    }
  });

  test('an ordinary transfer never leaves the FerryDrop folder', () async {
    await alice.send(device, bob.receiver.port, [
      file('DCIM/1.jpg', photo),
    ]).done;
    expect(onPhone(), isEmpty);
    expect(bob.savedPaths, ['DCIM/1.jpg']);
  });

  test('continues after the new phone restarts', () async {
    final network = await UnreliableNetwork.to(bob.receiver.port);
    alice = TestSender(
      patience: const Duration(seconds: 30),
      locate: (_) async => (host: '127.0.0.1', port: bob.receiver.port),
    );
    final big = someBytes(6000000, seed: 3);
    final transfer = alice.send(device, network.port, [
      file('DCIM/1.jpg', photo),
      file('DCIM/big.mp4', big),
    ], isMove: true);
    final first = await bob.nextTransfer();
    await first.progress.firstWhere((bytes) => bytes > 2000000);
    await bob.receiver.stop();
    await bob.receiver.start();
    await transfer.done;
    expect(onPhone(), ['DCIM/1.jpg', 'DCIM/big.mp4']);
    expect(File(p.join(phone.path, 'DCIM/big.mp4')).readAsBytesSync(), big);
  });

  test('handles a phone with many files', () async {
    final transfer = move([
      for (var i = 0; i < 3000; i++) file('DCIM/${i % 9}/$i.jpg', [i % 256]),
    ]);
    await transfer.done;
    expect(onPhone(), hasLength(3000));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('finds the right folder on the new phone', () {
    const whatsApp = 'Android/media/com.whatsapp/WhatsApp/Media';
    for (final (old, expected) in [
      ('DCIM/Camera/1.jpg', 'DCIM/Camera/1.jpg'),
      ('Download/Bills/a.pdf', 'Download/Bills/a.pdf'),
      ('$whatsApp/WhatsApp Images/1.jpg', 'Pictures/WhatsApp Images/1.jpg'),
      ('$whatsApp/WhatsApp Audio/a.opus', 'Music/WhatsApp Audio/a.opus'),
      (
        '$whatsApp/WhatsApp Documents/a.pdf',
        'Documents/WhatsApp Documents/a.pdf',
      ),
      ('Android/media/com.app/a.png', 'Pictures/a.png'),
      ('Notes/a.txt', 'Documents/Notes/a.txt'),
      ('DCIM', 'Documents/DCIM'),
    ]) {
      expect(pathOnNewPhone(old), expected);
    }
  });
}
