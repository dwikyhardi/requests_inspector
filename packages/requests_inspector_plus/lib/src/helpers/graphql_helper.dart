import 'dart:convert';

import 'package:dio/dio.dart';

import 'graphql_document.dart';

/// Holds the GraphQL query/mutation and its operation name extracted from a
/// request body.
class GraphQLRequestInfo {
  final String query;
  final String? operationName;
  final dynamic variables;

  const GraphQLRequestInfo({
    required this.query,
    this.operationName,
    this.variables,
  });
}

/// Detects and extracts GraphQL information from various request body shapes:
/// - A [FormData] holding an `operations` field (multipart GraphQL, e.g. file
///   uploads following the GraphQL multipart request spec).
/// - A [Map] body with a document as its `query` (and optionally an
///   `operationName`).
/// - A [String] body that is either such a [Map] as JSON or a raw GraphQL
///   query/mutation/subscription document.
///
/// Other APIs have a `query` too, such as `{"query": "shoes"}`, so its text has to
/// start like a document.
class GraphQLHelper {
  static final RegExp _operationName =
      RegExp(r'^(?:query|mutation|subscription)\s+([_A-Za-z]\w*)');

  /// White space, commas and comments.
  static const _ignored = r'(?:[\s,\uFEFF]|#[^\n\r]*(?:[\n\r]|$))*';

  /// The start of a document: `query Name {`, `query ($id`, `query @live … {`,
  /// `fragment F on T` or `{ field`.
  static final RegExp _document = RegExp(
    '^$_ignored(?:'
    '(?:query|mutation|subscription)'
    '(?:[\\s,]$_ignored[_A-Za-z]\\w*)?$_ignored'
    '(?:\\{|\\($_ignored\\\$|@[\\s\\S]*\\{)'
    '|fragment\\s+\\w+\\s+on\\s+\\w'
    '|\\{$_ignored(?:\\.\\.\\.|[_A-Za-z]))',
  );

  /// Returns the GraphQL info contained in [requestBody], or `null` when the
  /// body does not represent a GraphQL operation.
  static GraphQLRequestInfo? parse(dynamic requestBody) {
    if (requestBody is FormData) {
      return _parseFromFormData(requestBody);
    }

    if (requestBody is Map) {
      return _parseFromMap(requestBody);
    }

    if (requestBody is String) {
      return _parseFromString(requestBody);
    }

    return null;
  }

  /// Convenience accessor for the GraphQL query/mutation document.
  static String? extractQuery(dynamic requestBody) => parse(requestBody)?.query;

  /// The JSON a server needs for a [body] that is only a document, or `null` for
  /// any other body. [variables] is JSON.
  static String? jsonOfDocument(dynamic body, String variables) {
    if (body is! String || body.trimLeft().startsWith('{')) return null;
    final graphql = parse(body);
    if (graphql == null) return null;
    return '{"operationName":${jsonEncode(graphql.operationName)},'
        '"variables":$variables,"query":${jsonEncode(graphql.query)}}';
  }

  static GraphQLRequestInfo? _parseFromFormData(FormData formData) {
    for (final field in formData.fields) {
      if (field.key == 'operations') {
        return _parseFromJsonString(field.value);
      }
    }
    return null;
  }

  static GraphQLRequestInfo? _parseFromString(String value) {
    if (value.trimLeft().startsWith('{')) return _parseFromJsonString(value);

    // A query may arrive as a JSON-encoded string literal (wrapped in quotes
    // with escaped newlines), e.g. `"query CurrentSession {\n ... }"`.
    final unquoted = _decodeIfJsonString(value);
    if (_document.hasMatch(unquoted)) {
      return GraphQLRequestInfo(
        query: unquoted,
        operationName: _operationNameFromQuery(unquoted),
      );
    }

    return null;
  }

  static GraphQLRequestInfo? _parseFromJsonString(String jsonString) {
    try {
      final decoded = jsonDecode(jsonString);
      if (decoded is Map) return _parseFromMap(decoded);
    } catch (_) {}
    return null;
  }

  static GraphQLRequestInfo? _parseFromMap(Map map) {
    final rawQuery = map['query'];
    if (rawQuery is! String) return null;

    // Guard against a query that was double-encoded as a JSON string literal
    // (carrying surrounding quotes and escaped newlines).
    final query = _decodeIfJsonString(rawQuery);
    if (!_document.hasMatch(query)) return null;

    final operationName = map['operationName'];
    return GraphQLRequestInfo(
      query: query,
      operationName: operationName is String && operationName.isNotEmpty
          ? operationName
          : _operationNameFromQuery(query),
      variables: map['variables'],
    );
  }

  /// Decodes [value] when it is a JSON-encoded string literal (i.e. wrapped in
  /// double quotes), returning the unescaped string. Otherwise returns the
  /// original [value] unchanged.
  static String _decodeIfJsonString(String value) {
    final trimmed = value.trim();
    if (trimmed.length >= 2 &&
        trimmed.startsWith('"') &&
        trimmed.endsWith('"')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is String) return decoded;
      } catch (_) {}
    }
    return value;
  }

  /// Only from the definitions, because a field can be called `query` too.
  static String? _operationNameFromQuery(String query) {
    for (final definition in parseGraphql(query)) {
      final match = _operationName.firstMatch(definition.header);
      if (match != null) return match[1];
    }
    return null;
  }
}
