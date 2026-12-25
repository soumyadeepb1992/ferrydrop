/// Plays the other phone while the Android check moves files to and from an
/// emulated one. See .github/scripts/check-android-app.sh.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';

Future<void> main(List<String> arguments) async {
  switch (arguments) {
    case ['old', final port, final picture]:
      await _beOldPhone(int.parse(port), File(picture));
    case ['new', final port, final picture]:
      await _beNewPhone(int.parse(port), File(picture));
    default:
      throw ArgumentError('Expected old or new, a port and a picture');
  }
  exit(0);
}

void _check(bool isRight, String what) {
  stdout.writeln('${isRight ? 'Right' : 'WRONG'}: $what');
  if (!isRight) exit(1);
}

/// Moves files to the emulated phone, then tries to move them again. Those moves
/// end as soon as they start, which once made the app close itself.
Future<void> _beOldPhone(int port, File picture) async {
  final sender = Sender(
    identity: DeviceIdentity.generate(),
    deviceName: 'Old phone',
    pairedDevices: InMemoryPairedDevices(),
    patience: const Duration(seconds: 30),
  );
  final attempt = await sender.pair('127.0.0.1', port);
  stdout.writeln('Pairing with ${attempt.deviceName}');
  final device = await attempt.confirm();
  final bytes = picture.readAsBytesSync();
  SendableFile file(String path, List<int> content) => SendableFile(
    path: path,
    size: content.length,
    modified: DateTime.utc(2024, 5, 17, 9, 30),
    open: (start) => Stream.value(Uint8List.fromList(content).sublist(start)),
  );
  final files = [
    file('DCIM/Camera/moved.png', bytes),
    file('Pictures/Trip/2024/moved.png', bytes),
    file('Documents/Bills/moved.pdf', utf8.encode('%PDF-')),
    // Android refuses this kind of file there.
    file('DCIM/Camera/moved.txt', utf8.encode('Notes')),
  ];
  for (var round = 1; round <= 6; round++) {
    final transfer = sender.send(
      host: '127.0.0.1',
      port: port,
      device: device,
      files: files,
      isMove: true,
    );
    await transfer.done;
    stdout.writeln('Move $round is done');
    _check(transfer.skippedFiles == 0, 'nothing was left out');
    if (round > 1) {
      _check(
        transfer.resumedBytes == transfer.totalBytes,
        'nothing is copied twice '
        '(${transfer.resumedBytes} of ${transfer.totalBytes} bytes kept)',
      );
    }
  }
}

/// Accepts whatever the emulated phone moves, and checks it.
Future<void> _beNewPhone(int port, File picture) async {
  final folder = await Directory.systemTemp.createTemp('new_phone');
  final storage = Directory('${folder.path}/storage')..createSync();
  final downloads = Directory('${folder.path}/ferrydrop')..createSync();
  late final IncomingTransfer transfer;
  var hasTransfer = false;
  final receiver = Receiver(
    identity: DeviceIdentity.generate(),
    deviceName: 'New phone',
    pairedDevices: InMemoryPairedDevices(),
    destination: downloads,
    phoneStorage: storage,
    onPairing: (_) async => true,
    onOffer: (_) async => true,
    onTransfer: (started) {
      transfer = started;
      hasTransfer = true;
    },
    onText: (_, _) {},
  );
  await receiver.start(port: port);
  stdout.writeln('Waiting for the old phone');
  while (!hasTransfer) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  final files = await transfer.done;
  for (final file in files) {
    stdout.writeln(
      '${file.path.substring(folder.path.length)} '
      '${file.lengthSync()} ${file.lastModifiedSync()}',
    );
  }
  _check(transfer.skippedFiles == 0, 'nothing was left out');
  final photo = File('${storage.path}/DCIM/Camera/from old phone.png');
  _check(photo.existsSync(), 'the photo is in its folder');
  _check(
    base64Encode(photo.readAsBytesSync()) ==
        base64Encode(picture.readAsBytesSync()),
    'the photo is unchanged',
  );
  _check(photo.lastModifiedSync().year == 2023, 'the photo kept its date');
  final contacts = File('${downloads.path}/Contacts.vcf').readAsStringSync();
  _check(contacts.contains('Test Person'), 'the contact arrived');
}
