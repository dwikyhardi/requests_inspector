import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/curl_command_generator.dart';
import 'package:requests_inspector_plus/src/har_generator.dart';
import 'package:requests_inspector_plus/src/live_viewer/captured_request.dart';
import 'package:requests_inspector_plus/src/requests_filter.dart';

/// Remembers what really leaves the app.
class _Network implements HttpClientAdapter {
  final sent = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    sent.add(options);
    return ResponseBody.fromString('{}', 200);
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
    final controller = InspectorController(
      enabled: true,
      showInspectorOn: ShowInspectorOn.None,
      onStoppingRequest: (shown) async => edit(shown),
    )..requestStopperEnabled = true;
    addTearDown(controller.dispose);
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

    Iterable<String> shown(RequestMethod filter) => InspectorController()
        .requestsList
        .where(RequestMethodFilter(filter).requestFilter)
        .map((e) => e.methodName);

    test('is shown and filtered as it was sent', () async {
      await dio.get('/posts');
      await dio.head('/posts');
      await dio.request('/posts', options: Options(method: 'OPTIONS'));
      await dio.request('/posts', options: Options(method: 'PROPFIND'));
      expect(
        InspectorController().requestsList.map((e) => e.methodName),
        ['PROPFIND', 'OPTIONS', 'HEAD', 'GET'],
      );
      expect(shown(RequestMethod.GET), ['GET']);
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
