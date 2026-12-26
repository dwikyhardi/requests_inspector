import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/curl_command_generator.dart';
import 'package:requests_inspector_plus/src/har_generator.dart';
import 'package:requests_inspector_plus/src/live_viewer/captured_request.dart';
import 'package:requests_inspector_plus/src/live_viewer/frame.dart';

/// Remembers what really leaves the app.
class _Network implements HttpClientAdapter {
  final sent = <RequestOptions>[];
  final bodies = <String>[];
  int status = 200;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    sent.add(options);
    if (requestStream != null) {
      bodies.add(
        utf8.decode([await for (final part in requestStream) ...part]),
      );
    }
    return ResponseBody.fromString('{}', status);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Network network;
  late Dio dio;

  /// What the person changes in the Stopper.
  late RequestDetails? Function(RequestDetails shown) edit;

  setUp(() {
    network = _Network();
    dio = Dio(BaseOptions(baseUrl: 'https://one.example/api'))
      ..httpClientAdapter = network
      ..interceptors.add(RequestsInspectorInterceptor());
    InspectorController(
      enabled: true,
      showInspectorOn: ShowInspectorOn.None,
      onStoppingRequest: (shown) async => edit(shown),
    ).requestStopperEnabled = true;
    addTearDown(() => InspectorController().dispose());
  });

  String address() => Uri.decodeFull('${network.sent.single.uri}');
  RequestDetails logged() => InspectorController().requestsList.single;

  group('the Stopper', () {
    test('sends an unchanged request exactly as the app made it', () async {
      edit = (shown) => shown;
      await dio.get(
        '/posts?built=in%20path&twice=1&twice=2',
        queryParameters: {
          'userId': 1,
          'ids': [1, 2],
          'filter': {'a b': 'c'},
        },
      );
      final stopped = network.sent.single.uri;
      network.sent.clear();

      InspectorController().requestStopperEnabled = false;
      await dio.get(
        '/posts?built=in%20path&twice=1&twice=2',
        queryParameters: {
          'userId': 1,
          'ids': [1, 2],
          'filter': {'a b': 'c'},
        },
      );
      expect(stopped, network.sent.single.uri);
    });

    test('sends a changed parameter once', () async {
      edit = (shown) => shown.copyWith(queryParameters: {'userId': 2});
      await dio.get('/posts?x=1', queryParameters: {'userId': 1, 'page': 5});
      expect(address(), 'https://one.example/api/posts?x=1&userId=2');
    });

    test('sends a changed address as it was typed', () async {
      edit = (shown) {
        expect(shown.url, 'https://one.example/api/posts?userId=1');
        return shown.copyWith(url: 'https://two.example/posts?userId=3&new=1');
      };
      await dio.get('/posts', queryParameters: {'userId': 1});
      expect(address(), 'https://two.example/posts?userId=3&new=1');
    });

    test('keeps the parameters when only the address is replaced', () async {
      edit = (shown) => shown.copyWith(url: 'https://two.example/posts');
      await dio.get('/posts', queryParameters: {'userId': 1});
      expect(address(), 'https://two.example/posts?userId=1');
    });

    test('lets the changed parameters win when both were changed', () async {
      edit = (shown) => shown.copyWith(
            url: shown.url.replaceFirst('one', 'two'),
            queryParameters: {
              'filter': {'a': 2},
            },
          );
      await dio.get(
        '/posts?x=1',
        queryParameters: {
          'userId': 1,
          'filter': {'a': 1},
        },
      );
      expect(address(), 'https://two.example/api/posts?x=1&filter[a]=2');
    });

    test('changes the method only when the person did', () async {
      edit = (shown) => shown;
      await dio.head('/posts');
      await dio.request('/posts', options: Options(method: 'PROPFIND'));
      edit = (shown) => shown.copyWith(requestMethod: RequestMethod.PUT);
      await dio.request('/posts', options: Options(method: 'PROPFIND'));
      expect(network.sent.map((e) => e.method), ['HEAD', 'PROPFIND', 'PUT']);
    });

    test('keeps the parts that the callback of the app left out', () async {
      edit = (shown) =>
          RequestDetails(requestMethod: RequestMethod.PUT, url: shown.url);
      await dio.post(
        '/posts',
        data: {'a': 1},
        options: Options(headers: {'x-a': '1'}),
      );
      expect(network.bodies.single, '{"a":1}');
      expect(network.sent.single.headers['x-a'], '1');
    });

    test('names the type of an added body only when it is known', () async {
      edit = (shown) => shown.copyWith(requestBody: {'a': 1});
      await dio.post('/posts');
      edit = (shown) => shown.copyWith(requestBody: utf8.encode('bytes'));
      await dio.post('/posts');
      expect(network.bodies, ['{"a":1}', 'bytes']);
      expect(network.sent.first.contentType, Headers.jsonContentType);
      expect(network.sent.last.contentType, isNull);
    });
  });

  for (final status in [200, 404]) {
    test('a masker that fails does not change the answer $status', () async {
      final reported = <Object>[];
      final report = FlutterError.onError;
      FlutterError.onError = (details) => reported.add(details.exception);
      addTearDown(() => FlutterError.onError = report);
      InspectorController().requestStopperEnabled = false;
      network.status = status;
      dio.interceptors
        ..clear()
        ..add(
          RequestsInspectorInterceptor(
            masker: SensitiveDataMasker(
              maskValueBuilder: (_, __) => throw StateError('masker'),
            ),
          ),
        );
      final answer = await dio
          .get('/posts', options: Options(headers: {'authorization': 'a'}))
          .then<Response?>((e) => e, onError: (Object e) {
        return (e as DioException).response;
      });
      expect(answer?.statusCode, status);
      expect(reported, [isA<StateError>()]);
    });
  }

  group('the Stopper of responses', () {
    late List<int> stopped;
    late ResponseDetails? Function(ResponseDetails shown) editResponse;

    setUp(() {
      InspectorController().dispose();
      stopped = [];
      InspectorController(
        enabled: true,
        showInspectorOn: ShowInspectorOn.None,
        onStoppingResponse: (shown) async {
          stopped.add(shown.statusCode);
          return editResponse(shown);
        },
      ).responseStopperEnabled = true;
      network.status = 404;
    });

    test('stops an error and gives the app an answer that is fine', () async {
      editResponse =
          (shown) => shown.copyWith(statusCode: 200, responseBody: {'a': 1});
      final response = await dio.get('/posts');
      expect(response.statusCode, 200);
      expect(response.data, {'a': 1});
      expect(stopped, [404]);
      expect(logged().statusCode, 200);
      expect(logged().responseBody, {'a': 1});
    });

    test('gives the app the error with what was edited', () async {
      editResponse =
          (shown) => shown.copyWith(statusCode: 500, responseBody: {'a': 1});
      await expectLater(
        dio.get('/posts'),
        throwsA(
          isA<DioException>()
              .having((e) => e.type, 'type', DioExceptionType.badResponse)
              .having((e) => e.message, 'message', contains('500'))
              .having((e) => e.response!.statusCode, 'status', 500)
              .having((e) => e.response!.data, 'body', {'a': 1}),
        ),
      );
      expect(stopped, [404]);
      expect(logged().statusCode, 500);
    });

    test('leaves the error as it was when nothing was edited', () async {
      dio.interceptors
        ..clear()
        ..add(_AppInterceptor());
      editResponse = (_) => null;
      await expectLater(
        dio.get('/posts'),
        throwsA(
          isA<DioException>()
              .having((e) => e.response!.statusCode, 'status', 404),
        ),
      );
      expect(stopped, [404]);
      expect(logged().statusCode, 404);
    });

    test('keeps the class of an error of the app', () async {
      dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onError: (e, handler) => handler.next(_AppError(e)),
        ),
      );
      editResponse = (shown) => shown.copyWith(statusCode: 500);
      await expectLater(
        dio.get('/posts'),
        throwsA(
          isA<_AppError>()
              .having((e) => e.response!.statusCode, 'status', 500),
        ),
      );
    });

    test('leaves an error that the app made of a good answer', () async {
      network.status = 200;
      editResponse = (shown) => shown;
      dio.interceptors.add(
        InterceptorsWrapper(
          onResponse: (response, handler) => handler.reject(
            DioException.badResponse(
              statusCode: 200,
              requestOptions: response.requestOptions,
              response: response,
            ),
            true,
          ),
        ),
      );
      await expectLater(dio.get('/posts'), throwsA(isA<DioException>()));
      expect(stopped, [200]);
    });
  });

  testWidgets('the Stopper shows the real method', (tester) async {
    RequestDetails? stopped;
    edit = (shown) => stopped = shown;
    await tester.runAsync(() => dio.head('/posts'));
    await tester.pumpWidget(
      MaterialApp(
        home: RequestStopperEditorDialog(requestDetails: stopped),
      ),
    );
    expect(find.text('HEAD'), findsOneWidget);
    expect(find.text('GET'), findsNothing);
    InspectorController().setRequestStopperFilterMethod(RequestMethod.GET);
    expect(InspectorController().shouldStopRequest(stopped!), isFalse);
  });

  group('the method', () {
    setUp(() => InspectorController().requestStopperEnabled = false);

    test('is shown and filtered as it was sent', () async {
      await dio.get('/posts');
      await dio.head('/posts');
      await dio.request('/posts', options: Options(method: 'OPTIONS'));
      await dio.request('/posts', options: Options(method: 'PROPFIND'));
      expect(
        InspectorController().requestsList.map((e) => e.methodName),
        ['PROPFIND', 'OPTIONS', 'HEAD', 'GET'],
      );
      InspectorController().setRequestMethodFilter(RequestMethod.GET);
      expect(
        InspectorController().filteredRequestsList.map((e) => e.methodName),
        ['GET'],
      );
      InspectorController().clearFilters();
    });

    test('is the same in cURL and HAR', () async {
      await dio.head('/posts');
      expect(
        CurlCommandGenerator(logged()).generate(),
        startsWith("curl --head 'https://one.example/api/posts'"),
      );
      expect(
        const HarGenerator().generateAll([logged()]),
        contains('"method": "HEAD"'),
      );

      InspectorController().clearAllRequests();
      await dio.request('/posts', options: Options(method: 'PROPFIND'));
      expect(
        CurlCommandGenerator(logged()).generate(),
        startsWith("curl -X PROPFIND 'https://one.example/api/posts'"),
      );
    });
  });

  group('with a masker', () {
    setUp(() {
      InspectorController().requestStopperEnabled = false;
      dio.interceptors
        ..clear()
        ..add(RequestsInspectorInterceptor(masker: SensitiveDataMasker()));
    });

    /// Everything the person can see, copy or share.
    Future<String> everywhere() async => [
          logged(),
          CurlCommandGenerator(logged()).generate(),
          const HarGenerator().generateAll([logged()]),
          utf8.decode(await encodeFrame({}, logged())),
        ].join('\n');

    test('form data is masked everywhere, but sent as it is', () async {
      final form = FormData.fromMap({
        'password': 'real-1',
        'user': {'pin': 'real-2', 'name': 'ada'},
        'photo': MultipartFile.fromString('the file', filename: 'a.txt'),
      });
      await dio.post(
        '/login?user[token]=real-3',
        data: form,
        options: Options(headers: {'Authorization': 'real-4'}),
      );

      expect(await everywhere(), isNot(contains('real-')));
      expect(await everywhere(), contains('ada'));
      expect(
        (logged().requestBody as FormData).fields.map((e) => e.value),
        ['***', '***', 'ada'],
      );
      expect(network.sent.single.data, same(form));
      expect(network.sent.single.headers['Authorization'], 'real-4');
      expect(address(), contains('user[token]=real-3'));
      expect(
        network.bodies.single,
        allOf(contains('real-1'), contains('real-2'), contains('the file')),
      );
    });

    test('an object with toJson is masked everywhere, but sent as it is',
        () async {
      final login = _Login('real-1');
      await dio.post(
        '/login',
        data: login,
        options: Options(contentType: Headers.jsonContentType),
      );
      expect(await everywhere(), isNot(contains('real-')));
      expect(logged().requestBody, {'name': 'ada', 'password': '***'});
      expect(network.sent.single.data, same(login));
      expect(network.bodies.single, '{"name":"ada","password":"real-1"}');

      InspectorController().clearAllRequests();
      await dio.post('/login', data: {'login': login});
      expect(await everywhere(), isNot(contains('real-')));
      expect(
        network.bodies.last,
        '{"login":{"name":"ada","password":"real-1"}}',
      );
    });
  });

  test('a request added with a masker is masked, but Run sends the real one',
      () async {
    final controller = InspectorController();
    final real = RequestDetails(
      requestMethod: RequestMethod.POST,
      url: 'https://one.example/pay?token=real-1&page=1',
      headers: {'authorization': 'real-2'},
      queryParameters: {'pin': 'real-3'},
      requestBody: {'password': 'real-4'},
      graphqlRequestVars: {'secret': 'real-5'},
      responseBody: {'token': 'real-6'},
    );
    controller.addNewRequest(real, masker: SensitiveDataMasker());
    expect('${logged()}', isNot(contains('real-')));
    expect(logged().url, 'https://one.example/pay?token=%2A%2A%2A&page=1');
    expect(
      (jsonDecode(LineSplitter.split(utf8.decode(await encodeFrame({}, logged())))
          .first) as Map)['summary']['viewOnly'],
      'manual',
    );

    // The second time, the copy that the first one made is sent again.
    var shown = logged();
    final plain = Dio()..httpClientAdapter = network;
    for (var i = 0; i < 2; i++) {
      shown = await sendAgain(plain, shown);
      final sent = network.sent[i];
      expect('${sent.uri}', '${real.url}&pin=real-3');
      expect(sent.headers['authorization'], 'real-2');
      expect(network.bodies[i], '{"password":"real-4"}');
      expect('$shown', isNot(contains('real-')));
    }
  });

  test('a request added without a masker stays the same object', () {
    final real = RequestDetails(
      requestMethod: RequestMethod.GET,
      url: 'https://one.example/?token=x',
    );
    InspectorController().addNewRequest(real);
    expect(logged(), same(real));
  });

  test('a parameter is listed once, under the name the app gave it', () async {
    InspectorController().requestStopperEnabled = false;
    await dio.get(
      '/posts?built=in%20path',
      queryParameters: {
        'filter': {'a b': 'c'},
        'two words': 1,
      },
    );
    expect(logged().url, 'https://one.example/api/posts');
    expect(logged().queryParameters, {
      'built': 'in path',
      'filter': {'a b': 'c'},
      'two words': 1,
    });
  });

  test('a repeated parameter is complete in the log, cURL and HAR', () async {
    InspectorController().requestStopperEnabled = false;
    await dio.get('/posts?twice=1&twice=2&odd=%FF');
    expect(logged().queryParameters.keys, ['twice', 'odd']);

    InspectorController().clearAllRequests();
    await dio.get(
      '/posts?twice=1&twice=2',
      queryParameters: {
        'ids': [3, 4],
      },
    );
    const query = 'twice=1&twice=2&ids=3&ids=4';
    expect(CurlCommandGenerator(logged()).generate(), contains('?$query'));
    expect(const HarGenerator().generateAll([logged()]), contains('?$query"'));
  });
}

class _Login {
  _Login(this.password);

  final String password;

  Map<String, dynamic> toJson() => {'name': 'ada', 'password': password};
}

/// Compiles only while an app can still override [onError] like this.
class _AppInterceptor extends RequestsInspectorInterceptor {
  @override
  void onError(DioException err, ErrorInterceptorHandler handler) =>
      super.onError(err, handler);
}

class _AppError extends DioException {
  _AppError(DioException e)
      : super(
          requestOptions: e.requestOptions,
          response: e.response,
          type: e.type,
        );
}
