import 'dart:convert';

import 'package:dio/dio.dart' show FormData;

import 'masked_names.dart';

/// Signature for a custom masking callback.
///
/// Receives the matched [key], which is `card` for a field `user[card]`, and its original [value] and returns the value
/// that should be logged in its place. Useful when a fixed placeholder is not
/// enough (e.g. keeping the last 4 digits of a card number).
typedef MaskValueBuilder = dynamic Function(String key, dynamic value);

/// Recursively masks sensitive values inside the data structures recorded by
/// the inspector (headers, query parameters, request body and response body).
///
/// Matching is done by **key name**, case-insensitively. Whenever a map entry
/// whose key is contained in [maskedKeys] is encountered, its value is replaced
/// by [placeholder] (or by the result of [maskValueBuilder] when provided).
///
/// The masker never mutates the original data: every map/list it touches is
/// rebuilt, so masking the logged copy can't corrupt the real outgoing request
/// or the live response.
///
/// [String] values are inspected too: when a string holds a JSON object/array
/// (e.g. a stringified request body, or a stringified `metadata` blob), it is
/// masked recursively so nested secrets are covered. The rest of the text stays
/// as it is.
///
/// The parts of a nested name count too: with `password` in [maskedKeys], the
/// form field or query parameter `user[password]` is masked.
///
/// Of [FormData] it makes a masked copy, and an object with `toJson` becomes its
/// masked JSON. Bytes, streams and other unknown types are left untouched.
class SensitiveDataMasker {
  SensitiveDataMasker({
    Set<String>? maskedKeys,
    this.placeholder = '***',
    MaskValueBuilder? maskValueBuilder,
  })  : maskedKeys = (maskedKeys ?? defaultMaskedKeys)
            .map((e) => e.toLowerCase())
            .toSet(),
        _maskValueBuilder = maskValueBuilder;

  /// A reasonable default set of sensitive key names to mask out of the box.
  static const Set<String> defaultMaskedKeys = {
    'authorization',
    'proxy-authorization',
    'auth',
    'token',
    'access_token',
    'accesstoken',
    'refresh_token',
    'refreshtoken',
    'id_token',
    'static_token',
    'statictoken',
    'password',
    'pass',
    'pin',
    'secret',
    'client_secret',
    'clientsecret',
    'cookie',
    'set-cookie',
    'session',
    'api_key',
    'apikey',
    'x-api-key',
    'private_key',
    'privatekey',
  };

  /// The (lower-cased) set of key names whose values are masked.
  final Set<String> maskedKeys;

  /// The value substituted for a masked entry when no [maskValueBuilder] is set.
  final String placeholder;

  final MaskValueBuilder? _maskValueBuilder;

  /// Whether this masker would actually change anything.
  bool get isEnabled => maskedKeys.isNotEmpty;

  /// Returns a masked copy of [data], leaving the original untouched.
  dynamic mask(dynamic data) {
    if (!isEnabled) return data;
    return _maskValue(null, data);
  }

  dynamic _maskValue(String? key, dynamic value) {
    final matched = key == null ? null : maskedPart(maskedKeys, key);
    if (matched != null) {
      return _maskValueBuilder?.call(matched, value) ?? placeholder;
    }

    value = jsonOf(value);
    if (value is FormData) return _maskForm(value);

    if (value is Map) {
      return value.map(
        (k, v) => MapEntry(k, _maskValue(k?.toString(), v)),
      );
    }

    if (value is List<int>) return value;

    if (value is Iterable) {
      // List items are not addressed by the parent key, so mask each element
      // on its own merits (a matched parent key would already have replaced the
      // whole list above).
      return value.map((e) => _maskValue(null, e)).toList();
    }

    if (value is String) {
      final decoded = _tryDecodeJson(value);
      if (decoded is Map || decoded is List) return _maskJson(value);
    }

    return value;
  }

  /// [json], which has to be valid, with only the masked values replaced.
  ///
  /// Not decoded as a whole, because that rounds long numbers. It would also drop
  /// the first of two equal names, and the text could still hold its secret.
  String _maskJson(String json) {
    final masked = StringBuffer();
    var copied = 0;
    var next = json.indexOf('"');
    while (next >= 0) {
      var start = next;
      var end = _endOfText(json, start);
      final text = jsonDecode(json.substring(start, end)) as String;
      final colon = _skipSpace(json, end);
      final isName = colon < json.length && json[colon] == ':';
      if (isName) {
        start = _skipSpace(json, colon + 1);
        end = maskedPart(maskedKeys, text) == null
            ? start
            : _endOfValue(json, start);
      }
      if (end > start) {
        final value = isName ? jsonDecode(json.substring(start, end)) : text;
        final replaced = _maskValue(isName ? text : null, value);
        if (isName || replaced != text) {
          masked
            ..write(json.substring(copied, start))
            ..write(jsonEncode(replaced));
          copied = end;
        }
      }
      next = json.indexOf('"', end);
    }
    return copied == 0 ? json : '$masked${json.substring(copied)}';
  }

  static int _skipSpace(String json, int i) {
    while (i < json.length && ' \n\r\t'.contains(json[i])) {
      i++;
    }
    return i;
  }

  /// The end of the text whose first quote is at [start].
  static int _endOfText(String json, int start) {
    var i = start + 1;
    while (json[i] != '"') {
      i += json[i] == r'\' ? 2 : 1;
    }
    return i + 1;
  }

  /// The end of the value of a name.
  static int _endOfValue(String json, int start) {
    if (json[start] == '"') return _endOfText(json, start);
    var depth = 0;
    var i = start;
    while (depth > 0 || !',} \n\r\t'.contains(json[i])) {
      if (json[i] == '"') {
        i = _endOfText(json, i);
        continue;
      }
      if ('[{'.contains(json[i])) depth++;
      if (']}'.contains(json[i]) && --depth == 0) return i + 1;
      i++;
    }
    return i;
  }

  /// Shares the files with [data]. Nobody reads them from the copy.
  FormData _maskForm(FormData data) {
    final masked = FormData();
    for (final field in data.fields) {
      masked.fields.add(
        MapEntry(field.key, '${_maskValue(field.key, field.value)}'),
      );
    }
    for (final file in data.files) {
      if (isMaskedName(maskedKeys, file.key)) {
        masked.fields.add(
          MapEntry(file.key, '${_maskValue(file.key, file.value.filename)}'),
        );
      } else {
        masked.files.add(file);
      }
    }
    return masked;
  }

  static dynamic _tryDecodeJson(String value) {
    final trimmed = value.trimLeft();
    if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) return null;
    try {
      return jsonDecode(value);
    } catch (_) {
      return null;
    }
  }
}
