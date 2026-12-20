import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'backend.dart';

class WebBackend implements Backend {
  final _key = Uri.parse(web.window.location.href).queryParameters['key'] ?? '';
  web.WebSocket? _socket;

  Uri _url(String path) =>
      Uri.parse(web.window.location.origin)
          .replace(path: '/api/$path', queryParameters: {'key': _key});

  @override
  void listen({
    required void Function(String message) onMessage,
    required void Function(bool isConnected) onConnection,
  }) {
    final socket = web.WebSocket(_url('live').replace(scheme: 'ws').toString());
    socket
      ..onopen = ((web.Event _) {
        _socket = socket;
        onConnection(true);
      }).toJS
      ..onmessage = ((web.MessageEvent event) {
        onMessage((event.data as JSString).toDart);
      }).toJS
      ..onclose = ((web.CloseEvent _) {
        _socket = null;
        onConnection(false);
        Timer(
          const Duration(seconds: 2),
          () => listen(onMessage: onMessage, onConnection: onConnection),
        );
      }).toJS;
  }

  @override
  void send(String message) => _socket?.send(message.toJS);

  @override
  Future<String> get(String path) async {
    final response = await web.window.fetch(_url(path).toString().toJS).toDart;
    if (!response.ok) throw Exception('Status ${response.status}');
    return (await response.text().toDart).toDart;
  }

  @override
  void saveSession() => _download(_url('session').toString(), '');

  @override
  void saveText(String fileName, String text) {
    final url = web.URL.createObjectURL(web.Blob([text.toJS].toJS));
    _download(url, fileName);
    Timer(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
  }

  static const _settings = 'requests_inspector_viewer';

  @override
  String? loadSettings() => web.window.localStorage.getItem(_settings);

  @override
  void saveSettings(String settings) =>
      web.window.localStorage.setItem(_settings, settings);

  void _download(String url, String fileName) {
    web.HTMLAnchorElement()
      ..href = url
      ..download = fileName
      ..click();
  }

  Future<web.File?> _choose(String accept) async {
    final input = web.HTMLInputElement()
      ..type = 'file'
      ..accept = accept;
    final isChosen = Completer<bool>();
    input
      ..onchange = ((web.Event _) => isChosen.complete(true)).toJS
      ..addEventListener(
        'cancel',
        ((web.Event _) => isChosen.complete(false)).toJS,
      )
      ..click();
    return await isChosen.future ? input.files?.item(0) : null;
  }

  @override
  Future<String?> openText() async {
    final file = await _choose('.json');
    return file == null ? null : (await file.text().toDart).toDart;
  }

  @override
  Future<String?> openSession() async {
    final file = await _choose('.session');
    if (file == null) return null;
    final response = await web.window
        .fetch(
          _url('session').toString().toJS,
          web.RequestInit(method: 'POST', body: file),
        )
        .toDart;
    if (response.ok) return null;
    final text = (await response.text().toDart).toDart;
    try {
      return (jsonDecode(text) as Map)['message'] as String;
    } catch (_) {
      return 'The viewer could not open this file.';
    }
  }
}
