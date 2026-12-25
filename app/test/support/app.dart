import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ferrydrop/src/app.dart';
import 'package:ferrydrop/src/history/history.dart';
import 'package:ferrydrop/src/move/move_items.dart';
import 'package:ferrydrop/src/nearby/app_receiver.dart';
import 'package:ferrydrop/src/nearby/connect_dialog.dart';
import 'package:ferrydrop/src/nearby/discovery.dart';
import 'package:ferrydrop/src/platform/device_platform.dart';
import 'package:ferrydrop/src/platform/file_opener.dart';
import 'package:ferrydrop/src/platform/secret_store.dart';
import 'package:ferrydrop/src/settings/theme_mode_provider.dart';
import 'package:ferrydrop/src/sharing/browser_session.dart';
import 'package:ferrydrop/src/transfers/transfers.dart';
import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const phone = Size(360, 740);
const laptop = Size(1280, 800);

/// Creating keys needs another thread, which widget tests cannot wait for.
final _testIdentity = DeviceIdentity.generate();

InMemorySecretStore testSecrets() => InMemorySecretStore()
  ..values['identity'] = jsonEncode({
    'certificate': _testIdentity.certificatePem,
    'privateKey': _testIdentity.privateKeyPem,
  });

class FakePlatform extends DevicePlatform {
  FakePlatform([this.folder]);

  final Directory? folder;
  List<SendableFile> picked = [];
  bool isAwake = false;

  /// What the camera sees, or the exception that scanning throws.
  Object? scanned;
  final inGallery = <String>[];
  final opened = <String>[];
  final shown = <String>[];

  @override
  bool canMove = false;

  @override
  Directory? phoneStorageOf(Directory receivedFiles) =>
      canMove ? Directory('${receivedFiles.path}/phone') : null;

  /// What the user picks, by the folder that is suggested.
  final folders = <String, ItemReady?>{};

  @override
  Future<ItemReady?> pickFolder(String folder) async => folders[folder];

  /// The contacts, or the exception that reading them throws.
  Object contacts = ItemReady(const [], contacts: 0);

  @override
  Future<ItemReady> exportContacts() async => switch (contacts) {
    final Exception problem => throw problem,
    final found => found as ItemReady,
  };

  /// How opening a file goes.
  OpenResult openResult = OpenResult.opened;

  @override
  Future<OpenResult> openFile(File file) async {
    opened.add(file.path);
    return openResult;
  }

  @override
  Future<OpenResult> showInFolder(File file) async {
    shown.add(file.path);
    return OpenResult.opened;
  }

  @override
  Future<String> defaultDeviceName() async => 'Pixel 9';

  @override
  Future<List<SendableFile>> pickFiles() async => picked;

  @override
  bool get canScan => true;

  @override
  Future<String?> scanQrCode() async => switch (scanned) {
    final Exception problem => throw problem,
    final text => text as String?,
  };

  @override
  Future<Directory> receivedFilesFolder() async =>
      folder ?? (throw const FileSystemException('No permission'));

  @override
  Future<void> startKeepingAwake() async => isAwake = true;

  @override
  Future<void> stopKeepingAwake() async => isAwake = false;

  @override
  Future<void> showInGallery(List<File> files) async =>
      inGallery.addAll(files.map((file) => file.uri.pathSegments.last));
}

/// Devices in the same test find each other here.
class FakeDiscovery implements Discovery {
  FakeDiscovery([Iterable<NearbyDevice> devices = const []]) {
    for (final device in devices) {
      _devices[device.id] = device;
    }
  }

  final _devices = <String, NearbyDevice>{};
  final _changes = StreamController<void>.broadcast();

  List<NearbyDevice> get announced => _devices.values.toList();

  @override
  Stream<List<NearbyDevice>> find() async* {
    yield announced;
    yield* _changes.stream.map((_) => announced);
  }

  @override
  Future<Future<void> Function()> announce(NearbyDevice device) async {
    _devices[device.id] = device;
    _changes.add(null);
    return () async {
      if (_devices[device.id] == device) _devices.remove(device.id);
      _changes.add(null);
    };
  }
}

final exampleInvite =
    'ferrydrop://pair?h=192.168.1.20&p=47653&f=${'ab' * 32}&s=${'cd' * 32}';

class FakeReceiver extends AppReceiverNotifier {
  FakeReceiver(this.initial);

  final ReceiverStatus initial;

  @override
  ReceiverStatus build() => initial;

  @override
  Future<void> setVisible(bool isVisible) async => state = isVisible
      ? const ReceiverOn(addresses: ['192.168.1.20'], port: 47653)
      : const ReceiverOff();

  @override
  Future<String?> createInvite() async => exampleInvite;
}

class FakeTransfers extends TransfersNotifier {
  FakeTransfers(this.initial);

  final List<Transfer> initial;
  final sentAgain = <int>[];

  @override
  Future<void> sendAgain(int id) async => sentAgain.add(id);

  @override
  List<Transfer> build() => initial;
}

/// Shows a fixed session, and records what the screens ask for.
class FakeSession extends BrowserSessionNotifier {
  FakeSession(this.initial);

  final BrowserSession initial;
  final calls = <String>[];

  @override
  BrowserSession build() => initial;

  void show(BrowserSession session) => state = session;

  @override
  Future<void> shareFiles() async => calls.add('shareFiles');

  @override
  Future<void> start() async => calls.add('start');

  @override
  Future<void> stop() async => calls.add('stop');
}

Future<void> pumpApp(
  WidgetTester tester, {
  Size size = phone,
  BrowserSession session = const SessionOff(),
  FakeSession? notifier,
  FakePlatform? platform,
  BackgroundSender? sender,
  List<Transfer> transfers = const [],
  FakeTransfers? transfersNotifier,
  InMemoryHistoryStore? history,
  List<NearbyDevice> devices = const [],
  ReceiverStatus receiver = const ReceiverOn(
    addresses: ['192.168.1.20'],
    port: 47653,
  ),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final preferences = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        preferencesProvider.overrideWithValue(preferences),
        devicePlatformProvider.overrideWithValue(platform ?? FakePlatform()),
        secretStoreProvider.overrideWithValue(testSecrets()),
        if (sender != null) senderProvider.overrideWith((ref) => sender),
        discoveryProvider.overrideWithValue(FakeDiscovery(devices)),
        appReceiverProvider.overrideWith(() => FakeReceiver(receiver)),
        historyStoreProvider.overrideWithValue(
          history ?? InMemoryHistoryStore(),
        ),
        transfersProvider.overrideWith(
          () => transfersNotifier ?? FakeTransfers(transfers),
        ),
        browserSessionProvider.overrideWith(
          () => notifier ?? FakeSession(session),
        ),
      ],
      child: const FerryDropApp(),
    ),
  );
  await tester.pump();
  await tester.pump();
}

final exampleSession = SessionOn(
  fingerprint: 'ab12' * 16,
  invite: (
    urls: ['https://192.168.1.20:8443', 'https://192.168.43.1:8443'],
    code: '402913',
    link: 'https://192.168.1.20:8443/#${'5f' * 32}',
  ),
  files: const [
    SharedFile(id: 'a', name: 'Holiday.jpg', size: 3400000),
    SharedFile(id: 'b', name: 'Film.mp4', size: 4800000000),
  ],
);

final connectedSession = SessionOn(
  fingerprint: 'ab12' * 16,
  browserName: 'Safari on iPhone',
  files: const [
    SharedFile(id: 'a', name: 'Holiday.jpg', size: 3400000, sentBytes: 3400000),
    SharedFile(
      id: 'b',
      name: 'Film.mp4',
      size: 4800000000,
      sentBytes: 1200000000,
    ),
  ],
  texts: const {'c': 'https://example.com'},
);

const exampleTransfers = [
  Transfer(
    id: 2,
    isIncoming: false,
    deviceName: 'Priya',
    title: 'Song.mp3',
    totalBytes: 5000000,
    state: TransferState.waiting,
  ),
  Transfer(
    id: 1,
    isIncoming: true,
    deviceName: 'Safari on iPhone',
    title: '12 files',
    totalBytes: 90000000,
    movedBytes: 30000000,
    elapsed: Duration(seconds: 3),
  ),
  Transfer(
    id: 0,
    isIncoming: true,
    deviceName: 'Safari on iPhone',
    title: 'Notes.pdf',
    totalBytes: 120000,
    movedBytes: 120000,
    state: TransferState.done,
  ),
];

const exampleDevices = [
  NearbyDevice(
    id: '00112233445566ff',
    name: "Priya's laptop",
    addresses: ['192.168.1.21'],
    port: 47653,
  ),
];
