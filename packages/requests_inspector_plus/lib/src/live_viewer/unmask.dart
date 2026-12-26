import 'dart:convert';

import 'package:collection/collection.dart';

import '../helpers/masked_names.dart';
import '../helpers/sensitive_data_masker.dart';
import 'wire.dart';

/// A masked value such as `***` would have been sent to a real server.
class MaskedValueException implements Exception {
  const MaskedValueException(this.field);

  final String field;

  String get message =>
      'The masked value of "$field" can not be matched with the real value on '
      'the phone. Undo the change around it, or type the full value.';

  @override
  String toString() => message;
}

/// Returns [edited] with the [real] value behind every masked value the person
/// left alone.
///
/// [shown] is the masked copy of [real] that [edited] started from. Throws a
/// [MaskedValueException] instead of letting a masked value through.
dynamic unmask({
  required dynamic real,
  required dynamic shown,
  required dynamic edited,
  required SensitiveDataMasker? masker,
}) {
  if (masker == null || !masker.isEnabled) return edited;
  return _Unmask(masker)._start(real, shown, edited);
}

class _Unmask {
  _Unmask(this._masker);

  static const _equals = DeepCollectionEquality();

  final SensitiveDataMasker _masker;

  /// Everything the masker put in place of a real value.
  final _masks = <dynamic>[];

  dynamic _start(dynamic real, dynamic shown, dynamic edited) {
    _collectMasks(shown);
    return _merge(real, shown, edited, 'value');
  }

  bool _isMaskedKey(Object? key) => isMaskedName(_masker.maskedKeys, key);

  void _collectMasks(dynamic shown) {
    if (shown is Map) {
      shown.forEach(
        (key, value) =>
            _isMaskedKey(key) ? _masks.add(value) : _collectMasks(value),
      );
    } else if (shown is List) {
      shown.forEach(_collectMasks);
    } else if (decodeJson(shown) case final decoded?) {
      _collectMasks(decoded);
    }
  }

  dynamic _merge(dynamic real, dynamic shown, dynamic edited, String field) {
    if (_equals.equals(shown, edited)) return real;
    real = jsonOf(real);

    if (real is Map && shown is Map && edited is Map) {
      return <String, dynamic>{
        for (final MapEntry(:key, :value) in edited.entries)
          '$key': shown.containsKey(key)
              ? _merge(real[key], shown[key], value, '$key')
              : _checked(value, '$key', masked: _isMaskedKey(key)),
      };
    }

    if (real is List &&
        shown is List &&
        edited is List &&
        real.length == shown.length) {
      return _mergeLists(real, shown, edited, field);
    }

    final realJson = decodeAsWritten(real);
    final shownJson = decodeAsWritten(shown);
    final editedJson = decodeAsWritten(edited);
    if (realJson != null && shownJson != null && editedJson != null) {
      return encodeAsWritten(_merge(realJson, shownJson, editedJson, field));
    }

    return _checked(edited, field, masked: _isMaskedKey(field));
  }

  List<dynamic> _mergeLists(List real, List shown, List edited, String field) {
    final result = List<dynamic>.filled(edited.length, null);
    final open = <int>[];
    final free = {for (var i = 0; i < shown.length; i++) i};

    // Items that did not change keep their real value, also after a move.
    for (var i = 0; i < edited.length; i++) {
      final same = [
        for (final j in free)
          if (_equals.equals(shown[j], edited[i])) j,
      ];
      if (same.isEmpty) {
        open.add(i);
        continue;
      }
      final match = same.contains(i) ? i : same.first;
      if (edited.length != shown.length &&
          same.any((j) => !_equals.equals(real[j], real[match]))) {
        // Two items look equal but hide different values: do not guess.
        throw MaskedValueException(field);
      }
      free.remove(match);
      result[i] = real[match];
    }

    // With several changed items, two may have changed places too.
    final isInPlace = edited.length == shown.length && open.length == 1;
    for (final i in open) {
      result[i] = isInPlace && free.contains(i)
          ? _merge(real[i], shown[i], edited[i], field)
          : _checked(edited[i], field);
    }
    return result;
  }

  /// A value the person typed. It may not contain a mask.
  dynamic _checked(dynamic value, String field, {bool masked = false}) {
    if (masked) {
      final plain = jsonDecode(encodeAsWritten(value));
      if (_masks.any((mask) => _equals.equals(mask, plain))) {
        throw MaskedValueException(field);
      }
    }
    if (value is Map) {
      value.forEach((key, v) => _checked(v, '$key', masked: _isMaskedKey(key)));
    } else if (value is List) {
      for (final item in value) {
        _checked(item, field);
      }
    } else if (value is String &&
        _masks.any(
          (mask) => mask is String && mask.length > 2 && value.contains(mask),
        )) {
      throw MaskedValueException(field);
    }
    return value;
  }
}

/// The masker also looks inside strings that hold a JSON object or list.
dynamic decodeJson(dynamic value) {
  if (value is! String) return null;
  final start = value.trimLeft();
  if (!start.startsWith('{') && !start.startsWith('[')) return null;
  try {
    return jsonDecode(value);
  } on FormatException {
    return null;
  }
}

/// A number in a JSON text. Decoding would round a large one.
class _Number {
  const _Number(this.text);

  final String text;

  @override
  bool operator ==(Object other) => other is _Number && other.text == text;

  @override
  int get hashCode => text.hashCode;
}

final _keyTextOrNumber = RegExp(
  r'"([^"\\]*(?:\\.[^"\\]*)*)"(\s*:)?|-?\d[\d.eE+-]*',
);

/// Like [decodeJson], for [encodeAsWritten], which writes each number as it was.
dynamic decodeAsWritten(dynamic value) {
  if (decodeJson(value) == null) return null;
  // The first letter tells a text from a number.
  final marked = (value as String).replaceAllMapped(
    _keyTextOrNumber,
    (match) => match[2] != null
        ? match[0]!
        : match[1] == null
        ? '"n${match[0]}"'
        : '"t${match[1]}"',
  );
  return jsonDecode(
    marked,
    reviver: (_, value) => value is! String
        ? value
        : value.startsWith('n')
        ? _Number(value.substring(1))
        : value.substring(1),
  );
}

String encodeAsWritten(dynamic value) => switch (value) {
  _Number(:final text) => text,
  final Map map =>
    '{${[for (final MapEntry(:key, :value) in map.entries) '${jsonEncode('$key')}:${encodeAsWritten(value)}'].join(',')}}',
  final List list => '[${list.map(encodeAsWritten).join(',')}]',
  _ => encodeWire(value),
};
