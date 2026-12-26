import 'package:dio/dio.dart';

/// [name] and, for `user[password]`, its parts. That is how form data and a
/// query write a map in a map.
Set<String> nameParts(Object? name) => {
  '$name',
  ...'$name'.split(RegExp(r'[\[\]]')).where((part) => part.isNotEmpty),
};

/// Whether the value under [name] is hidden. [maskedKeys] are in lower case.
bool isMaskedName(Set<String> maskedKeys, Object? name) {
  final lower = '$name'.toLowerCase();
  return maskedKeys.contains(lower) ||
      lower.contains('[') && nameParts(lower).any(maskedKeys.contains);
}

/// What `jsonEncode` makes of an object of the app that has `toJson`, and the map
/// in the [Headers] of Dio. Everything else comes back as it is.
dynamic jsonOf(dynamic value) {
  if (value is Headers) return value.map;
  if (value == null ||
      value is num ||
      value is bool ||
      value is String ||
      value is Map ||
      value is Iterable ||
      value is FormData) {
    return value;
  }
  try {
    final json = (value as dynamic).toJson();
    return identical(json, value) ? value : jsonOf(json);
  } catch (_) {
    return value;
  }
}
