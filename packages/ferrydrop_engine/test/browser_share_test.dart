import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:test/test.dart';

import 'support/devices.dart';

const _id = '00112233445566778899aabbccddeeff';
const _iPhone =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 '
    'Safari/604.1';

/// Speaks to the share as the page does.
class _Browser {
  _Browser(this.origin) {
    _client.badCertificateCallback = (certificate, _, _) {
      fingerprint = sha256.convert(certificate.der).toString();
      return true;
    };
    addTearDown(() => _client.close(force: true));
  }

  final String origin;
  final _client = HttpClient();
  String? fingerprint;
  Cookie? cookie;

  Future<(HttpClientResponse, List<int>)> request(
    String method,
    String path, {
    List<int> body = const [],
    Map<String, String> headers = const {'X-FerryDrop': '1'},
  }) async {
    final request = await _client.openUrl(method, Uri.parse('$origin$path'));
    request.headers.set(HttpHeaders.userAgentHeader, _iPhone);
    headers.forEach(request.headers.set);
    if (cookie case final cookie?) request.cookies.add(cookie);
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close();
    final bytes = [await for (final chunk in response) ...chunk];
    return (response, bytes);
  }

  Future<(int, Object?)> json(
    String method,
    String path, [
    Object? body,
  ]) async {
    final (response, bytes) = await request(
      method,
      path,
      body: body == null ? const [] : utf8.encode(jsonEncode(body)),
    );
    return (response.statusCode, jsonDecode(utf8.decode(bytes)));
  }

  Future<int> connect(String secret) async {
    final (response, _) = await request(
      'POST',
      '/api/connect',
      body: utf8.encode(jsonEncode({'secret': secret})),
    );
    if (response.cookies.isNotEmpty) cookie = response.cookies.single;
    return response.statusCode;
  }
}

void main() {
  late Directory folder;
  late BrowserShare share;
  late _Browser browser;
  late Future<bool> Function(IncomingOffer) onOffer;
  late List<(String, String)> texts;

  Future<void> start({Duration lifetime = const Duration(minutes: 10)}) async {
    folder = await tempFolder();
    onOffer = (_) async => true;
    texts = [];
    share = BrowserShare(
      deviceName: 'My phone',
      destination: folder,
      onOffer: (offer) => onOffer(offer),
      onTransfer: (_) {},
      onText: (sender, text) => texts.add((sender, text)),
      onChange: () {},
      inviteLifetime: lifetime,
    );
    await share.start(addresses: [InternetAddress.loopbackIPv4], port: 0);
    addTearDown(share.stop);
    browser = _Browser(share.invite!.urls.first);
  }

  group('connecting', () {
    test('works with the typed code, once', () async {
      await start();
      final code = share.invite!.code;
      expect(code, matches(r'^\d{6}$'));
      expect(await browser.connect(code), 200);
      expect(share.browserName, 'Safari on iPhone');
      expect(browser.fingerprint, share.fingerprint);
      expect(share.invite, isNull);
      expect(await _Browser(browser.origin).connect(code), 409);
    });

    test('works with the link from the QR code', () async {
      await start();
      final link = Uri.parse(share.invite!.link);
      expect(await browser.connect(link.fragment), 200);
      final cookie = browser.cookie!;
      expect(cookie.httpOnly, isTrue);
      expect(cookie.secure, isTrue);
      expect(cookie.sameSite, SameSite.strict);
    });

    test('ends the code after five wrong guesses', () async {
      await start();
      final code = share.invite!.code;
      final wrong = code == '000000' ? '000001' : '000000';
      for (var i = 0; i < 5; i++) {
        expect(await browser.connect(wrong), 403);
      }
      expect(share.invite, isNull);
      expect(await browser.connect(code), 409);
    });

    test('ends the code after a while', () async {
      await start(lifetime: const Duration(milliseconds: 50));
      final code = share.invite!.code;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(share.invite, isNull);
      expect(await browser.connect(code), 409);
    });

    test('a new browser replaces the old one', () async {
      await start();
      await browser.connect(share.invite!.code);
      share.createInvite();
      expect((await browser.json('GET', '/api/files')).$1, 200);
      await _Browser(browser.origin).connect(share.invite!.code);
      expect((await browser.json('GET', '/api/files')).$1, 401);
    });

    test('is needed for everything but the page', () async {
      await start();
      share.addFiles([
        memoryFile('a.txt', [1]),
      ]);
      final file = share.files.keys.single;
      for (final (method, path) in [
        ('GET', '/api/files'),
        ('GET', '/api/files/$file'),
        ('POST', '/api/text'),
        ('PUT', '/api/transfers/$_id'),
        ('GET', '/api/transfers/$_id'),
      ]) {
        expect((await browser.json(method, path)).$1, 401, reason: path);
      }
    });
  });

  test('the page allows only its own script', () async {
    await start();
    final (response, body) = await browser.request('GET', '/');
    final page = utf8.decode(body);
    final policy = response.headers.value('content-security-policy')!;
    final nonce = RegExp("script-src 'nonce-([0-9a-f]+)'").firstMatch(policy)!;
    expect(page, contains('<script nonce="${nonce[1]}">'));
    expect(page, isNot(contains('NONCE')));
    expect(page, isNot(contains('http')));
  });

  group('when the address is mistyped', () {
    Future<HttpClientResponse> openPlain(String path) async {
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final uri = Uri.parse(browser.origin).replace(scheme: 'http', path: path);
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      return request.close().timeout(const Duration(seconds: 5));
    }

    test('without https, the browser is sent to the right address', () async {
      await start();
      final response = await openPlain('/anything');
      expect(response.statusCode, 307);
      expect(response.headers.value('location'), '${browser.origin}/');
    });

    test('nothing but the redirect is served without encryption', () async {
      await start();
      share.addFiles([
        memoryFile('a.txt', [1]),
      ]);
      final response = await openPlain('/api/files');
      expect(response.statusCode, 307);
      expect(await response.length, 0);
    });
  });

  test('a silent connection does not block others', () async {
    await start();
    final port = Uri.parse(browser.origin).port;
    for (var i = 0; i < 20; i++) {
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
      addTearDown(socket.destroy);
    }
    final (response, _) = await browser.request('GET', '/');
    expect(response.statusCode, 200);
  });

  test('another website cannot act through the browser', () async {
    await start();
    await browser.connect(share.invite!.code);
    final (response, _) = await browser.request(
      'PUT',
      '/api/transfers/$_id',
      headers: const {'Origin': 'https://evil.example'},
      body: utf8.encode('{"files":[{"path":"a","size":1}]}'),
    );
    expect(response.statusCode, 401);
  });

  group('downloading', () {
    final content = someBytes(200000);

    setUp(() async {
      await start();
      await browser.connect(share.invite!.code);
    });

    test('lists files and sends their content', () async {
      share.addFiles([memoryFile("Trip/it's छुट्टी.jpg", content)]);
      final (_, list) = await browser.json('GET', '/api/files');
      final id = share.files.keys.single;
      expect(list, {
        'name': 'My phone',
        'isDownloading': false,
        'texts': <String>[],
        'files': [
          {'id': id, 'name': "Trip/it's छुट्टी.jpg", 'size': 200000},
        ],
      });
      final (response, body) = await browser.request('GET', '/api/files/$id');
      expect(body, content);
      expect(share.sentBytes(id), 200000);
      expect(
        response.headers.value('content-disposition'),
        "attachment; filename*=UTF-8''it%27s%20"
        '${Uri.encodeComponent('छुट्टी')}.jpg',
      );
    });

    test('continues an interrupted download', () async {
      share.addFiles([memoryFile('a.bin', content)]);
      final path = '/api/files/${share.files.keys.single}';
      Future<(HttpClientResponse, List<int>)> range(String range) =>
          browser.request('GET', path, headers: {'Range': 'bytes=$range'});

      final (rest, restBody) = await range('150000-');
      expect(rest.statusCode, 206);
      expect(rest.headers.value('content-range'), 'bytes 150000-199999/200000');
      expect(restBody, content.sublist(150000));
      final (_, middle) = await range('10-19');
      expect(middle, content.sublist(10, 20));
      expect((await range('200000-')).$1.statusCode, 416);
    });

    test('reports a download that is running, until it stops', () async {
      Future<Object?> isDownloading() async =>
          ((await browser.json('GET', '/api/files')).$2!
              as Map<String, Object?>)['isDownloading'];

      final finish = Completer<void>();
      share.addFiles([
        SendableFile(
          path: 'a.bin',
          size: 2,
          open: (_) async* {
            yield [1];
            await finish.future;
            yield [2];
          },
        ),
      ]);
      final path = '/api/files/${share.files.keys.single}';
      final download = browser.request('GET', path);
      while (await isDownloading() != true) {}
      finish.complete();
      await download;
      while (await isDownloading() != false) {}
    });

    test('sends an empty file', () async {
      share.addFiles([memoryFile('empty.txt', [])]);
      final path = '/api/files/${share.files.keys.single}';
      final (response, body) = await browser.request('GET', path);
      expect(response.statusCode, 200);
      expect(body, isEmpty);
    });

    test('sends all files as one zip file', () async {
      final files = [
        memoryFile('Trip/छुट्टी.jpg', content),
        memoryFile('a.txt', [1, 2, 3]),
        memoryFile('A.txt', [4]),
        memoryFile('empty.txt', []),
        // Ends exactly where a block does.
        memoryFile('block.bin', someBytes(65535)),
      ];
      share.addFiles(files);
      final (response, body) = await browser.request('GET', '/api/all-files');
      expect(response.contentLength, body.length);
      expect(
        response.headers.value('content-disposition'),
        "attachment; filename*=UTF-8''FerryDrop.zip",
      );
      final zip = File('${folder.path}/FerryDrop.zip')..writeAsBytesSync(body);
      final unpacked = await tempFolder();
      final result = Platform.isMacOS
          // Stricter than unzip, like the programs that people open it with.
          ? await Process.run('ditto', ['-xk', zip.path, unpacked.path])
          : await Process.run('unzip', ['-q', zip.path, '-d', unpacked.path]);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(
        {
          for (final file in unpacked.listSync(recursive: true))
            if (file is File)
              file.path.substring(unpacked.path.length + 1): file
                  .readAsBytesSync(),
        },
        {
          'Trip/छुट्टी.jpg': content,
          'a.txt': [1, 2, 3],
          'A (1).txt': [4],
          'empty.txt': isEmpty,
          'block.bin': someBytes(65535),
        },
      );
      expect(share.files.keys.map(share.sentBytes), [200000, 3, 1, 0, 65535]);
    }, testOn: 'linux || mac-os');

    test('does not finish a zip file if one of its files changed', () async {
      share.addFiles([
        SendableFile(path: 'a.bin', size: 3, open: (_) => Stream.value([1, 2])),
      ]);
      await expectLater(
        browser.request('GET', '/api/all-files'),
        throwsA(isA<HttpException>()),
      );
    });

    test('stops offering a removed file', () async {
      share.addFiles([memoryFile('a.bin', content)]);
      final id = share.files.keys.single;
      share.removeFile(id);
      expect((await browser.json('GET', '/api/files/$id')).$1, 404);
    });
  });

  test('exchanges texts', () async {
    await start();
    await browser.connect(share.invite!.code);
    share.addText('hello');
    final (_, list) = await browser.json('GET', '/api/files');
    expect((list! as Map)['texts'], ['hello']);
    share.removeText(share.texts.keys.single);
    expect(share.texts, isEmpty);

    expect((await browser.json('POST', '/api/text', {'text': 'hi'})).$1, 200);
    expect(texts, [('Safari on iPhone', 'hi')]);
    for (final wrong in [
      {'text': ' '},
      {'text': 5},
      {'text': 'x' * 300000},
    ]) {
      final (status, _) = await browser
          .json('POST', '/api/text', wrong)
          .onError<Exception>((_, _) => (400, null));
      expect(status, 400);
    }
    expect(texts, hasLength(1));
  });

  group('uploading', () {
    setUp(() async {
      await start();
      await browser.connect(share.invite!.code);
    });

    test('asks first, then saves a file sent in pieces', () async {
      final asked = Completer<IncomingOffer>();
      onOffer = (offer) async {
        asked.complete(offer);
        return true;
      };
      const base = '/api/transfers/$_id';
      final (status, _) = await browser.json('PUT', base, {
        'files': [
          {'path': 'Trip/a.txt', 'size': 5},
        ],
      });
      expect(status, 200);
      expect((await asked.future).senderName, 'Safari on iPhone');
      await browser.request('PUT', '$base/files/0?offset=0', body: [1, 2, 3]);
      await browser.request('PUT', '$base/files/0?offset=3', body: [4, 5]);
      final (finished, _) = await browser.json('POST', '$base/files/0/finish', {
        'sha256': sha256.convert([1, 2, 3, 4, 5]).toString(),
      });
      expect(finished, 200);
      expect(File('${folder.path}/Trip/a.txt').readAsBytesSync(), [
        ...[1, 2, 3, 4, 5],
      ]);
    });

    test('saves nothing when the user declines', () async {
      onOffer = (_) async => false;
      final (status, answer) = await browser.json(
        'PUT',
        '/api/transfers/$_id',
        {
          'files': [
            {'path': 'a.txt', 'size': 1},
          ],
        },
      );
      expect(status, 403);
      expect(answer, {'error': 'declined'});
      expect(folder.listSync(), isEmpty);
    });
  });

  test('has a certificate for its addresses', () async {
    final identity = DeviceIdentity.forBrowser([InternetAddress('10.1.2.3')]);
    final file = File('${(await tempFolder()).path}/cert.pem')
      ..writeAsStringSync(identity.certificatePem);
    final result = await Process.run('openssl', [
      ...['verify', '-check_ss_sig', '-purpose', 'sslserver'],
      ...['-verify_ip', '10.1.2.3', '-CAfile', file.path, file.path],
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }, testOn: 'linux');
}
