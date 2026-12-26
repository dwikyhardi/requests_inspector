import 'dart:convert';

import 'package:dio/dio.dart';

import 'live_viewer/captured_request.dart';
import 'live_viewer/wire.dart';
import 'request_details.dart';

class HarGenerator {
  const HarGenerator();

  String generate({required RequestDetails request, String? curlCommand}) {
    final durationMs = _durationMs(request);
    return _encode(
      pages: [
        {
          'startedDateTime': request.sentTime.toUtc().toIso8601String(),
          'id': request.id,
          'title': request.requestName,
          'pageTimings': {'onLoad': durationMs},
        },
      ],
      entries: [
        {'pageref': request.id, ..._entry(request, curlCommand)},
      ],
    );
  }

  /// One HAR file with all [requests], including the headers of the responses.
  String generateAll(Iterable<RequestDetails> requests) => _encode(
        pages: const [],
        entries: [for (final request in requests) _entry(request, null)],
      );

  int _durationMs(RequestDetails request) => (request.receivedTime == null)
      ? 0
      : request.receivedTime!
          .difference(request.sentTime)
          .inMilliseconds
          .clamp(0, 0x7fffffff);

  String _encode({
    required List<Map<String, dynamic>> pages,
    required List<Map<String, dynamic>> entries,
  }) {
    final Map<String, dynamic> har = {
      'log': {
        'version': '1.2',
        // The version is required, but the code does not know it.
        'creator': {'name': 'requests_inspector_plus', 'version': ''},
        'pages': pages,
        'entries': entries,
      },
    };

    return const JsonEncoder.withIndent('  ').convert(har);
  }

  Map<String, dynamic> _entry(RequestDetails request, String? curlCommand) {
    final exchange = capturedExchanges[request];
    final labels = exchange?.labels ?? const [];
    final cut = exchange?.cut ?? const [];
    final binary = exchange?.binary ?? const [];
    final comment = [
      // Nobody may mistake these for real traffic.
      if (labels.isNotEmpty)
        'Changed by requests_inspector: ${labels.join(', ')}',
      if (cut.isNotEmpty)
        'Not complete, only the first part is here: ${cut.join(', ')}',
      if (binary.isNotEmpty) 'Binary data is not here: ${binary.join(', ')}',
      if (curlCommand != null && curlCommand.isNotEmpty) 'cURL: $curlCommand',
    ].join('\n');
    final durationMs = _durationMs(request);
    final sent = request.sent;
    final queryString = _normalizeQueryParams(sent.queryParameters);
    final postData = _buildPostData(sent);
    return {
      'startedDateTime': request.sentTime.toUtc().toIso8601String(),
      'time': durationMs,
      'request': {
        'method': request.methodName,
        'url': _composeUrl(sent.url, queryString),
        'httpVersion': 'HTTP/1.1',
        'cookies': [],
        'headers': _normalizeHeadersMap(sent.headers),
        'queryString': queryString,
        if (postData != null) 'postData': postData,
        'headersSize': -1,
        'bodySize': _bodySize(postData),
      },
      'response': {
        'status': request.statusCode ?? 0,
        'statusText': '',
        'httpVersion': 'HTTP/1.1',
        'cookies': [],
        'headers': _normalizeHeadersMap(exchange?.responseHeaders),
        'content': _buildResponseContent(request.responseBody),
        'redirectURL': '',
        'headersSize': -1,
        'bodySize': -1,
      },
      'cache': {},
      'timings': {'send': 0, 'wait': durationMs, 'receive': 0},
      if (comment.isNotEmpty) 'comment': comment,
    };
  }

  static String _textMimeType(String text) {
    final start = text.trimLeft();
    return start.startsWith('{') || start.startsWith('[')
        ? 'application/json'
        : 'text/plain';
  }

  List<Map<String, dynamic>> _normalizeHeadersMap(dynamic headers) {
    if (headers is Map) {
      return headers.entries
          .where((e) => e.value != null)
          .map((e) => {
                'name': e.key.toString(),
                'value': e.value is List
                    ? (e.value as List).join(', ')
                    : e.value.toString()
              })
          .toList();
    }
    return [];
  }

  List<Map<String, dynamic>> _normalizeQueryParams(dynamic params) {
    if (params is! Map) return [];
    return _pairs(
      encodeQuery({
        for (final MapEntry(:key, :value) in params.entries)
          if (value != null) key: value,
      }),
    );
  }

  List<Map<String, String>> _pairs(String query) => [
        for (final MapEntry(:key, :value)
            in Uri(query: query).queryParametersAll.entries)
          for (final item in value) {'name': key, 'value': item},
      ];

  Map<String, dynamic>? _buildPostData(RequestDetails request) {
    final body = request.requestBody;
    if (body == null) return null;

    if (body is FormData) {
      final params = <Map<String, String>>[];
      for (final field in body.fields) {
        params.add({'name': field.key, 'value': field.value});
      }
      for (final file in body.files) {
        final filename = file.value.filename ?? 'file';
        params.add({'name': file.key, 'value': '@$filename'});
      }
      return {'mimeType': 'multipart/form-data', 'params': params};
    }

    if (body is Map && isUrlEncoded(request.headers)) {
      return {
        'mimeType': 'application/x-www-form-urlencoded',
        'params': _pairs(encodeForm(body)),
      };
    }

    if (binaryNote(body) case final note?) {
      return {
        'mimeType': 'application/octet-stream',
        'text': '',
        'comment': note,
      };
    }

    final text = bodyText(request);
    return {'mimeType': _textMimeType(text), 'text': text};
  }

  Map<String, dynamic> _buildResponseContent(dynamic responseBody) {
    if (responseBody == null) {
      return {'size': 0, 'mimeType': 'x-unknown', 'text': ''};
    }
    final text =
        responseBody is String ? responseBody : encodeWire(responseBody);
    return {
      'size': utf8.encode(text).length,
      'mimeType': _textMimeType(text),
      'text': text,
    };
  }

  int _bodySize(Map<String, dynamic>? postData) {
    if (postData == null) return 0;
    if (postData['comment'] case final String note) {
      return int.parse(RegExp(r'\d+').stringMatch(note) ?? '-1');
    }
    if (postData['text'] is String) {
      return utf8.encode(postData['text'] as String).length;
    }
    // Rough estimate of params payload size; 2 is for '=' and '&'
    final params = postData['params'] as List<Map<String, String>>;
    return params.fold(
      0,
      (sum, e) => sum + e['name']!.length + e['value']!.length + 2,
    );
  }

  String _composeUrl(String baseUrl, List<Map<String, dynamic>> q) => withQuery(
        baseUrl,
        q
            .map(
              (e) =>
                  '${Uri.encodeQueryComponent(e['name'].toString())}=${Uri.encodeQueryComponent(e['value'].toString())}',
            )
            .join('&'),
      );
}
