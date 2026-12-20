import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/curl_command_generator.dart';
import 'package:requests_inspector_plus/src/har_generator.dart';
import 'package:requests_inspector_plus/src/live_viewer/captured_request.dart';
import 'package:requests_inspector_plus/src/live_viewer/wire.dart';

import 'lines.dart';
import 'model.dart';

/// Turns a request back into what the cURL and HAR generators of the package
/// expect. [parts] come from [ViewerModel.loadParts].
RequestDetails detailsOf(Entry entry, List<String> parts) {
  final [headers, query, body, variables, responseHeaders, response] = parts;
  final decodedHeaders = decodeExactly(headers);
  final isForm =
      decodedHeaders is Map &&
      decodedHeaders.entries.any(
        (header) =>
            '${header.key}'.toLowerCase() == 'content-type' &&
            '${header.value}'.contains('x-www-form-urlencoded'),
      );
  final details = RequestDetails(
    // Without a name the generators make one from the address.
    requestName: entry.name.isEmpty ? null : entry.name,
    requestMethod:
        RequestMethod.values.asNameMap()[entry.method] ?? RequestMethod.GET,
    url: entry.url,
    statusCode: entry.status,
    headers: decodedHeaders,
    queryParameters: decodeExactly(query),
    requestBody: isForm && body.startsWith('{')
        ? partFromWire(decodeExactly(body))
        : _body(body),
    graphqlRequestVars: jsonDecode(variables),
    responseBody: _body(response),
    sentTime: entry.sentAt,
    receivedTime: switch (entry.duration) {
      final duration? => entry.sentAt.add(Duration(milliseconds: duration)),
      null => null,
    },
  );
  capturedExchanges[details] = CapturedExchange(
    CapturedRequest(method: entry.method, url: entry.url),
    responseHeaders: decodeExactly(responseHeaders),
    labels: entry.labels,
  );
  return details;
}

/// JSON stays text, so that large numbers are not rounded.
dynamic _body(String json) {
  if (json == 'null') return null;
  if (json.startsWith('"')) return jsonDecode(json);
  if (isFormData(json)) return partFromWire(jsonDecode(json));
  return json;
}

bool isFormData(String json) => json.startsWith(r'{"$formData":');

String curlOf(Entry entry, List<String> parts) =>
    CurlCommandGenerator(detailsOf(entry, parts)).generate();

String harOf(Iterable<RequestDetails> requests) =>
    const HarGenerator().generateAll(requests);

/// The address with its query, as the phone builds it.
String fullAddress(String url, String queryJson) {
  final query = decodeExactly(queryJson);
  if (query is! Map || query.isEmpty) return url;
  final text = Transformer.urlEncodeQueryMap(query.cast<String, dynamic>());
  return '$url${url.contains('?') ? '&' : '?'}$text';
}
