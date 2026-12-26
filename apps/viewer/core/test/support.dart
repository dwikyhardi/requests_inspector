import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:requests_inspector_viewer/src/viewer_server.dart';

/// Waits until [test] is true, without a fixed delay.
Future<void> until(
  bool Function() test, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final watch = Stopwatch()..start();
  while (!test()) {
    if (watch.elapsed > timeout) fail('Timed out');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// A small API with made-up data that remembers what it received.
class TestApi {
  TestApi._(this._server);

  static Future<TestApi> start() async {
    final api = TestApi._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    api._server.listen(api._answer);
    return api;
  }

  final HttpServer _server;
  final received =
      <({String method, Uri uri, HttpHeaders headers, String body})>[];

  /// Returned by `/large`.
  Object? large;

  /// Paths that answer with a status and a `location`.
  final redirects = <String, (int, String)>{};

  String get url => 'http://127.0.0.1:${_server.port}';

  Future<void> _answer(HttpRequest request) async {
    final body = await utf8.decodeStream(request);
    received.add((
      method: request.method,
      uri: request.uri,
      headers: request.headers,
      body: body,
    ));
    if (redirects[request.uri.path] case (final status, final location)) {
      request.response
        ..statusCode = status
        ..headers.set('location', location);
      return request.response.close();
    }
    request.response.headers
      ..contentType = ContentType.json
      ..set('set-cookie', 'session=secret-cookie');
    request.response.write(
      jsonEncode(switch (request.uri.path) {
        '/large' => large,
        '/graphql' => {
          'data': {
            'user': {'name': 'Ada'},
          },
        },
        _ => {'ok': true, 'token': 'secret-from-server'},
      }),
    );
    await request.response.close();
  }

  Future<void> close() => _server.close(force: true);
}

/// Passes bytes between the phone and the viewer until [cut] is called, like a
/// network that disappears.
class Network {
  Network._(this._listener, this._target, this._bytesPerSecond);

  /// With [bytesPerSecond], each way is about that slow.
  static Future<Network> start(int target, {int? bytesPerSecond}) async {
    final network = Network._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      target,
      bytesPerSecond,
    );
    network._listener.listen(network._connect);
    return network;
  }

  final ServerSocket _listener;
  int _target;
  final int? _bytesPerSecond;
  final _sockets = <Socket>[];
  bool _isDown = false;

  /// How much later everything from the viewer arrives.
  Duration delayToPhone = Duration.zero;

  /// Everything is lost, but the sockets do not notice.
  bool isSilent = false;

  int get port => _listener.port;

  Future<void> _connect(Socket phone) async {
    if (_isDown) return phone.destroy();
    final Socket viewer;
    try {
      viewer = await Socket.connect('127.0.0.1', _target);
    } on SocketException {
      // The viewer was stopped.
      return phone.destroy();
    }
    _sockets.addAll([phone, viewer]);
    void join(Socket from, Socket to) {
      void later(void Function() action) {
        if (from != viewer || delayToPhone == Duration.zero) return action();
        Timer(delayToPhone, () {
          if (_sockets.contains(to)) action();
        });
      }

      late final StreamSubscription<Uint8List> subscription;
      subscription = from.listen(
        (bytes) {
          if (_isDown || isSilent) return;
          later(() => to.add(bytes));
          // The next bytes wait until these are through.
          if (_bytesPerSecond case final rate?) {
            subscription.pause(
              Future<void>.delayed(
                Duration(microseconds: bytes.length * 1000000 ~/ rate),
              ),
            );
          }
        },
        onError: (_) => to.destroy(),
        onDone: () => later(to.destroy),
      );
    }

    join(phone, viewer);
    join(viewer, phone);
    for (final socket in [phone, viewer]) {
      socket.done.then<void>((_) {}, onError: (_) {});
    }
  }

  void cut() {
    _isDown = true;
    for (final socket in _sockets) {
      socket.destroy();
    }
    _sockets.clear();
  }

  void restore({int? target}) {
    _target = target ?? _target;
    _isDown = false;
    isSilent = false;
  }

  Future<void> close() async {
    cut();
    await _listener.close();
  }
}

/// What the page in the browser does, without the browser.
class TestPage {
  TestPage._(this._server, this._socket);

  static Future<TestPage> open(ViewerServer server) async {
    final socket = await WebSocket.connect(
      server.pageUrl.replace(scheme: 'ws', path: '/api/live').toString(),
      headers: {'origin': server.pageUrl.origin},
    );
    final page = TestPage._(server, socket);
    socket.listen((data) => page._onMessage(data as String));
    await until(() => page.sources != null);
    return page;
  }

  final ViewerServer _server;
  final WebSocket _socket;

  /// Everything that ever reached the page.
  final raw = StringBuffer();
  List<Map<String, dynamic>>? sources;
  List<Map<String, dynamic>> paused = [];
  final entries = <int, Map<String, dynamic>>{};
  final _results = <String, Completer<String?>>{};

  /// The rules of each phone, by its id.
  final rules = <String, List<Map<String, dynamic>>>{};

  /// What came with the last result.
  Object? data;
  int _lastCommand = 0;

  void _onMessage(String text) {
    raw.writeln(text);
    final message = jsonDecode(text) as Map<String, dynamic>;
    List<Map<String, dynamic>> items() =>
        (message['items'] as List).cast<Map<String, dynamic>>();
    switch (message['t']) {
      case 'sources':
        sources = items();
      case 'paused':
        paused = items();
      case 'all' || 'entries':
        if (message['t'] == 'all') entries.clear();
        for (final entry in items()) {
          entries[entry['id'] as int] = entry;
        }
      case 'removed':
        (message['ids'] as List).forEach(entries.remove);
      case 'rules':
        rules[message['source'] as String] = items();
      case 'result':
        data = message['data'];
        _results
            .remove(message['command'])
            ?.complete(message['error'] as String?);
    }
  }

  Map<String, dynamic> source(String name) =>
      sources!.firstWhere((source) => source['name'] == name);

  void send(Map<String, dynamic> message) => _socket.add(jsonEncode(message));

  /// Returns the error, or `null` when the phone did it.
  Future<String?> command(Map<String, dynamic> message) {
    final id = 'c${++_lastCommand}';
    send({...message, 'command': id});
    return (_results[id] = Completer()).future;
  }

  Future<String> _get(String path) async {
    final client = HttpClient();
    final request = await client.getUrl(
      _server.pageUrl.replace(path: '/api/$path'),
    );
    final response = await request.close();
    lastStatus = response.statusCode;
    final text = await utf8.decodeStream(response);
    client.close();
    raw.writeln(text);
    return text;
  }

  /// Of the last [parts] or [pausedParts].
  int? lastStatus;

  Future<List<dynamic>> parts(Object? id) async =>
      (await _get('requests/$id')).split('\n').map(jsonDecode).toList();

  Future<List<dynamic>> pausedParts(Object? key) async =>
      (await _get('paused/$key')).split('\n').map(jsonDecode).toList();

  /// Saves the session and opens the file again.
  Future<void> reopenSession() async {
    final client = HttpClient();
    final url = _server.pageUrl.replace(path: '/api/session');
    final saved = await (await client.getUrl(url)).close();
    final upload = await client.postUrl(url);
    await upload.addStream(saved);
    final response = await upload.close();
    client.close();
    expect(response.statusCode, HttpStatus.ok);
  }

  Future<void> close() => _socket.close();
}
