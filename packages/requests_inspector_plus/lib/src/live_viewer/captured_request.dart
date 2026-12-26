import 'dart:convert';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;

import '../enums/requests_methods.dart';
import '../helpers/graphql_helper.dart';
import '../helpers/sensitive_data_masker.dart';
import '../request_details.dart';
import 'rules.dart';
import 'unmask.dart';
import 'wire.dart';

/// Finds the real request behind the (possibly masked) copy the inspector
/// shows. An [Expando] so that it is freed together with that copy and can not
/// end up in `toMap()`, `toString()` or on the computer. Requests added with
/// `addNewRequest` have none.
final capturedExchanges = Expando<CapturedExchange>();

/// The same for a request that was added with a masker. Apart from
/// [capturedExchanges], because the computer can only look at it.
final _added = Expando<(RequestDetails, SensitiveDataMasker)>();

/// The copy of [real] to show when the app added it with a [masker].
RequestDetails maskAdded(RequestDetails real, SensitiveDataMasker? masker) {
  if (masker == null || !masker.isEnabled) return real;
  final shown = RequestDetails(
    requestName: real.requestName,
    requestMethod: real.requestMethod,
    url: _maskUrl(real.url, masker),
    statusCode: real.statusCode,
    headers: masker.mask(real.headers),
    queryParameters: masker.mask(real.queryParameters),
    requestBody: masker.mask(real.requestBody),
    graphqlRequestVars: masker.mask(real.graphqlRequestVars),
    responseBody: masker.mask(real.responseBody),
    sentTime: real.sentTime,
    receivedTime: real.receivedTime,
  );
  _added[shown] = (real, masker);
  return shown;
}

String _maskUrl(String url, SensitiveDataMasker masker) {
  final [address, ...query] = url.split('?');
  if (query.isEmpty) return url;
  final uri = Uri.tryParse(url);
  if (uri == null) return '$address?${masker.placeholder}';
  final parameters = queryParametersOf(uri);
  final masked = masker.mask(parameters);
  return const DeepCollectionEquality().equals(parameters, masked)
      ? url
      : '$address?${encodeQuery(masked)}';
}

/// A request that passed through the interceptor or the GraphQL link.
class CapturedExchange {
  const CapturedExchange(
    this.request, {
    this.responseHeaders,
    this.labels = const [],
    this.cut = const [],
    this.binary = const [],
  });

  final CapturedRequest request;

  /// Masked, like everything that is shown.
  final dynamic responseHeaders;

  /// What was changed from the computer, such as "Edited".
  final List<String> labels;

  /// The parts of which only the first piece is here.
  final List<String> cut;

  /// The parts with binary data, which is not here.
  final List<String> binary;
}

/// [RequestMethod] has no HEAD, OPTIONS and so on, and a new value would break
/// apps that switch over it. Such a request has GET there, but this name.
///
/// shortcut: the filters offer only what [RequestMethod] has, so nobody can
/// filter for HEAD; add the values with the next breaking version.
extension MethodName on RequestDetails {
  /// The method that was sent.
  String get methodName =>
      capturedExchanges[this]?.request.method.toUpperCase() ??
      requestMethod.name;
}

RequestMethod requestMethodOf(String name) => RequestMethod.values.firstWhere(
  (e) => e.name == name.toUpperCase(),
  orElse: () => RequestMethod.GET,
);

/// The parameters in the query of [uri].
Map<String, dynamic> queryParametersOf(Uri uri) {
  try {
    return uri.queryParametersAll.map(
      (key, values) =>
          MapEntry(key, values.length == 1 ? values.single : values),
    );
  } on FormatException {
    // Not UTF-8.
    return Uri.splitQueryString(uri.query, encoding: latin1);
  }
}

/// The query as Dio sends it.
String encodeQuery(dynamic parameters) =>
    parameters is Map && parameters.isNotEmpty
    ? Transformer.urlEncodeQueryMap(
        parameters.map((key, value) => MapEntry('$key', value)),
      )
    : '';

/// The form fields in [body] as Dio sends them.
///
/// shortcut: with its default for lists, because the `listFormat` of a request
/// is not kept; store it when an app that uses another one needs the export.
String encodeForm(Map body) =>
    Transformer.urlEncodeMap(body.map((key, value) => MapEntry('$key', value)));

/// Whether [headers] say that the body holds form fields.
bool isUrlEncoded(dynamic headers) =>
    headers is Map &&
    headers.entries.any(
      (header) =>
          '${header.key}'.toLowerCase() == Headers.contentTypeHeader &&
          '${header.value}'.toLowerCase().contains('x-www-form-urlencoded'),
    );

/// What stands for a [body] that is not text, or `null` for any other. The
/// computer gets only this text.
String? binaryNote(dynamic body) => switch (body) {
  Uint8List() => '<binary data, ${body.length} bytes>',
  Stream() => '<stream>',
  String() when RegExp(r'^<(stream|binary data, \d+ bytes)>$').hasMatch(body) =>
    body,
  _ => null,
};

/// The text that is sent for the body of [request], when it is not form data. A
/// request that was added with only a GraphQL document gets the JSON around it.
String bodyText(RequestDetails request) {
  final body = request.requestBody;
  if (body is Map && isUrlEncoded(request.headers)) return encodeForm(body);
  if (body is! String) return encodeWire(body);
  // This is what left the app.
  if (capturedExchanges[request] != null) return body;
  final variables = encodeWire(request.graphqlRequestVars ?? {});
  return GraphQLHelper.jsonOfDocument(body, variables) ?? body;
}

String withQuery(String url, String query) =>
    query.isEmpty ? url : '$url${url.contains('?') ? '&' : '?'}$query';

extension SentRequest on RequestDetails {
  /// This request as it was sent, with masked values. The one of a GraphQL link
  /// shows the headers of the response and only a part of the body.
  RequestDetails get sent =>
      capturedExchanges[this]?.request.forComputer(this) ?? this;
}

/// A request can not be sent again; [message] says why.
class SendAgainException implements Exception {
  const SendAgainException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What the app really sent.
class CapturedRequest {
  CapturedRequest({
    required this.method,
    required this.url,
    this.query = '',
    this.queryParameters,
    this.headers,
    this.body,
    this.masker,
    this.isGraphQLLink = false,
  });

  /// Requests added with `addNewRequest` have no other source than themselves.
  factory CapturedRequest.of(RequestDetails shown) {
    if (capturedExchanges[shown] case final exchange?) return exchange.request;
    final (real, masker) = _added[shown] ?? (shown, null);
    return CapturedRequest(
      method: real.requestMethod.name,
      url: real.url,
      query: encodeQuery(real.queryParameters),
      queryParameters: real.queryParameters,
      headers: real.headers,
      body: real.requestBody,
      masker: masker,
    );
  }

  final String method;

  /// Address without the query.
  final String url;
  final String query;
  final dynamic queryParameters;
  final dynamic headers;
  final dynamic body;
  final SensitiveDataMasker? masker;

  /// For the GraphQL link, the inspector shows only the document and the headers
  /// of the response. [forComputer] makes a copy of what was really sent.
  final bool isGraphQLLink;

  String get address => withQuery(url, query);

  String get maskedQuery =>
      query.isEmpty ? '' : encodeQuery(mask(queryParameters));

  dynamic mask(dynamic value) => masker?.mask(value) ?? value;

  /// The copy to show, linked to this request.
  RequestDetails show({
    String? requestName,
    int? statusCode,
    dynamic responseHeaders,
    dynamic responseBody,
    DateTime? sentTime,
    DateTime? receivedTime,
    List<String> labels = const [],
  }) {
    final graphql = GraphQLHelper.parse(body);
    final variables = graphql?.variables;
    final shown = isGraphQLLink
        ? RequestDetails(
            requestName: requestName ?? graphql?.operationName,
            requestMethod: RequestMethod.POST,
            url: url,
            statusCode: statusCode,
            headers: mask(responseHeaders),
            queryParameters: query.isEmpty ? null : mask(queryParameters),
            requestBody: graphql?.query
                .replaceAll('\n', '')
                .replaceAll('__typename', ''),
            graphqlRequestVars: variables is Map && variables.isEmpty
                ? null
                : mask(variables),
            responseBody: mask(responseBody),
            sentTime: sentTime,
            receivedTime: receivedTime,
          )
        : RequestDetails(
            requestName: requestName ?? graphql?.operationName,
            requestMethod: requestMethodOf(method),
            url: url,
            statusCode: statusCode,
            headers: mask(headers),
            queryParameters: mask(queryParameters),
            requestBody: mask(body),
            graphqlRequestVars: mask(variables),
            responseBody: mask(responseBody),
            sentTime: sentTime,
            receivedTime: receivedTime,
          );
    capturedExchanges[shown] = CapturedExchange(
      this,
      responseHeaders: mask(responseHeaders),
      labels: labels,
    );
    return shown;
  }

  /// [shown] as the computer gets it: always the request that was sent.
  RequestDetails forComputer(RequestDetails shown) => isGraphQLLink
      ? RequestDetails(
          requestName: shown.requestName,
          requestMethod: requestMethodOf(method),
          url: url,
          statusCode: shown.statusCode,
          headers: mask(headers),
          queryParameters: mask(queryParameters),
          requestBody: mask(body),
          graphqlRequestVars: mask(GraphQLHelper.parse(body)?.variables),
          responseBody: shown.responseBody,
          sentTime: shown.sentTime,
          receivedTime: shown.receivedTime,
        )
      : shown;

  /// Applies [edits] made on the masked copy [forComputer] gives for [shown].
  ///
  /// [edits] holds only the parts the person changed, under the names used by
  /// [RequestDetails.toMap]. Real values stay behind every masked value that was
  /// left alone, and never go to another server than the original one.
  CapturedRequest edited(RequestDetails shown, Map<String, dynamic> edits) {
    if (edits.isEmpty) return this;
    shown = forComputer(shown);
    edits = _withVariables(edits, shown.requestBody);

    final newUrl = edits['url'] as String? ?? url;
    final uri = Uri.tryParse(newUrl);
    if (uri == null || !uri.isScheme('http') && !uri.isScheme('https')) {
      throw const SendAgainException(
        'The address must start with http:// or https://',
      );
    }
    if (uri.host.isEmpty) {
      throw const SendAgainException('The address has no server name.');
    }
    final newMethod = edits['requestMethod'] as String? ?? method;
    if (newMethod != method && !RegExp(r'^[A-Za-z]+$').hasMatch(newMethod)) {
      throw const SendAgainException('The method is not valid.');
    }
    final sameServer = uri.origin == Uri.tryParse(url)?.origin;

    dynamic merge(String part, dynamic real, dynamic shownPart) {
      final isEdited = edits.containsKey(part);
      if (isEdited && real is FormData) {
        throw const SendAgainException('Form data can not be edited here.');
      }
      if (isEdited) refuseBinary(real);
      final hidden = sameServer ? null : _hiddenField(real);
      if (hidden != null) {
        throw SendAgainException(
          'The address points to another server. "$hidden" is masked and will '
          'not be sent there.',
        );
      }
      if (!isEdited) return real;
      var value = edits[part];
      // A JSON text body stays a text body.
      if (real is String && value is! String && value != null) {
        value = encodeWire(value);
      }
      return unmask(
        real: real,
        shown: shownPart,
        edited: value,
        masker: masker,
      );
    }

    final newHeaders = merge('headers', headers, shown.headers);
    final newParameters = merge(
      'queryParameters',
      queryParameters,
      shown.queryParameters,
    );
    for (final part in [newHeaders, newParameters]) {
      if (part != null && part is! Map) {
        throw const SendAgainException(
          'Headers and query parameters must be a JSON object.',
        );
      }
    }
    return CapturedRequest(
      method: newMethod,
      url: newUrl,
      query: edits.containsKey('queryParameters')
          ? encodeQuery(newParameters)
          : query,
      queryParameters: newParameters,
      headers: newHeaders,
      body: merge('requestBody', body, shown.requestBody),
      masker: masker,
      isGraphQLLink: isGraphQLLink,
    );
  }

  /// GraphQL variables are part of the body.
  static Map<String, dynamic> _withVariables(
    Map<String, dynamic> edits,
    dynamic shownBody,
  ) {
    if (!edits.containsKey('graphqlRequestVars')) return edits;
    dynamic body = edits['requestBody'] ?? shownBody;
    final isText = body is String;
    if (isText) body = decodeAsWritten(body);
    if (body is! Map) {
      throw const SendAgainException(
        'The body of this request has no place for GraphQL variables.',
      );
    }
    final edited = {
      ...body.cast<String, dynamic>(),
      'variables': edits['graphqlRequestVars'],
    };
    return {...edits, 'requestBody': isText ? encodeAsWritten(edited) : edited};
  }

  /// The first field the masker hides in [value], or `null`.
  String? _hiddenField(dynamic value) {
    if (masker == null) return null;
    String? hidden;
    final finder = SensitiveDataMasker(
      maskedKeys: masker!.maskedKeys,
      maskValueBuilder: (key, _) => hidden ??= key,
    );
    finder.mask(value);
    return hidden;
  }
}

/// Sends the request behind [shown] again with the real values, optionally
/// after [edits], and returns the new exchange masked like the first one.
///
/// When the server can not be reached, the result has status 0 and the error as
/// its body, like a failed request captured by the interceptor.
Future<RequestDetails> sendAgain(
  Dio dio,
  RequestDetails shown, {
  Map<String, dynamic> edits = const {},
}) async {
  if (shown.requestMethod == RequestMethod.WS) {
    throw const SendAgainException(
      'A WebSocket message can not be sent again.',
    );
  }
  final request = CapturedRequest.of(shown).edited(shown, edits);
  final body = request.body;
  if (body is Stream) {
    throw const SendAgainException(
      'The body was a stream, so it is no longer available.',
    );
  }
  if (hasUpload(body)) {
    throw const SendAgainException(
      'A GraphQL request with files can not be sent again.',
    );
  }

  final isCaptured = capturedExchanges[shown] != null;
  final sentTime = DateTime.now();
  int? statusCode;
  dynamic responseBody;
  dynamic responseHeaders;
  List<String> labels;
  try {
    final response = await dio.request<dynamic>(
      request.address,
      data: body is FormData ? body.clone() : body,
      options: Options().copyWith(
        method: request.method,
        extra: isCaptured ? SendAgainRules.extraFor(request) : null,
        headers: {
          if (request.headers case final Map headers)
            for (final MapEntry(:key, :value) in headers.entries)
              // Dio sets the length of the body that is really sent.
              if ('$key'.toLowerCase() != Headers.contentLengthHeader)
                '$key': value,
        },
      ),
    );
    statusCode = response.statusCode;
    responseBody = response.data;
    responseHeaders = response.headers.map;
    labels = response.requestOptions.labels;
  } on DioException catch (error) {
    statusCode = error.response?.statusCode ?? 0;
    responseBody = error.response?.data ?? error.message;
    responseHeaders = error.response?.headers.map;
    labels = error.requestOptions.labels;
  }

  if (isCaptured) {
    return request.show(
      requestName: edits.isEmpty ? shown.requestName : null,
      statusCode: statusCode,
      responseHeaders: request.isGraphQLLink
          ? (responseHeaders as Map<String, List<String>>?)?.map(
              (key, value) => MapEntry(key, value.join(', ')),
            )
          : responseHeaders,
      responseBody: responseBody,
      sentTime: sentTime,
      receivedTime: DateTime.now(),
      labels: [if (edits.isNotEmpty) 'Edited', ...labels],
    );
  }
  final (real, masker) = _added[shown] ?? (shown, null);
  return maskAdded(
    RequestDetails(
      requestName: real.requestName,
      requestMethod: real.requestMethod,
      url: real.url,
      statusCode: statusCode,
      headers: real.headers,
      queryParameters: real.queryParameters,
      requestBody: real.requestBody,
      graphqlRequestVars: real.graphqlRequestVars,
      responseBody: responseBody,
      sentTime: sentTime,
      receivedTime: DateTime.now(),
    ),
    masker,
  );
}

/// The computer shows bytes only as a note, which must not take their place.
void refuseBinary(dynamic body) {
  if (isBinary(body)) {
    throw const SendAgainException('Binary data can not be edited here.');
  }
}

/// Whether a GraphQL body holds files, which can be read only once.
bool hasUpload(dynamic body) => switch (body) {
  final Map map => map.values.any(hasUpload),
  final List list => list is! List<int> && list.any(hasUpload),
  _ => body is http.MultipartFile,
};
