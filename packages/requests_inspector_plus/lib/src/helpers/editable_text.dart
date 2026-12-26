import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'masked_names.dart';

/// Whether [textToEdit] shows all of [value], so that it can be read back.
bool isEditable(dynamic value) {
  final json = jsonOf(value);
  return json == null ||
      json is String ||
      json is num ||
      json is bool ||
      json is FormData ||
      json is Map ||
      json is List && json is! Uint8List;
}

/// The text a Stopper offers for [value]: a String as it is, form data as a list
/// of its fields, because names can repeat, and the rest as JSON.
String textToEdit(dynamic value) {
  if (value == null) return '';
  if (value is String) return value;
  if (!isEditable(value)) {
    return value is Uint8List ? '${value.length} bytes' : '$value';
  }
  if (value is FormData) {
    if (value.fields.isEmpty) return '';
    return formText(value.fields);
  }
  return const JsonEncoder.withIndent('  ').convert(plainJson(value));
}

/// The [fields] of a form, one in each line. A list, because names can repeat.
String formText(Iterable<MapEntry<String, String?>> fields) {
  final lines = fields.map(
    (e) => '  {${jsonEncode(e.key)}: ${jsonEncode(e.value)}}',
  );
  return '[\n${lines.join(',\n')}\n]';
}

/// The value that [text] stands for after an edit of [original]. An empty text is
/// `null`, except for a String.
///
/// Throws a [FormatException] with a message for the person.
dynamic readEdited(dynamic original, String text) {
  if (text == textToEdit(original)) return original;
  if (original is String) return text;
  if (original is FormData) return _readForm(original, text);

  final start = text.trimLeft();
  if (start.isEmpty) return null;
  // Not known what it should be: only an object or a list has to be JSON.
  if (original == null && !start.startsWith('{') && !start.startsWith('[')) {
    return text;
  }
  return _keepUnchanged(original, _decode(text));
}

/// Like [readEdited] for a part that has to be an object. Empty is `{}`.
dynamic readEditedObject(dynamic original, String text) {
  if (text == textToEdit(original)) return original;
  final value = readEdited(original, text) ?? <String, dynamic>{};
  if (value is Map) return value;
  throw const FormatException(
    'This must be a JSON object, such as {"name": "value"}.',
  );
}

/// Like [readEdited] for what Dio sends. An empty body is `''`, because a `null`
/// in the edited details keeps the body of the app.
dynamic readEditedBody(dynamic original, String text) {
  if (text == textToEdit(original)) return original;
  final value = readEdited(original, text);
  if (value is Map || value is List || value is FormData) return value;
  // Dio does not encode a String, so a single value goes out as it was typed.
  return value == null && text.trim().isEmpty ? '' : text;
}

dynamic _decode(String text) {
  try {
    return jsonDecode(text);
  } on FormatException catch (error) {
    final offset = error.offset;
    final line = offset == null
        ? ''
        : ' in line ${'\n'.allMatches(text.substring(0, offset)).length + 1}';
    throw FormatException('Not valid JSON$line: ${error.message}');
  }
}

FormData? _readForm(FormData original, String text) {
  final isEmpty = text.trim().isEmpty;
  if (isEmpty && original.files.isEmpty) return null;

  const wrong = FormatException(
    'This must be a list of fields, such as [{"name": "value"}].',
  );
  final items = isEmpty ? const [] : _decode(text);
  if (items is! List) throw wrong;
  final form = FormData(
    boundaryName: original.boundaryName,
    camelCaseContentDisposition: original.camelCaseContentDisposition,
  )..files.addAll(original.files);
  for (final item in items) {
    if (item is! Map) throw wrong;
    for (final MapEntry(:key, :value) in item.entries) {
      if (value is! String && value is! num && value is! bool) throw wrong;
      form.fields.add(MapEntry('$key', '$value'));
    }
  }
  return form;
}

/// [value] with only what JSON has.
dynamic plainJson(dynamic value) {
  value = jsonOf(value);
  if (value is Map) return value.map((k, v) => MapEntry('$k', plainJson(v)));
  if (value is Iterable) return value.map(plainJson).toList();
  final isJson =
      value == null ||
      value is String ||
      value is bool ||
      value is num && value.isFinite;
  return isJson ? value : '$value';
}

/// [edited] with the values of the app where nothing was changed, so that a date
/// or a file does not become the text that stands for it.
dynamic _keepUnchanged(dynamic original, dynamic edited) {
  // As text, because 1 == 1.0.
  if (jsonEncode(plainJson(original)) == jsonEncode(edited)) return original;
  original = jsonOf(original);
  if (original is Map && edited is Map) {
    final values = original.map((k, v) => MapEntry('$k', v));
    return <String, dynamic>{
      for (final MapEntry(:key, :value) in edited.entries)
        '$key': values.containsKey(key)
            ? _keepUnchanged(values[key], value)
            : value,
    };
  }
  if (original is List && edited is List && original.length == edited.length) {
    return [
      for (var i = 0; i < edited.length; i++)
        _keepUnchanged(original[i], edited[i]),
    ];
  }
  if (original is List && edited is List) {
    // Items were added or removed, so only their text says which is which.
    final byText = <String, List>{};
    for (final item in original) {
      (byText[jsonEncode(plainJson(item))] ??= []).add(item);
    }
    return [
      for (final item in edited)
        switch (byText[jsonEncode(item)]) {
          [final same] => same,
          _ => item,
        },
    ];
  }
  return edited;
}
