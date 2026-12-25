/// Makes the pictures for Google Play from the app's own screens, with example
/// devices and files:
///
///     cd app && flutter test tool/store_pictures.dart
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:ferrydrop/src/history/history.dart';
import 'package:ferrydrop/src/move/move_items.dart';
import 'package:ferrydrop/src/nearby/discovery.dart';
import 'package:ferrydrop/src/transfers/transfers.dart';
import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../test/support/app.dart';

const _teal = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0xFF0893A8), Color(0xFF004F63)],
);

const _nearby = [
  NearbyDevice(
    id: '00112233445566ff',
    name: "Priya's laptop",
    addresses: ['192.168.1.21'],
    port: 47653,
  ),
  NearbyDevice(
    id: '00112233445566fe',
    name: 'Living room tablet',
    addresses: ['192.168.1.22'],
    port: 47653,
  ),
];

class _Android extends FakePlatform {
  @override
  bool get canShowInFolder => false;
}

/// Finds every device, already paired.
class _Sender implements BackgroundSender {
  @override
  Future<FoundPeer> identify(List<String> hosts, int port) async => (
    host: hosts.first,
    port: port,
    fingerprint: 'ab' * 32,
    name: 'New phone',
  );

  @override
  Future<PairedDevice> pairWithInvite(PairingInvite invite) async =>
      PairedDevice(
        fingerprint: 'ab' * 32,
        name: 'New phone',
        sharedKey: Uint8List(32),
      );

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

HistoryEntry _entry(
  String title,
  String device,
  int bytes, {
  bool isIncoming = true,
  int files = 1,
  int hour = 9,
}) => HistoryEntry(
  id: title,
  isIncoming: isIncoming,
  deviceName: device,
  title: title,
  fileCount: files,
  totalBytes: bytes,
  time: DateTime(2026, 12, 24, hour, 12),
  state: HistoryState.done,
  paths: isIncoming ? ['/files/$title'] : const [],
);

SendableFile _file(String path, int size) =>
    SendableFile(path: path, size: size, open: (_) => const Stream.empty());

List<SendableFile> _photos(String folder, int count, int size) => [
  for (var i = 0; i < count; i++) _file('$folder/$i.jpg', size),
];

Future<void> _loadFonts() async {
  final flutter = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      final bytes = File('${flutter.path}/artifacts/material_fonts/$file')
          .readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  await load('Roboto', [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
  ]);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

/// What is on the screen.
Future<ui.Image> _capture(WidgetTester tester, {double pixelRatio = 1}) async {
  final view = tester.binding.renderViews.single;
  final layer = view.debugLayer! as OffsetLayer;
  return (await tester.runAsync(
    () => layer.toImage(Offset.zero & view.size, pixelRatio: pixelRatio),
  ))!;
}

/// A PNG file without transparency, which Google Play does not accept.
Uint8List _opaquePng(ui.Image image, ByteData pixels) {
  final rows = BytesBuilder();
  for (var y = 0; y < image.height; y++) {
    rows.addByte(0);
    for (var x = 0; x < image.width; x++) {
      final color = pixels.getUint32((y * image.width + x) * 4);
      rows
        ..addByte(color >> 24 & 255)
        ..addByte(color >> 16 & 255)
        ..addByte(color >> 8 & 255);
    }
  }
  final file = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  void add(String type, List<int> content) {
    final body = [...ascii.encode(type), ...content];
    var checksum = 0xffffffff;
    for (final byte in body) {
      checksum ^= byte;
      for (var bit = 0; bit < 8; bit++) {
        checksum = (checksum >> 1) ^ (checksum.isOdd ? 0xedb88320 : 0);
      }
    }
    Uint8List number(int value) =>
        Uint8List(4)..buffer.asByteData().setUint32(0, value);
    file
      ..add(number(content.length))
      ..add(body)
      ..add(number(checksum ^ 0xffffffff));
  }

  final header = ByteData(13)
    ..setUint32(0, image.width)
    ..setUint32(4, image.height)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  add('IHDR', header.buffer.asUint8List());
  add('IDAT', ZLibEncoder(level: 9).convert(rows.takeBytes()));
  add('IEND', const []);
  return file.takeBytes();
}

/// Shows [picture] at [size], and saves it as [name].
Future<void> _save(
  WidgetTester tester,
  Widget picture,
  Size size,
  String name, {
  bool isOpaque = true,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(size: size),
      child: Directionality(textDirection: TextDirection.ltr, child: picture),
    ),
  );
  await tester.runAsync(() async {
    for (final image in find.byType(Image).evaluate()) {
      await precacheImage((image.widget as Image).image, image);
    }
  });
  await tester.pump();
  final image = await _capture(tester);
  final data = await tester.runAsync(
    () => image.toByteData(
      format: isOpaque ? ui.ImageByteFormat.rawRgba : ui.ImageByteFormat.png,
    ),
  );
  File('../store/$name.png').writeAsBytesSync(
    isOpaque ? _opaquePng(image, data!) : data!.buffer.asUint8List(),
  );
}

/// Puts the app's current screen under a headline.
Future<void> _saveScreen(
  WidgetTester tester,
  String headline,
  String name,
) async {
  await tester.runAsync(() async {
    for (final image in find.byType(Image).evaluate()) {
      await precacheImage((image.widget as Image).image, image);
    }
  });
  await tester.pump();
  final screen = await _capture(tester, pixelRatio: 2.5);
  await _save(
    tester,
    DecoratedBox(
      decoration: const BoxDecoration(gradient: _teal),
      child: Column(
        children: [
          SizedBox(
            height: 290,
            child: Center(
              child: Text(
                headline,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 72,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          Expanded(
            child: OverflowBox(
              maxHeight: double.infinity,
              alignment: Alignment.topCenter,
              child: ClipRRect(
                borderRadius: const BorderRadius.all(Radius.circular(48)),
                child: RawImage(image: screen, width: 900),
              ),
            ),
          ),
        ],
      ),
    ),
    const Size(1080, 1920),
    name,
  );
}

void main() {
  // Fits below the headline exactly.
  const screen = Size(360, 636);

  setUpAll(_loadFonts);
  setUp(() {
    WidgetsApp.debugAllowBannerOverride = false;
    debugDisableShadows = false;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  void picture(String name, Future<void> Function(WidgetTester tester) make) =>
      testWidgets(name, (tester) async {
        addTearDown(tester.view.reset);
        await make(tester);
        debugDisableShadows = true;
      });

  picture('devices', (tester) async {
    await pumpApp(tester, size: screen, devices: _nearby);
    await tester.pumpAndSettle();
    await _saveScreen(tester, 'Send to any\ndevice nearby', 'phone-1-devices');
  });

  picture('transfers', (tester) async {
    await pumpApp(
      tester,
      size: screen,
      platform: _Android(),
      transfers: const [
        Transfer(
          id: 2,
          isIncoming: true,
          deviceName: "Priya's laptop",
          title: 'Holiday film.mp4',
          totalBytes: 4800000000,
          movedBytes: 3100000000,
          elapsed: Duration(seconds: 74),
        ),
        Transfer(
          id: 1,
          isIncoming: true,
          deviceName: 'Living room tablet',
          title: '48 files',
          fileCount: 48,
          totalBytes: 162000000,
          movedBytes: 162000000,
          state: TransferState.done,
          paths: ['/files/1.jpg'],
        ),
      ],
    );
    await tester.tap(find.text('Receive'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await _saveScreen(
      tester,
      'Straight over your Wi-Fi,\nwith no cloud',
      'phone-2-transfers',
    );
  });

  picture('browser', (tester) async {
    await pumpApp(tester, size: screen, session: exampleSession);
    await tester.pumpAndSettle();
    await _saveScreen(
      tester,
      'The other device\nneeds no app',
      'phone-3-browser',
    );
  });

  picture('move', (tester) async {
    final platform = _Android()
      ..canMove = true
      ..scanned = exampleInvite
      ..folders['DCIM'] = ItemReady(
        _photos('DCIM/Camera', 2140, 4300000),
        folder: 'DCIM',
      )
      ..folders['Music'] = ItemReady(
        _photos('Music', 310, 7100000),
        folder: 'Music',
      )
      ..contacts = ItemReady([_file('Contacts.vcf', 90000)], contacts: 286);
    await pumpApp(
      tester, // Tall enough to reach every button.
      size: const Size(360, 1400),
      platform: platform,
      sender: _Sender(),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Start');
    await tap('My old phone');
    await tap('Scan the code');
    await tap('Camera photos and videos');
    await tap('Music');
    tester.view.physicalSize = screen;
    await tester.pumpAndSettle();
    await _saveScreen(
      tester,
      'Move to a new phone,\nfolders and all',
      'phone-4-move',
    );
  });

  picture('history', (tester) async {
    await pumpApp(
      tester,
      size: screen,
      history: InMemoryHistoryStore()
        ..text = jsonEncode([
          _entry('Holiday film.mp4', "Priya's laptop", 4800000000, hour: 18),
          _entry('48 files', 'Living room tablet', 162000000, files: 48),
          _entry('Tickets.pdf', "Priya's laptop", 240000, isIncoming: false),
          _entry('Song.mp3', 'Safari on iPhone', 5100000, hour: 8),
        ]),
    );
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    await _saveScreen(
      tester,
      'Find and open\nwhat you received',
      'phone-5-history',
    );
  });

  picture('icon', (tester) async {
    await _save(
      tester,
      Image.asset('assets/logo/ferrydrop.png', fit: BoxFit.fill),
      const Size(512, 512),
      'icon',
      isOpaque: false,
    );
  });

  picture('banner', (tester) async {
    const white = TextStyle(fontFamily: 'Roboto', color: Colors.white);
    await _save(
      tester,
      DecoratedBox(
        decoration: const BoxDecoration(gradient: _teal),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            DecoratedBox(
              decoration: const BoxDecoration(
                borderRadius: BorderRadius.all(Radius.circular(60)),
                boxShadow: [
                  BoxShadow(
                    color: Color(0x55000000),
                    blurRadius: 30,
                    offset: Offset(0, 10),
                  ),
                ],
              ),
              child: Image.asset(
                'assets/logo/ferrydrop.png',
                width: 250,
                height: 250,
              ),
            ),
            const SizedBox(width: 56),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'FerryDrop',
                  style: white.copyWith(
                    fontSize: 96,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  'Files, straight to the\ndevice next to you',
                  style: white.copyWith(fontSize: 42, height: 1.3),
                ),
              ],
            ),
          ],
        ),
      ),
      const Size(1024, 500),
      'banner',
    );
  });
}
