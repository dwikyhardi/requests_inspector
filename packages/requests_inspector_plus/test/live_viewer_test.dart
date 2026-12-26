import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/curl_command_generator.dart';
import 'package:requests_inspector_plus/src/har_generator.dart';
import 'package:requests_inspector_plus/src/live_viewer/captured_request.dart';
import 'package:requests_inspector_plus/src/live_viewer/live_viewer_panel.dart';
import 'package:requests_inspector_plus/src/live_viewer/pairing_code.dart';
import 'package:requests_inspector_plus/src/live_viewer/rules.dart';
import 'package:requests_inspector_plus/src/live_viewer/unmask.dart';
import 'package:requests_inspector_plus/src/live_viewer/frame.dart';
import 'package:requests_inspector_plus/src/live_viewer/wire.dart';

/// The connection itself is tested in `apps/viewer/core/test`, with the real server.
void main() {
  final masker = SensitiveDataMasker();

  dynamic merge(dynamic real, dynamic Function(dynamic shown) edit) {
    final shown = masker.mask(real);
    return unmask(
      real: real,
      shown: shown,
      edited: edit(shown),
      masker: masker,
    );
  }

  group('a masked value', () {
    const real = {
      'amount': 5,
      'password': 'p1',
      'cards': [
        {'pin': '1', 'name': 'a'},
        {'pin': '2', 'name': 'b'},
      ],
    };

    test('becomes the real value when it was left alone', () {
      expect(merge(real, (shown) => shown), real);
      expect(merge(real, (shown) => {...shown, 'amount': 6}), {
        ...real,
        'amount': 6,
      });
      expect(
        merge(
          real,
          (shown) => {
            ...shown,
            'cards': [
              {'pin': '***', 'name': 'a'},
              {'pin': '***', 'name': 'changed'},
            ],
          },
        )['cards'],
        [
          {'pin': '1', 'name': 'a'},
          {'pin': '2', 'name': 'changed'},
        ],
      );
    });

    test('follows its list item when the order changes', () {
      expect(
        merge(
          real,
          (shown) => {
            ...shown,
            'cards': [shown['cards'][1], shown['cards'][0]],
          },
        )['cards'],
        [
          {'pin': '2', 'name': 'b'},
          {'pin': '1', 'name': 'a'},
        ],
      );
    });

    test('is not guessed when several items of a list changed', () {
      Map<String, dynamic> card(String name, [String pin = '***']) => {
        'pin': pin,
        'name': name,
      };
      // Swapped and renamed, or only renamed?
      expect(
        () => merge(
          real,
          (shown) => {
            ...shown,
            'cards': [card('b2'), card('a2')],
          },
        ),
        throwsA(isA<MaskedValueException>()),
      );
      final typed = [card('b2', '7'), card('a2', '8')];
      expect(
        merge(real, (shown) => {...shown, 'cards': typed})['cards'],
        typed,
      );
      expect(merge([1, 2, 3], (_) => [4, 5, 3]), [4, 5, 3]);
    });

    test('can be replaced and removed', () {
      expect(merge(real, (shown) => {...shown, 'password': 'new'}), {
        ...real,
        'password': 'new',
      });
      expect(merge(real, (shown) => {'amount': 5}), {'amount': 5});
    });

    test('inside a JSON text is found too', () {
      expect(
        merge(
          '{"amount":5,"pin":"1234"}',
          (shown) => '{"amount":6,"pin":"***"}',
        ),
        '{"amount":6,"pin":"1234"}',
      );
    });

    test('in a JSON text leaves other numbers as they are written', () {
      const text =
          '{"id":123456789012345678901234,"price":1.10,"big":[9223372036854775808],'
          '"note":"1.10","n":"a","token":"s"}';
      expect(
        merge(text, (shown) => shown.replaceFirst('"n":"a"', '"n":"b"')),
        text.replaceFirst('"n":"a"', '"n":"b"'),
      );
      expect(
        merge(
          text,
          (shown) =>
              shown.replaceFirst('"n":"a"', '"n":98765432109876543210.50'),
        ),
        text.replaceFirst('"n":"a"', '"n":98765432109876543210.50'),
      );
    });

    test('that is a number is not sent from a JSON text either', () {
      final masker = SensitiveDataMasker(maskValueBuilder: (_, _) => 0);
      const real = '{"pin":1234,"a":1}';
      dynamic send(String edited) => unmask(
        real: real,
        shown: masker.mask(real),
        edited: edited,
        masker: masker,
      );
      expect(send('{"pin":0,"a":2}'), '{"pin":1234,"a":2}');
      expect(send('{"pin":0,"a":0}'), '{"pin":1234,"a":0}');
      expect(
        () => send('{"more":{"pin":0},"a":1}'),
        throwsA(isA<MaskedValueException>()),
      );
    });

    test('is never sent when the real value is not certain', () {
      for (final edit in <dynamic Function(dynamic)>[
        (_) => {'amount': '***'},
        (_) => {'copy': 'Bearer ***'},
        (_) => {
          'more': {'password': '***'},
        },
        (_) => ['***'],
        (_) => 'password=***',
        (shown) => {
          ...shown,
          'cards': [
            {'pin': '***', 'name': 'x'},
          ],
        },
      ]) {
        expect(
          () => merge(real, edit),
          throwsA(isA<MaskedValueException>()),
          reason: '${edit(masker.mask(real))}',
        );
      }
      // Which of two equal items was removed?
      expect(
        () => merge([
          {'pin': '1'},
          {'pin': '2'},
        ], (shown) => [shown[0]]),
        throwsA(isA<MaskedValueException>()),
      );
    });
  });

  group('an edited request', () {
    final request = CapturedRequest(
      method: 'POST',
      url: 'https://api.example.com/pay',
      query: 'page=1&token=t1',
      queryParameters: const {'page': '1', 'token': 't1'},
      headers: const {'Authorization': 'Bearer real'},
      body: const {'amount': 5},
      masker: masker,
    );

    test('keeps what was not edited', () {
      final edited = request.edited(request.show(), {'requestMethod': 'PUT'});
      expect(edited.method, 'PUT');
      expect(edited.address, request.address);
      expect(edited.headers, request.headers);
    });

    test('puts real values back in the query', () {
      final edited = request.edited(request.show(), {
        'queryParameters': {'page': '2', 'token': '***'},
      });
      expect(edited.address, 'https://api.example.com/pay?page=2&token=t1');
    });

    test('is refused for another server while something is masked', () {
      for (final url in [
        'https://evil.example.com/pay',
        'http://api.example.com/pay',
        'https://api.example.com:8443/pay',
      ]) {
        expect(
          () => request.edited(request.show(), {'url': url}),
          throwsA(isA<SendAgainException>()),
        );
      }
      final open = CapturedRequest(method: 'GET', url: 'https://a.example/x');
      expect(
        open.edited(open.show(), {'url': 'https://b.example/x'}).address,
        'https://b.example/x',
      );
    });

    test('is refused for another server for a nested name too', () {
      for (final body in [
        FormData.fromMap({
          'user': {'password': 'x'},
        }),
        {'user[password]': 'x'},
        _Login('x'),
      ]) {
        final request = CapturedRequest(
          method: 'POST',
          url: 'https://a.example/x',
          body: body,
          masker: masker,
        );
        expect(
          () => request.edited(request.show(), {'url': 'https://b.example/x'}),
          throwsA(isA<SendAgainException>()),
        );
      }
    });

    test('keeps the hidden values of an object of the app', () {
      final request = CapturedRequest(
        method: 'POST',
        url: 'https://a.example/x',
        body: _Login('real'),
        masker: masker,
      );
      final edited = request.edited(request.show(), {
        'requestBody': {'name': 'bob', 'password': '***'},
      });
      expect(edited.body, {'name': 'bob', 'password': 'real'});
      expect(
        request.edited(request.show(), {'requestMethod': 'PUT'}).body,
        same(request.body),
      );
    });

    test('may keep a method that has other characters', () {
      final request = CapturedRequest(
        method: 'M-SEARCH',
        url: 'https://a.example/x',
      );
      final edited = request.edited(request.show(), {
        'headers': {'x': '1'},
      });
      expect(edited.method, 'M-SEARCH');
      expect(
        () => request.edited(request.show(), {'requestMethod': 'A B'}),
        throwsA(isA<SendAgainException>()),
      );
    });

    test('with bytes keeps them, and they can not be edited', () {
      final request = CapturedRequest(
        method: 'POST',
        url: 'https://a.example/x',
        body: Uint8List.fromList([1, 2]),
      );
      final edited = request.edited(request.show(), {'requestMethod': 'PUT'});
      expect(edited.body, same(request.body));
      // The body field of a viewer that does not know about bytes.
      expect(
        () => request.edited(request.show(), {
          'requestBody': '<binary data, 2 bytes> ',
        }),
        throwsA(isA<SendAgainException>()),
      );
    });

    test('with other variables keeps the numbers beside them', () {
      final request = CapturedRequest(
        method: 'POST',
        url: 'https://a.example/x',
        body: '{"query":"{ a }","id":123456789012345678901234,"variables":{}}',
      );
      expect(
        request.edited(request.show(), {
          'graphqlRequestVars': {'b': 1},
        }).body,
        '{"query":"{ a }","id":123456789012345678901234,"variables":{"b":1}}',
      );
    });

    test('with form data can be sent again, but not edited', () {
      final form = CapturedRequest(
        method: 'POST',
        url: 'https://a.example/x',
        body: FormData.fromMap({'a': '1'}),
        masker: masker,
      );
      final edited = form.edited(form.show(), {'requestMethod': 'PUT'});
      expect(edited.body, same(form.body));
      expect(
        () => form.edited(form.show(), {'requestBody': {}}),
        throwsA(isA<SendAgainException>()),
      );
    });
  });

  test('a redirect rule leaves nested secret fields out and lists them', () {
    for (final (body, kept) in [
      (
        FormData.fromMap({
          'user': {'password': 'x', 'name': 'ada'},
          'user[pin]': MultipartFile.fromBytes([1]),
        }),
        (dynamic sent) =>
            sent.fields.single.key == 'user[name]' && sent.files.isEmpty,
      ),
      (
        {'user[password]': 'x', 'user[pin]': 'y', 'a': 1},
        (dynamic sent) => sent.length == 1 && sent['a'] == 1,
      ),
      (
        _WritesItself('{"password":"x","pin":"y","a":1}'),
        (dynamic sent) => sent == '{"a":1}',
      ),
    ]) {
      final request = CapturedRequest(
        method: 'POST',
        url: 'https://a.example/x',
        body: body,
      );
      final sent = RedirectRule({
        'id': 'r1',
        'type': 'redirect',
        'to': 'https://b.example',
        'allowUnchecked': true,
      }).prepare(request);
      expect(kept(sent.body), isTrue);
      expect(sent.removed['body'], {'password', 'pin'});
    }
  });

  test('a redirect rule refuses an object that becomes plain text', () {
    final rule = RedirectRule({
      'id': 'r1',
      'type': 'redirect',
      'to': 'https://b.example',
    });
    expect(
      () => rule.prepare(
        CapturedRequest(
          method: 'POST',
          url: 'https://a.example/x',
          body: _WritesItself('password=x'),
        ),
      ),
      throwsA(isA<RuleException>()),
    );
  });

  group('the copy for the computer', () {
    Future<(Map<String, dynamic>, List<dynamic>)> encode(
      RequestDetails details,
    ) async {
      final lines = utf8.decode(await encodeFrame({'t': 'x'}, details));
      final [header, ...parts] = lines.split('\n').map(jsonDecode).toList();
      return (header['summary'] as Map<String, dynamic>, parts);
    }

    test('has no real value behind a mask', () async {
      final shown =
          CapturedRequest(
            method: 'post',
            url: 'https://a.example/x',
            headers: const {'authorization': 'real-1'},
            body: FormData.fromMap({'password': 'real-2', 'name': 'Ada'}),
            masker: masker,
          ).show(
            statusCode: 200,
            responseHeaders: {
              'set-cookie': ['real-3'],
            },
            responseBody: {'token': 'real-4'},
            labels: ['Edited'],
          );
      final (summary, parts) = await encode(shown);
      expect('$summary$parts', isNot(contains('real-')));
      expect(summary['method'], 'POST');
      expect(summary['labels'], ['Edited']);
      expect(summary['viewOnly'], isNull);
      expect(parts, hasLength(wireParts.length));
    });

    test('cuts a huge body and says so', () async {
      final (summary, parts) = await encode(
        RequestDetails(
          requestMethod: RequestMethod.GET,
          url: 'https://a.example/x',
          responseBody: ['x' * (maxPartLength + 1)],
        ),
      );
      expect(summary['cut'], ['responseBody']);
      expect((parts.last as String).length, cutPartLength);
    });

    test('has the operation that was sent, not the first one', () async {
      final request = CapturedRequest(
        method: 'POST',
        url: 'https://a.example/graphql',
        body: const {
          'operationName': 'Second',
          'query': 'query First { a } query Second { b }',
        },
        isGraphQLLink: true,
      );
      final (summary, _) = await encode(request.show());
      expect(summary['operation'], 'Second');
      expect(summary['name'], '');
      final rule = SlowRule({
        'id': 'r1',
        'match': {'operation': summary['operation']},
      });
      expect(rule.matches(request), isTrue);
    });

    test('says which parts are binary', () async {
      final (summary, parts) = await encode(
        CapturedRequest(
          method: 'POST',
          url: 'https://a.example/x',
          body: Uint8List(5),
        ).show(responseBody: Stream.value(Uint8List(1))),
      );
      expect(summary['binary'], ['requestBody', 'responseBody']);
      expect(parts[2], '<binary data, 5 bytes>');
      expect(parts.last, '<stream>');
      final (other, _) = await encode(
        CapturedRequest(
          method: 'POST',
          url: 'x',
          body: const <dynamic>[1],
        ).show(),
      );
      expect(other, isNot(contains('binary')));
    });

    test('measures what an object of the app becomes', () {
      final large = _Login('x' * (maxPartLength + 1));
      for (final body in [
        large,
        {
          'users': {large},
        },
      ]) {
        final request = CapturedRequest(method: 'POST', url: 'x', body: body);
        final ((header, _), length) = prepareFrame(
          {},
          request.show(),
          onPhone: true,
        );
        expect(header['summary']['cut'], ['requestBody']);
        expect(header['summary']['onPhone'], ['requestBody']);
        expect(length, lessThan(smallFrame));
      }
      // One that holds itself has no end.
      final endless = <String, dynamic>{};
      endless['me'] = endless;
      expect(roughLength(endless, maxPartLength), greaterThan(0));
    });

    test('says which requests can only be viewed', () async {
      Future<Object?> why(RequestDetails details) async =>
          (await encode(details)).$1['viewOnly'];
      expect(
        await why(RequestDetails(requestMethod: RequestMethod.GET, url: 'x')),
        'manual',
      );
      expect(
        await why(RequestDetails(requestMethod: RequestMethod.WS, url: 'x')),
        'websocket',
      );
      expect(
        await why(
          CapturedRequest(
            method: 'POST',
            url: 'x',
            body: Stream.value(Uint8List(1)),
          ).show(),
        ),
        'stream',
      );
    });
  });

  test('an address keeps its port, however it ends', () {
    for (final (text, port) in [
      ('192.168.1.5', LiveViewer.defaultPort),
      ('192.168.1.5/', LiveViewer.defaultPort),
      ('192.168.1.5:8000', 8000),
      (' 192.168.1.5:8000/ ', 8000),
      ('192.168.1.5:8000?a=1', 8000),
      ('192.168.1.5:443', 443),
      ('[::1]:8000/', 8000),
    ]) {
      expect(LiveViewer.parseAddress(text).port, port, reason: text);
    }
  });

  test('the pairing code forgives how it is typed, not what it says', () {
    final certificate = List.generate(100, (i) => i);
    final fingerprint = PairingCode.fingerprintOf(certificate);
    final code = PairingCode.parse(' $fingerprint-oi l d ');
    expect(code.secret, '011D');
    expect(code.matchesCertificate(certificate), isTrue);
    expect(code.matchesCertificate([...certificate, 1]), isFalse);
    for (final bad in ['', 'ABCD', 'U' * 20, 'A' * 21]) {
      expect(() => PairingCode.parse(bad), throwsFormatException);
    }
  });

  test('cURL can not be used to run another command', () {
    final command = CurlCommandGenerator(
      RequestDetails(
        requestMethod: RequestMethod.POST,
        url: "https://a.example/'; touch /tmp/x; '",
        headers: {'x': "'\$(id)"},
        requestBody: {'a': "it's @file"},
      ),
    ).generate();
    expect(
      command,
      "curl -X POST 'https://a.example/'\\''; touch /tmp/x; '\\''' "
      "-H 'x: '\\''\$(id)' "
      "--data-raw '{\"a\":\"it'\\''s @file\"}' -L -k ",
    );
  });

  test('cURL names an uploaded file without its folder on the phone', () {
    String command(String? filename) => CurlCommandGenerator(
      RequestDetails(
        requestMethod: RequestMethod.POST,
        url: 'https://a.example',
        headers: {
          'Content-Type': 'multipart/form-data; boundary=--x',
          'x': '1',
        },
        requestBody: FormData()
          ..files.add(
            MapEntry('photo', MultipartFile.fromBytes([1], filename: filename)),
          ),
      ),
    ).generate();
    // curl writes the content type itself, with the boundary it uses.
    String expected(String file) =>
        "curl -X POST 'https://a.example' -H 'x: 1' -F 'photo=@$file' -L -k ";
    expect(command('/data/user/0/app/cache/a.png'), expected('"a.png"'));
    expect(command(r'C:\photos\a.png'), expected('"a.png"'));
    expect(command('a;type=b,"c".png'), expected(r'"a;type=b,\"c\".png"'));
    expect(command('/cache/'), expected('"file"'));
    expect(command(null), expected('"file"'));
  });

  test('cURL writes control characters as escapes, and keeps their value', () {
    String body(String text) => CurlCommandGenerator(
      RequestDetails(
        requestMethod: RequestMethod.POST,
        url: 'https://a.example',
        requestBody: text,
      ),
    ).generate().split('--data-raw ').last;
    // NUL can not be in an argument, so it is left out.
    expect(
      body("it's\t1\\2\r\n\x1b[31m\x00\x7f\u009b7"),
      "\$'it\\'s\t1\\\\2\\015\n\\033[31m\\177\\302\\2337' -L -k ",
    );
    expect(body('a\tb\nc\\'), "'a\tb\nc\\' -L -k ");
  });

  test('a HAR file can hold many requests and their labels', () {
    final har = jsonDecode(
      const HarGenerator().generateAll([
        RequestDetails(
          requestMethod: RequestMethod.GET,
          url: 'https://a.example',
        ),
        CapturedRequest(method: 'GET', url: 'https://b.example').show(
          statusCode: 200,
          responseHeaders: {
            'x-a': ['1', '2'],
          },
          labels: ['Edited'],
        ),
      ]),
    );
    final [first, second] = har['log']['entries'] as List;
    expect(first['request']['url'], contains('a.example'));
    expect(first.containsKey('comment'), isFalse);
    expect(second['comment'], contains('Edited'));
    expect(jsonEncode(second['response']['headers']), contains('x-a'));
  });

  group('on the phone', () {
    Future<void> show(
      WidgetTester tester, {
      bool liveViewer = true,
      bool enabled = true,
    }) async {
      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        RequestsInspector(
          enabled: enabled,
          liveViewer: liveViewer,
          navigatorKey: navigatorKey,
          child: MaterialApp(
            navigatorKey: navigatorKey,
            home: const Text('The app'),
          ),
        ),
      );
    }

    testWidgets('the screen opens from a link, without connecting', (
      tester,
    ) async {
      await show(tester);
      expect(find.byType(LiveViewerChip), findsOneWidget);
      InspectorController().showLiveViewer(
        link: 'requests-inspector://192.168.1.9:9394/?code=ABCD-EFGH',
      );
      await tester.pumpAndSettle();
      expect(find.byType(LiveViewerPanel), findsOneWidget);
      expect(
        find.widgetWithText(TextField, '192.168.1.9:9394'),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextField, 'ABCD-EFGH'), findsOneWidget);
      expect(InspectorController().liveViewer.status, LiveViewerStatus.off);

      // The code is too short, so nothing is sent.
      await tester.ensureVisible(find.text('Connect'));
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.textContaining('20 letters and digits'), findsOneWidget);
    });

    testWidgets('the link of the QR code opens it, other links do not', (
      tester,
    ) async {
      Future<void> open(String link) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/navigation',
          const JSONMethodCodec().encodeMethodCall(
            MethodCall('pushRouteInformation', {'location': link}),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      await show(tester);
      await open('https://app.example/');
      expect(find.byType(LiveViewerPanel), findsNothing);
      await open('requests-inspector://192.168.1.9:9394/?code=ABCD-EFGH');
      expect(find.widgetWithText(TextField, 'ABCD-EFGH'), findsOneWidget);
    });

    testWidgets('all tabs have the same height on a small phone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await show(tester);
      InspectorController().showLiveViewer();
      await tester.pumpAndSettle();
      final heights = {
        for (final title in ['All', 'Request Details', 'Computer'])
          tester
              .getSize(
                find.ancestor(
                  of: find.text(title),
                  matching: find.byType(InkWell),
                ),
              )
              .height,
      };
      expect(heights, hasLength(1));
    });

    testWidgets('it is not offered when the app turned it off', (tester) async {
      await show(tester, liveViewer: false);
      expect(find.byType(LiveViewerChip), findsNothing);
      expect(InspectorController().liveViewer.isAllowed, isFalse);
      InspectorController().showLiveViewer(
        link: 'requests-inspector://192.168.1.9:9394/?code=ABCD',
      );
      await tester.pumpAndSettle();
      expect(find.byType(LiveViewerPanel), findsNothing);
    });
  });
}

class _Login {
  _Login(this.password);

  final String password;

  Map<String, dynamic> toJson() => {'name': 'ada', 'password': password};
}

/// An object whose `toJson` gives JSON text.
class _WritesItself {
  _WritesItself(this.text);

  final String text;

  String toJson() => text;
}
