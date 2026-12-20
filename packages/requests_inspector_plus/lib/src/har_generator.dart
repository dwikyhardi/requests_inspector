import 'dart:convert';

import 'package:dio/dio.dart';

import '../requests_inspector_plus.dart';
import 'live_viewer/captured_request.dart';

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
        entries: [
          for (final request in requests)
            _entry(
              request,
              null,
              responseHeaders: capturedExchanges[request]?.responseHeaders,
            ),
        ],
      );

  // We keep only start time in top-level page; end time is implied by timings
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
        'creator': {'name': 'requests_inspector', 'version': '5.1.1'},
        'pages': pages,
        'entries': entries,
      },
    };

    return const JsonEncoder.withIndent('  ').convert(har);
  }

  Map<String, dynamic> _entry(
    RequestDetails request,
    String? curlCommand, {
    dynamic responseHeaders,
  }) {
    final labels = capturedExchanges[request]?.labels ?? const [];
    final comment = [
      // Nobody may mistake these for real traffic.
      if (labels.isNotEmpty)
        'Changed by requests_inspector: ${labels.join(', ')}',
      if (curlCommand != null && curlCommand.isNotEmpty) 'cURL: $curlCommand',
    ].join('\n');
    final durationMs = _durationMs(request);
    final queryString = _normalizeQueryParams(request.queryParameters);
    final postData = _buildPostData(request);
    return {
      'startedDateTime': request.sentTime.toUtc().toIso8601String(),
      'time': durationMs,
      'request': {
        'method': request.methodName,
        'url': _composeUrl(request.url, queryString),
        'httpVersion': 'HTTP/1.1',
        'cookies': [],
        'headers': _normalizeHeadersMap(request.headers),
        'queryString': queryString,
        'postData': postData,
        'headersSize': -1,
        'bodySize': _bodySize(postData),
      },
      'response': {
        'status': request.statusCode ?? 0,
        'statusText': '',
        'httpVersion': 'HTTP/1.1',
        'cookies': [],
        'headers': _normalizeHeadersMap(responseHeaders),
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
    final sent = encodeQuery({
      for (final MapEntry(:key, :value) in params.entries)
        if (value != null) key: value,
    });
    return [
      for (final MapEntry(:key, :value)
          in Uri(query: sent).queryParametersAll.entries)
        for (final item in value) {'name': key, 'value': item},
    ];
  }

  Map<String, dynamic>? _buildPostData(RequestDetails request) {
    final body = request.requestBody;
    if (body == null) return null;

    // Determine mimeType and text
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

    if (body is Map || body is List) {
      return {'mimeType': 'application/json', 'text': jsonEncode(body)};
    }

    // x-www-form-urlencoded
    final contentType = (request.headers is Map)
        ? ((request.headers as Map)['content-type'] ??
            (request.headers as Map)['Content-Type'] ??
            '')
        : '';
    if (contentType.toString().contains('application/x-www-form-urlencoded') &&
        body is Map) {
      final params = body.entries
          .map((e) => {'name': e.key.toString(), 'value': e.value.toString()})
          .toList();
      return {
        'mimeType': 'application/x-www-form-urlencoded',
        'params': params,
      };
    }

    return {
      'mimeType': _textMimeType(body.toString()),
      'text': body.toString(),
    };
  }

  Map<String, dynamic> _buildResponseContent(dynamic responseBody) {
    if (responseBody == null) {
      return {'size': 0, 'mimeType': 'x-unknown', 'text': ''};
    }
    if (responseBody is Map || responseBody is List) {
      final text = jsonEncode(responseBody);
      return {
        'size': utf8.encode(text).length,
        'mimeType': 'application/json',
        'text': text,
      };
    }
    final text = responseBody.toString();
    return {
      'size': utf8.encode(text).length,
      'mimeType': _textMimeType(text),
      'text': text,
    };
  }

  int _bodySize(Map<String, dynamic>? postData) {
    if (postData == null) return 0;
    if (postData['text'] is String) {
      return utf8.encode(postData['text'] as String).length;
    }
    if (postData['params'] is List) {
      // Rough estimate of params payload size
      final List<dynamic> params = List<dynamic>.from(postData['params']);
      return params.fold<int>(0, (int prev, dynamic e) {
        if (e is Map) {
          final name = e['name']?.toString() ?? '';
          final value = e['value']?.toString() ?? '';
          return prev + name.length + value.length + 2; // '=' or '&'
        }
        return prev;
      });
    }
    return -1;
  }

  String _composeUrl(String baseUrl, List<Map<String, dynamic>> q) {
    if (q.isEmpty) return baseUrl;
    final qp = q
        .map(
          (e) =>
              '${Uri.encodeQueryComponent(e['name'].toString())}=${Uri.encodeQueryComponent(e['value'].toString())}',
        )
        .join('&');
    if (baseUrl.contains('?')) return '$baseUrl&$qp';
    return '$baseUrl?$qp';
  }
}
