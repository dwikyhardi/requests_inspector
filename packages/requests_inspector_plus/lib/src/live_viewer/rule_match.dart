/// Which requests a rule is for. A condition that is missing matches all.
class RuleMatch {
  RuleMatch(Map<String, dynamic> json)
    : method = _text(json['method'])?.toUpperCase(),
      address = _text(json['address'])?.toLowerCase(),
      operation = _text(json['operation']),
      unnamedGraphQL = json['unnamedGraphQL'] == true;

  final String? method;

  /// The whole address. `*` stands for any text. The query only counts when
  /// the pattern has a `?`.
  final String? address;

  /// The name of a GraphQL operation.
  final String? operation;

  /// Only GraphQL requests whose operation has no name.
  final bool unnamedGraphQL;

  bool get isForAll =>
      method == null && address == null && operation == null && !unnamedGraphQL;

  /// [query] is the masked one, so that a pattern can not be used to find out a
  /// hidden value. [operation] is empty for a GraphQL operation without a name,
  /// and `null` without GraphQL.
  bool matches({
    required String method,
    required String url,
    String query = '',
    String? operation,
  }) {
    if (this.method != null && this.method != method.toUpperCase()) {
      return false;
    }
    if (this.operation != null && this.operation != operation) return false;
    if (unnamedGraphQL && operation != '') return false;
    final pattern = address;
    if (pattern == null) return true;
    return _matchesPattern(
      pattern.contains('?') && query.isNotEmpty ? '$url?$query' : url,
      pattern,
    );
  }

  @override
  String toString() => isForAll
      ? 'all requests'
      : [
          ?method,
          ?address,
          if (operation != null) '"$operation"',
          if (unnamedGraphQL) '(GraphQL without a name)',
        ].join(' ');

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  // Not a RegExp: many stars would make one very slow on a long address.
  static bool _matchesPattern(String text, String pattern) {
    text = text.toLowerCase();
    final parts = pattern.split('*');
    if (parts.length == 1) return text == pattern;
    if (!text.startsWith(parts.first)) return false;
    var position = parts.first.length;
    for (final part in parts.sublist(1, parts.length - 1)) {
      final found = text.indexOf(part, position);
      if (found < 0) return false;
      position = found + part.length;
    }
    return text.length - parts.last.length >= position &&
        text.endsWith(parts.last);
  }
}
