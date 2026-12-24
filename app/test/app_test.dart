import 'dart:async';

import 'package:ferrydrop/src/common/format.dart';
import 'package:ferrydrop/src/sharing/browser_session.dart';
import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/app.dart';

ThemeMode? _themeMode(WidgetTester tester) =>
    tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode;

Future<void> _open(WidgetTester tester, String screen) async {
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text(screen),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('opens each screen from the bottom bar on a phone', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.byType(NavigationRail), findsNothing);
    for (final (label, content) in [
      ('Receive', 'Receive files from any device'),
      ('History', 'History is not ready yet'),
      ('Settings', 'Theme'),
      ('Send', 'Send files to any device'),
    ]) {
      await _open(tester, label);
      expect(find.text(content), findsOneWidget);
    }
  });

  testWidgets('uses a side rail in a wide window', (tester) async {
    await pumpApp(tester, size: laptop);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('remembers the chosen theme after a restart', (tester) async {
    await pumpApp(tester);
    expect(_themeMode(tester), ThemeMode.system);
    await _open(tester, 'Settings');
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(_themeMode(tester), ThemeMode.dark);

    await pumpApp(tester);
    expect(_themeMode(tester), ThemeMode.dark);
  });

  testWidgets('remembers the chosen device name after a restart', (
    tester,
  ) async {
    Future<void> rename(String name) async {
      await tester.tap(find.text('Device name'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), name);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    await pumpApp(tester);
    await _open(tester, 'Settings');
    expect(find.textContaining('Pixel 9'), findsOneWidget);
    await rename('  My   phone ');
    expect(find.textContaining('My phone\n'), findsOneWidget);

    await pumpApp(tester);
    await _open(tester, 'Settings');
    expect(find.textContaining('My phone\n'), findsOneWidget);
    await rename('');
    expect(find.textContaining('Pixel 9'), findsOneWidget);
  });

  testWidgets('starts sending and receiving', (tester) async {
    final session = FakeSession(const SessionOff());
    await pumpApp(tester, notifier: session);
    await tester.tap(find.text('Choose files'));
    await _open(tester, 'Receive');
    await tester.tap(find.text('Start receiving'));
    expect(session.calls, ['shareFiles', 'start']);
  });

  testWidgets('explains why sharing could not start', (tester) async {
    await pumpApp(
      tester,
      session: const SessionOff(problem: 'Connect to Wi-Fi'),
    );
    expect(find.text('Connect to Wi-Fi'), findsOneWidget);
  });

  testWidgets('shows how to connect', (tester) async {
    await pumpApp(tester, session: exampleSession);
    expect(find.text('https://192.168.1.20:8443'), findsOneWidget);
    expect(find.text('402913'), findsOneWidget);
    expect(
      find.bySemanticsLabel('QR code for connecting a browser'),
      findsOneWidget,
    );
  });

  testWidgets('shows progress once connected', (tester) async {
    await pumpApp(
      tester,
      size: const Size(360, 1200),
      session: connectedSession,
    );
    expect(find.text('Connected to Safari on iPhone'), findsOneWidget);
    expect(
      find.text(
        '30.0 MB of 90.0 MB, 10.0 MB per second, less than a minute left',
      ),
      findsOneWidget,
    );
    expect(find.text('Saved in Downloads, under FerryDrop'), findsOneWidget);
    expect(find.text('3.4 MB, sent'), findsOneWidget);
    expect(find.text('1.2 GB of 4.8 GB sent'), findsOneWidget);
  });

  group('when a browser offers files', () {
    SessionOn offering() => SessionOn(
      fingerprint: 'ab',
      browserName: 'Chrome on Windows',
      offer: IncomingOffer(
        senderName: 'Chrome on Windows',
        plan: TransferPlan([
          for (var i = 1; i <= 7; i++) OfferedFile(['Trip', '$i.jpg'], 1000000),
        ]),
        withdrawn: Completer<void>().future,
      ),
    );

    testWidgets('asks on any screen, and passes on the answer', (tester) async {
      final session = FakeSession(const SessionOn(fingerprint: 'ab'));
      await pumpApp(tester, notifier: session);
      await _open(tester, 'Settings');
      session.show(offering());
      await tester.pumpAndSettle();
      expect(find.text('Accept 7 files?'), findsOneWidget);
      expect(
        find.text('Chrome on Windows wants to send 7.0 MB.'),
        findsOneWidget,
      );
      expect(find.text('and 2 files more'), findsOneWidget);

      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(session.calls, ['answerOffer true']);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('stops asking if the browser gives up', (tester) async {
      final session = FakeSession(const SessionOn(fingerprint: 'ab'));
      await pumpApp(tester, notifier: session);
      session.show(offering());
      await tester.pumpAndSettle();
      session.show(const SessionOn(fingerprint: 'ab'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('The code has ended'), findsOneWidget);
    });
  });

  group('on a small phone with very large text', () {
    for (final (name, session) in [
      ('nothing running', const SessionOff(problem: 'A problem')),
      ('an invite', exampleSession),
      ('transfers', connectedSession),
    ]) {
      testWidgets('fits $name', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpApp(tester, size: const Size(320, 480), session: session);
        if (session is SessionOn) {
          await tester.scrollUntilVisible(
            find.text('Stop sharing'),
            200,
            scrollable: find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
        }
        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });

  for (final (name, session) in [
    ('nothing running', const SessionOff()),
    ('an invite', exampleSession),
    ('transfers', connectedSession),
  ]) {
    testWidgets('meets accessibility guidelines with $name', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpApp(tester, session: session);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      semantics.dispose();
    });
  }

  test('formats sizes and times', () {
    expect(formatSize(0), '0 bytes');
    expect(formatSize(999), '999 bytes');
    expect(formatSize(1500), '2 KB');
    expect(formatSize(4294967296), '4.3 GB');
    expect(
      formatTimeLeft(const Duration(seconds: 59)),
      'less than a minute left',
    );
    expect(formatTimeLeft(const Duration(minutes: 5)), 'about 5 min left');
    expect(
      formatTimeLeft(const Duration(minutes: 90)),
      'about 1 h 30 min left',
    );
  });
}
