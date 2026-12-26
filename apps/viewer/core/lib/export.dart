import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:requests_inspector_plus/src/curl_command_generator.dart';
import 'package:requests_inspector_plus/src/har_generator.dart';
import 'package:requests_inspector_plus/src/helpers/graphql_document.dart';
import 'package:requests_inspector_plus/src/helpers/graphql_helper.dart';
import 'package:requests_inspector_plus/src/live_viewer/captured_request.dart';
import 'package:requests_inspector_plus/src/live_viewer/wire.dart';
import 'package:requests_inspector_plus/src/request_details.dart';

/// Turns a request back into what the cURL and HAR generators of the package
/// expect. [summary] is what the list has, [parts] what `/api/requests/` gives.
RequestDetails detailsOf(Map<String, dynamic> summary, String parts) {
  final [headers, query, body, variables, responseHeaders, response] = parts
      .split('\n');
  final method = summary['method'] as String;
  final name = summary['name'] as String;
  final url = summary['url'] as String;
  final sentAt = DateTime.fromMillisecondsSinceEpoch(summary['sentAt'] as int);
  final decodedHeaders = decodeExactly(headers);
  final binary = [...?(summary['binary'] as List?)?.cast<String>()];
  final sentBody = _body(body);
  // The app added these itself, perhaps with only the document. The variables
  // stay text, because decoding would round large numbers.
  final document = switch (summary['viewOnly']) {
    'manual' || 'websocket' => GraphQLHelper.jsonOfDocument(
      sentBody,
      variables == 'null' ? '{}' : variables,
    ),
    _ => null,
  };
  final details = RequestDetails(
    // Without a name the generators make one from the address.
    requestName: name.isEmpty ? null : name,
    requestMethod: requestMethodOf(method),
    url: url,
    statusCode: summary['status'] as int?,
    headers: decodedHeaders,
    queryParameters: decodeExactly(query),
    requestBody: isUrlEncoded(decodedHeaders) && body.startsWith('{')
        ? partFromWire(decodeExactly(body))
        : document ?? sentBody,
    responseBody: binary.contains('responseBody') ? null : _body(response),
    sentTime: sentAt,
    receivedTime: switch (summary['duration']) {
      final int duration => sentAt.add(Duration(milliseconds: duration)),
      _ => null,
    },
  );
  capturedExchanges[details] = CapturedExchange(
    CapturedRequest(method: method, url: url),
    responseHeaders: decodeExactly(responseHeaders),
    labels: (summary['labels'] as List).cast(),
    binary: binary,
    cut: [
      // The phone shortens a very long address.
      if (url.length > 8000 && url.endsWith('…')) 'url',
      ...?(summary['cut'] as List?)?.cast<String>(),
    ],
  );
  return details;
}

/// JSON stays text, so that large numbers are not rounded.
dynamic _body(String json) {
  if (json == 'null') return null;
  if (json.startsWith('"')) return jsonDecode(json);
  return formOf(json) ?? json;
}

/// Decodes JSON with every number as the text it was written in, because
/// JavaScript rounds large ones. The keys keep the order of the text: each one
/// gets a mark first, because JavaScript puts keys that are numbers first.
dynamic decodeExactly(String json) => _withoutMark(
  jsonDecode(
    json.replaceAllMapped(
      RegExp(r'"((?:[^"\\]|\\.)*)"(\s*:)?|-?\d[\d.eE+-]*'),
      (match) => !match[0]!.startsWith('"')
          ? '"${match[0]}"'
          : match[2] == null
          ? match[0]!
          : '"~${match[1]}"${match[2]}',
    ),
  ),
);

dynamic _withoutMark(dynamic value) => switch (value) {
  Map() => <String, dynamic>{
    for (final MapEntry(:key, :value) in value.entries)
      (key as String).substring(1): _withoutMark(value),
  },
  List() => [for (final item in value) _withoutMark(item)],
  _ => value,
};

String curlOf(Map<String, dynamic> summary, String parts) =>
    CurlCommandGenerator(detailsOf(summary, parts)).generate();

String harOf(Iterable<RequestDetails> requests) =>
    const HarGenerator().generateAll(requests);

/// The address with its query, as the phone builds it.
String addressOf(String url, String query) => CapturedRequest(
  method: '',
  url: url,
  query: encodeQuery(decodeExactly(query)),
).address;

/// The form data in a part, or `null` when it is something else.
FormData? formOf(String json) {
  // Without decoding a large body that is something else.
  if (!json.startsWith(r'{"$formData":')) return null;
  final part = partFromWire(jsonDecode(json));
  return part is FormData ? part : null;
}

/// `{fields: [[name, value]], files: [[name, file name, bytes]]}`
String? formJsonOf(String part) {
  final form = formOf(part);
  if (form == null) return null;
  return jsonEncode((jsonDecode(encodeWire(form)) as Map)[r'$formData']);
}

/// The GraphQL document in the body of a request with one field in each line,
/// or `null`.
String? documentOf(String body) {
  final query = GraphQLHelper.extractQuery(jsonDecode(body));
  return query == null ? null : flattenGraphql(query);
}

/// The name of the GraphQL operation in the body of a request, or `null`.
String? operationOf(String body) =>
    GraphQLHelper.parse(formOf(body) ?? jsonDecode(body))?.operationName;
