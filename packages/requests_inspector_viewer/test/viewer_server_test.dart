import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:requests_inspector_viewer/src/certificate.dart';
import 'package:requests_inspector_viewer/src/command.dart';
import 'package:requests_inspector_viewer/src/memory.dart';
import 'package:requests_inspector_viewer/src/qr_code.dart';
import 'package:requests_inspector_viewer/src/store.dart';
import 'package:requests_inspector_viewer/src/viewer_server.dart';
import 'package:test/test.dart';

void main() {
  late Directory page;
  late ViewerServer server;
  final client = HttpClient()..badCertificateCallback = ((_, _, _) => true);

  setUp(() async {
    page = Directory.systemTemp.createTempSync('viewer_page');
    File('${page.path}/index.html').writeAsStringSync('the page');
    server = await ViewerServer.start(
      phoneHost: InternetAddress.loopbackIPv4,
      page: page,
      computerName: 'Computer',
    );
  });

  tearDown(() async {
    await server.close();
    page.deleteSync(recursive: true);
  });

  Future<(int, String)> send(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    Object? body,
  }) async {
    final request = await client.openUrl(method, url);
    headers.forEach((name, value) => request.headers.set(name, value));
    if (body != null) request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close();
    return (response.statusCode, await utf8.decodeStream(response));
  }

  Uri onPage(String path, {bool withKey = true}) => server.pageUrl.replace(
    path: path,
    queryParameters: withKey ? server.pageUrl.queryParameters : {},
  );
  Uri onPhone(String path) =>
      Uri.parse('https://127.0.0.1:${server.phonePort}$path');

  Map<String, Object?> pairBody([String? secret]) => {
    'version': 1,
    'secret': secret ?? server.pairing.code.split('-').last,
    'name': 'Phone',
    'platform': 'test',
  };

  Future<String> pair() async {
    final (status, body) = await send(
      'POST',
      onPhone('/pair'),
      body: pairBody(),
    );
    expect(status, 200);
    return (jsonDecode(body) as Map)['token'] as String;
  }

  /// A phone that says [name]. With [token] it paired before.
  Future<(WebSocket, Stream<dynamic>)> connectPhone(
    String token, {
    String name = 'Phone',
    String appRun = 'run',
  }) async {
    final phone = await WebSocket.connect(
      onPhone('/live').replace(scheme: 'wss').toString(),
      headers: {
        'authorization': 'Bearer $token',
        'x-name': name,
        'x-app-run': appRun,
      },
      customClient: client,
    );
    addTearDown(phone.close);
    phone.add('{"t":"state","control":true,"pause":{},"rules":[]}');
    return (phone, phone.asBroadcastStream());
  }

  Future<(WebSocket, List<Map<String, dynamic>>)> connectPage() async {
    final page = await WebSocket.connect(
      onPage('/api/live').replace(scheme: 'ws').toString(),
      headers: {'origin': 'http://127.0.0.1:${server.pagePort}'},
    );
    addTearDown(page.close);
    final messages = <Map<String, dynamic>>[];
    page.listen(
      (message) => messages.add(jsonDecode('$message') as Map<String, dynamic>),
    );
    return (page, messages);
  }

  List<Object?> sourceNames(List<Map<String, dynamic>> messages) => [
    for (final source
        in messages.lastWhere((message) => message['t'] == 'sources')['items']
            as List)
      (source as Map)['name'],
  ];

  Map<String, dynamic>? resultOf(List<Map<String, dynamic>> messages) =>
      messages.where((message) => message['t'] == 'result').firstOrNull;

  Uint8List requestFrame(
    int number, {
    String t = 'request',
    String response = 'null',
    bool onPhone = false,
  }) => utf8.encode(
    '${jsonEncode({
      't': t,
      'number': number,
      'summary': {
        if (onPhone) 'onPhone': ['responseBody'],
      },
    })}\nnull\nnull\nnull\nnull\nnull\n$response',
  );

  test('says what it can do when a phone connects', () async {
    final (phone, _) = await connectPhone(await pair());
    await phone.close();
    final (_, messages) = await connectPhone(await pair());
    final hello = jsonDecode('${await messages.first}') as Map;
    expect(hello['watched'], isFalse);
    expect(hello['bodies'], isTrue);
    expect(hello['zlib'], isTrue);
  });

  group('when a phone comes back before its old connection ended', () {
    late String token;
    late Stream<dynamic> messages;
    late WebSocket page;
    late List<Map<String, dynamic>> shown;

    setUp(() async {
      token = await pair();
      final (phone, first) = await connectPhone(token);
      (page, shown) = await connectPage();
      messages = first;
      phone.add(requestFrame(1, onPhone: true));
      await until(() => '$shown'.contains('onPhone: [responseBody]'));
    });

    test('a command that was lost is answered', () async {
      page.add('{"t":"send","id":1,"command":"c"}');
      await messages.firstWhere((message) => '$message'.contains('"send"'));
      await connectPhone(token);
      await until(() => resultOf(shown) != null);
      expect(resultOf(shown)!['error'], contains('disconnected before'));
    });

    test('a body is asked for again', () async {
      final opened = send('GET', onPage('/api/requests/1'));
      await messages.firstWhere((message) => '$message'.contains('"body"'));
      final (phone, second) = await connectPhone(token);
      await second.firstWhere((message) => '$message'.contains('"body"'));
      phone.add(requestFrame(1, t: 'body', response: '"large"'));
      final (status, parts) = await opened;
      expect(status, 200);
      expect(parts, endsWith('"large"'));
    });

    test('only the body that a page waits for is asked for again', () async {
      server.bodyTimeout = const Duration(milliseconds: 50);
      expect((await send('GET', onPage('/api/requests/1'))).$1, 504);
      server.bodyTimeout = const Duration(seconds: 20);
      final (phone, second) = await connectPhone(token);
      final asked = <String>[];
      second.listen((message) {
        if ('$message'.contains('"body"')) asked.add('$message');
      });
      phone.add(requestFrame(2));
      await until(() => '$shown'.contains('id: 2'));
      expect(asked, isEmpty);

      final opened = send('GET', onPage('/api/requests/1'));
      await until(() => asked.length == 1);
      phone.add(requestFrame(1, t: 'body', response: '"large"'));
      expect((await opened).$2, endsWith('"large"'));
    });

    test('a body of the app before its restart is gone', () async {
      final opened = send('GET', onPage('/api/requests/1'));
      await messages.firstWhere((message) => '$message'.contains('"body"'));
      await connectPhone(token, appRun: 'other');
      expect((await opened).$1, 410);
    });
  });

  test('stopping while a page waits for the phone is quiet', () async {
    final (phone, messages) = await connectPhone(await pair());
    final (page, shown) = await connectPage();
    phone.add(requestFrame(1));
    await until(() => '$shown'.contains('entries'));
    page.add('{"t":"send","id":1,"command":"c"}');
    await messages.firstWhere((message) => '$message'.contains('"send"'));
    await server.close();
    // The phone leaves after the page.
    await phone.close();
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });

  test(
    'phones with the same name stay apart, also in a saved session',
    () async {
      final (_, shown) = await connectPage();
      for (var i = 0; i < 2; i++) {
        final (phone, _) = await connectPhone(await pair(), name: 'Ada');
        phone.add(requestFrame(1));
        await until(() => '$shown'.contains('id: ${i + 1}, source'));
        phone.add('{"t":"bye"}');
        await phone.close();
        await until(
          () => !'${shown.lastWhere((message) => message['t'] == 'sources')}'
              .contains('isPhone'),
        );
      }
      expect(sourceNames(shown), ['Ada', 'Ada 2']);

      Future<void> reopen() async {
        final saved = await send('GET', onPage('/api/session'));
        final request = await client.postUrl(onPage('/api/session'));
        request.write(saved.$2);
        expect((await request.close()).statusCode, 200);
      }

      await reopen();
      await until(() => sourceNames(shown).length == 4);
      expect(sourceNames(shown).skip(2), ['Ada (opened)', 'Ada 2 (opened)']);
      await reopen();
      await until(() => sourceNames(shown).length == 8);
      expect(sourceNames(shown).skip(4), [
        'Ada (opened) 2',
        'Ada 2 (opened) 2',
        'Ada (opened) 3',
        'Ada 2 (opened) 3',
      ]);
    },
  );

  test('a phone that pairs again keeps its name and its requests', () async {
    final token = await pair();
    final (phone, _) = await connectPhone(token);
    final (_, shown) = await connectPage();
    phone.add(requestFrame(1));
    await until(() => '$shown'.contains('id: 1, source'));
    final (status, _) = await send(
      'POST',
      onPhone('/pair'),
      body: {...pairBody(), 'previous': token},
    );
    expect(status, 200);
    await until(() => '${shown.last}'.contains('known'));
    expect(sourceNames(shown), ['Phone']);
  });

  test('a number that would be rounded is refused, others are not', () async {
    final (phone, messages) = await connectPhone(await pair());
    final (page, shown) = await connectPage();
    phone.add(requestFrame(1));
    await until(() => '$shown'.contains('id: 1, source'));
    void edit(String json) => page.add(
      jsonEncode({
        't': 'send',
        'id': 1,
        'command': 'c',
        'edits': {'requestBody': json},
      }),
    );
    edit('{"n": [-12345678901234567890]}');
    await until(() => resultOf(shown) != null);
    expect(resultOf(shown)!['error'], contains('-12345678901234567890'));
    edit(r'{"n":9223372036854775807,"t":"\"12345678901234567890","d":1.5e30}');
    final sent = await messages.firstWhere(
      (message) => '$message'.contains('"send"'),
    );
    expect(sent, contains('9223372036854775807'));
  });

  group('page', () {
    test('is served with headers that keep it local', () async {
      final request = await client.getUrl(server.pageUrl);
      final response = await request.close();
      expect(await utf8.decodeStream(response), 'the page');
      final policy = response.headers.value('content-security-policy')!;
      expect(policy, contains("default-src 'none'"));
      expect(policy, contains("frame-ancestors 'none'"));
      expect(policy, isNot(contains('https:')));
      // Nothing inside the HTML or made at run time, and no HTML from text.
      expect(policy, contains("script-src 'self';"));
      expect(policy, contains("style-src 'self';"));
      expect(policy, isNot(contains('unsafe')));
      expect(policy, isNot(contains('blob:')));
      expect(policy, contains("require-trusted-types-for 'script'"));
      expect(response.headers.value('x-content-type-options'), 'nosniff');
      expect(response.headers.value('access-control-allow-origin'), isNull);
    });

    test('files have the type the browser needs with nosniff', () async {
      final types = {
        'index.html': 'text/html; charset=utf-8',
        'assets/index.js': 'text/javascript; charset=utf-8',
        'assets/index.css': 'text/css; charset=utf-8',
        'fonts/Roboto-Regular.ttf': 'font/ttf',
        'licenses.txt': 'text/plain; charset=utf-8',
      };
      for (final path in types.keys.skip(1)) {
        File('${page.path}/$path')
          ..createSync(recursive: true)
          ..writeAsStringSync(path);
      }
      // Lists the files when it starts.
      final server = await ViewerServer.start(
        phoneHost: InternetAddress.loopbackIPv4,
        page: page,
        computerName: 'Computer',
      );
      try {
        for (final MapEntry(key: path, value: type) in types.entries) {
          final request = await client.getUrl(
            server.pageUrl.replace(path: '/$path'),
          );
          final response = await request.close();
          await response.drain<void>();
          expect(response.statusCode, 200, reason: path);
          expect(response.headers.value('content-type'), type, reason: path);
        }
      } finally {
        await server.close();
      }
    });

    test('refuses other Host and Origin headers', () async {
      final port = server.pagePort;
      expect(
        (await send(
          'GET',
          onPage('/'),
          headers: {'host': 'evil.example:$port'},
        )).$1,
        403,
      );
      for (final origin in [
        'http://evil.example',
        'https://127.0.0.1:$port',
        'http://127.0.0.1:${port + 1}',
        'null',
      ]) {
        for (final path in ['/', '/api/session', '/api/live']) {
          expect(
            (await send('GET', onPage(path), headers: {'origin': origin})).$1,
            403,
            reason: '$origin $path',
          );
        }
      }
      expect(
        (await send(
          'GET',
          onPage('/api/session'),
          headers: {'origin': 'http://localhost:$port'},
        )).$1,
        200,
      );
    });

    test('the API needs the key', () async {
      for (final (method, path) in [
        ('GET', '/api/session'),
        ('POST', '/api/session'),
        ('GET', '/api/requests/1'),
        ('GET', '/api/live'),
      ]) {
        expect((await send(method, onPage(path, withKey: false))).$1, 401);
      }
    });

    test('a live connection needs an Origin', () async {
      expect((await send('GET', onPage('/api/live'))).$1, 404);
      final url = onPage('/api/live').replace(scheme: 'ws').toString();
      final socket = await WebSocket.connect(
        url,
        headers: {'origin': 'http://127.0.0.1:${server.pagePort}'},
      );
      await socket.close();
    });

    test('serves nothing outside its folder', () async {
      for (final path in ['/../pubspec.yaml', '/%2e%2e/x', '/missing.js']) {
        expect(
          (await send('GET', server.pageUrl.resolve(path))).$1,
          isIn([404, 400]),
        );
      }
    });

    test('listens on this computer only', () async {
      final addresses = await NetworkInterface.list();
      for (final address
          in addresses
              .expand((interface) => interface.addresses)
              .where((address) => address.type == InternetAddressType.IPv4)) {
        await expectLater(
          Socket.connect(
            address,
            server.pagePort,
            timeout: const Duration(seconds: 2),
          ),
          throwsA(isA<SocketException>()),
          reason: address.address,
        );
      }
    });
  });

  group('memory', () {
    late File file;
    setUp(() => file = File('${page.path}/settings/viewer/phones.json'));

    KnownPhone phone(int number) => KnownPhone(
      id: 'id$number',
      name: 'Phone $number',
      platform: 'test',
      token: 'token$number',
    );

    test('keeps the key and the phones in a private place', () {
      final first = Memory.open(file)..add(phone(1));
      expect(first.error, isNull);
      final second = Memory.open(file);
      expect(second.certificate.fingerprint, first.certificate.fingerprint);
      expect(second.phones.single.token, 'token1');
      expect(second.phones.single.name, 'Phone 1');
      if (!Platform.isWindows) {
        expect(file.parent.statSync().mode & 0x1ff, 0x1c0); // 700
      }
      second.remove(second.phones.single);
      expect(Memory.open(file).phones, isEmpty);
    });

    test('forgets the phone that was away longest when it is full', () {
      final memory = Memory.open(file);
      for (var i = 0; i < 100; i++) {
        memory.add(phone(i));
      }
      memory
        ..add(memory.phones.first)
        ..add(phone(100));
      expect(memory.phones, hasLength(100));
      expect(memory.phones.map((phone) => phone.name), contains('Phone 0'));
      expect(
        memory.phones.map((phone) => phone.name),
        isNot(contains('Phone 1')),
      );
    });

    test('a file that can not be read is never replaced', () {
      Memory.open(file).add(phone(1));
      final whole = file.readAsStringSync();
      for (final text in ['{"key": ', '{}', '[]']) {
        file.writeAsStringSync(text);
        final memory = Memory.open(file)..add(phone(2));
        expect(memory.error, contains('--forget-phones'));
        // The error of a JSON decoder shows a part of the file, and so the key.
        expect(memory.error, isNot(contains('{')));
        expect(file.readAsStringSync(), text);
      }
      if (!Platform.isWindows) {
        file.writeAsStringSync(whole);
        Process.runSync('chmod', ['000', file.path]);
        final memory = Memory.open(file)..add(phone(2));
        expect(memory.error, isNotNull);
        Process.runSync('chmod', ['600', file.path]);
        expect(file.readAsStringSync(), whole);
      }
    });

    test('a running viewer does not bring back what another one forgot', () {
      final running = Memory.open(file)..add(phone(1));
      final next = Memory.open(file, forgetsAll: true);
      expect(next.phones, isEmpty);
      expect(next.error, isNull);
      running.add(phone(2));
      expect(running.error, contains('another viewer'));
      next.add(phone(3));
      final saved = Memory.open(file);
      expect(saved.certificate.fingerprint, next.certificate.fingerprint);
      expect(saved.phones.map((phone) => phone.name), ['Phone 3']);
      // A damaged file can be replaced too.
      file.writeAsStringSync('{');
      expect(Memory.open(file, forgetsAll: true).error, isNull);
      expect(Memory.open(file).error, isNull);
    });

    test('starts again when the file is damaged or can not be written', () {
      final old = Memory.open(file)..add(phone(1));
      file.writeAsStringSync('{"key": ');
      final memory = Memory.open(file);
      expect(memory.phones, isEmpty);
      expect(
        memory.certificate.fingerprint,
        isNot(old.certificate.fingerprint),
      );

      // A file where the folder should be.
      final blocked = Memory.open(File('${file.path}/phones.json'));
      expect(blocked.error, isNotNull);
    });
  });

  group('phone', () {
    test('gets nothing without pairing', () async {
      expect((await send('GET', onPhone('/live'))).$1, 401);
      expect(
        (await send(
          'GET',
          onPhone('/live'),
          headers: {'authorization': 'Bearer guess'},
        )).$1,
        401,
      );
      for (final path in ['/', '/index.html', '/api/session']) {
        expect((await send('GET', onPhone(path))).$1, 404);
      }
    });

    test('a browser is refused', () async {
      expect(
        (await send(
          'POST',
          onPhone('/pair'),
          headers: {'origin': 'https://evil.example'},
          body: pairBody(),
        )).$1,
        403,
      );
    });

    test('plain HTTP is refused', () async {
      await expectLater(
        send(
          'POST',
          onPhone('/pair').replace(scheme: 'http'),
          body: pairBody(),
        ),
        throwsA(isA<IOException>()),
      );
    });

    test('five wrong codes lock pairing until a new code is made', () async {
      final right = server.pairing.code.split('-').last;
      final wrong = right == '0000' ? '1111' : '0000';
      for (var i = 0; i < 5; i++) {
        expect(
          (await send('POST', onPhone('/pair'), body: pairBody(wrong))).$1,
          403,
        );
      }
      final (status, body) = await send(
        'POST',
        onPhone('/pair'),
        body: pairBody(right),
      );
      expect(status, 403);
      expect(body, contains('Too many wrong codes'));
      server.renewCode();
      await pair();
    });

    test('bad and huge pairing requests are refused', () async {
      expect((await send('POST', onPhone('/pair'), body: 'text')).$1, 400);
      expect(
        (await send('POST', onPhone('/pair'), body: {'version': 99})).$1,
        426,
      );
      // The viewer stops reading, so the connection may end without an answer.
      final status = await send(
        'POST',
        onPhone('/pair'),
        body: {...pairBody(), 'name': 'x' * 10000},
      ).then((answer) => answer.$1, onError: (_) => 400);
      expect(status, 400);
    });

    test('rubbish from a paired phone does not stop the viewer', () async {
      final socket = await WebSocket.connect(
        onPhone('/live').replace(scheme: 'wss').toString(),
        headers: {'authorization': 'Bearer ${await pair()}'},
        customClient: client,
      );
      socket
        ..add('not json')
        ..add('{"t":"state"}')
        ..add(Uint8List(100))
        ..add(utf8.encode('{"t":"request"}\n1\n2\n3\n4\n5\n6'))
        ..add(
          utf8.encode(
            '{"t":"request","number":1,"summary":{"method":7,"url":[]}}\n1\n2\n3\n4\n5\n6',
          ),
        );
      expect(
        await socket.firstWhere((message) => !'$message'.contains('hello')),
        '{"t":"received","number":1}',
      );
      final (status, parts) = await send('GET', onPage('/api/requests/1'));
      expect((status, parts), (200, '1\n2\n3\n4\n5\n6'));
      await socket.close();
    });
  });

  group('a body that stayed on the phone', () {
    late WebSocket phone;
    late Stream<dynamic> messages;

    setUp(() async {
      phone = await WebSocket.connect(
        onPhone('/live').replace(scheme: 'wss').toString(),
        headers: {'authorization': 'Bearer ${await pair()}'},
        customClient: client,
      );
      messages = phone.asBroadcastStream();
    });

    tearDown(() => phone.close());

    Uint8List frame(String t, int number, String last, {bool onPhone = true}) =>
        utf8.encode(
          '${jsonEncode({
            't': t,
            'number': number,
            'summary': {
              if (onPhone) 'onPhone': ['responseBody'],
            },
          })}\n{"a":"b"}\nnull\nnull\nnull\nnull\n$last',
        );

    Future<(int, String)> open(int id) =>
        send('GET', onPage('/api/requests/$id'));

    test('is asked for once and kept', () async {
      final asked = messages
          .where((message) => '$message'.contains('"body"'))
          .toList();
      phone.add(frame('request', 1, 'null'));
      await messages.firstWhere((message) => '$message'.contains('received'));
      final first = open(1), second = open(1);
      await messages.firstWhere((message) => '$message'.contains('"body"'));
      phone.add(frame('body', 1, '"large"'));
      final whole = (200, '{"a":"b"}\nnull\nnull\nnull\nnull\n"large"');
      expect(await first, whole);
      expect(await second, whole);
      expect(await open(1), whole);
      await phone.close();
      expect(await asked, ['{"t":"body","number":1}']);
      // The viewer kept it.
      expect(await open(1), whole);
    });

    test(
      'is gone when the phone does not have it, or does not answer',
      () async {
        server.bodyTimeout = const Duration(milliseconds: 100);
        phone
          ..add(frame('request', 1, 'null'))
          ..add(frame('request', 2, 'null'));
        await messages.firstWhere(
          (message) => '$message'.contains('"number":2'),
        );
        final gone = (410, '{"a":"b"}\nnull\nnull\nnull\nnull\nnull');
        final missing = open(1);
        await messages.firstWhere((message) => '$message'.contains('"body"'));
        phone.add('{"t":"body","number":1,"missing":true}');
        expect(await missing, gone);
        // No answer in time.
        expect(await open(2), (504, gone.$2));
        await phone.close();
        expect(await open(2), gone);
      },
    );

    test(
      'a packed frame is unpacked, one that unpacks to too much is not',
      () async {
        Uint8List packed(List<int> bytes) =>
            Uint8List.fromList([0, ...ZLibEncoder(level: 1).convert(bytes)]);
        final received = messages
            .where((message) => '$message'.contains('received'))
            .take(2)
            .toList();
        phone
          ..add(packed(frame('request', 1, '"packed"', onPhone: false)))
          ..add(packed(frame('request', 2, '"${'x' * (101 * 1024 * 1024)}"')))
          ..add(packed(frame('request', 3, '"small"', onPhone: false)));
        expect(await received, [
          '{"t":"received","number":1}',
          '{"t":"received","number":3}',
        ]);
        expect(await open(1), (
          200,
          '{"a":"b"}\nnull\nnull\nnull\nnull\n"packed"',
        ));
        // Ids count what the viewer kept: 2 is the third frame.
        expect((await open(2)).$2, endsWith("\"small\""));
        expect((await open(3)).$1, 404);
      },
    );

    test('that comes too late is kept, and not asked for twice', () async {
      server.bodyTimeout = const Duration(milliseconds: 100);
      final asked = messages
          .where((message) => '$message'.contains('"body"'))
          .toList();
      phone.add(frame('request', 1, 'null'));
      await messages.firstWhere((message) => '$message'.contains('received'));
      expect((await open(1)).$1, 504);
      final again = open(1);
      phone.add(frame('body', 1, '"late"'));
      expect(await again, (200, '{"a":"b"}\nnull\nnull\nnull\nnull\n"late"'));

      phone.add(frame('request', 2, 'null'));
      await messages.firstWhere((message) => '$message'.contains('received'));
      expect((await open(2)).$1, 504);
      phone
        ..add(frame('body', 2, '"later"'))
        ..add(frame('request', 3, 'null'));
      await messages.firstWhere((message) => '$message'.contains('received'));
      expect((await open(2)).$1, 200);
      await phone.close();
      expect(await asked, hasLength(2));
    });

    test('is asked for one at a time', () async {
      final asked = <String>[];
      messages.listen((message) {
        if ('$message'.contains('"body"')) asked.add('$message');
      });
      for (var number = 1; number <= 3; number++) {
        phone.add(frame('request', number, 'null'));
      }
      await messages.firstWhere((message) => '$message'.contains('"number":3'));
      final opened = [for (var id = 1; id <= 3; id++) open(id)];
      for (var number = 1; number <= 3; number++) {
        await until(() => asked.length == number);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(asked, hasLength(number));
        phone.add(frame('body', number, '$number'));
      }
      expect(
        [for (final answer in await Future.wait(opened)) answer.$1],
        [200, 200, 200],
      );
    });

    test('is not asked for when all of it came', () async {
      final asked = messages
          .where((message) => '$message'.contains('"body"'))
          .toList();
      phone.add(frame('request', 1, '"all of it"', onPhone: false));
      await messages.firstWhere((message) => '$message'.contains('received'));
      expect(await open(1), (
        200,
        '{"a":"b"}\nnull\nnull\nnull\nnull\n"all of it"',
      ));
      await phone.close();
      expect(await asked, isEmpty);
    });
  });

  test(
    'the certificate is new every time and matches its fingerprint',
    () async {
      final other = ViewerCertificate.create();
      expect(
        server.pairing.code.replaceAll('-', ''),
        isNot(startsWith(other.fingerprint)),
      );
      final socket = await SecureSocket.connect(
        '127.0.0.1',
        server.phonePort,
        onBadCertificate: (_) => true,
      );
      expect(
        server.pairing.code.replaceAll('-', ''),
        startsWith(
          ViewerCertificate.fingerprintOf(
            Uint8List.fromList(socket.peerCertificate!.der),
          ),
        ),
      );
      socket.destroy();
    },
  );

  test('the command says when it could not forget the phones', () async {
    final home = Directory.systemTemp.createTempSync('viewer');
    Process.runSync('chmod', ['000', home.path]);
    addTearDown(() {
      Process.runSync('chmod', ['700', home.path]);
      home.deleteSync(recursive: true);
    });
    final command = await Process.start(
      Platform.resolvedExecutable,
      ['bin/requests_inspector_viewer.dart', '--forget-phones'],
      environment: {'HOME': home.path, 'XDG_CONFIG_HOME': ''},
    );
    addTearDown(command.kill);
    final errors = command.stderr.transform(utf8.decoder).join();
    expect(
      await command.stdout.transform(utf8.decoder).join(),
      isNot(contains('forgotten')),
    );
    expect(await errors, contains('could not be forgotten'));
    expect(await command.exitCode, 70);
  }, testOn: '!windows');

  test('a letter that is not UTF-8 does not stop the command', () async {
    final typed = Stream.fromIterable([
      [0xe9, 10],
      utf8.encode('q\n'),
    ]);
    expect(await linesOf(typed).toList(), ['\ufffd', 'q']);
  });

  test('names can not change the terminal or the page', () {
    expect(ViewerServer.cleanName('\x1b[31mred\x07\u202e', 'x'), '[31mred');
    expect(
      ViewerServer.cleanName('Ada\u2067 phone\u2069\u061c', 'x'),
      'Ada phone',
    );
    expect(ViewerServer.cleanName('a' * 100, 'x'), hasLength(40));
    // Never half a character.
    expect(ViewerServer.cleanName('a${'😀' * 20}', 'x'), 'a${'😀' * 20}');
    expect(ViewerServer.cleanName('😀' * 50, 'x'), '😀' * 40);
    expect(ViewerServer.cleanName(' \n', 'fallback'), 'fallback');
    expect(ViewerServer.cleanName(5, 'fallback'), 'fallback');
  });

  test('a summary names the binary parts only when the phone did', () {
    expect(cleanSummary({}), isNot(contains('binary')));
    expect(cleanSummary({'binary': 'requestBody'}), isNot(contains('binary')));
    expect(
      cleanSummary({
        'binary': ['requestBody', 'other', 1],
      })['binary'],
      ['requestBody'],
    );
  });

  group('store', () {
    Entry entry(int id, [int size = 10]) =>
        Entry(id: id, source: 's', summary: const {}, parts: Uint8List(size));

    test('makes room by removing the oldest', () {
      final store = Store(maxEntries: 2, maxBytes: 100);
      expect(store.add(entry(1)), isEmpty);
      expect(store.add(entry(2)), isEmpty);
      expect(store.add(entry(3)), [1]);
      expect(store.add(entry(4, 95)), [2, 3]);
      // One large request is still shown.
      expect(store.add(entry(5, 500)), [4]);
      expect(store.entries.single.id, 5);
    });

    test('a session survives saving and opening, with exact numbers', () async {
      const parts =
          '{"a":"b"}\nnull\n{"id":12345678901234567890}\nnull\n{"c":["d"]}\n'
          '{"id":9007199254740993,"text":"line\\nbreak ü 漢"}';
      final saved = SessionFile.write([
        Entry(
          id: 1,
          source: 'phone-1',
          summary: cleanSummary({
            'method': 'GET',
            'url': 'https://example.com',
            'viewOnly': null,
          })..['againOf'] = 7,
          parts: utf8.encode(parts),
        ),
      ], (_) => 'My phone');
      final opened = await SessionFile.read(
        Stream.fromIterable(saved)
            .transform(utf8.decoder)
            .transform(const LineSplitter()),
      ).single;
      expect(opened.source, 'My phone');
      expect(opened.id, 1);
      expect(opened.againOf, 7);
      expect(opened.summary['url'], 'https://example.com');
      expect(opened.summary['viewOnly'], 'session');
      expect(utf8.decode(opened.parts), contains('9007199254740993'));
      expect(utf8.decode(opened.parts), contains('line\\nbreak ü 漢'));
    });

    test('other files are refused', () {
      for (final lines in [
        <String>[],
        ['{"log":{}}'],
        ['[]'],
        ['{"format":"requests_inspector_session","version":2}'],
        ['{"format":"requests_inspector_session","version":1}', '{}'],
      ]) {
        expect(
          SessionFile.read(Stream.fromIterable(lines)).toList(),
          throwsFormatException,
        );
      }
    });
  });

  test('the QR code has its three corner squares', () {
    final rows = qrRows('${server.pairingLink('192.168.1.5')}');
    expect(rows.first, startsWith('1111111'));
    expect(rows.first, endsWith('1111111'));
    expect(rows.last, startsWith('1111111'));
    expect(rows.every((row) => row.length == rows.length), isTrue);
    expect(qrText(rows).split('\n').length, greaterThan(rows.length ~/ 2));
  });
}

Future<void> until(bool Function() test) async {
  final watch = Stopwatch()..start();
  while (!test()) {
    if (watch.elapsed > const Duration(seconds: 10)) fail('Timed out');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
