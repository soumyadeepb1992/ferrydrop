import 'package:ferrydrop/src/move/move_items.dart';
import 'package:ferrydrop/src/transfers/transfers.dart';
import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/app.dart';

/// A new phone that is found at every address and already paired.
class _FakeSender implements BackgroundSender {
  final sent = <SendableFile>[];

  @override
  Future<FoundPeer> identify(List<String> hosts, int port) async =>
      (host: hosts.first, port: port, fingerprint: 'ab' * 32, name: 'Galaxy');

  @override
  Future<PairedDevice> pairWithInvite(PairingInvite invite) async =>
      PairedDevice(
        fingerprint: 'ab' * 32,
        name: 'Galaxy',
        sharedKey: Uint8List(32),
      );

  @override
  Future<OutgoingTransfer> send({
    required String host,
    required int port,
    required PairedDevice device,
    required List<SendableFile> files,
    String? id,
    bool isMove = false,
  }) async {
    expect(isMove, isTrue);
    sent.addAll(files);
    throw const TransferException(TransferFailure.connectionLost);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SendableFile _file(String path, int size) =>
    SendableFile(path: path, size: size, open: (_) => const Stream.empty());

void main() {
  late FakePlatform platform;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    platform = FakePlatform()..canMove = true;
  });

  Future<void> open(
    WidgetTester tester,
    String role, {
    BackgroundSender? sender,
    List<Transfer> transfers = const [],
    Size size = const Size(360, 1400),
  }) async {
    await pumpApp(
      tester,
      platform: platform,
      sender: sender,
      transfers: transfers,
      size: size,
    );
    await tester.scrollUntilVisible(find.text('Start'), 200);
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(role));
    await tester.pumpAndSettle();
  }

  testWidgets('is only offered on a phone', (tester) async {
    platform.canMove = false;
    await pumpApp(tester, platform: platform);
    expect(find.text('Move to a new phone'), findsNothing);
  });

  testWidgets('lets the old phone choose what to move', (tester) async {
    final sender = _FakeSender();
    platform
      ..scanned = exampleInvite
      ..folders['DCIM'] = ItemReady([
        _file('DCIM/Camera/1.jpg', 2000000),
        _file('DCIM/Camera/2.jpg', 3000000),
      ], folder: 'DCIM')
      ..folders['Music'] = ItemReady(const [], folder: 'Music')
      ..contacts = PlatformException(code: 'denied');
    await open(tester, 'My old phone', sender: sender);
    await tester.tap(find.text('Scan the code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('To Galaxy'), findsOneWidget);

    await tester.tap(find.text('Camera photos and videos'));
    await tester.tap(find.text('Music'));
    await tester.tap(find.text('Movies'));
    await tester.tap(find.text('Contacts'));
    await tester.pumpAndSettle();
    expect(find.text('2 files, 5.0 MB, DCIM'), findsOneWidget);
    expect(find.text('There are no files in this folder'), findsOneWidget);
    expect(find.textContaining('Allow FerryDrop'), findsOneWidget);

    platform.contacts = ItemReady([_file('Contacts.vcf', 1000)], contacts: 57);
    await tester.tap(find.text('Contacts'));
    await tester.pumpAndSettle();
    expect(find.text('57 contacts'), findsOneWidget);
    expect(find.text('Move 3 files, 5.0 MB'), findsOneWidget);
    await tester.tap(find.byTooltip('Do not move Contacts'));
    await tester.pumpAndSettle();
    expect(find.text('Move 2 files, 5.0 MB'), findsOneWidget);
  });

  testWidgets('guides the new phone, up to its contacts', (tester) async {
    await open(
      tester,
      'My new phone',
      transfers: const [
        Transfer(
          id: 1,
          isIncoming: true,
          isMove: true,
          skippedFiles: 1,
          deviceName: 'OnePlus',
          title: '900 files',
          fileCount: 900,
          totalBytes: 9000000,
          movedBytes: 9000000,
          state: TransferState.done,
          paths: ['/files/DCIM/1.jpg', '/files/FerryDrop/Contacts (1).vcf'],
        ),
        Transfer(
          id: 0,
          isIncoming: true,
          deviceName: 'OnePlus',
          title: 'Not part of the move.pdf',
          totalBytes: 1,
          state: TransferState.done,
        ),
      ],
    );
    expect(find.textContaining('same folders as on OnePlus'), findsOneWidget);
    expect(find.textContaining('1 file changed'), findsOneWidget);
    expect(find.text('Not part of the move.pdf'), findsNothing);
    await tester.tap(find.text('Add contacts'));
    expect(platform.opened, ['/files/FerryDrop/Contacts (1).vcf']);
    await tester.tap(find.text('Show the code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('choose My old phone'), findsOneWidget);
  });

  testWidgets('fits large text and meets accessibility guidelines', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    platform.scanned = exampleInvite;
    await open(tester, 'My old phone', sender: _FakeSender());
    await tester.tap(find.text('Scan the code'));
    await tester.pumpAndSettle();
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    semantics.dispose();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
