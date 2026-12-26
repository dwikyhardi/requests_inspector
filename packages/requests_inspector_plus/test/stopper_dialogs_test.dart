import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/helpers/editable_text.dart';

/// Remembers what really leaves the app, and answers with [reply].
class _Network implements HttpClientAdapter {
  RequestOptions? sent;
  String body = '';
  ResponseBody Function() reply = () => ResponseBody.fromString('', 204);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    sent = options;
    if (requestStream != null) {
      body = utf8.decode([await for (final part in requestStream) ...part]);
    }
    return reply();
  }

  @override
  void close({bool force = false}) {}
}

const _headers = 1, _query = 2, _body = 3;
const _responseBody = 1, _responseHeaders = 2;

void main() {
  late _Network network;
  late Dio dio;

  setUp(() {
    network = _Network();
    dio = Dio(BaseOptions(baseUrl: 'https://one.example'))
      ..httpClientAdapter = network
      ..interceptors.add(RequestsInspectorInterceptor());
  });

  Future<void> start(WidgetTester tester, {bool isTall = true}) async {
    if (isTall) {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(800, 3000);
      addTearDown(tester.view.reset);
    }
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      RequestsInspector(
        navigatorKey: navigatorKey,
        showInspectorOn: ShowInspectorOn.None,
        child: MaterialApp(navigatorKey: navigatorKey, home: const Scaffold()),
      ),
    );
  }

  Finder field(int index) => find.byType(TextField).at(index);

  String text(WidgetTester tester, int index) =>
      tester.widget<TextField>(field(index)).controller!.text;

  Future<void> replace(
    WidgetTester tester,
    int index,
    String from,
    String to,
  ) async {
    expect(text(tester, index), contains(from));
    await tester.enterText(
      field(index),
      text(tester, index).replaceFirst(from, to),
    );
  }

  Future<void> press(WidgetTester tester, String button) async {
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
  }

  /// Opens the Stopper of the request that [send] makes.
  Future<Future<Response>> stop(
    WidgetTester tester,
    Future<Response> Function() send, {
    bool isTall = true,
  }) async {
    await start(tester, isTall: isTall);
    InspectorController().requestStopperEnabled = true;
    final answer = send();
    await tester.pumpAndSettle();
    expect(find.byType(RequestStopperEditorDialog), findsOneWidget);
    return answer;
  }

  /// Opens the Stopper of a response with [data].
  Future<Future<Response>> stopResponse(
    WidgetTester tester,
    Object? data, {
    int status = 200,
  }) async {
    network.reply = () => ResponseBody.fromString(
      data is String ? data : jsonEncode(data),
      status,
      headers: {
        'content-type': [data is String ? 'text/plain' : 'application/json'],
        'x-page-count': ['7'],
        'set-cookie': ['a=1', 'b=2'],
      },
    );
    await start(tester);
    InspectorController().responseStopperEnabled = true;
    final answer = dio.get('/', options: Options(validateStatus: (_) => true));
    await tester.pumpAndSettle();
    expect(find.byType(ResponseStopperEditorDialog), findsOneWidget);
    return answer;
  }

  group('the request Stopper', () {
    testWidgets('sends null as null after another edit', (tester) async {
      await stop(
        tester,
        () => dio.post(
          '/',
          data: {'note': null, 'n': 1},
          options: Options(headers: {'x-a': null, 'x-b': 'old'}),
        ),
      );
      await replace(tester, _body, '1', '2');
      await replace(tester, _headers, 'old', 'new');
      await press(tester, 'Send');
      expect(network.body, '{"note":null,"n":2}');
      expect(network.sent!.headers, containsPair('x-a', null));
      expect(network.sent!.headers, containsPair('x-b', 'new'));
    });

    testWidgets('sends the values of the app when nothing was typed', (
      tester,
    ) async {
      final data = {'n': 1.0, 'text': 'a'};
      await stop(tester, () => dio.post('/', data: data));
      await replace(tester, _headers, '{', '{"x-new": "1",');
      await press(tester, 'Send');
      expect(network.sent!.data, same(data));
      expect(network.sent!.headers['x-new'], '1');
    });

    testWidgets('keeps repeated names, order and files of form data', (
      tester,
    ) async {
      final form = FormData(boundaryName: 'mine')
        ..fields.addAll(const [
          MapEntry('a', '1'),
          MapEntry('b', 'say "hi"\n'),
          MapEntry('a', '3'),
        ])
        ..files.add(
          MapEntry('photo', MultipartFile.fromString('pixels', filename: 'p')),
        );
      await stop(tester, () => dio.post('/', data: form));
      expect(find.textContaining('photo (p)'), findsOneWidget);
      await replace(tester, _body, '"3"', '"new"');
      await press(tester, 'Send');

      final sent = network.sent!.data as FormData;
      expect(sent.fields.map((e) => '${e.key}=${e.value}'), [
        'a=1',
        'b=say "hi"\n',
        'a=new',
      ]);
      expect(sent.boundary, startsWith('mine'));
      expect(network.body, allOf(contains('new'), contains('pixels')));
      expect(network.sent!.headers['content-type'], contains(sent.boundary));
      expect(form.fields.last.value, '3');
    });

    testWidgets('sends the same form data when nothing was typed', (
      tester,
    ) async {
      final form = FormData.fromMap({'a': '1'});
      await stop(tester, () => dio.post('/', data: form));
      await press(tester, 'Send');
      expect(network.sent!.data, same(form));
    });

    testWidgets('sends only the files of emptied form data', (tester) async {
      final form = FormData.fromMap({
        'a': 'old',
        'photo': MultipartFile.fromString('pixels', filename: 'p'),
      });
      await stop(tester, () => dio.post('/', data: form));
      await tester.enterText(field(_body), '');
      await press(tester, 'Send');
      expect(network.body, contains('pixels'));
      expect(network.body, isNot(contains('old')));
    });

    testWidgets('refuses form data it can not send', (tester) async {
      await stop(
        tester,
        () => dio.post('/', data: FormData.fromMap({'a': '1'})),
      );
      for (final wrong in ['{"a": "1"}', '[{"a": null}]', '["a"]']) {
        await tester.enterText(field(_body), wrong);
        await press(tester, 'Send');
        expect(find.textContaining('list of fields'), findsOneWidget);
      }
      expect(network.sent, isNull);
    });

    testWidgets('adds a JSON body to a request without one', (tester) async {
      await stop(tester, () => dio.get('/'));
      await tester.tap(find.byType(DropdownButton<RequestMethod>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('PUT').last);
      await tester.pumpAndSettle();
      await tester.enterText(field(_body), '{"a":1}');
      await press(tester, 'Send');
      expect(network.sent!.method, 'PUT');
      expect(network.body, '{"a":1}');
      expect(network.sent!.contentType, Headers.jsonContentType);
    });

    testWidgets('adds a text body to a request without one', (tester) async {
      await stop(tester, () => dio.post('/'));
      await tester.enterText(field(_body), '{"a": 1,}');
      await press(tester, 'Send');
      expect(find.textContaining('Not valid JSON'), findsOneWidget);
      await tester.enterText(field(_body), ' 1.10 is text');
      await press(tester, 'Send');
      expect(network.body, ' 1.10 is text');
    });

    testWidgets('sends an edited text body as it was typed', (tester) async {
      await stop(tester, () => dio.post('/', data: '{"a":1,\n"b":"x"}'));
      expect(text(tester, _body), '{"a":1,\n"b":"x"}');
      await replace(tester, _body, '1', '2');
      await press(tester, 'Send');
      expect(network.body, '{"a":2,\n"b":"x"}');
    });

    testWidgets('sends nothing while a field is not valid', (tester) async {
      await stop(
        tester,
        () => dio.post('/', data: {'a': 1}, queryParameters: {'q': 1}),
      );
      for (final (index, wrong, message) in [
        (_body, '{"a": }', 'Not valid JSON'),
        (_headers, '{"a": "b",}', 'Not valid JSON'),
        (_headers, '[]', 'must be a JSON object'),
        (_query, '12', 'must be a JSON object'),
      ]) {
        final before = text(tester, index);
        await tester.enterText(field(index), wrong);
        await press(tester, 'Send');
        expect(find.textContaining(message), findsOneWidget);
        expect(network.sent, isNull);
        await tester.enterText(field(index), before);
        await tester.pump();
        expect(find.textContaining(message), findsNothing);
      }
      await replace(tester, _body, '1', '2');
      await press(tester, 'Send');
      expect(network.body, '{"a":2}');
    });

    testWidgets('shows an error that was scrolled out of view', (tester) async {
      await stop(
        tester,
        () => dio.post('/', data: {for (var i = 0; i < 60; i++) 'key$i': i}),
        isTall: false,
      );
      await tester.enterText(field(_headers), '{');
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.drag(find.byType(Scrollbar), const Offset(0, -1200));
      await tester.pumpAndSettle();
      await press(tester, 'Send');
      expect(network.sent, isNull);
      expect(find.textContaining('Not valid JSON').hitTestable(), findsOne);
    });

    testWidgets('sends nothing for an emptied field', (tester) async {
      await stop(
        tester,
        () => dio.post(
          '/',
          data: {'a': 1},
          queryParameters: {'q': 1},
          options: Options(headers: {'x-a': '1'}),
        ),
      );
      for (final index in [_headers, _query, _body]) {
        await tester.enterText(field(index), '');
      }
      await press(tester, 'Send');
      expect(network.sent!.uri.queryParameters, isEmpty);
      expect(network.sent!.headers.keys, isNot(contains('x-a')));
      expect(network.body, isEmpty);
    });

    testWidgets('reads the text for the body of the app, not the last edit', (
      tester,
    ) async {
      await stop(tester, () => dio.post('/', data: {'a': 1}));
      for (final typed in ['12', 'true', '"x"', '{"a":2}']) {
        await tester.enterText(field(_body), typed);
      }
      await press(tester, 'Send');
      expect(network.body, '{"a":2}');
    });

    testWidgets('sends a single JSON value as it was typed', (tester) async {
      await stop(tester, () => dio.post('/', data: {'a': 1}));
      await tester.enterText(field(_body), '"x"');
      await press(tester, 'Send');
      expect(network.body, '"x"');
    });

    for (final (data, edited) in [(42, '43'), (true, 'false')]) {
      testWidgets('opens for the body $data', (tester) async {
        await stop(
          tester,
          () => dio.post(
            '/',
            data: data,
            options: Options(contentType: Headers.jsonContentType),
          ),
        );
        expect(text(tester, _body), '$data');
        await tester.enterText(field(_body), edited);
        await press(tester, 'Send');
        expect(network.body, edited);
      });
    }

    testWidgets('keeps values that JSON does not have', (tester) async {
      final date = DateTime.utc(2026);
      await stop(
        tester,
        () => dio.post(
          '/',
          data: {
            'n': 1,
            'a': {
              'dates': [date],
              'x': 'old',
            },
          },
          options: Options(contentType: Headers.formUrlEncodedContentType),
        ),
      );
      await replace(tester, _body, 'old', 'new');
      await replace(tester, _body, '"n": 1', '"n": 1.0');
      await press(tester, 'Send');
      final sent = network.sent!.data as Map;
      expect((sent['a'] as Map)['dates'], [same(date)]);
      expect((sent['a'] as Map)['x'], 'new');
      expect('${sent['n']}', '1.0');
    });

    test('keeps the other values of a list when an item is added', () {
      final date = DateTime(2020);
      final file = MultipartFile.fromBytes([1]);
      final body = {
        'list': [date, file],
      };
      final text = textToEdit(body).replaceFirst('[', '["new",');
      final list = readEditedBody(body, text)['list'] as List;
      expect(list, ['new', date, same(file)]);

      // The text of two files is the same, so nobody can say which is which.
      final files = {
        'list': [
          file,
          MultipartFile.fromBytes([2]),
        ],
      };
      final edited = textToEdit(files).replaceFirst('[', '["new",');
      expect(
        readEditedBody(files, edited)['list'],
        everyElement(isA<String>()),
      );
    });

    testWidgets('does not offer to edit bytes', (tester) async {
      final bytes = Uint8List.fromList(utf8.encode('raw'));
      await stop(
        tester,
        () => dio.post(
          '/',
          data: bytes,
          options: Options(contentType: 'application/octet-stream'),
        ),
      );
      expect(tester.widget<TextField>(field(_body)).readOnly, isTrue);
      expect(find.textContaining('can not be edited'), findsOneWidget);
      await press(tester, 'Send');
      expect(network.sent!.data, same(bytes));
    });

    testWidgets('keeps the typed text when it is built again', (tester) async {
      await stop(
        tester,
        () => dio.post('/', data: {for (var i = 0; i < 60; i++) 'key$i': i}),
        isTall: false,
      );
      await tester.enterText(field(0), 'https://one.example/edited');
      await tester.enterText(field(_headers), '{"typed": ');
      await tester.tap(find.byType(DropdownButton<RequestMethod>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('PUT').last);
      await tester.pumpAndSettle();
      expect(text(tester, _headers), '{"typed": ');

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.drag(find.byType(Scrollbar), const Offset(0, -1200));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Scrollbar), const Offset(0, 1200));
      await tester.pumpAndSettle();
      expect(text(tester, 0), 'https://one.example/edited');
    });
  });

  group('the response Stopper', () {
    testWidgets('keeps the headers when they were not edited', (tester) async {
      final answer = await stopResponse(tester, {'a': 1});
      await press(tester, 'Receive');
      final response = await answer;
      expect(response.headers.map, {
        'content-type': ['application/json'],
        'x-page-count': ['7'],
        'set-cookie': ['a=1', 'b=2'],
      });
      expect(response.data, {'a': 1});
    });

    testWidgets('gives edited headers and null values', (tester) async {
      final answer = await stopResponse(tester, {'note': null, 'n': 1});
      await replace(tester, _responseBody, '1', '2');
      await replace(tester, _responseHeaders, '"7"', '"8"');
      await press(tester, 'Receive');
      final response = await answer;
      expect(response.data, {'note': null, 'n': 2});
      expect(response.headers['x-page-count'], ['8']);
      expect(response.headers['set-cookie'], ['a=1', 'b=2']);
    });

    testWidgets('gives edited text as it was typed', (tester) async {
      final answer = await stopResponse(tester, 'hello\nworld');
      await replace(tester, _responseBody, 'hello', 'hullo');
      await press(tester, 'Receive');
      expect((await answer).data, 'hullo\nworld');
    });

    testWidgets('gives no body for an emptied one', (tester) async {
      final answer = await stopResponse(tester, {'a': 1});
      await tester.enterText(field(_responseBody), '');
      await press(tester, 'Receive');
      expect((await answer).data, isNull);
    });

    testWidgets('waits until every field is valid', (tester) async {
      final answer = await stopResponse(tester, {'a': 1}, status: 500);
      final headers = text(tester, _responseHeaders);
      await tester.enterText(field(0), '');
      await tester.enterText(field(_responseBody), '{');
      await tester.enterText(field(_responseHeaders), '[]');
      await press(tester, 'Receive');
      expect(find.textContaining('Enter a status'), findsOneWidget);
      expect(find.textContaining('Not valid JSON'), findsOneWidget);
      expect(find.textContaining('must be a JSON object'), findsOneWidget);

      await tester.enterText(field(0), '503');
      await tester.enterText(field(_responseBody), '[2]');
      await tester.enterText(field(_responseHeaders), headers);
      await press(tester, 'Receive');
      final response = await answer;
      expect(response.statusCode, 503);
      expect(response.data, [2]);
      expect(response.headers['x-page-count'], ['7']);
    });
  });
}
