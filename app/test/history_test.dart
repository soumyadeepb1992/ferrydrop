import 'dart:convert';
import 'dart:io';

import 'package:ferrydrop/src/history/history.dart';
import 'package:ferrydrop/src/platform/file_opener.dart';
import 'package:ferrydrop/src/transfers/transfers.dart';
import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/app.dart';

HistoryEntry _entry(
  String id, {
  bool isIncoming = true,
  HistoryState state = HistoryState.done,
  TransferFailure? failure,
  List<String> paths = const [],
}) => HistoryEntry(
  id: id,
  isIncoming: isIncoming,
  deviceName: 'Tablet',
  title: '$id.jpg',
  fileCount: paths.isEmpty ? 1 : paths.length,
  totalBytes: 3400000,
  time: DateTime(2026, 12, 24, 18, 30),
  state: state,
  failure: failure,
  paths: paths,
);

InMemoryHistoryStore _stored(List<HistoryEntry> entries) =>
    InMemoryHistoryStore()..text = jsonEncode(entries);

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  Future<FakePlatform> openHistory(
    WidgetTester tester,
    InMemoryHistoryStore store, {
    Size size = phone,
  }) async {
    final platform = FakePlatform();
    await pumpApp(tester, platform: platform, history: store, size: size);
    await tester.tap(find.byIcon(Icons.history_outlined));
    await tester.pumpAndSettle();
    return platform;
  }

  testWidgets('lists transfers and opens received files', (tester) async {
    final platform = await openHistory(
      tester,
      _stored([
        _entry('Beach', paths: ['/files/Beach.jpg']),
        _entry('Dinner', isIncoming: false),
        _entry(
          'Film',
          state: HistoryState.stopped,
          failure: TransferFailure.storageFull,
        ),
      ]),
    );
    expect(find.textContaining('From Tablet, 3.4 MB'), findsNWidgets(2));
    expect(find.textContaining('To Tablet, 3.4 MB'), findsOneWidget);
    expect(find.textContaining('This device is full'), findsOneWidget);

    await tester.tap(find.text('Dinner.jpg'));
    expect(platform.opened, isEmpty);
    await tester.tap(find.text('Beach.jpg'));
    await tester.pumpAndSettle();
    expect(platform.opened, ['/files/Beach.jpg']);
    expect(find.byType(SnackBar), findsNothing);

    platform.openResult = OpenResult.missing;
    await tester.tap(find.text('Beach.jpg'));
    await tester.pumpAndSettle();
    expect(find.text('Beach.jpg was moved or deleted'), findsOneWidget);
  });

  testWidgets('lets the user choose one of several files', (tester) async {
    final platform = await openHistory(
      tester,
      _stored([
        _entry('Trip', paths: ['/files/1.jpg', '/files/setup.exe']),
      ]),
    );
    await tester.tap(find.text('Trip.jpg'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.jpg'));
    expect(platform.opened, ['/files/1.jpg']);
    platform.openResult = OpenResult.notAllowed;
    await tester.tap(find.text('setup.exe'));
    await tester.pumpAndSettle();
    expect(find.textContaining('could be a program'), findsOneWidget);
    await tester.tap(find.text('Show in folder'));
    expect(platform.shown, ['/files/setup.exe']);
  });

  testWidgets('forgets one entry, then everything', (tester) async {
    final store = _stored([_entry('a'), _entry('b'), _entry('c')]);
    await openHistory(tester, store);
    await tester.tap(find.byTooltip('More for b.jpg'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from history'));
    await tester.pumpAndSettle();
    expect(find.text('b.jpg'), findsNothing);
    expect(jsonDecode(store.text!), hasLength(2));

    await tester.tap(find.text('Clear history'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing here yet'), findsOneWidget);
    expect(jsonDecode(store.text!), isEmpty);
  });

  testWidgets('fits large text and meets accessibility guidelines', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final store = _stored([
      _entry('Beach', paths: ['/files/Beach.jpg']),
      _entry(
        'Film',
        state: HistoryState.stopped,
        failure: TransferFailure.connectionLost,
      ),
    ]);
    await openHistory(tester, store);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    semantics.dispose();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openHistory(tester, store, size: const Size(320, 480));
    expect(tester.takeException(), isNull);
  });

  testWidgets('finished and stopped transfers offer the next step', (
    tester,
  ) async {
    final platform = FakePlatform();
    final transfers = FakeTransfers(const [
      Transfer(
        id: 3,
        isIncoming: false,
        deviceName: 'Tablet',
        title: 'Film.mp4',
        totalBytes: 9000000,
        movedBytes: 3000000,
        state: TransferState.stopped,
        failure: TransferFailure.connectionLost,
        canSendAgain: true,
      ),
      Transfer(
        id: 2,
        isIncoming: false,
        deviceName: 'Laptop',
        title: 'Song.mp3',
        totalBytes: 9000000,
        movedBytes: 3000000,
        isInterrupted: true,
      ),
      Transfer(
        id: 4,
        isIncoming: false,
        deviceName: 'Phone',
        title: 'Talk.mp3',
        totalBytes: 9000000,
        movedBytes: 5000000,
        isChecking: true,
      ),
      Transfer(
        id: 1,
        isIncoming: true,
        deviceName: 'Tablet',
        title: 'Beach.jpg',
        totalBytes: 3400000,
        movedBytes: 3400000,
        state: TransferState.done,
        paths: ['/files/Beach.jpg'],
      ),
    ]);
    await pumpApp(tester, platform: platform, transfersNotifier: transfers);
    expect(find.textContaining('Tablet cannot be reached'), findsOneWidget);
    expect(
      find.textContaining('Continues at 3.0 MB of 9.0 MB'),
      findsOneWidget,
    );
    expect(
      find.text('Checking the 5.0 MB that already arrived'),
      findsOneWidget,
    );
    await tester.tap(find.text('Try again'));
    expect(transfers.sentAgain, [3]);

    await tester.tap(find.text('Receive'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beach.jpg'));
    await tester.tap(find.text('Show in folder'));
    expect(platform.opened, ['/files/Beach.jpg']);
    expect(platform.shown, ['/files/Beach.jpg']);
  });

  group('the saved history', () {
    late InMemoryHistoryStore store;

    Future<List<HistoryEntry>> load() async {
      final container = ProviderContainer(
        overrides: [historyStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      return container.read(historyProvider.future);
    }

    test('knows that a transfer ended when the app was closed', () async {
      store = _stored([_entry('a', state: HistoryState.running)]);
      final entry = (await load()).single;
      expect(entry.state, HistoryState.stopped);
      expect(entry.failure, TransferFailure.connectionLost);
    });

    test('can be damaged', () async {
      for (final text in ['', '{', '{}', '[1]', '[{"id":"a"}]']) {
        store = InMemoryHistoryStore()..text = text;
        expect(await load(), isEmpty, reason: text);
      }
    });

    test('updates an unfinished entry and keeps a finished one', () async {
      store = InMemoryHistoryStore();
      final container = ProviderContainer(
        overrides: [historyStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(historyProvider.notifier);
      await notifier.save(_entry('a', state: HistoryState.running));
      await notifier.save(_entry('a'));
      expect(await load(), hasLength(1));
      await notifier.save(_entry('a', state: HistoryState.running));
      expect(await load(), hasLength(2));
      for (var i = 0; i < 310; i++) {
        await notifier.save(_entry('$i'));
      }
      expect(await load(), hasLength(300));
    });
  });

  group('opening on a computer', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('open'));
    tearDown(() => folder.deleteSync(recursive: true));

    test('never starts a program', () async {
      for (final name in [
        'a.exe',
        'a.pdf.lnk',
        'a.desktop',
        'a.sh',
        'a.command',
        'a.html',
        'a.docm',
        'a.bat',
        'pdf',
        'a.jar',
        'a.svg',
      ]) {
        final file = File('${folder.path}/$name')..createSync();
        expect(
          await const FileOpener().open(file),
          OpenResult.notAllowed,
          reason: name,
        );
      }
      expect(isHarmless('/x/Photo.JPG'), isTrue);
      expect(isHarmless('/x/Report.pdf'), isTrue);
    });

    test('notices that a file is gone', () async {
      final gone = File('${folder.path}/a.pdf');
      expect(await const FileOpener().open(gone), OpenResult.missing);
      expect(await const FileOpener().showInFolder(gone), OpenResult.missing);
    });
  });
}
