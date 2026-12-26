import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart' as gql;
import 'package:material_ui/material_ui.dart'
    show Icons, MaterialApp, Scrollable, SizedBox, Text, TextField;
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/live_viewer/captured_request.dart';
import 'package:requests_inspector_plus/src/live_viewer/live_viewer_panel.dart';
import 'package:requests_inspector_viewer/src/memory.dart';
import 'package:requests_inspector_viewer/src/pairing.dart';
import 'package:requests_inspector_viewer/src/store.dart'
    show splitFrame, unpackFrame;
import 'package:requests_inspector_viewer/src/viewer_server.dart';

import 'support.dart';

const secret = 'Bearer real-secret-value';

Matcher refused(String text) => throwsA(
  isA<LiveViewerException>().having(
    (e) => e.message,
    'message',
    contains(text),
  ),
);

Matcher dioError(DioExceptionType type) =>
    throwsA(isA<DioException>().having((e) => e.type, 'type', type));

LiveViewer pairedViewer(File file, {bool remembersControl = true}) =>
    LiveViewer(
      isAllowed: true,
      onSentAgain: (_) {},
      pairingFile: file,
      remembersControl: remembersControl,
    );

RequestDetails got(String path, Object? body) => RequestDetails(
  requestMethod: RequestMethod.GET,
  url: 'https://example.com/$path',
  responseBody: body,
);

const app = RequestsInspector(
  enabled: true,
  child: MaterialApp(home: Text('The app')),
);

/// The real phone code, the real server and real encryption. Only the browser
/// is replaced.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestApi api;
  late ViewerServer server;
  late Network network;
  late TestPage page;
  late DateTime now;
  late InspectorController inspector;
  late LiveViewer phone;
  late Dio dio;

  Future<ViewerServer> startServer([Memory? memory]) => ViewerServer.start(
    phoneHost: InternetAddress.loopbackIPv4,
    memory: memory,
    computerName: 'Test computer',
    createPairing: (fingerprint) => Pairing(fingerprint, now: () => now),
  );

  InspectorController newInspector() =>
      InspectorController(enabled: true, showInspectorOn: ShowInspectorOn.None);

  setUp(() async {
    // The test binding answers every request with 400.
    HttpOverrides.global = null;
    now = DateTime.now();
    api = await TestApi.start();
    server = await startServer();
    network = await Network.start(server.phonePort);
    page = await TestPage.open(server);
    inspector = newInspector();
    phone = inspector.liveViewer;
    dio = Dio(BaseOptions(baseUrl: api.url, headers: {'Authorization': secret}))
      ..interceptors.add(
        RequestsInspectorInterceptor(masker: SensitiveDataMasker()),
      );
  });

  tearDown(() async {
    inspector.dispose();
    await page.close();
    await network.close();
    await server.close();
    await api.close();
  });

  Future<void> connect([LiveViewer? viewer, String name = 'Phone']) =>
      (viewer ?? phone).connect(
        address: '127.0.0.1:${network.port}',
        code: server.pairing.code,
        phoneName: name,
      );

  Future<void> allowControl([LiveViewer? viewer, String name = 'Phone']) async {
    (viewer ?? phone).allowsControl = true;
    await until(() => page.source(name)['control'] == true);
  }

  Future<void> start() async {
    await connect();
    await allowControl();
  }

  Future<void> pause(Map<String, dynamic> settings) async {
    final error = await page.command({
      't': 'pause',
      'source': page.source('Phone')['id'],
      'settings': settings,
    });
    expect(error, isNull);
    await until(
      () =>
          (page.source('Phone')['pause'] as Map)['requests'] ==
              (settings['requests'] ?? false) &&
          (page.source('Phone')['pause'] as Map)['responses'] ==
              (settings['responses'] ?? false),
    );
  }

  Future<String?> setRules(
    List<Map<String, dynamic>> rules, [
    String name = 'Phone',
  ]) => page.command({
    't': 'rules',
    'source': page.source(name)['id'],
    'items': rules,
  });

  File newPairingFile() {
    final folder = Directory.systemTemp.createTempSync('pairing');
    addTearDown(() => folder.deleteSync(recursive: true));
    return File('${folder.path}/pairing.json');
  }

  RequestDetails details(int number) => RequestDetails(
    requestMethod: RequestMethod.GET,
    url: 'https://example.com/$number',
    statusCode: 200,
  );

  /// Like a request of the interceptor, which can be sent again.
  RequestDetails exchange(String url) =>
      CapturedRequest(method: 'GET', url: url).show(statusCode: 200);

  List<String> urls() => [
    for (final entry in page.entries.values) entry['url'] as String,
  ];

  group('connecting', () {
    test('a long query is in the list, only a very long one is cut', () async {
      await connect();
      await dio.get('/a?q=${'x' * 600}&page=2');
      await dio.get('/b?q=${'x' * 9000}&page=2');
      await until(() => page.entries.length == 2);
      final [long, veryLong] = [
        for (final entry in page.entries.values) entry['query'] as String,
      ];
      expect(long, endsWith('&page=2'));
      expect(veryLong, 'q=${'x' * 7998}…');
    });

    test(
      'a request in the app appears on the computer with its details',
      () async {
        await connect();
        expect(phone.isConnected, isTrue);
        expect(phone.computerName, 'Test computer');
        await dio.post('/users?page=2', data: {'name': 'Ada', 'password': 'x'});
        await until(() => page.entries.isNotEmpty);

        final entry = page.entries.values.single;
        expect(entry['method'], 'POST');
        expect(entry['url'], '${api.url}/users');
        expect(entry['status'], 200);
        expect(entry['source'], page.source('Phone')['id']);
        expect(entry['responseSize'], greaterThan(10));
        final [headers, query, body, _, answered, response] = await page.parts(
          entry['id'],
        );
        expect(headers['Authorization'], '***');
        expect(answered['content-type'].single, startsWith('application/json'));
        expect(answered['set-cookie'], '***');
        expect(query, {'page': '2'});
        expect(body, {'name': 'Ada', 'password': '***'});
        expect(response, {'ok': true, 'token': '***'});
        await until(() => phone.waitingCount == 0);
      },
    );

    test('nothing is kept or sent before pairing', () async {
      await dio.get('/before');
      expect(phone.waitingCount, 0);
      await connect();
      await dio.get('/after');
      await until(() => page.entries.isNotEmpty);
      expect(urls(), ['${api.url}/after']);
    });

    test('the code may be typed in small letters and without dashes', () async {
      await phone.connect(
        address: ' 127.0.0.1:${network.port} ',
        code: server.pairing.code.toLowerCase().replaceAll('-', ' '),
      );
      expect(phone.isConnected, isTrue);
    });

    test('the link of the QR code works', () async {
      await phone.connectWithLink(
        '${server.pairingLink('127.0.0.1').replace(port: network.port)}',
      );
      expect(phone.isConnected, isTrue);
    });

    test('a wrong code is refused and says how many tries are left', () async {
      final code = server.pairing.code;
      final wrong =
          code.substring(0, 20) +
          (code.substring(20) == '0000' ? '1111' : '0000');
      await expectLater(
        phone.connect(address: '127.0.0.1:${network.port}', code: wrong),
        refused('4 tries left'),
      );
      expect(phone.status, LiveViewerStatus.off);
      expect(page.sources, isEmpty);
    });

    test('an expired code is refused', () async {
      now = now.add(Pairing.lifetime);
      await expectLater(connect(), refused('expired'));
    });

    test('another computer gets nothing, not even a try of the code', () async {
      final other = await startServer();
      addTearDown(other.close);
      await expectLater(
        phone.connect(
          address: '127.0.0.1:${other.phonePort}',
          code: server.pairing.code,
        ),
        refused('does not match'),
      );
      expect(other.pairing.triesLeft, Pairing.maxWrongTries);
    });

    test(
      'is refused where the app did not allow it, as in a release build',
      () async {
        final viewer = LiveViewer(isAllowed: false, onSentAgain: (_) {});
        addTearDown(viewer.dispose);
        await expectLater(connect(viewer), throwsA(isA<LiveViewerException>()));
        expect(page.sources, isEmpty);
      },
    );

    test('bad addresses and codes are refused without a connection', () async {
      for (final (address, code) in [
        ('', server.pairing.code),
        ('http://127.0.0.1/path', server.pairing.code),
        ('user@127.0.0.1', server.pairing.code),
        ('127.0.0.1', '123'),
        ('127.0.0.1', '!' * 20),
      ]) {
        await expectLater(
          phone.connect(address: address, code: code),
          throwsA(isA<LiveViewerException>()),
        );
      }
    });

    test('both sides can end the connection, and it needs no code to come '
        'back', () async {
      await connect();
      phone.capture(details(1));
      await until(() => page.entries.length == 1);
      final id = page.source('Phone')['id'];
      await phone.disconnect();
      await until(() => page.source('Phone')['isPhone'] == null);
      expect(phone.status, LiveViewerStatus.off);

      // Nothing is kept for the computer meanwhile.
      phone.capture(details(2));
      expect(phone.waitingCount, 0);
      await phone.reconnect();
      phone.capture(details(3));
      await until(() => page.entries.length == 2);
      expect(urls().last, 'https://example.com/3');
      expect(page.sources, hasLength(1));
      expect(page.source('Phone')['id'], id);
      expect(page.source('Phone')['dropped'], 0);

      page.send({'t': 'removePhone', 'source': id});
      await until(() => phone.status == LiveViewerStatus.off);
      expect(phone.error, contains('ended on the computer'));
      await phone.reconnect();
      expect(phone.isConnected, isTrue);
    });

    test('an old request is not mixed up with one after a break', () async {
      await start();
      phone.capture(exchange('${api.url}/old'));
      await until(() => page.entries.length == 1);
      await phone.disconnect();
      await phone.reconnect();
      await allowControl();
      phone.capture(exchange('${api.url}/new'));
      await until(() => page.entries.length == 2);
      // Both have number 1 on the phone.
      expect(
        await page.command({'t': 'send', 'id': page.entries.keys.first}),
        contains('disconnected since'),
      );
      expect(api.received, isEmpty);
    });

    test('address and name can be changed without a code', () async {
      await connect();
      final moved = await Network.start(server.phonePort);
      addTearDown(moved.close);
      await phone.reconnect(
        address: '127.0.0.1:${moved.port}',
        phoneName: ' Ädas phone ',
      );
      await until(() => page.source('Ädas phone')['isOnline'] == true);
      expect(page.sources, hasLength(1));
      expect(phone.savedAddress, '127.0.0.1:${moved.port}');
      expect(phone.savedPhoneName, 'Ädas phone');

      // A wrong address replaces nothing.
      await moved.close();
      await expectLater(
        phone.reconnect(address: '127.0.0.1:1'),
        throwsA(isA<LiveViewerException>()),
      );
      expect(phone.status, LiveViewerStatus.off);
      expect(phone.savedAddress, '127.0.0.1:${moved.port}');
      await phone.reconnect(address: '127.0.0.1:${network.port}');
      expect(phone.isConnected, isTrue);
    });

    test('a new code does not make a second phone', () async {
      await connect();
      await connect();
      await until(() => page.source('Phone')['isOnline'] == true);
      expect(server.memory.phones, hasLength(1));
    });

    test('both sides can forget the other', () async {
      await connect();
      page.send({'t': 'forgetPhone', 'phone': server.memory.phones.single.id});
      await until(() => phone.status == LiveViewerStatus.off);
      expect(server.memory.phones, isEmpty);
      await expectLater(phone.reconnect(), throwsA(isA<LiveViewerException>()));
      expect(phone.canReconnect, isFalse);
      // Only the code is needed.
      expect(phone.savedAddress, '127.0.0.1:${network.port}');
      expect(phone.savedPhoneName, 'Phone');

      await connect();
      await phone.forget();
      expect(phone.savedAddress, isNull);
      await until(() => server.memory.phones.isEmpty);
    });

    test('a phone that is not connected is forgotten there too', () async {
      await connect();
      await phone.disconnect();
      await phone.forget();
      expect(phone.savedAddress, isNull);
      expect(phone.error, isNull);
      await until(() => server.memory.phones.isEmpty);
      await connect();
      expect(server.memory.phones, hasLength(1));

      await phone.disconnect();
      network.cut();
      await phone.forget();
      expect(phone.savedAddress, isNull);
      expect(phone.error, contains('Test computer still lists this phone'));
      expect(server.memory.phones, hasLength(1));
      network.restore();
      await connect();
      expect(phone.error, isNull);
    });

    test('a full viewer is not called unreachable', () async {
      await connect();
      await phone.disconnect();
      final client = HttpClient()..badCertificateCallback = ((_, _, _) => true);
      addTearDown(client.close);
      for (var i = 0; i < 50; i++) {
        final request = await client.postUrl(
          Uri.parse('https://127.0.0.1:${server.phonePort}/pair'),
        );
        request.write(
          jsonEncode({
            'version': 1,
            'secret': server.pairing.code.split('-').last,
          }),
        );
        await (await request.close()).drain<void>();
      }
      await expectLater(phone.reconnect(), refused('Too many phones'));
      expect(phone.canReconnect, isTrue);
    });
  });

  group('reconnecting', () {
    test('loses nothing and repeats nothing', () async {
      await connect();
      for (var i = 0; i < 20; i++) {
        phone.capture(details(i));
      }
      // In the middle of sending, so some are sent but not confirmed.
      await until(() => page.entries.isNotEmpty);
      network.cut();
      await until(() => phone.status == LiveViewerStatus.reconnecting);
      for (var i = 20; i < 40; i++) {
        phone.capture(details(i));
      }
      network.restore();
      await until(() => page.entries.length >= 40);
      await until(() => phone.waitingCount == 0);
      expect(urls(), [for (var i = 0; i < 40; i++) 'https://example.com/$i']);
      expect(page.source('Phone')['dropped'], 0);
    });

    test('a full queue drops the oldest and tells both sides', () async {
      final viewer = LiveViewer(
        isAllowed: true,
        onSentAgain: (_) {},
        maxQueueLength: 5,
      );
      addTearDown(viewer.dispose);
      await connect(viewer);
      viewer.capture(details(0));
      await until(() => page.entries.length == 1 && viewer.waitingCount == 0);
      network.cut();
      await until(() => viewer.status == LiveViewerStatus.reconnecting);
      for (var i = 1; i <= 12; i++) {
        viewer.capture(details(i));
      }
      expect(viewer.waitingCount, 5);
      expect(viewer.droppedCount, 7);
      network.restore();
      await until(() => page.entries.length == 6);
      expect(urls().skip(1), [
        for (var i = 8; i <= 12; i++) 'https://example.com/$i',
      ]);
      expect(page.source('Phone')['dropped'], 7);
    });

    test('only requests that are lost count as dropped', () async {
      final viewer = LiveViewer(
        isAllowed: true,
        onSentAgain: (_) {},
        maxQueueLength: 3,
      );
      addTearDown(viewer.dispose);
      await connect(viewer);
      viewer.capture(details(0));
      await until(() => page.entries.length == 1 && viewer.waitingCount == 0);

      // Sent, and the computer says so late.
      network.delayToPhone = const Duration(milliseconds: 800);
      for (var i = 1; i <= 6; i++) {
        viewer.capture(details(i));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await until(() => page.entries.length == 7);
      expect(viewer.waitingCount, 3);
      expect(viewer.droppedCount, 0);
      await until(() => viewer.waitingCount == 0);
      expect(viewer.droppedCount, 0);

      // Sent, but it never arrived.
      network
        ..delayToPhone = Duration.zero
        ..isSilent = true;
      for (var i = 7; i <= 12; i++) {
        viewer.capture(details(i));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      network.cut();
      await until(() => viewer.status == LiveViewerStatus.reconnecting);
      expect(viewer.droppedCount, 3);
      network.restore();
      await until(() => page.entries.length == 10);
      expect(page.source('Phone')['dropped'], 3);
    });

    test('a late answer of the connection before changes nothing', () async {
      await connect();
      network.delayToPhone = const Duration(milliseconds: 500);
      for (var i = 1; i <= 5; i++) {
        phone.capture(details(i));
      }
      await until(() => page.entries.length == 5);
      await connect();
      for (var i = 101; i <= 107; i++) {
        phone.capture(details(i));
      }
      await until(() => phone.waitingCount == 0);
      await until(() => page.entries.length == 12);
    });

    test('a viewer that was closed is found again without a code', () async {
      final folder = Directory.systemTemp.createTempSync('memory');
      addTearDown(() => folder.deleteSync(recursive: true));
      Memory memory() => Memory.open(File('${folder.path}/viewer/phones.json'));
      Future<void> replaceServer({required bool tellsPhones}) async {
        final next = await startServer(memory());
        if (tellsPhones) await server.close();
        network
          ..cut()
          ..restore(target: next.phonePort);
        if (!tellsPhones) await server.close();
        await page.close();
        server = next;
        page = await TestPage.open(server);
      }

      await replaceServer(tellsPhones: true);
      await connect();
      for (final tellsPhones in [true, false]) {
        await allowControl();
        expect(
          await setRules([
            {
              'id': 'a',
              'type': 'slow',
              'isOn': true,
              'milliseconds': 1,
              'match': {'address': '*'},
            },
          ]),
          isNull,
        );
        phone.capture(details(1));
        await until(() => page.entries.length == 1 && phone.waitingCount == 0);

        await replaceServer(tellsPhones: tellsPhones);
        await until(() => !phone.isConnected);
        expect(phone.isWaitingForViewer, tellsPhones);
        phone.capture(details(2));
        await until(() => page.entries.length == 1);
        expect(urls(), ['https://example.com/2']);
        expect(page.source('Phone')['dropped'], 0);
        // What the person allowed was for the viewer before.
        await until(() => !phone.allowsControl);
        expect(phone.activeRules, isEmpty);
        expect(phone.rulesNotice, contains('real server again'));
        await until(() => page.source('Phone')['control'] == false);
        phone.dismissRulesNotice();
      }
    });

    test('a viewer with another key gets nothing', () async {
      await connect();
      final other = await startServer();
      addTearDown(other.close);
      network
        ..cut()
        ..restore(target: other.phonePort);
      phone.capture(details(1));
      await until(() => phone.status == LiveViewerStatus.off);
      expect(phone.error, contains('new key'));
      expect(phone.waitingCount, 0);

      // It was only another computer with the same address.
      network
        ..cut()
        ..restore(target: server.phonePort);
      await phone.reconnect();
      expect(phone.isConnected, isTrue);
    });

    test(
      'the pairing survives a restart, control does not in release',
      () async {
        final file = newPairingFile();
        LiveViewer start() => pairedViewer(file, remembersControl: false);

        final first = start();
        await connect(first);
        await allowControl(first);
        first.capture(exchange('https://example.com/1'));
        await until(() => page.entries.length == 1 && first.waitingCount == 0);
        first.dispose();
        await until(() => page.source('Phone')['isOnline'] == false);

        final second = start();
        await until(() => second.isConnected);
        expect(second.allowsControl, isFalse);
        second.capture(details(2));
        await until(() => page.entries.length == 2);

        second.allowsControl = true;
        await until(() => page.source('Phone')['control'] == true);
        expect(
          await page.command({'t': 'send', 'id': page.entries.keys.first}),
          contains('restarted'),
        );

        // Disconnected stays disconnected, but still needs no code.
        await second.disconnect();
        second.dispose();
        final third = start();
        await until(() => third.canReconnect);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(third.status, LiveViewerStatus.off);
        await third.reconnect();
        expect(third.isConnected, isTrue);

        await third.forget();
        third.dispose();
        await until(() => !file.existsSync());
      },
    );

    test('in a debug build control survives a restart until it ends', () async {
      final file = newPairingFile();
      LiveViewer start() => pairedViewer(file);
      Map<String, dynamic> saved() =>
          jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      var viewer = start();
      addTearDown(() => viewer.dispose());
      Future<void> restart() async {
        viewer.dispose();
        await until(() => page.source('Phone')['isOnline'] == false);
        viewer = start();
        await until(() => viewer.isConnected);
      }

      await connect(viewer);
      // A file of an older version has no `control`.
      expect(saved().remove('control'), isFalse);
      file.writeAsStringSync(jsonEncode(saved()..remove('control')));
      await restart();
      expect(viewer.allowsControl, isFalse);

      await allowControl(viewer);
      await pause({'requests': true});
      expect(
        await setRules([
          {'id': 'slow', 'type': 'slow', 'isOn': true, 'match': {}},
        ]),
        isNull,
      );
      await restart();
      expect(viewer.allowsControl, isTrue);
      await until(() => page.source('Phone')['control'] == true);
      // Only control: what it was used for has to be turned on again.
      expect(viewer.pausesRequests, isFalse);
      expect(viewer.activeRules, isEmpty);

      viewer.allowsControl = false;
      await restart();
      expect(viewer.allowsControl, isFalse);

      await allowControl(viewer);
      await viewer.disconnect();
      expect(saved()['control'], isFalse);
      viewer.dispose();
      viewer = start();
      await until(() => viewer.canReconnect);
      await viewer.reconnect();
      expect(viewer.allowsControl, isFalse);

      // Another computer gets nothing of it.
      await allowControl(viewer);
      final other = await startServer();
      addTearDown(other.close);
      await viewer.connect(
        address: '127.0.0.1:${other.phonePort}',
        code: other.pairing.code,
        phoneName: 'Phone',
      );
      expect(viewer.allowsControl, isFalse);
      expect(saved()['control'], isFalse);
      viewer.dispose();
      viewer = start();
      await until(() => viewer.isConnected);
      expect(viewer.allowsControl, isFalse);
    });

    test('a release build ignores control saved by a debug build', () async {
      final file = newPairingFile();
      final debug = pairedViewer(file);
      await connect(debug);
      await allowControl(debug);
      debug.dispose();
      expect(jsonDecode(file.readAsStringSync())['control'], isTrue);
      await until(() => page.source('Phone')['isOnline'] == false);

      final release = pairedViewer(file, remembersControl: false);
      addTearDown(release.dispose);
      await until(() => release.isConnected);
      expect(release.allowsControl, isFalse);
      await until(() => page.source('Phone')['control'] == false);
    });
  });

  group('while no page is open', () {
    test('nothing is encoded, and all of it follows in order', () async {
      await connect();
      phone.capture(details(1));
      await until(() => page.entries.length == 1);
      await page.close();
      await until(() => !phone.isSending);

      final bodies = [for (var i = 0; i < 3; i++) _Encoded()];
      for (final (i, body) in bodies.indexed) {
        phone.capture(got('${i + 2}', body));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      // Only asked for their size, for the limit of what is kept.
      expect([for (final body in bodies) body.reads], [1, 1, 1]);
      expect(phone.waitingCount, 3);

      page = await TestPage.open(server);
      await until(() => page.entries.length == 4 && phone.waitingCount == 0);
      expect(urls(), [for (var i = 1; i <= 4; i++) 'https://example.com/$i']);
      expect(bodies.every((body) => body.reads > 1), isTrue);
    });

    test('reloading the page loses nothing', () async {
      await connect();
      for (var i = 1; i <= 3; i++) {
        phone.capture(details(i));
      }
      await until(() => page.entries.length == 3);
      await page.close();
      for (var i = 4; i <= 6; i++) {
        phone.capture(details(i));
      }
      page = await TestPage.open(server);
      for (var i = 7; i <= 9; i++) {
        phone.capture(details(i));
      }
      await until(() => page.entries.length == 9 && phone.waitingCount == 0);
      expect(urls(), [for (var i = 1; i <= 9; i++) 'https://example.com/$i']);
      expect(page.source('Phone')['dropped'], 0);
    });

    test(
      'a viewer that does not say gets everything, but pauses nothing',
      () async {
        await connect();
        // Like a viewer before `watched`: the same key, a hello without it.
        final numbers = <int>[];
        final states = <Map<String, dynamic>>[];
        late WebSocket viewer;
        final old = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          server.memory.certificate.context,
        );
        addTearDown(() => old.close(force: true));
        old.listen((request) async {
          viewer = await WebSocketTransformer.upgrade(request);
          viewer
            ..add(jsonEncode({'t': 'hello', 'run': 'old'}))
            ..listen((data) {
              if (data is String) return states.add(jsonDecode(data));
              final number = splitFrame(data as Uint8List).$1['number'] as int;
              numbers.add(number);
              viewer.add(jsonEncode({'t': 'received', 'number': number}));
            });
        });
        await phone.reconnect(address: '127.0.0.1:${old.port}');
        for (var i = 1; i <= 3; i++) {
          phone.capture(details(i));
        }
        await until(() => numbers.length == 3);
        expect(numbers, [1, 2, 3]);
        expect(phone.isSending, isTrue);

        phone.allowsControl = true;
        viewer.add(
          jsonEncode({
            't': 'pause',
            'settings': {'requests': true},
          }),
        );
        await until(() => states.any((state) => state['pause']['requests']));
        expect(phone.pausesRequests, isFalse);
        await dio.get('/not-paused');
        await until(() => numbers.length == 4);
      },
    );

    test('the phone keeps only so many bytes', () async {
      final viewer = LiveViewer(
        isAllowed: true,
        onSentAgain: (_) {},
        maxQueueBytes: 1024 * 1024,
      );
      addTearDown(viewer.dispose);
      await connect(viewer);
      await page.close();
      await until(() => !viewer.isSending);
      for (var i = 1; i <= 10; i++) {
        final text = 'x' * (300 * 1024);
        viewer.capture(got('$i', i.isEven ? text : _Encoded(text)));
      }
      await until(() => viewer.droppedCount == 7);
      expect(viewer.waitingCount, 3);

      page = await TestPage.open(server);
      await until(() => page.entries.length == 3 && viewer.waitingCount == 0);
      expect(urls(), [for (var i = 8; i <= 10; i++) 'https://example.com/$i']);
      expect(page.source('Phone')['dropped'], 7);
    });
  });

  group('large bodies', () {
    test('are encoded after the app got its response', () async {
      await connect();
      final body = _Encoded();
      final app = Dio(BaseOptions(baseUrl: api.url))
        ..interceptors.addAll([
          InterceptorsWrapper(
            onResponse: (response, handler) =>
                handler.next(response..data = body),
          ),
          RequestsInspectorInterceptor(),
        ]);
      await app.get<dynamic>('/a');
      expect(body.reads, 0);
      await until(() => page.entries.isNotEmpty);
      expect(body.reads, greaterThan(1));
    });

    test('get through a network slower than the ping', () async {
      final slow = await Network.start(
        server.phonePort,
        bytesPerSecond: 100 * 1024,
      );
      addTearDown(slow.close);
      await phone.connect(
        address: '127.0.0.1:${slow.port}',
        code: server.pairing.code,
        phoneName: 'Phone',
      );
      var drops = 0;
      phone.addListener(() {
        if (!phone.isConnected) drops++;
      });
      // Seconds, when it is opened: the answer to a ping comes after it.
      final random = Random(1);
      inspector.addNewRequest(
        RequestDetails(
          requestMethod: RequestMethod.GET,
          url: 'https://example.com/slow',
          // Random, so that zlib can not make it much smaller.
          responseBody: String.fromCharCodes([
            for (var i = 0; i < 1200 * 1024; i++) 33 + random.nextInt(90),
          ]),
        ),
      );
      await until(
        () => phone.waitingCount == 0,
        timeout: const Duration(seconds: 40),
      );
      // It stayed on the phone until now.
      await until(() => page.entries.isNotEmpty);
      final parts = await page.parts(page.entries.keys.single);
      expect((parts.last as String).length, 1200 * 1024);
      expect(drops, 0);
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('stay on the phone until opened, masked like the rest', () async {
      await connect();
      api.large = {'items': 'x' * (100 * 1024)};
      await dio.post<dynamic>(
        '/large',
        data: {'password': 'body-secret', 'text': 'y' * (100 * 1024)},
      );
      await dio.get<dynamic>('/small');
      await until(() => page.entries.length == 2);
      final [large, small] = page.entries.values.toList();
      expect(large['onPhone'], ['requestBody', 'responseBody']);
      expect(large['responseSize'], greaterThan(100 * 1024));
      expect(small['onPhone'], isNull);

      final parts = await page.parts(large['id']);
      expect(page.lastStatus, HttpStatus.ok);
      expect(parts.last, api.large);
      expect((parts[2] as Map)['text'], 'y' * (100 * 1024));
      expect(jsonEncode(parts), isNot(contains('body-secret')));
      expect(jsonEncode(parts), isNot(contains('real-secret-value')));
      // Kept by the viewer: no longer needs the phone.
      await phone.disconnect();
      expect((await page.parts(large['id'])).last, api.large);
    });

    test('are gone when the phone disconnected first', () async {
      await connect();
      inspector.addNewRequest(
        RequestDetails(
          requestMethod: RequestMethod.GET,
          url: 'https://example.com/large',
          headers: {'a': 'b'},
          responseBody: 'x' * (100 * 1024),
        ),
      );
      await until(() => page.entries.length == 1);
      await phone.disconnect();
      final id = page.entries.keys.single;
      final parts = await page.parts(id);
      expect(page.lastStatus, HttpStatus.gone);
      expect(parts.first, {'a': 'b'});
      expect(parts.last, isNull);
      // A saved session marks it.
      await page.reopenSession();
      await until(() => page.entries.length == 2);
      final opened = page.entries.keys.last;
      expect(page.entries[opened]!['onPhone'], ['responseBody']);
      await page.parts(opened);
      expect(page.lastStatus, HttpStatus.gone);
    });

    /// A viewer that says only [hello], and what reached it: each frame as it
    /// came, unpacked.
    Future<List<(Uint8List, Map<String, dynamic>, String)>> otherViewer(
      Map<String, dynamic> hello,
    ) async {
      final frames = <(Uint8List, Map<String, dynamic>, String)>[];
      final other = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        server.memory.certificate.context,
      );
      addTearDown(() => other.close(force: true));
      other.listen((request) async {
        final viewer = await WebSocketTransformer.upgrade(request);
        viewer
          ..add(jsonEncode({'t': 'hello', 'run': 'other', ...hello}))
          ..listen((data) {
            if (data is String) return;
            final (header, parts) = splitFrame(unpackFrame(data as Uint8List));
            frames.add((data, header, utf8.decode(parts).split('\n').last));
            viewer.add(
              jsonEncode({'t': 'received', 'number': header['number']}),
            );
          });
      });
      await connect();
      await phone.reconnect(address: '127.0.0.1:${other.port}');
      return frames;
    }

    test(
      'of the app before a restart are not mixed up with new ones',
      () async {
        final file = newPairingFile();
        LiveViewer start() =>
            LiveViewer(isAllowed: true, onSentAgain: (_) {}, pairingFile: file);
        // The inspector's list keeps them, so that the phone still has them.
        final kept = <RequestDetails>[];
        RequestDetails large(String text) => RequestDetails(
          requestMethod: RequestMethod.GET,
          url: 'https://example.com/$text',
          responseBody: text * (100 * 1024),
        );

        final first = start();
        await connect(first);
        first.capture((kept..add(large('a'))).last);
        await until(() => page.entries.length == 1);
        final old = page.entries.keys.single;
        first.dispose();
        await until(() => page.source('Phone')['isOnline'] == false);

        final second = start();
        addTearDown(second.dispose);
        await until(() => second.isConnected);
        // Number 1 again, in the new run.
        second.capture((kept..add(large('b'))).last);
        await until(() => page.entries.length == 2);
        expect((await page.parts(old)).last, isNull);
        expect(page.lastStatus, HttpStatus.gone);
        expect(
          (await page.parts(page.entries.keys.last)).last,
          'b' * (100 * 1024),
        );
      },
    );

    test('go in the frame to an old viewer, and in paused frames', () async {
      final frames = await otherViewer({'watched': true});
      final body = 'x' * (100 * 1024);
      inspector.addNewRequest(
        RequestDetails(
          requestMethod: RequestMethod.GET,
          url: 'https://example.com/large',
          responseBody: body,
        ),
      );
      await until(() => frames.isNotEmpty);
      final (bytes, header, last) = frames.single;
      expect((header['summary'] as Map)['onPhone'], isNull);
      expect(jsonDecode(last), body);
      // Not packed: an old viewer can not unpack it.
      expect(bytes.first, '{'.codeUnitAt(0));

      await phone.reconnect(address: '127.0.0.1:${network.port}');
      await allowControl();
      await pause({'requests': true});
      final sent = dio.post<dynamic>('/a', data: {'text': body});
      await until(() => page.paused.isNotEmpty);
      final key = page.paused.single['key'];
      expect((await page.pausedParts(key))[2], {'text': body});
      expect(await page.command({'t': 'resume', 'key': key}), isNull);
      await sent;
    });

    test('are packed with zlib for a viewer that unpacks them', () async {
      final frames = await otherViewer({'watched': true, 'zlib': true});
      final body = 'x' * (100 * 1024);
      for (final text in [body, 'small']) {
        inspector.addNewRequest(
          RequestDetails(
            requestMethod: RequestMethod.GET,
            url: 'https://example.com/${text.length}',
            responseBody: text,
          ),
        );
      }
      await until(() => frames.length == 2);
      final [(packed, _, large), (plain, _, small)] = frames;
      expect(packed.first, 0);
      expect(packed.length, lessThan(10 * 1024));
      expect(jsonDecode(large), body);
      // Encoded at once, so not packed.
      expect(plain.first, '{'.codeUnitAt(0));
      expect(jsonDecode(small), 'small');
    });

    test('5 MB arrives complete, more than 10 MB is cut', () async {
      await connect();
      final items = [
        for (var i = 0; i < 50000; i++)
          {'id': i, 'name': 'Item $i', 'text': 'x' * 70},
      ];
      inspector.addNewRequest(got('5mb', items));
      inspector.addNewRequest(got('text', 'y' * (11 * 1024 * 1024)));
      inspector.addNewRequest(
        got('list', [for (var i = 0; i < 3; i++) ...items]),
      );
      await until(() => page.entries.length == 3);
      final [full, text, list] = page.entries.values.toList();
      expect(full['responseSize'], greaterThan(5000000));
      expect(full['cut'], isEmpty);
      expect((await page.parts(full['id'])).last, items);
      for (final entry in [text, list]) {
        expect(entry['cut'], ['responseBody']);
        expect(entry['responseSize'], lessThan(400 * 1024));
      }
      expect((await page.parts(list['id'])).last, startsWith('[{"id":0,'));
    });

    test('values that are not JSON do not stop the others', () async {
      await connect();
      phone
        ..capture(
          RequestDetails(
            requestMethod: RequestMethod.POST,
            url: 'https://example.com/form',
            headers: {'at': DateTime(2030), 1: double.nan},
            requestBody: FormData.fromMap({
              'field': 'value',
              'file': MultipartFile.fromString('abc', filename: 'a.txt'),
            }),
            responseBody: Stream<int>.empty(),
          ),
        )
        ..capture(got('binary', utf8.encode('binary')))
        ..capture(got('broken', _Broken()))
        ..capture(details(1));
      await until(() => page.entries.length == 4);
      final ids = page.entries.keys.toList();
      final form = await page.parts(ids[0]);
      expect(form[0], {'at': '2030-01-01 00:00:00.000', '1': 'NaN'});
      expect(form[2], {
        r'$formData': {
          'fields': [
            ['field', 'value'],
          ],
          'files': [
            ['file', 'a.txt', 3],
          ],
        },
      });
      expect((await page.parts(ids[1])).last, '<binary data, 6 bytes>');
    });
  });

  final graphql = gql.Request(
    operation: gql.Operation(
      document: gql.gql(r'query GetUser($token: ID!) { user { name } }'),
      operationName: 'GetUser',
    ),
    variables: const {'token': 'variable-secret', 'page': 2},
  );

  gql.Link linkTo(String url) => GraphQLInspectorLink(
    gql.HttpLink(url, defaultHeaders: {'authorization': secret}),
  );

  group('run again', () {
    test('is off until the person allows it on the phone', () async {
      await connect();
      await dio.get('/a');
      await until(() => page.entries.isNotEmpty);
      final id = page.entries.keys.single;
      expect(
        await page.command({'t': 'send', 'id': id}),
        contains('Control from computer'),
      );
      expect(
        await page.command({
          't': 'pause',
          'source': page.source('Phone')['id'],
          'settings': {'requests': true},
        }),
        contains('Control from computer'),
      );
      expect(phone.pausesRequests, isFalse);
      expect(api.received, hasLength(1));
    });

    test('sends the real value, and the computer never sees it', () async {
      await start();
      await dio.post(
        '/pay?token=url-secret',
        data: {'amount': 5, 'password': 'body-secret'},
      );
      await until(() => page.entries.isNotEmpty);
      final id = page.entries.keys.single;
      expect(await page.command({'t': 'send', 'id': id}), isNull);
      await until(() => page.entries.length == 2);

      final [first, again] = api.received;
      expect(again.method, first.method);
      expect(again.uri, first.uri);
      expect(again.body, first.body);
      expect(again.headers.value('authorization'), secret);
      final result = page.entries.values.last;
      expect(result['againOf'], id);
      await page.parts(result['id']);
      await page.parts(id);
      expect(inspector.requestsList, hasLength(2));
      for (final text in [
        'real-secret-value',
        'url-secret',
        'body-secret',
        'secret-from-server', //
      ]) {
        expect(page.raw.toString(), isNot(contains(text)));
      }
    });

    test(
      'with changes keeps the real value of untouched masked fields',
      () async {
        await start();
        await dio.post(
          '/pay',
          data: {
            'amount': 5,
            'card': {'pin': '1234', 'name': 'Ada'},
          },
        );
        await until(() => page.entries.isNotEmpty);
        final id = page.entries.keys.single;
        final [headers, _, body, _, _, _] = await page.parts(id);
        expect(body['card']['pin'], '***');
        expect(
          await page.command({
            't': 'send',
            'id': id,
            'edits': {
              'headers': jsonEncode({...headers as Map, 'x-new': '1'}),
              'requestBody':
                  '{"amount":12345678901234567,'
                  '"card":{"pin":"***","name":"Grace"}}',
            },
          }),
          isNull,
        );
        expect(
          api.received.last.body,
          '{"amount":12345678901234567,"card":{"pin":"1234","name":"Grace"}}',
        );
        expect(api.received.last.headers.value('authorization'), secret);
        expect(api.received.last.headers.value('x-new'), '1');
      },
    );

    test('never sends a mask, or a real value to another server', () async {
      await start();
      await dio.post('/pay', data: {'amount': 5, 'password': 'x'});
      await until(() => page.entries.isNotEmpty);
      final id = page.entries.keys.single;
      final other = await TestApi.start();
      addTearDown(other.close);
      for (final edits in [
        {'requestBody': '{"amount":"***"}'},
        {'url': jsonEncode('${other.url}/pay')},
        {'url': '"file:///etc/hosts"'},
        {'headers': '5'},
        {'requestBody': '{not json'},
        {'unknown': '1'},
      ]) {
        expect(
          await page.command({'t': 'send', 'id': id, 'edits': edits}),
          isNotNull,
          reason: '$edits',
        );
      }
      expect(api.received, hasLength(1));
      expect(other.received, isEmpty);
    });

    test('a saved session keeps the link to the original', () async {
      await start();
      await dio.get('/a');
      await until(() => page.entries.isNotEmpty);
      await page.command({'t': 'send', 'id': page.entries.keys.single});
      await until(() => page.entries.length == 2);
      await page.reopenSession();
      await until(() => page.entries.length == 4);
      final [_, _, first, again] = page.entries.values.toList();
      expect(first['viewOnly'], 'session');
      expect(again['againOf'], first['id']);
    });

    test('a request the app added itself can only be viewed', () async {
      await start();
      inspector.addNewRequest(details(1));
      await until(() => page.entries.isNotEmpty);
      final entry = page.entries.values.single;
      expect(entry['viewOnly'], 'manual');
      expect(
        await page.command({'t': 'send', 'id': entry['id']}),
        contains('No phone'),
      );
    });

    test('GraphQL variables can be changed on their own', () async {
      await start();
      await dio.post(
        '/graphql',
        data: {
          'operationName': 'User',
          'query':
              r'query User($id: ID!, $pin: ID!) { user(id: $id) { name } }',
          'variables': {'id': 1, 'pin': '1234'},
        },
      );
      await until(() => page.entries.isNotEmpty);
      expect(
        await page.command({
          't': 'send',
          'id': page.entries.keys.single,
          'edits': {'graphqlRequestVars': '{"id":2,"pin":"***"}'},
        }),
        isNull,
      );
      final [first, again] = [
        for (final request in api.received) jsonDecode(request.body) as Map,
      ];
      expect(again['variables'], {'id': 2, 'pin': '1234'});
      expect(again['query'], first['query']);
    });

    test(
      'a server that can not be reached is shown as a failed request',
      () async {
        await start();
        await dio.get('/a');
        await until(() => page.entries.isNotEmpty);
        await api.close();
        expect(
          await page.command({'t': 'send', 'id': page.entries.keys.single}),
          isNull,
        );
        await until(() => page.entries.length == 2);
        expect(page.entries.values.last['status'], 0);
      },
    );

    test('an offline phone gets nothing later', () async {
      await start();
      await dio.get('/a');
      await until(() => page.entries.isNotEmpty && phone.waitingCount == 0);
      network.cut();
      await until(() => page.source('Phone')['isOnline'] == false);
      expect(
        await page.command({'t': 'send', 'id': page.entries.keys.single}),
        contains('offline'),
      );
      network.restore();
      await until(() => phone.isConnected);
      await dio.get('/b');
      await until(() => page.entries.length == 2);
      expect(api.received, hasLength(2));
    });

    test('on the phone itself also uses the real value', () async {
      await dio.get('/a');
      inspector.selectedRequest = inspector.requestsList.single;
      await inspector.runAgain();
      expect(api.received, hasLength(2));
      expect(api.received.last.headers.value('authorization'), secret);
      expect(inspector.selectedRequest!.headers['Authorization'], '***');
      expect(inspector.selectedRequest!.responseBody['token'], '***');
    });

    test(
      'works for the GraphQL link, with its own headers and variables',
      () async {
        await start();
        final link = linkTo('${api.url}/graphql');
        await link.request(graphql).first;
        await until(() => page.entries.isNotEmpty);
        final entry = page.entries.values.single;
        expect(entry['operation'], 'GetUser');
        expect(entry['viewOnly'], isNull);
        expect(await page.command({'t': 'send', 'id': entry['id']}), isNull);
        final [first, again] = api.received;
        expect(jsonDecode(again.body), jsonDecode(first.body));
        expect(again.headers.value('authorization'), secret);
        expect(page.raw.toString(), isNot(contains('real-secret-value')));
      },
    );
  });

  group('pause and edit', () {
    Future<void> start(Map<String, dynamic> settings) async {
      await connect();
      await allowControl();
      await pause(settings);
    }

    test('a request waits and continues unchanged', () async {
      await start({'requests': true, 'url': '/users'});
      await dio.get('/other');
      final answer = dio.post('/users', data: {'password': 'body-secret'});
      await until(() => page.paused.isNotEmpty);
      expect(api.received, hasLength(1));
      expect(phone.pausedCount, 1);
      final paused = page.paused.single;
      expect(paused['method'], 'POST');
      final [headers, _, body, _, _, _] = await page.pausedParts(paused['key']);
      expect(headers['Authorization'], '***');
      expect(body, {'password': '***'});
      expect(await page.command({'t': 'resume', 'key': paused['key']}), isNull);
      await answer;
      expect(api.received.last.body, '{"password":"body-secret"}');
      expect(api.received.last.headers.value('authorization'), secret);
      await until(() => page.paused.isEmpty);
      expect(page.raw.toString(), isNot(contains('body-secret')));
    });

    test('a request can be changed', () async {
      await start({'requests': true});
      final answer = dio.post(
        '/users?page=1&token=url-secret',
        data: {'name': 'Ada', 'password': 'body-secret'},
      );
      await until(() => page.paused.isNotEmpty);
      final key = page.paused.single['key'];
      // A change that can not be used keeps the request paused.
      expect(
        await page.command({
          't': 'resume',
          'key': key,
          'edits': {'requestBody': '{"name":"***"}'},
        }),
        contains('masked'),
      );
      expect(page.paused, hasLength(1));
      expect(
        await page.command({
          't': 'resume',
          'key': key,
          'edits': {
            'requestMethod': '"PUT"',
            'url': jsonEncode('${api.url}/people'),
            'queryParameters': '{"page":"3","token":"***"}',
            'requestBody': '{"name":"Grace","password":"***"}',
          },
        }),
        isNull,
      );
      await answer;
      final sent = api.received.single;
      expect(sent.method, 'PUT');
      expect(sent.uri.path, '/people');
      expect(sent.uri.queryParameters, {'page': '3', 'token': 'url-secret'});
      expect(sent.body, '{"name":"Grace","password":"body-secret"}');
      expect(sent.headers.value('authorization'), secret);
    });

    test('GraphQL variables can be changed on their own', () async {
      await start({'requests': true});
      final answer = dio.post(
        '/graphql',
        data: {
          'query': r'query User($id: ID!) { user(id: $id) { name } }',
          'variables': {'id': 1, 'pin': '1234'},
        },
      );
      await until(() => page.paused.isNotEmpty);
      expect(
        await page.command({
          't': 'resume',
          'key': page.paused.single['key'],
          'edits': {'graphqlRequestVars': '{"id":2,"pin":"***"}'},
        }),
        isNull,
      );
      await answer;
      final sent = jsonDecode(api.received.single.body) as Map;
      expect(sent['variables'], {'id': 2, 'pin': '1234'});
      expect(sent['query'], startsWith('query User'));
    });

    test('a body can be added to a request without one', () async {
      await start({'requests': true});
      final answer = dio.post('/users');
      await until(() => page.paused.isNotEmpty);
      expect(
        await page.command({
          't': 'resume',
          'key': page.paused.single['key'],
          'edits': {'requestBody': '{"a":1}'},
        }),
        isNull,
      );
      await answer;
      expect(api.received.single.body, '{"a":1}');
      expect(
        api.received.single.headers.contentType?.mimeType,
        'application/json',
      );
    });

    test('a response that is an error can be changed', () async {
      await start({'responses': true, 'status': 404});
      api.redirects['/missing'] = (404, '/');
      for (final (status, isFine) in [(200, true), (500, false)]) {
        final answer = dio
            .get('/missing', options: Options(responseType: ResponseType.plain))
            .then<Object>((e) => e, onError: (Object e) => e);
        await until(() => page.paused.isNotEmpty);
        expect(
          await page.command({
            't': 'resume',
            'key': page.paused.single['key'],
            'edits': {'statusCode': '$status'},
          }),
          isNull,
        );
        final result = await answer;
        expect(result, isFine ? isA<Response>() : isA<DioException>());
        final response = result is DioException
            ? result.response!
            : result as Response;
        expect(response.statusCode, status);
        await until(() => page.paused.isEmpty);
      }
      expect(InspectorController().requestsList.map((e) => e.statusCode), [
        500,
        200,
      ]);
    });

    test('headers sent back as they were shown stay', () async {
      await start({'responses': true});
      final answer = dio.get('/users');
      await until(() => page.paused.isNotEmpty);
      final key = page.paused.single['key'];
      final [_, _, _, _, headers, _] = await page.pausedParts(key);
      expect(
        await page.command({
          't': 'resume',
          'key': key,
          'edits': {'responseHeaders': jsonEncode(headers)},
        }),
        isNull,
      );
      expect((await answer).headers['set-cookie'], ['session=secret-cookie']);
    });

    test('a response can be changed', () async {
      await start({'responses': true, 'status': 200});
      final answer = dio.get('/users');
      await until(() => page.paused.isNotEmpty);
      final paused = page.paused.single;
      expect(paused['isResponse'], isTrue);
      final [sent, _, _, _, headers, body] = await page.pausedParts(
        paused['key'],
      );
      expect(sent['Authorization'], '***');
      expect(headers['content-type'], isNotEmpty);
      expect(body, {'ok': true, 'token': '***'});
      expect(
        await page.command({
          't': 'resume',
          'key': paused['key'],
          'edits': {
            'statusCode': '418',
            'responseHeaders': '{"x-a":["1","2"]}',
            'responseBody': '{"ok":false,"token":"***"}',
          },
        }),
        isNull,
      );
      final response = await answer;
      expect(response.statusCode, 418);
      expect(response.headers['x-a'], ['1', '2']);
      expect(response.data, {'ok': false, 'token': 'secret-from-server'});
    });

    test('a list of whole numbers is JSON, not binary data', () async {
      await start({'requests': true});
      final answer = dio.post('/users', data: [1, 2, 3]);
      await until(() => page.paused.isNotEmpty);
      final paused = page.paused.single;
      expect(paused['binary'], isNull);
      expect((await page.pausedParts(paused['key']))[2], [1, 2, 3]);
      expect(
        await page.command({
          't': 'resume',
          'key': paused['key'],
          'edits': {'requestBody': '[4,5]'},
        }),
        isNull,
      );
      expect((await answer).requestOptions.data, [4, 5]);
    });

    test('bytes of a response stay as they are', () async {
      await start({'responses': true});
      final answer = dio.get(
        '/users',
        options: Options(responseType: ResponseType.bytes),
      );
      await until(() => page.paused.isNotEmpty);
      final paused = page.paused.single;
      expect(paused['binary'], ['responseBody']);
      Future<String?> resume(Map<String, String> edits) =>
          page.command({'t': 'resume', 'key': paused['key'], 'edits': edits});
      expect(
        await resume({'responseBody': '"<binary data, 41 bytes>!"'}),
        contains('Binary data can not be edited'),
      );
      expect(await resume({'statusCode': '201'}), isNull);
      final response = await answer;
      expect(response.statusCode, 201);
      expect(utf8.decode(response.data), contains('secret-from-server'));
    });

    test('nobody answers: the request continues unchanged', () async {
      final viewer = LiveViewer(
        isAllowed: true,
        onSentAgain: (_) {},
        answerTimeout: const Duration(milliseconds: 200),
        editTimeout: const Duration(milliseconds: 600),
      );
      addTearDown(viewer.dispose);
      await connect(viewer);
      await allowControl(viewer);

      final watch = Stopwatch()..start();
      final result = viewer.pause<String>(
        isResponse: false,
        shown: details(1),
        apply: (_) => 'edited',
      );
      await until(() => page.paused.isNotEmpty);
      final key = page.paused.single['key'];
      expect(await result, isNull);
      expect(watch.elapsedMilliseconds, inInclusiveRange(190, 590));
      await until(() => page.paused.isEmpty);
      // Too late.
      expect(
        await page.command({'t': 'resume', 'key': key}),
        contains('already continued'),
      );

      // Opening the editor gives more time, but not for ever.
      watch.reset();
      final edited = viewer.pause<String>(
        isResponse: false,
        shown: details(2),
        apply: (_) => 'edited',
      );
      await until(() => page.paused.isNotEmpty);
      page.send({'t': 'hold', 'key': page.paused.single['key']});
      expect(await edited, isNull);
      expect(watch.elapsedMilliseconds, greaterThan(590));
    });

    test('a lost connection lets everything continue', () async {
      await start({'requests': true});
      final answers = [for (var i = 0; i < 3; i++) dio.get('/$i')];
      await until(() => page.paused.length == 3);
      network.cut();
      await Future.wait(answers);
      expect(api.received, hasLength(3));
      await until(() => page.paused.isEmpty);
      // While offline nothing is paused either.
      await dio.get('/offline');
      expect(api.received, hasLength(4));
    });

    test('nothing waits while no page is open to answer', () async {
      await start({'requests': true});
      var mostPaused = 0;
      void count() => mostPaused = max(mostPaused, phone.pausedCount);
      final held = dio.get('/held');
      await until(() => page.paused.isNotEmpty);

      await page.close();
      await held;
      expect(phone.pausedCount, 0);
      await until(() => !phone.pausesRequests);
      phone.addListener(count);
      await Future.wait([for (var i = 0; i < 3; i++) dio.get('/unwatched')]);
      phone.removeListener(count);
      expect(mostPaused, 0);
      expect(api.received, hasLength(4));

      // The settings are still there for the next page.
      page = await TestPage.open(server);
      await until(() => phone.pausesRequests);
      final again = dio.get('/again');
      await until(() => page.paused.isNotEmpty);
      expect(
        await page.command({'t': 'resume', 'key': page.paused.single['key']}),
        isNull,
      );
      await again;
    });

    test('turning control off lets everything continue', () async {
      await start({'requests': true, 'responses': true});
      final answer = dio.get('/a');
      await until(() => page.paused.isNotEmpty);
      phone.allowsControl = false;
      await answer;
      await dio.get('/b');
      expect(api.received, hasLength(2));
      await until(() => page.paused.isEmpty);
    });
  });

  test('with two phones every action goes to the right one', () async {
    final apiB = await TestApi.start();
    addTearDown(apiB.close);
    final resultsB = <RequestDetails>[];
    late final LiveViewer phoneB;
    phoneB = LiveViewer(
      isAllowed: true,
      onSentAgain: (details) {
        resultsB.add(details);
        phoneB.capture(details);
      },
    );
    addTearDown(phoneB.dispose);

    await Future.wait([connect(), connect(phoneB)]);
    await until(() => page.sources!.length == 2);
    expect(
      {for (final source in page.sources!) source['name']},
      {'Phone', 'Phone 2'},
    );

    // The same number on both phones.
    await dio.get('/on-a');
    phoneB.capture(exchange('${apiB.url}/on-b'));
    await until(() => page.entries.length == 2);
    final b = page.entries.values.singleWhere(
      (entry) => '${entry['url']}'.endsWith('/on-b'),
    );
    final a = page.entries.values.singleWhere(
      (entry) => '${entry['url']}'.endsWith('/on-a'),
    );
    expect(a['source'], isNot(b['source']));

    phone.allowsControl = true;
    await until(
      () => page.sources!.any(
        (s) => s['id'] == a['source'] && s['control'] == true,
      ),
    );
    expect(await page.command({'t': 'send', 'id': b['id']}), isNotNull);

    phoneB.allowsControl = true;
    await until(() => page.sources!.every((s) => s['control'] == true));
    expect(await page.command({'t': 'send', 'id': b['id']}), isNull);
    expect(resultsB.single.url, '${apiB.url}/on-b');
    expect(apiB.received, hasLength(1));
    expect(api.received, hasLength(1));

    // Pausing one phone leaves the other alone.
    page.send({
      't': 'pause',
      'source': a['source'],
      'settings': {'requests': true},
    });
    await until(() => phone.pausesRequests);
    expect(phoneB.pausesRequests, isFalse);
  });

  Map<String, dynamic> fake(
    String id, {
    String? address,
    Map<String, dynamic> more = const {},
  }) => {
    'id': id,
    'type': 'fake',
    'isOn': true,
    'match': {'address': ?address},
    'status': 200,
    'headers': {'content-type': 'application/json'},
    'body': '{"from":"$id"}',
    ...more,
  };

  Future<int> timeOf(Future<Object?> Function() action) async {
    final watch = Stopwatch()..start();
    await action();
    return watch.elapsedMilliseconds;
  }

  group('faked responses', () {
    test('a matching request never reaches the server', () async {
      await start();
      expect(
        await setRules([
          fake(
            'a',
            address: '*/users/*',
            more: {
              'match': {'method': 'get', 'address': '*/users/*'},
              'headers': {
                'content-type': 'application/json',
                'x-a': ['1', '2'],
                'content-length': '9999',
              },
            },
          ),
        ]),
        isNull,
      );
      expect(phone.activeRules.single.id, 'a');
      expect(page.source('Phone')['activeRules'], ['a']);

      final response = await dio.get('/users/7?page=1');
      expect(response.data, {'from': 'a'});
      expect(response.headers['x-a'], ['1', '2']);
      expect(response.requestOptions.headers['Authorization'], secret);
      expect(api.received, isEmpty);
      await until(() => page.entries.isNotEmpty);
      expect(page.entries.values.single['labels'], ['Faked']);
      expect(page.entries.values.single['status'], 200);

      // Another method, and another address.
      await dio.post('/users/7');
      await dio.get('/orders');
      expect(api.received, hasLength(2));
      await until(() => page.entries.length == 3);
      expect(page.entries.values.last['labels'], isEmpty);
    });

    test('is an error of Dio when the status says so', () async {
      await start();
      await setRules([
        fake('a', more: {'status': 503, 'body': 'Closed', 'headers': {}}),
      ]);
      await expectLater(
        dio.get('/users'),
        throwsA(
          isA<DioException>()
              .having((e) => e.type, 'type', DioExceptionType.badResponse)
              .having((e) => e.response?.statusCode, 'status', 503)
              .having((e) => e.response?.data, 'data', 'Closed'),
        ),
      );
      expect(api.received, isEmpty);
      await until(() => page.entries.isNotEmpty);
      expect(page.entries.values.single['status'], 503);
      expect(page.entries.values.single['labels'], ['Faked']);
    });

    test('waits as long as the rule says, but the app can cancel', () async {
      await start();
      await setRules([
        fake('a', more: {'delay': 300}),
      ]);
      expect(await timeOf(() => dio.get('/a')), greaterThanOrEqualTo(295));

      final token = CancelToken();
      final answer = dio.get('/a', cancelToken: token);
      token.cancel();
      await expectLater(answer, dioError(DioExceptionType.cancel));
      await expectLater(
        dio.get(
          '/a',
          options: Options(receiveTimeout: const Duration(milliseconds: 50)),
        ),
        dioError(DioExceptionType.receiveTimeout),
      );
    });

    test('rules that are off do nothing, and the first match wins', () async {
      await start();
      final rules = [
        fake('off', more: {'isOn': false}),
        fake('first', address: '*/users'),
        fake('second'),
      ];
      await setRules(rules);
      expect((await dio.get('/users')).data, {'from': 'first'});
      expect((await dio.get('/orders')).data, {'from': 'second'});
      await setRules([rules[2], rules[1]]);
      expect((await dio.get('/users')).data, {'from': 'second'});
      await setRules([
        for (final rule in rules) {...rule, 'isOn': false},
      ]);
      expect((await dio.get('/users')).data['ok'], isTrue);
      expect(api.received, hasLength(1));
      // The computer keeps them, for the next time.
      final kept = page.rules[page.source('Phone')['id']]!;
      expect([for (final rule in kept) rule['id']], ['off', 'first', 'second']);
      expect(page.source('Phone')['activeRules'], isEmpty);
    });

    test('works for the GraphQL link, by operation', () async {
      await start();
      await setRules([
        fake(
          'a',
          more: {
            'match': {'operation': 'GetUser'},
            'body': '{"data":{"user":{"name":"Grace"}}}',
          },
        ),
      ]);
      final link = linkTo('${api.url}/graphql');
      final response = await link.request(graphql).first;
      expect(response.data, {
        'user': {'name': 'Grace'},
      });
      expect(api.received, isEmpty);
      await until(() => page.entries.isNotEmpty);
      expect(page.entries.values.single['labels'], ['Faked']);

      await setRules([
        fake(
          'a',
          more: {
            'match': {'operation': 'Other'},
          },
        ),
      ]);
      expect((await link.request(graphql).first).data, {
        'user': {'name': 'Ada'},
      });
      await setRules([
        fake('a', more: {'status': 500, 'body': '{"errors":[]}'}),
      ]);
      await expectLater(
        link.request(graphql).first,
        throwsA(isA<gql.HttpLinkServerException>()),
      );
      expect(api.received, hasLength(1));
      await until(() => page.entries.length == 3);
      expect(page.entries.values.last['status'], 500);
      expect(page.entries.values.last['labels'], ['Faked']);
    });

    test('works for GraphQL requests without an operation name', () async {
      await start();
      expect(page.source('Phone')['unnamedGraphQL'], isTrue);
      await setRules([
        fake(
          'a',
          more: {
            'match': {'method': 'POST', 'unnamedGraphQL': true},
            'body': '{"data":{"faked":true}}',
          },
        ),
      ]);
      Future<bool> isFaked(Object body) async {
        final response = await dio.post('/graphql', data: body);
        return '${response.data}'.contains('faked');
      }

      expect(await isFaked({'query': '{ user { name } }'}), isTrue);
      expect(
        await isFaked({'operationName': '', 'query': 'query { user }'}),
        isTrue,
      );
      expect(
        await isFaked({
          'operationName': 'GetCards',
          'query': 'query GetCards { cards }',
        }),
        isFalse,
      );
      expect(await isFaked({'query': 'query GetCards { cards }'}), isFalse);
      expect(await isFaked({'name': 'Ada'}), isFalse);

      final link = linkTo('${api.url}/graphql');
      final unnamed = gql.Request(
        operation: gql.Operation(document: gql.gql('{ user { name } }')),
      );
      expect((await link.request(unnamed).first).data, {'faked': true});
      expect((await link.request(graphql).first).data, {
        'user': {'name': 'Ada'},
      });
    });

    test('also counts for requests that are sent again', () async {
      await start();
      await dio.get('/users');
      await until(() => page.entries.isNotEmpty);
      final id = page.entries.keys.single;
      await setRules([fake('a', address: '*/people')]);
      expect(
        await page.command({
          't': 'send',
          'id': id,
          'edits': {'url': jsonEncode('${api.url}/people')},
        }),
        isNull,
      );
      await until(() => page.entries.length == 2);
      expect(page.entries.values.last['labels'], ['Edited', 'Faked']);
      expect(api.received, hasLength(1));

      await setRules([fake('a')]);
      inspector.selectedRequest = inspector.requestsList.last;
      await inspector.runAgain();
      expect(inspector.selectedRequest!.responseBody, {'from': 'a'});
      expect(api.received, hasLength(1));
    });

    test('comes after pause and edit of the request, before that of the '
        'response', () async {
      await start();
      await setRules([fake('a', address: '*/people')]);
      await pause({'requests': true, 'responses': true});
      final answer = dio.get('/users');
      await until(() => page.paused.isNotEmpty);
      await page.command({
        't': 'resume',
        'key': page.paused.single['key'],
        'edits': {'url': jsonEncode('${api.url}/people')},
      });
      await until(() => page.paused.any((e) => e['isResponse'] == true));
      final paused = page.paused.single;
      expect((await page.pausedParts(paused['key'])).last, {'from': 'a'});
      await page.command({
        't': 'resume',
        'key': paused['key'],
        'edits': {'responseBody': '{"from":"person"}'},
      });
      expect((await answer).data, {'from': 'person'});
      expect(api.received, isEmpty);
      await until(() => page.entries.isNotEmpty);
      expect(page.entries.values.single['labels'], ['Edited', 'Faked']);
    });

    test(
      'an app that sends the same options again gets no old label',
      () async {
        await start();
        await setRules([fake('a')]);
        final options = (await dio.get('/users')).requestOptions;
        await setRules([]);
        await dio.fetch(options);
        await until(() => page.entries.length == 2);
        expect(page.entries.values.last['labels'], isEmpty);
      },
    );

    test('labels are part of a saved session', () async {
      await start();
      await setRules([fake('a')]);
      await dio.get('/a');
      await until(() => page.entries.isNotEmpty);
      await page.reopenSession();
      await until(() => page.entries.length == 2);
      expect(page.entries.values.last['labels'], ['Faked']);
    });
  });

  group('when rules end', () {
    test('they need control from the computer', () async {
      await connect();
      expect(await setRules([fake('a')]), contains('Control from computer'));
      await allowControl();
      expect(await setRules([fake('a')]), isNull);
      phone.allowsControl = false;
      expect(phone.activeRules, isEmpty);
      // The person did it on the phone, so it needs no message.
      expect(phone.rulesNotice, isNull);
      await dio.get('/a');
      expect(api.received, hasLength(1));
      await until(() => (page.source('Phone')['activeRules'] as List).isEmpty);
    });

    test('a rule the phone can not carry out changes nothing', () async {
      await start();
      await setRules([fake('a')]);
      for (final rule in [
        {'id': 'b', 'type': 'magic', 'isOn': true},
        fake('b', more: {'status': 99}),
        fake('b', more: {'status': 'many'}),
        {
          'id': 'b',
          'type': 'redirect',
          'isOn': true,
          'to': 'ftp://example.com',
        },
        {'id': 'b', 'type': 'slow', 'isOn': true, 'kilobits': 0},
        fake('a'),
      ]) {
        expect(await setRules([fake('a'), rule]), isNotNull, reason: '$rule');
      }
      expect(phone.activeRules.single.id, 'a');
      expect(page.rules[page.source('Phone')['id']], hasLength(1));
    });

    test('the phone can turn them all off', () async {
      await start();
      await setRules([fake('a'), fake('b')]);
      phone.turnOffRules();
      await dio.get('/a');
      expect(api.received, hasLength(1));
      await until(() => (page.source('Phone')['activeRules'] as List).isEmpty);
      expect(page.rules[page.source('Phone')['id']], hasLength(2));
    });

    testWidgets('the label can be moved and hidden, but not while something is '
        'changed', (tester) async {
      await tester.runAsync(start);
      await tester.pumpWidget(app);
      final label = find.text('Live on Test computer');
      final before = tester.getTopLeft(label);
      await tester.timedDrag(
        label,
        const Offset(60, -200),
        const Duration(milliseconds: 300),
      );
      await tester.pump();
      final moved = tester.getTopLeft(label) - before;
      expect(moved.dx, closeTo(60, 30));
      expect(moved.dy, closeTo(-200, 30));
      // It can not leave the screen.
      await tester.timedDrag(
        label,
        const Offset(3000, -3000),
        const Duration(milliseconds: 300),
      );
      await tester.pump();
      expect(tester.getTopRight(find.byIcon(Icons.close)).dx, lessThan(800));
      expect(tester.getTopLeft(label).dy, greaterThan(0));

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      expect(label, findsNothing);
      expect(phone.isConnected, isTrue);

      await tester.runAsync(() => setRules([fake('a')]));
      await tester.pump();
      expect(find.text('Changed by Test computer'), findsOneWidget);
      expect(find.byIcon(Icons.close), findsNothing);
      await tester.tap(find.text('Turn off'));
      await tester.pump();
      expect(label, findsNothing);

      // A new connection shows it again.
      await tester.runAsync(phone.disconnect);
      await tester.pump();
      await tester.runAsync(phone.reconnect);
      await tester.pump();
      expect(label, findsOneWidget);
      await tester.runAsync(phone.disconnect);
      await tester.pumpWidget(const SizedBox());
      inspector = newInspector();
    });

    testWidgets('the phone offers to reconnect, edit and forget', (
      tester,
    ) async {
      Future<void> tap(String text) async {
        await tester.ensureVisible(find.text(text));
        await tester.tap(find.text(text));
        await tester.pump();
      }

      // The connection itself needs real time.
      Future<void> tapAndWait(String text, bool Function() test) async {
        await tester.runAsync(() async {
          await tester.ensureVisible(find.text(text));
          await tester.tap(find.text(text));
          await until(test);
        });
        await tester.pumpAndSettle();
      }

      await tester.runAsync(connect);
      await tester.pumpWidget(app);
      inspector.showLiveViewer();
      await tester.pumpAndSettle();
      await tapAndWait('Disconnect', () => !phone.isConnected);
      expect(find.text('Not connected to Test computer'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tapAndWait('Reconnect', () => phone.isConnected);
      expect(find.text('Connected to Test computer'), findsOneWidget);

      await tap('Edit');
      expect(
        find.widgetWithText(TextField, '127.0.0.1:${network.port}'),
        findsOneWidget,
      );
      await tester.enterText(find.widgetWithText(TextField, 'Phone'), 'Other');
      await tapAndWait(
        'Connect',
        () => phone.isConnected && phone.savedPhoneName == 'Other',
      );
      expect(find.text('Connected to Test computer'), findsOneWidget);

      await tapAndWait('Disconnect', () => !phone.isConnected);
      await tapAndWait(
        'Forget this computer',
        () => phone.savedAddress == null,
      );
      expect(find.widgetWithText(TextField, 'Other'), findsNothing);
      expect(find.text('Connect'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      inspector = newInspector();
    });

    testWidgets('the open tab follows a link and leaves fields alone', (
      tester,
    ) async {
      Finder field(String text) => find.widgetWithText(TextField, text);
      await tester.runAsync(connect);
      await tester.pumpWidget(app);
      inspector.showLiveViewer();
      await tester.pumpAndSettle();

      inspector.showLiveViewer(link: 'https://example.com');
      await tester.pumpAndSettle();
      expect(find.textContaining('not a link from the viewer'), findsOneWidget);

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.enterText(field('Phone'), '');
      await tester.enterText(field('127.0.0.1:${network.port}'), '');
      await tester.runAsync(() async {
        phone.capture(details(1));
        await until(() => phone.waitingCount == 0);
      });
      await tester.pumpAndSettle();
      expect(field('Phone'), findsNothing);
      expect(field('127.0.0.1:${network.port}'), findsNothing);

      await tester.tap(find.text('Cancel'));
      await tester.runAsync(phone.disconnect);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      inspector.showLiveViewer(
        link: 'requests-inspector://192.168.1.9:9394/?code=ABCD-EFGH',
      );
      await tester.pumpAndSettle();
      expect(field('192.168.1.9:9394'), findsOneWidget);
      expect(field('ABCD-EFGH'), findsOneWidget);
      expect(find.textContaining('not a link from the viewer'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      inspector = newInspector();
    });

    testWidgets('one request is not called several', (tester) async {
      await tester.runAsync(() async {
        await connect();
        await page.close();
        await until(() => phone.isConnected && !phone.isSending);
        phone.capture(details(1));
      });
      await tester.pumpWidget(app);
      inspector.showLiveViewer();
      await tester.pumpAndSettle();
      expect(
        find.textContaining('1 request is waiting. It is sent'),
        findsOneWidget,
      );
      phone.capture(details(2));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('2 requests are waiting. They are sent'),
        findsOneWidget,
      );
      await tester.runAsync(phone.disconnect);
      await tester.pumpWidget(const SizedBox());
      inspector = newInspector();
    });

    testWidgets('the phone shows them on top of the app and in the inspector', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await start();
        await setRules([fake('a', address: '*/users'), fake('b')]);
        await dio.get('/users');
      });
      await tester.pumpWidget(app);
      expect(find.text('Changed by Test computer'), findsOneWidget);
      inspector.showInspector();
      await tester.pump();
      // In the list of the inspector.
      expect(find.textContaining('Faked', findRichText: true), findsOneWidget);
      inspector.showLiveViewer();
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Connected\nComputer'), findsOneWidget);
      expect(find.text('Faked: */users'), findsOneWidget);
      expect(find.text('Faked: all requests'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Turn all of this off'),
        100,
        scrollable: find
            .descendant(
              of: find.byType(LiveViewerPanel),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('Turn all of this off'));
      await tester.pump();
      expect(phone.activeRules, isEmpty);
      expect(find.text('Turn all of this off'), findsNothing);

      await tester.runAsync(() => setRules([fake('a')]));
      inspector.hideInspector();
      await tester.pump();
      await tester.tap(find.text('Turn off'));
      await tester.pump();
      expect(phone.activeRules, isEmpty);
      expect(find.text('Live on Test computer'), findsOneWidget);

      // The computer ends the connection.
      await tester.runAsync(() async {
        await setRules([fake('a')]);
        page.send({'t': 'removePhone', 'source': page.source('Phone')['id']});
        await until(() => phone.status == LiveViewerStatus.off);
      });
      await tester.pump();
      expect(find.textContaining('real server again'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pump();
      expect(find.textContaining('real server again'), findsNothing);
      // This ends the inspector, and tearDown needs one.
      await tester.pumpWidget(const SizedBox());
      inspector = newInspector();
    });

    test('they stay on while the connection is gone for a moment', () async {
      await start();
      await setRules([fake('a')]);
      network.cut();
      await until(() => !phone.isConnected);
      expect((await dio.get('/a')).data, {'from': 'a'});
      network.restore();
      await until(() => phone.isConnected);
      expect((await dio.get('/a')).data, {'from': 'a'});
      expect(api.received, isEmpty);
      await until(() => page.source('Phone')['isOnline'] == true);
      expect(page.source('Phone')['activeRules'], ['a']);
      expect(phone.rulesNotice, isNull);
    });

    test('a longer break ends them, with a message on the phone', () async {
      final viewer = LiveViewer(
        isAllowed: true,
        onSentAgain: (_) {},
        ruleGracePeriod: const Duration(milliseconds: 300),
      );
      addTearDown(viewer.dispose);
      await connect(viewer);
      await allowControl(viewer);
      await setRules([fake('a')]);
      network.cut();
      await until(() => !viewer.isConnected);
      expect(viewer.activeRules, hasLength(1));
      await until(() => viewer.activeRules.isEmpty);
      await until(() => viewer.rulesNotice != null);
      expect(viewer.rulesNotice, contains('real server'));
      network.restore();
      await until(() => viewer.isConnected);
      await until(() => page.source('Phone')['isOnline'] == true);
      // Nothing turns them on again by itself.
      expect(viewer.activeRules, isEmpty);
      await until(() => (page.source('Phone')['activeRules'] as List).isEmpty);
      viewer.dismissRulesNotice();
      expect(viewer.rulesNotice, isNull);
    });

    test('ending the connection ends them at once', () async {
      await start();
      await setRules([fake('a')]);
      page.send({'t': 'removePhone', 'source': page.source('Phone')['id']});
      await until(() => phone.status == LiveViewerStatus.off);
      expect(phone.activeRules, isEmpty);
      expect(phone.rulesNotice, contains('real server'));
      await dio.get('/a');
      expect(api.received, hasLength(1));
    });

    test('stopping the viewer ends them at once', () async {
      await start();
      await setRules([fake('a')]);
      await server.close();
      await until(() => phone.isWaitingForViewer);
      expect(phone.activeRules, isEmpty);
      expect(phone.allowsControl, isFalse);
      expect(phone.rulesNotice, contains('real server'));
    });

    test('with two phones each has its own', () async {
      final phoneB = LiveViewer(isAllowed: true, onSentAgain: (_) {});
      addTearDown(phoneB.dispose);
      await connect();
      await connect(phoneB, 'Tablet');
      await allowControl();
      await allowControl(phoneB, 'Tablet');
      await setRules([fake('a')]);
      await setRules([fake('b'), fake('c')], 'Tablet');
      expect(phone.activeRules.single.id, 'a');
      expect([for (final rule in phoneB.activeRules) rule.id], ['b', 'c']);
      await setRules([]);
      expect(phone.activeRules, isEmpty);
      expect(phoneB.activeRules, hasLength(2));
    });
  });

  group('another server', () {
    late TestApi other;

    setUp(() async => other = await TestApi.start());
    tearDown(() => other.close());

    Map<String, dynamic> redirect([Map<String, dynamic> more = const {}]) => {
      'id': 'r',
      'type': 'redirect',
      'isOn': true,
      'match': {'address': '${api.url}/v1/*'},
      'to': '${other.url}/mock',
      'removePrefix': '/v1',
      ...more,
    };

    final body = {
      'name': 'Ada',
      'password': 'body-secret',
      'cards': [
        {'pin': '1234', 'number': 12345678901234567},
      ],
      'text': '{"token":"text-secret","a":1}',
    };

    Future<void> post([String path = '/v1/pay']) => dio.post(
      '$path?page=2&token=url-secret&user%5Bsecret%5D=x&sort=a%20b',
      data: body,
      options: Options(headers: {'Cookie': 'session=1', 'X-App': 'demo'}),
    );

    test('gets the request without its secrets', () async {
      await start();
      expect(await setRules([redirect()]), isNull);
      await post();
      expect(api.received, isEmpty);
      final sent = other.received.single;
      expect(sent.method, 'POST');
      expect(sent.uri.path, '/mock/pay');
      expect(sent.uri.query, 'page=2&sort=a%20b');
      expect(sent.headers.value('x-app'), 'demo');
      expect(sent.headers.value('authorization'), isNull);
      expect(sent.headers.value('cookie'), isNull);
      expect(sent.headers.value('host'), Uri.parse(other.url).authority);
      expect(jsonDecode(sent.body), {
        'name': 'Ada',
        'cards': [
          {'number': 12345678901234567},
        ],
        'text': '{"a":1}',
      });
      expect(sent.body, isNot(contains('secret')));

      await until(() => page.entries.isNotEmpty);
      final entry = page.entries.values.single;
      // The list shows what the app asked for.
      expect(entry['url'], '${api.url}/v1/pay');
      expect(entry['labels'], ['Redirected to ${other.url}']);

      await post('/v2/pay');
      expect(api.received, hasLength(1));
      expect(other.received, hasLength(1));
    });

    test('gets what the person allowed for this rule', () async {
      await start();
      await setRules([
        redirect({
          'allowed': ['Authorization', 'token'],
        }),
      ]);
      await post();
      final sent = other.received.single;
      expect(sent.headers.value('authorization'), secret);
      expect(sent.headers.value('cookie'), isNull);
      expect(sent.uri.query, 'page=2&token=url-secret&sort=a%20b');
      expect(sent.body, isNot(contains('body-secret')));
    });

    test(
      'the computer sees which fields stay behind, without values',
      () async {
        await start();
        await post();
        await until(() => page.entries.isNotEmpty);
        final id = page.entries.keys.single;
        expect(
          await page.command({'t': 'preview', 'id': id, 'rule': redirect()}),
          isNull,
        );
        final preview = page.data! as Map;
        expect(preview['address'], '${other.url}/mock/pay');
        expect(preview['headers'], containsAll(['X-App', 'content-type']));
        expect(preview['headers'], isNot(contains('Authorization')));
        expect(preview['removed'], {
          'headers': unorderedEquals(['Authorization', 'Cookie']),
          'query': unorderedEquals(['token', 'secret']),
          'body': unorderedEquals(['password', 'pin', 'token']),
        });
        expect(page.raw.toString(), isNot(contains('-secret')));
        expect(
          await page.command({
            't': 'preview',
            'id': id,
            'rule': redirect({'to': 'nowhere'}),
          }),
          contains('http://'),
        );
        expect(other.received, isEmpty);
      },
    );

    test('a redirect to a third server takes no secrets along', () async {
      final third = await TestApi.start();
      addTearDown(third.close);
      other.redirects['/mock/go'] = (302, '${third.url}/there');
      other.redirects['/mock/near'] = (302, '/mock/here');
      await start();
      await setRules([
        redirect({
          'allowed': ['authorization', 'cookie'],
        }),
      ]);
      final options = Options(headers: {'Cookie': 'session=1', 'X-App': 'a'});
      await dio.get('/v1/go', options: options);
      expect(other.received.single.headers.value('authorization'), secret);
      final followed = third.received.single;
      expect(followed.uri.path, '/there');
      expect(followed.headers.value('x-app'), 'a');
      expect(followed.headers.value('authorization'), isNull);
      expect(followed.headers.value('cookie'), isNull);

      // On the same server what was allowed is still allowed.
      await dio.get('/v1/near', options: options);
      expect(other.received.last.uri.path, '/mock/here');
      expect(other.received.last.headers.value('authorization'), secret);

      other.redirects['/mock/loop'] = (302, '/mock/loop');
      await expectLater(dio.get('/v1/loop'), throwsA(isA<DioException>()));
      expect(api.received, isEmpty);
    });

    test('is followed after a request with a body', () async {
      other.redirects['/mock/pay'] = (303, '/mock/paid');
      await start();
      await setRules([redirect()]);
      final response = await dio.post('/v1/pay', data: {'a': 1});
      expect(response.data['ok'], isTrue);
      expect(
        [for (final request in other.received) request.method],
        ['POST', 'GET'],
      );
    });

    test('is not used for a body that can not be checked', () async {
      await start();
      await setRules([redirect()]);
      FormData form({bool hasFile = true}) => FormData.fromMap({
        'name': 'Ada',
        'password': 'body-secret',
        if (hasFile) 'file': MultipartFile.fromString('abc', filename: 'a.txt'),
      });
      for (final data in [
        form(),
        'password is x',
        [1, 2, 3],
      ]) {
        await expectLater(
          dio.post('/v1/upload', data: data),
          throwsA(
            isA<DioException>().having(
              (e) => e.message,
              'message',
              contains('can not be checked'),
            ),
          ),
        );
      }
      expect(api.received, isEmpty);
      expect(other.received, isEmpty);

      await dio.post('/v1/upload', data: form(hasFile: false));
      expect(other.received.single.body, contains('Ada'));
      expect(other.received.single.body, isNot(contains('body-secret')));

      await setRules([
        redirect({'allowUnchecked': true}),
      ]);
      await dio.post('/v1/upload', data: form());
      expect(other.received.last.body, contains('abc'));
      expect(other.received.last.body, isNot(contains('body-secret')));
      expect(api.received, isEmpty);
    });

    test('works for the GraphQL link and for requests sent again', () async {
      await start();
      final link = linkTo('${api.url}/v1/graphql');
      await setRules([
        redirect({'to': other.url}),
      ]);
      expect((await link.request(graphql).first).data, {
        'user': {'name': 'Ada'},
      });
      expect(api.received, isEmpty);
      final sent = other.received.single;
      expect(sent.headers.value('authorization'), isNull);
      expect(jsonDecode(sent.body)['variables'], {'page': 2});
      expect(jsonDecode(sent.body)['query'], contains('GetUser'));
      await until(() => page.entries.isNotEmpty);

      expect(
        await page.command({'t': 'send', 'id': page.entries.keys.single}),
        isNull,
      );
      expect(api.received, isEmpty);
      expect(other.received.last.headers.value('authorization'), isNull);
      await until(() => page.entries.length == 2);
      expect(page.entries.values.last['labels'], [
        'Redirected to ${other.url}',
      ]);
    });

    test('that does not answer is an error, not the real server', () async {
      await start();
      await setRules([redirect()]);
      await other.close();
      await expectLater(post(), throwsA(isA<DioException>()));
      expect(api.received, isEmpty);
      await until(() => page.entries.isNotEmpty);
      expect(page.entries.values.single['status'], 0);
    });
  });

  group('slow network', () {
    Map<String, dynamic> slow(Map<String, dynamic> more) => {
      'id': 's',
      'type': 'slow',
      'isOn': true,
      'match': {'address': '*/slow*'},
      ...more,
    };

    test('adds a delay for matching requests only', () async {
      await start();
      await setRules([
        slow({'delay': 300}),
      ]);
      expect(await timeOf(() => dio.get('/slow')), greaterThanOrEqualTo(295));
      expect(await timeOf(() => dio.get('/fast')), lessThan(250));
      expect(api.received, hasLength(2));
      await until(() => page.entries.length == 2);
      final [first, second] = page.entries.values.toList();
      expect(first['labels'], ['Slowed']);
      expect(first['duration'], greaterThanOrEqualTo(295));
      expect(second['labels'], isEmpty);
      await setRules([
        slow({'delay': 300, 'isOn': false}),
      ]);
      expect(await timeOf(() => dio.get('/slow')), lessThan(250));
    });

    test('limits the speed', () async {
      api.large = 'x' * 10000;
      await start();
      await setRules([
        slow({'kilobits': 200, 'match': <String, dynamic>{}}),
      ]);
      // 10,000 bytes at 200 kilobits per second take 400 ms.
      expect(await timeOf(() => dio.get('/large')), inInclusiveRange(395, 900));
      expect(
        await timeOf(() => dio.post('/small', data: 'x' * 10000)),
        inInclusiveRange(395, 900),
      );
      final stream = await dio.get<ResponseBody>(
        '/large',
        options: Options(responseType: ResponseType.stream),
      );
      expect(
        await timeOf(() => stream.data!.stream.drain<void>()),
        inInclusiveRange(395, 900),
      );
    });

    test('offline and failures never reach the server', () async {
      await start();
      for (final rule in [
        slow({'offline': true}),
        slow({'failures': 100}),
      ]) {
        await setRules([rule]);
        await expectLater(
          dio.get('/slow'),
          throwsA(
            isA<DioException>()
                .having((e) => e.type, 'type', DioExceptionType.connectionError)
                .having((e) => e.error, 'error', isA<SocketException>()),
          ),
        );
      }
      expect(api.received, isEmpty);
      await until(() => page.entries.length == 2);
      expect(page.entries.values.last['labels'], ['Slowed']);
      expect(page.entries.values.last['status'], 0);
      await setRules([
        slow({'failures': 0}),
      ]);
      await dio.get('/slow');
      expect(api.received, hasLength(1));
    });

    test('works for the GraphQL link', () async {
      await start();
      final link = linkTo('${api.url}/graphql');
      final all = {'match': <String, dynamic>{}};
      await setRules([
        slow({...all, 'delay': 300}),
      ]);
      expect(
        await timeOf(() => link.request(graphql).first),
        greaterThanOrEqualTo(295),
      );
      await setRules([
        slow({...all, 'offline': true}),
      ]);
      await expectLater(
        link.request(graphql).first,
        throwsA(
          isA<gql.ServerException>().having(
            (e) => e.originalException,
            'originalException',
            isA<SocketException>(),
          ),
        ),
      );
      expect(api.received, hasLength(1));
      await until(() => page.entries.length == 2);
      expect(page.entries.values.first['labels'], ['Slowed']);
      expect(page.entries.values.first['duration'], greaterThanOrEqualTo(295));
    });

    test('works together with a fake response', () async {
      await start();
      await setRules([
        slow({'delay': 200}),
        fake('a'),
      ]);
      expect(await timeOf(() => dio.get('/slow')), greaterThanOrEqualTo(195));
      expect(api.received, isEmpty);
      await until(() => page.entries.isNotEmpty);
      expect(page.entries.values.single['labels'], ['Faked', 'Slowed']);
      await setRules([
        fake('a', more: {'status': 500}),
        slow({'kilobits': 1, 'match': <String, dynamic>{}}),
      ]);
      // The decoded body counts as 11 bytes, so 88 ms at 1 kilobit per second.
      expect(
        await timeOf(
          () => dio.get('/slow').then<void>((_) {}, onError: (_) {}),
        ),
        greaterThanOrEqualTo(80),
      );
    });
  });
}

class _Broken {
  Object toJson() => throw StateError('no');

  @override
  String toString() => throw StateError('no');
}

/// Says whether a frame was made of it.
class _Encoded {
  _Encoded([this.text = 'encoded']);

  final String text;

  /// How often somebody asked for the JSON.
  int reads = 0;

  Object toJson() {
    reads++;
    return text;
  }
}
