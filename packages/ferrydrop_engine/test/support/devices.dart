import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Generating a key takes a moment, so the tests share these.
final aliceIdentity = DeviceIdentity.generate();
final bobIdentity = DeviceIdentity.generate();
final eveIdentity = DeviceIdentity.generate();

/// A folder that is deleted after the test.
Future<Directory> tempFolder() async {
  final folder = await Directory.systemTemp.createTemp('ferrydrop_test');
  addTearDown(() => folder.delete(recursive: true));
  return folder;
}

/// A receiving device that says yes to everything unless told otherwise.
class TestReceiver {
  TestReceiver._(this.folder);

  static Future<TestReceiver> start({
    Future<int?> Function()? freeSpace,
    Directory? phoneStorage,
    Duration answerTimeout = const Duration(minutes: 2),
    Duration idleTimeout = const Duration(minutes: 10),
  }) async {
    final test = TestReceiver._(await tempFolder());
    test.receiver = Receiver(
      identity: bobIdentity,
      deviceName: 'Bob',
      pairedDevices: test.paired,
      destination: test.folder,
      onPairing: (request) => test.onPairing(request),
      onOffer: (offer) => test.onOffer(offer),
      onTransfer: test._transfers.add,
      onText: (sender, text) => test.texts.add((sender, text)),
      freeSpace: freeSpace,
      phoneStorage: phoneStorage,
      answerTimeout: answerTimeout,
      idleTimeout: idleTimeout,
    );
    await test.receiver.start();
    addTearDown(test.receiver.stop);
    return test;
  }

  final Directory folder;
  final paired = InMemoryPairedDevices();
  final texts = <(String, String)>[];
  late final Receiver receiver;
  final _transfers = StreamController<IncomingTransfer>();
  late final transfers = StreamIterator(_transfers.stream);

  Future<bool> Function(PairingRequest) onPairing = (_) async => true;
  Future<bool> Function(IncomingOffer) onOffer = (_) async => true;

  Future<IncomingTransfer> nextTransfer() async {
    expect(await transfers.moveNext(), isTrue);
    return transfers.current;
  }

  /// Everything in the destination, including anything left over.
  List<String> get savedPaths => [
    for (final entry in folder.listSync(recursive: true))
      if (entry is File)
        p.split(p.relative(entry.path, from: folder.path)).join('/'),
  ]..sort();

  /// Without what is kept for continuing a transfer later.
  List<String> get finishedPaths => [
    for (final path in savedPaths)
      if (!path.startsWith('.ferrydrop-partial/')) path,
  ];

  Uint8List read(String path) =>
      File(p.join(folder.path, path)).readAsBytesSync();
}

/// A sending device.
class TestSender {
  TestSender({this.patience = const Duration(seconds: 2), this.locate});

  final Duration patience;
  final Future<PeerAddress?> Function(PairedDevice device)? locate;
  final paired = InMemoryPairedDevices();
  late final sender = Sender(
    identity: aliceIdentity,
    deviceName: 'Alice',
    pairedDevices: paired,
    retryDelay: const Duration(milliseconds: 10),
    patience: patience,
    locate: locate,
  );

  Future<PairedDevice> pairWith(TestReceiver other) async => sender
      .pairWithInvite(await other.receiver.createInvite(hosts: ['127.0.0.1']));

  OutgoingTransfer send(
    PairedDevice device,
    int port,
    List<SendableFile> files, {
    String? id,
    bool isMove = false,
  }) => sender.send(
    host: '127.0.0.1',
    port: port,
    device: device,
    files: files,
    id: id,
    isMove: isMove,
  );
}

Matcher failsWith(TransferFailure failure) => throwsA(
  isA<TransferException>().having((e) => e.failure, 'failure', failure),
);

Uint8List someBytes(int length, {int seed = 1}) {
  final random = Random(seed);
  return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
}

SendableFile memoryFile(String path, List<int> bytes) => SendableFile(
  path: path,
  size: bytes.length,
  open: (start) async* {
    for (var i = start; i < bytes.length; i += 64 * 1024) {
      yield bytes.sublist(i, min(i + 64 * 1024, bytes.length));
    }
  },
);

/// Stands between two devices, like a Wi-Fi network that can fail.
class UnreliableNetwork {
  UnreliableNetwork._(this._server);

  static Future<UnreliableNetwork> to(int port, {int ownPort = 0}) async {
    final server = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      ownPort,
    );
    final network = UnreliableNetwork._(server);
    server.listen((client) => network._connect(client, port));
    addTearDown(network.close);
    return network;
  }

  final ServerSocket _server;
  final _open = <Socket>{};

  int get port => _server.port;

  /// After this many more bytes from the sender, drops every connection.
  int? cutAfter;
  int cuts = 0;

  Future<void> _connect(Socket client, int port) async {
    final Socket server;
    try {
      server = await Socket.connect(InternetAddress.loopbackIPv4, port);
    } on SocketException {
      return client.destroy();
    }
    for (final socket in [client, server]) {
      _open.add(socket);
      socket.done.ignore();
    }
    client.listen(
      (data) {
        server.add(data);
        final left = cutAfter;
        if (left == null) return;
        cutAfter = left - data.length;
        if (cutAfter! <= 0) {
          cutAfter = null;
          cuts++;
          dropConnections();
        }
      },
      onDone: server.destroy,
      onError: (_) => server.destroy(),
    );
    server.listen(
      client.add,
      onDone: client.destroy,
      onError: (_) => client.destroy(),
    );
  }

  void dropConnections() {
    for (final socket in _open) {
      socket.destroy();
    }
    _open.clear();
  }

  Future<void> close() async {
    dropConnections();
    await _server.close();
  }
}
