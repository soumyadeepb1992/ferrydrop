/// Slow, so run it on its own: `dart test -P large`.
@Tags(['large'])
library;

import 'dart:io';
import 'dart:math';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:test/test.dart';

import 'support/devices.dart';

void main() {
  test('sends a file over 4 GB without filling the memory', () async {
    const size = (4 << 30) + 12345;
    final bob = await TestReceiver.start();
    final alice = TestSender();
    final device = await alice.pairWith(bob);
    // Changing content near the end would reveal a position that wrapped
    // around at 4 GB.
    final source = File('${(await tempFolder()).path}/film.mkv');
    final writer = await source.open(mode: FileMode.write);
    await writer.truncate(size);
    await writer.setPosition(size - 5);
    await writer.writeFrom([1, 2, 3, 4, 5]);
    await writer.close();

    final before = ProcessInfo.currentRss;
    var highest = before;
    var nextSample = 0;
    final stopwatch = Stopwatch()..start();
    final transfer = alice.send(device, bob.receiver.port, [
      await SendableFile.fromFile(source),
    ]);
    transfer.progress.listen((bytes) {
      if (bytes < nextSample) return;
      nextSample = bytes + (16 << 20);
      highest = max(highest, ProcessInfo.currentRss);
    });
    await transfer.done;

    final seconds = stopwatch.elapsedMilliseconds / 1000;
    final growth = (highest - before) >> 20;
    print('${(size / 1e6 / seconds).round()} MB/s, memory grew by $growth MB');
    final saved = File('${bob.folder.path}/film.mkv');
    expect(saved.lengthSync(), size);
    final reader = await saved.open();
    await reader.setPosition(size - 5);
    expect(await reader.read(5), [1, 2, 3, 4, 5]);
    await reader.close();
    expect(growth, lessThan(400));
  }, timeout: const Timeout(Duration(minutes: 15)));
}
