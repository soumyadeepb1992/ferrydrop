import 'dart:async';

import 'package:ferrydrop/src/brand/deepcraft.dart';
import 'package:ferrydrop/src/common/format.dart';
import 'package:ferrydrop/src/nearby/app_receiver.dart';
import 'package:ferrydrop/src/nearby/connect_dialog.dart';
import 'package:ferrydrop/src/nearby/identity.dart';
import 'package:ferrydrop/src/questions/questions.dart';
import 'package:ferrydrop/src/sharing/browser_session.dart';
import 'package:ferrydrop/src/sharing/qr_code.dart';
import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/app.dart';

final _otherDevice = PairedDevice(
  fingerprint: 'ab' * 32,
  name: 'Tablet',
  sharedKey: Uint8List(32),
);

/// Finds a device with [fingerprint] at every address.
class _FakeSender implements BackgroundSender {
  _FakeSender(this.fingerprint, {this.isUsed = false});

  final String fingerprint;

  /// Whether the QR code has been used before.
  final bool isUsed;

  @override
  Future<FoundPeer> identify(List<String> hosts, int port) async =>
      (host: hosts.first, port: port, fingerprint: fingerprint, name: 'Tablet');

  @override
  Future<PairedDevice> pairWithInvite(PairingInvite invite) async => isUsed
      ? throw const TransferException(TransferFailure.notPaired)
      : _otherDevice;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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

Future<void> _openReceiveByIcon(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.download_outlined).last);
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
      ('Receive', 'From another FerryDrop app'),
      ('History', 'History is not ready yet'),
      ('Settings', 'Theme'),
      ('Send', 'Nearby devices'),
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
    await tester.tap(find.text('Send to a browser'));
    await _open(tester, 'Receive');
    await tester.tap(find.text('Receive from a browser'));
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
      size: const Size(360, 1600),
      session: connectedSession,
      transfers: exampleTransfers,
    );
    expect(find.text('Connected to Safari on iPhone'), findsOneWidget);
    expect(
      find.text('30.0 MB of 90.0 MB, 10.0 MB per second, about 6 seconds left'),
      findsOneWidget,
    );
    expect(find.text('Saved in Downloads, under FerryDrop'), findsOneWidget);
    expect(find.text('Waiting for Priya to accept'), findsOneWidget);
    expect(find.text('https://example.com'), findsOneWidget);
    expect(find.text('3.4 MB, sent'), findsOneWidget);
    expect(find.text('1.2 GB of 4.8 GB sent'), findsOneWidget);
  });

  group('when another device asks', () {
    OfferQuestion offer(Future<void> withdrawn) => OfferQuestion(
      IncomingOffer(
        senderName: 'Chrome on Windows',
        plan: TransferPlan([
          for (var i = 1; i <= 7; i++) OfferedFile(['Trip', '$i.jpg'], 1000000),
        ]),
        withdrawn: withdrawn,
      ),
    );

    PairingQuestion pairing() => PairingQuestion(
      PairingRequest(
        deviceName: 'Priya',
        code: '402913',
        withdrawn: Completer<void>().future,
      ),
    );

    QuestionsNotifier questions(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(Scaffold)))
            .read(questionProvider.notifier);

    testWidgets('shows one question at a time, on any screen', (tester) async {
      await pumpApp(tester);
      await _open(tester, 'Settings');
      final accepted = questions(tester).ask(offer(Completer<void>().future));
      final paired = questions(tester).ask(pairing());
      await tester.pumpAndSettle();
      expect(find.text('Accept 7 files?'), findsOneWidget);
      expect(
        find.text('Chrome on Windows wants to send 7.0 MB.'),
        findsOneWidget,
      );
      expect(find.text('and 2 files more'), findsOneWidget);
      expect(find.text('402 913'), findsNothing);

      await tester.tap(find.text('Accept'));
      expect(await accepted, isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Pair with Priya?'), findsOneWidget);
      expect(find.text('402 913'), findsOneWidget);
      await tester.tap(find.text('Decline'));
      expect(await paired, isFalse);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('stops asking if the other device gives up', (tester) async {
      await pumpApp(tester);
      final withdrawn = Completer<void>();
      final answer = questions(tester).ask(offer(withdrawn.future));
      await tester.pumpAndSettle();
      withdrawn.complete();
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(await answer, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
    });
  });

  testWidgets('turns receiving off and on', (tester) async {
    await pumpApp(tester);
    await _open(tester, 'Receive');
    expect(find.text('192.168.1.20'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('Other devices cannot find this one.'), findsOneWidget);
    expect(find.text('192.168.1.20'), findsNothing);
  });

  testWidgets('refuses a wrong address and an empty text', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Enter an address'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '192.168.1');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('Copy all of it, including the dots.'), findsOneWidget);
  });

  test('reads typed addresses', () {
    expect(parseAddress(' 192.168.1.20 ')!.port, preferredAppPort);
    expect(parseAddress('10.0.0.5:5000')!.port, 5000);
    for (final wrong in ['', 'a.b.c.d', '1.2.3.400', '1.2.3.4:0', '1.2.3']) {
      expect(parseAddress(wrong), isNull, reason: wrong);
    }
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
        await pumpApp(
          tester,
          size: const Size(320, 480),
          session: session,
          transfers: exampleTransfers,
          devices: exampleDevices,
        );
        if (session is SessionOff) {
          await _openReceiveByIcon(tester);
        } else {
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
      await pumpApp(tester, session: session, devices: exampleDevices);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      semantics.dispose();
    });
  }

  group('pairing with a QR code', () {
    Future<void> scan(
      WidgetTester tester,
      Object? scanned, {
      BackgroundSender? sender,
    }) async {
      final platform = FakePlatform()..scanned = scanned;
      await pumpApp(tester, platform: platform, sender: sender);
      await tester.tap(find.text('Scan a QR code'));
      await tester.pumpAndSettle();
    }

    testWidgets('shows a code until a device has used it', (tester) async {
      await pumpApp(tester);
      await _open(tester, 'Receive');
      await tester.tap(find.text('Show a QR code'));
      await tester.pumpAndSettle();
      expect(find.byType(QrCodeView), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(QrCodeView)),
      );
      await container.read(pairedDevicesProvider.notifier).save(_otherDevice);
      await tester.pumpAndSettle();
      expect(find.byType(QrCodeView), findsNothing);
      expect(find.text('Paired with Tablet'), findsOneWidget);
    });

    testWidgets('explains what went wrong', (tester) async {
      await scan(tester, null);
      expect(find.byType(SnackBar), findsNothing);
      await scan(tester, 'https://example.com');
      expect(find.textContaining('not a pairing code'), findsOneWidget);
      await scan(tester, PlatformException(code: 'denied'));
      expect(find.textContaining('Allow FerryDrop'), findsOneWidget);
    });

    testWidgets('needs no digits', (tester) async {
      await scan(tester, exampleInvite, sender: _FakeSender('ab' * 32));
      expect(find.text('Send to Tablet'), findsOneWidget);
    });

    testWidgets('refuses a used code and another device', (tester) async {
      await scan(
        tester,
        exampleInvite,
        sender: _FakeSender('ab' * 32, isUsed: true),
      );
      expect(find.textContaining('already used'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      // The start is the same, so only the full fingerprint tells them apart.
      final other = 'ab' * 31 + 'cd';
      await scan(tester, exampleInvite, sender: _FakeSender(other));
      expect(find.textContaining('A different device'), findsOneWidget);
    });
  });

  group('the DeepCraft animation', () {
    Future<void> start(WidgetTester tester, {bool isStill = false}) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: isStill);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(
        const DeepCraftSplash(child: MaterialApp(home: Text('Home'))),
      );
    }

    Finder animation() => find.descendant(
      of: find.byType(DeepCraftSplash),
      matching: find.byType(Image),
    );

    testWidgets('gives way to the app', (tester) async {
      await start(tester);
      expect(animation(), findsOneWidget);
      // Longer than the limit that applies if the picture cannot be read.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(animation(), findsNothing);
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('ends with a tap', (tester) async {
      await start(tester);
      await tester.tapAt(const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(animation(), findsNothing);
    });

    testWidgets('does not move if the user turned animations off', (
      tester,
    ) async {
      await start(tester, isStill: true);
      final image = tester.widget<Image>(animation()).image as AssetImage;
      expect(image.assetName, contains('still'));
    });
  });

  test('formats sizes and times', () {
    expect(formatSize(0), '0 bytes');
    expect(formatSize(999), '999 bytes');
    expect(formatSize(1500), '2 KB');
    expect(formatSize(4294967296), '4.3 GB');
    for (final (seconds, text) in [
      (0, 'about 1 second left'),
      (7, 'about 7 seconds left'),
      (41, 'about 45 seconds left'),
      (45, 'about 45 seconds left'),
      (56, 'about 1 min left'),
    ]) {
      expect(formatTimeLeft(Duration(seconds: seconds)), text);
    }
    expect(formatTimeLeft(const Duration(minutes: 5)), 'about 5 min left');
    expect(
      formatTimeLeft(const Duration(minutes: 90)),
      'about 1 h 30 min left',
    );
  });
}
