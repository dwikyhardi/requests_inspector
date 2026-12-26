import 'dart:convert';

import 'package:dio/dio.dart';

class JsonPrettyConverter {
  static const _encoder = JsonEncoder.withIndent('  ');

  dynamic convert(dynamic text) {
    if (text is Map || text is String || text is List)
      return _convertToPrettyJsonFromMapOrJson(text);
    if (text is FormData)
      return 'FormData:\n${_convertToPrettyFromFormData(text)}';
    if (text == null) return '';
    if (text is bool || text is num) return text;
    return text.toString();
  }

  String _convertToPrettyFromFormData(FormData text) {
    final map = {
      for (final e in text.fields) e.key: e.value,
      for (final e in text.files) e.key: e.value.filename,
    };

    return _convertToPrettyJsonFromMapOrJson(map);
  }

  String _convertToPrettyJsonFromMapOrJson(dynamic text) {
    if (text is! Map) return _encoder.convert(text);

    text = {
      for (final e in text.entries)
        if (e.value == null ||
            e.value is Map ||
            e.value is List ||
            e.value is String)
          e.key: e.value
        else
          e.key: convert(e.value),
    };
    return _encoder.convert(text);
  }
}
