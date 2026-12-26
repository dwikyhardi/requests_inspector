import 'dart:convert';

import 'package:dio/dio.dart';

import 'helpers/editable_text.dart';

class JsonPrettyConverter {
  static const _encoder = JsonEncoder.withIndent('  ');

  String convert(dynamic value) {
    if (value == null) return '';
    if (value is FormData) {
      return 'FormData:\n${formText([...value.fields, for (final e in value.files) MapEntry(e.key, e.value.filename)])}';
    }
    if (value is String) return _format(value);
    final json = plainJson(value);
    return json is String ? json : _encoder.convert(json);
  }

  /// [text] with line breaks when it is JSON, otherwise as it is.
  static String _format(String text) {
    if (!text.trimLeft().startsWith(RegExp(r'[{\[]'))) return text;
    try {
      final formatted = _encoder.convert(jsonDecode(text));
      // Dart rounds a number that is too long. Then the text stays as it was.
      Set<String> longNumbers(String json) => {
            for (final e in RegExp(r'\d[\d.]{15,}').allMatches(json)) e[0]!,
          };
      final isExact = longNumbers(formatted).containsAll(longNumbers(text));
      return isExact ? formatted : text;
    } on FormatException {
      return text;
    } on JsonUnsupportedObjectError {
      return text; // A number such as 1e999 becomes infinite.
    }
  }
}
