import 'dart:io';

import 'package:ferrydrop/src/app.dart';
import 'package:ferrydrop/src/platform/device_platform.dart';
import 'package:ferrydrop/src/settings/theme_mode_provider.dart';
import 'package:ferrydrop/src/sharing/browser_session.dart';
import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const phone = Size(360, 740);
const laptop = Size(1280, 800);

class FakePlatform extends DevicePlatform {
  FakePlatform([this.folder]);

  final Directory? folder;
  List<SendableFile> picked = [];
  bool isAwake = false;
  final inGallery = <String>[];

  @override
  Future<String> defaultDeviceName() async => 'Pixel 9';

  @override
  Future<List<SendableFile>> pickFiles() async => picked;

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

  @override
  void answerOffer({required bool accept}) {
    calls.add('answerOffer $accept');
    show(const SessionOn(fingerprint: 'ab'));
  }
}

Future<void> pumpApp(
  WidgetTester tester, {
  Size size = phone,
  BrowserSession session = const SessionOff(),
  FakeSession? notifier,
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
        devicePlatformProvider.overrideWithValue(FakePlatform()),
        browserSessionProvider.overrideWith(
          () => notifier ?? FakeSession(session),
        ),
      ],
      child: const FerryDropApp(),
    ),
  );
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
  incoming: const [
    ReceivedTransfer(
      id: 1,
      title: '12 files',
      totalBytes: 90000000,
      receivedBytes: 30000000,
      elapsed: Duration(seconds: 3),
    ),
    ReceivedTransfer(
      id: 0,
      title: 'Notes.pdf',
      totalBytes: 120000,
      receivedBytes: 120000,
      state: ReceivedState.saved,
    ),
  ],
);
