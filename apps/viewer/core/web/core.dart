/// What the page gets from Dart. `src/dart.ts` holds the types of this.
library;

import 'dart:convert';
import 'dart:js_interop';

import 'package:requests_inspector_plus/src/helpers/copyable.dart' as helpers;
import 'package:requests_inspector_plus/src/live_viewer/rule_match.dart';
import 'package:requests_inspector_plus/src/request_details.dart';
import 'package:viewer_core/export.dart';

@JS('viewerCore')
external set _core(JSObject core);

@JSExport()
class _Core {
  String curl(String summary, String parts) =>
      curlOf(jsonDecode(summary) as Map<String, dynamic>, parts);

  String har(JSArray<JSString> summaries, JSArray<JSString> parts) {
    final texts = parts.toDart;
    return harOf([
      for (final (index, summary) in summaries.toDart.indexed)
        ?_details(summary.toDart, texts[index].toDart),
    ]);
  }

  String address(String url, String query) => addressOf(url, query);

  /// [decodeExactly] written back as JSON, so that tests can compare it with
  /// the Dart VM.
  String decode(String json) => jsonEncode(decodeExactly(json));

  String copyable(String text) => helpers.copyable(text);

  String? document(String body) => documentOf(body);

  String? operation(String body) => operationOf(body);

  /// `{fields: [[name, value]], files: [[name, file name, bytes]]}`
  String? form(String part) {
    final form = formOf(part);
    if (form == null) return null;
    return jsonEncode({
      'fields': [
        for (final field in form.fields) [field.key, field.value],
      ],
      'files': [
        for (final file in form.files)
          [file.key, file.value.filename, file.value.length],
      ],
    });
  }

  JSObject matcher(String match) => createJSInteropWrapper(
    _Matcher(RuleMatch(jsonDecode(match) as Map<String, dynamic>)),
  );
}

@JSExport()
class _Matcher {
  _Matcher(this._match);

  final RuleMatch _match;

  String? get method => _match.method;
  String? get address => _match.address;
  String? get operation => _match.operation;
  bool get unnamedGraphQL => _match.unnamedGraphQL;
  bool get isForAll => _match.isForAll;

  bool matches(String method, String url, String query, String? operation) =>
      _match.matches(
        method: method,
        url: url,
        query: query,
        operation: operation,
      );
}

/// Leaves out a request whose parts are broken.
RequestDetails? _details(String summary, String parts) {
  try {
    return detailsOf(jsonDecode(summary) as Map<String, dynamic>, parts);
  } catch (_) {
    return null;
  }
}

void main() => _core = createJSInteropWrapper(_Core());
