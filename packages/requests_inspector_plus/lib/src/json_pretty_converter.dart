import 'dart:convert';

import 'package:dio/dio.dart';

import 'helpers/editable_text.dart';

class JsonPrettyConverter {
  static const _encoder = JsonEncoder.withIndent('  ');

  String convert(dynamic value) {
    if (value == null) return '';
    if (value is FormData) {
      return 'FormData:\n${formText([
        ...value.fields,
        for (final e in value.files) MapEntry(e.key, e.value.filename),
      ])}';
    }
    final json = value is String ? _decode(value) : plainJson(value);
    return json is String ? json : _encoder.convert(json);
  }

  static dynamic _decode(String text) {
    if (!text.trimLeft().startsWith(RegExp(r'[{\[]'))) return text;
    try {
      return jsonDecode(text);
    } on FormatException {
      return text;
    }
  }
}
