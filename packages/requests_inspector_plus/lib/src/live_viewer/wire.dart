import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../helpers/graphql_helper.dart';
import '../helpers/masked_names.dart';
import '../request_details.dart';
import 'captured_request.dart';

/// What travels from the phone to the live viewer.
///
/// A request is one binary frame of UTF-8 lines. The first line is a JSON
/// header with a summary for the list. Then one line of JSON follows for each
/// name in [wireParts]. `jsonEncode` never writes a raw line break, so the
/// computer can store and split the parts without decoding them.
const wireParts = [
  'headers',
  'queryParameters',
  'requestBody',
  'graphqlRequestVars',
  'responseHeaders',
  'responseBody',
];

/// A body larger than this is cut, so it can not freeze the app or the viewer.
const maxPartLength = 10 * 1024 * 1024;

/// What is left of a body that was cut.
const cutPartLength = 256 * 1024;

/// Everything above this is encoded in the background. With [prepareFrame]'s
/// `onPhone`, a larger part stays on the phone until the computer asks for it.
const smallFrame = 64 * 1024;

/// The marker for form data, which is not JSON.
const _formDataKey = r'$formData';

/// The header and the parts of a frame, for [encodePrepared].
typedef PreparedFrame = (Map<String, dynamic>, List<dynamic>);

/// Collects the frame for [details], and says about how long it gets. [header]
/// is merged into the first line.
///
/// The summary names in `binary` the parts that hold only a note, such as
/// `<binary data, 5 bytes>`.
///
/// With [onPhone], each part larger than [smallFrame] is left out: its line is
/// `null`, and the summary names it in `onPhone`, with its rough size.
(PreparedFrame, int) prepareFrame(
  Map<String, dynamic> header,
  RequestDetails details, {
  bool onPhone = false,
}) {
  final exchange = capturedExchanges[details];
  final captured = exchange?.request;
  final sent = captured?.forComputer(details) ?? details;
  final values = [
    sent.headers,
    sent.queryParameters,
    sent.requestBody,
    sent.graphqlRequestVars,
    exchange?.responseHeaders,
    sent.responseBody,
  ];
  final binary = [
    for (final (i, value) in values.indexed)
      if (isBinary(value)) wireParts[i],
  ];
  final parts = values.map(_jsonReady).toList();

  final cut = <String>[];
  final left = <String>[];
  final sizes = <int, int>{};
  var total = 0;
  for (var i = 0; i < parts.length; i++) {
    final length = roughLength(parts[i], maxPartLength);
    if (length > maxPartLength) cut.add(wireParts[i]);
    if (onPhone && length > smallFrame) {
      parts[i] = null;
      left.add(wireParts[i]);
      sizes[i] = length > maxPartLength ? cutPartLength : length;
      continue;
    }
    if (length > maxPartLength) parts[i] = _firstPart(parts[i]);
    total += length;
  }

  final frameHeader = {
    ...header,
    'summary': {
      'method': details.methodName,
      'url': _short(details.url, 8000),
      'query': _short(captured?.maskedQuery ?? '', 8000),
      'name': _short(_nameFromApp(sent), 200),
      'operation': _operation(sent),
      'status': details.statusCode,
      'sentAt': details.sentTime.millisecondsSinceEpoch,
      'duration': details.receivedTime
          ?.difference(details.sentTime)
          .inMilliseconds,
      'cut': cut,
      if (binary.isNotEmpty) 'binary': binary,
      'viewOnly': _whyViewOnly(details, captured),
      'labels': ?exchange?.labels,
      'hasErrors': _hasGraphQLErrors(sent),
      if (left.isNotEmpty) 'onPhone': left,
      'requestSize': ?sizes[2],
      'responseSize': ?sizes[5],
    },
  };

  return ((frameHeader, parts), total);
}

Uint8List encodePrepared(PreparedFrame frame) {
  final (header, parts) = frame;
  final lines = [for (final part in parts) utf8.encode(encodeWire(part))];
  // A part left on the phone has its rough size already.
  (header['summary'] as Map)
    ..putIfAbsent('requestSize', () => parts[2] == null ? 0 : lines[2].length)
    ..putIfAbsent('responseSize', () => parts[5] == null ? 0 : lines[5].length);
  final bytes = BytesBuilder(copy: false)..add(utf8.encode(jsonEncode(header)));
  for (final line in lines) {
    bytes
      ..addByte(10)
      ..add(line);
  }
  return bytes.takeBytes();
}

/// Why the computer can only look at this request, or `null`.
String? _whyViewOnly(RequestDetails details, CapturedRequest? captured) {
  if (details.requestMethod.name == 'WS') return 'websocket';
  if (captured == null) return 'manual';
  if (captured.body is Stream) return 'stream';
  if (hasUpload(captured.body)) return 'upload';
  return null;
}

/// `jsonEncode` that never fails on what an app may put in a request.
String encodeWire(dynamic value) => jsonEncode(value, toEncodable: _encodable);

Object? _encodable(dynamic value) {
  if (value is FormData) return _formDataToWire(value);
  if (value is Map) {
    return value.map((key, value) => MapEntry('$key', value));
  }
  if (value is Iterable) return value.toList();
  if (value is Stream || value is ResponseBody) return _stream;
  if (value is num || value is DateTime) return value.toString();
  try {
    return (value as dynamic).toJson();
  } catch (_) {
    return value.toString();
  }
}

/// Whether the computer gets only a note in place of [part].
bool isBinary(dynamic part) =>
    // JSON lists are `List<dynamic>`, so this is a binary body.
    part is List<int> && part.isNotEmpty ||
    part is Stream ||
    part is ResponseBody;

dynamic _jsonReady(dynamic part) {
  if (part is FormData) return _formDataToWire(part);
  if (!isBinary(part)) return part;
  return part is List<int> ? '<binary data, ${part.length} bytes>' : _stream;
}

const _stream = '<stream>';

Map<String, dynamic> _formDataToWire(FormData data) {
  return {
    _formDataKey: {
      'fields': [
        for (final field in data.fields) [field.key, field.value],
      ],
      'files': [
        for (final file in data.files)
          [file.key, file.value.filename, file.value.length],
      ],
    },
  };
}

/// Turns a decoded part back into the form data it was made from.
dynamic partFromWire(dynamic part) {
  if (part is! Map || part.length != 1) return part;
  final form = part[_formDataKey];
  if (form is! Map) return part;
  final data = FormData();
  for (final field in form['fields'] as List) {
    data.fields.add(MapEntry('${field[0]}', '${field[1]}'));
  }
  for (final file in form['files'] as List) {
    data.files.add(
      MapEntry(
        '${file[0]}',
        MultipartFile.fromStream(
          () => const Stream.empty(),
          file[2] as int,
          filename: file[1] as String?,
        ),
      ),
    );
  }
  return data;
}

/// Empty for a GraphQL operation without a name, `null` without GraphQL.
String? _operation(RequestDetails details) {
  final graphql = GraphQLHelper.parse(details.requestBody);
  return graphql == null ? null : _short(graphql.operationName ?? '', 200);
}

/// The name the app gave this request, or nothing when [RequestDetails] made it
/// up from the address or the operation.
String _nameFromApp(RequestDetails details) {
  final name = details.requestName;
  final madeUp = RequestDetails(
    requestMethod: details.requestMethod,
    url: details.url,
    requestBody: details.requestBody,
  ).requestName;
  return name == madeUp ? '' : name;
}

/// A GraphQL server answers with status 200, also when it could not do it.
bool _hasGraphQLErrors(RequestDetails details) {
  dynamic body = details.responseBody;
  if (body is String && body.length < smallFrame && body.contains('"errors"')) {
    try {
      body = jsonDecode(body);
    } on FormatException {
      return false;
    }
  }
  return body is Map &&
      body['errors'] is List &&
      (body['errors'] as List).isNotEmpty &&
      GraphQLHelper.parse(details.requestBody) != null;
}

String _short(String text, int length) =>
    text.length <= length ? text : '${text.substring(0, length)}…';

/// The length of [value] as JSON, close enough to choose how to encode it.
/// Stops counting above [limit], so it is quick for a huge body too.
int roughLength(dynamic value, int limit) {
  var length = 0;
  void add(dynamic value, [int depth = 0]) {
    // An object can hold itself.
    if (length > limit || depth > 1000) return;
    if (value is String) {
      length += value.length + 2;
    } else if (value is Map) {
      for (final entry in value.entries) {
        if (length > limit) return;
        length += '${entry.key}'.length + 4;
        add(entry.value, depth + 1);
      }
    } else if (value is Iterable) {
      for (final item in value) {
        if (length > limit) return;
        length += 1;
        add(item, depth + 1);
      }
    } else {
      final json = jsonOf(value);
      if (identical(json, value)) {
        length += 6;
      } else {
        add(json, depth + 1);
      }
    }
  }

  add(value);
  return length;
}

/// The first [cutPartLength] characters of [value] as text.
String _firstPart(dynamic value) {
  if (value is String) return value.substring(0, cutPartLength);
  final sink = _CutSink();
  try {
    const JsonEncoder(_encodable).startChunkedConversion(sink).add(value);
  } on _CutSink {
    // Enough text.
  }
  final text = sink.text.toString();
  return text.length <= cutPartLength ? text : text.substring(0, cutPartLength);
}

class _CutSink implements Sink<String> {
  final text = StringBuffer();

  @override
  void add(String chunk) {
    text.write(chunk);
    if (text.length > cutPartLength) throw this;
  }

  @override
  void close() {}
}
