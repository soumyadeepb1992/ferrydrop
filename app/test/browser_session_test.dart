import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ferrydrop/src/history/history.dart';
import 'package:ferrydrop/src/platform/device_platform.dart';
import 'package:ferrydrop/src/questions/questions.dart';
import 'package:ferrydrop/src/settings/theme_mode_provider.dart';
import 'package:ferrydrop/src/sharing/browser_session.dart';
import 'package:ferrydrop/src/texts/received_texts.dart';
import 'package:ferrydrop/src/transfers/transfers.dart';
import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/app.dart';

/// Runs the real session, except for the parts that need a phone.
void main() {
  late Directory folder;
  late FakePlatform platform;
  late ProviderContainer container;
  late List<InternetAddress> addresses;

  BrowserSessionNotifier notifier() =>
      container.read(browserSessionProvider.notifier);

  Future<SessionOn> until(bool Function(SessionOn session) condition) async {
    while (true) {
      final session = container.read(browserSessionProvider);
      if (session is SessionOn && condition(session)) return session;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    folder = await Directory.systemTemp.createTemp('ferrydrop_app_test');
    addTearDown(() => folder.delete(recursive: true));
    platform = FakePlatform(folder);
    addresses = [InternetAddress.loopbackIPv4];
    container = ProviderContainer(
      overrides: [
        preferencesProvider.overrideWithValue(
          await SharedPreferencesWithCache.create(
            cacheOptions: const SharedPreferencesWithCacheOptions(),
          ),
        ),
        devicePlatformProvider.overrideWithValue(platform),
        historyStoreProvider.overrideWithValue(InMemoryHistoryStore()),
        localAddressesProvider.overrideWithValue(() async => addresses),
      ],
    );
    addTearDown(container.dispose);
    container
      ..listen(browserSessionProvider, (_, _) {})
      ..listen(questionProvider, (_, _) {})
      ..listen(historyProvider, (_, _) {})
      ..listen(transfersProvider, (_, _) {});
  });

  test('sends and receives files, then stops', () async {
    platform.picked = [
      SendableFile(
        path: 'a.txt',
        size: 3,
        open: (start) => Stream.value([1, 2, 3].sublist(start)),
      ),
    ];
    await notifier().shareFiles();
    expect(platform.isAwake, isTrue);
    final ready = await until((session) => session.files.isNotEmpty);

    // From here on, this test is the browser.
    final client = HttpClient()..badCertificateCallback = (_, _, _) => true;
    addTearDown(() => client.close(force: true));
    Cookie? cookie;
    Future<List<int>> request(
      String method,
      String path,
      List<int> body,
    ) async {
      final request = await client.openUrl(
        method,
        Uri.parse('${ready.invite!.urls.first}/api/$path'),
      );
      request.headers.set('X-FerryDrop', '1');
      if (cookie case final cookie?) request.cookies.add(cookie);
      request
        ..contentLength = body.length
        ..add(body);
      final response = await request.close();
      if (response.cookies.isNotEmpty) cookie = response.cookies.single;
      expect(response.statusCode, 200);
      return [await for (final chunk in response) ...chunk];
    }

    List<int> json(Object value) => utf8.encode(jsonEncode(value));

    final answer = await request(
      'POST',
      'connect',
      json({'secret': ready.invite!.code}),
    );
    expect(jsonDecode(utf8.decode(answer)), {'name': 'Pixel 9'});
    await until((session) => session.browserName != null);

    expect(await request('GET', 'files/${ready.files.single.id}', []), [
      1,
      2,
      3,
    ]);
    await until((session) => session.files.single.sentBytes == 3);
    final sent = container.read(historyProvider).value!.single;
    expect((sent.title, sent.isIncoming), ('a.txt', false));

    const transfer = 'transfers/00112233445566778899aabbccddeeff';
    final offered = request(
      'PUT',
      transfer,
      json({
        'files': [
          {'path': 'b.txt', 'size': 2},
        ],
      }),
    );
    while (container.read(questionProvider) == null) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    container
        .read(questionProvider.notifier)
        .answer(container.read(questionProvider)!, accept: true);
    await offered;
    await request('PUT', '$transfer/files/0?offset=0', [8, 9]);
    await request(
      'POST',
      '$transfer/files/0/finish',
      json({
        'sha256': '${sha256.convert([8, 9])}',
      }),
    );
    while (container.read(transfersProvider).single.isRunning) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final done = container.read(transfersProvider).single;
    expect(done.state, TransferState.done);
    expect(done.title, 'b.txt');
    expect(File('${folder.path}/b.txt').readAsBytesSync(), [8, 9]);
    expect(platform.inGallery, ['b.txt']);

    notifier().addText('hello');
    await until((session) => session.texts.containsValue('hello'));
    await request('POST', 'text', json({'text': 'hi'}));
    expect(container.read(receivedTextsProvider).single.text, 'hi');

    await notifier().stop();
    expect(container.read(browserSessionProvider), isA<SessionOff>());
    expect(platform.isAwake, isFalse);
  });

  test('explains that a network is needed', () async {
    addresses = [];
    await notifier().start();
    expect(
      container.read(browserSessionProvider),
      isA<SessionOff>().having((s) => s.problem, 'problem', contains('Wi-Fi')),
    );
    expect(platform.isAwake, isFalse);
  });

  test('does nothing when no files are chosen', () async {
    await notifier().shareFiles();
    expect(
      container.read(browserSessionProvider),
      isA<SessionOff>().having((s) => s.problem, 'problem', isNull),
    );
  });
}
