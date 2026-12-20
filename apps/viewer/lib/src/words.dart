/// Turns what developers see in a request into plain words.
library;

import 'model.dart';

/// From here on a request counts as slow.
const slowAfter = Duration(seconds: 2);

/// What a result means, for its color and for "Show only".
enum Kind { worked, slow, problem, changed, waiting }

/// How a request ended.
class Result {
  const Result(this.kind, this.text, [String? details])
    : details = details ?? text;

  factory Result.of(Entry entry) {
    if (entry is PausedEntry) return const Result(Kind.waiting, 'Waiting');
    if (entry.labels.isNotEmpty) return _changed(entry.labels);
    if (_problem(entry) case final problem?) {
      return Result(Kind.problem, problem);
    }
    if ((entry.duration ?? 0) >= slowAfter.inMilliseconds) {
      return const Result(Kind.slow, 'Slow');
    }
    return Result(Kind.worked, switch (entry.status) {
      304 => 'No change',
      final status? when status ~/ 100 == 3 => 'Moved',
      _ => 'Worked',
    });
  }

  static Result _changed(List<String> labels) {
    final words = [
      for (final label in labels)
        // "Redirected to http://…" says where, for the details.
        label.split(' to ').first,
    ];
    final most = _changes.firstWhere(words.contains, orElse: () => words.first);
    return Result(Kind.changed, '$most by you', '${_list(words)} by you');
  }

  /// The one that changes the result the most comes first.
  static const _changes = ['Faked', 'Redirected', 'Edited', 'Slowed'];

  final Kind kind;
  final String text;

  /// The same with more room.
  final String details;

  /// Whether the request failed, whoever caused it.
  static bool isProblem(Entry entry) => _problem(entry) != null;

  static String? _problem(Entry entry) => switch (entry.status) {
    _ when entry.method == 'WS' => null,
    null => 'No answer',
    0 => 'No connection',
    400 || 422 => 'Not accepted',
    401 => 'Not signed in',
    403 => 'Not allowed',
    404 || 410 => 'Not found',
    408 || 504 => 'Timed out',
    409 => 'Conflict',
    413 => 'Too large',
    429 => 'Too many tries',
    >= 500 => 'Server problem',
    >= 400 => 'Refused',
    _ => entry.hasErrors ? 'Had errors' : null,
  };
}

String _list(List<String> words) => switch (words) {
  [final one] => one,
  [final first, ...final rest] =>
    '$first and ${rest.join(' and ').toLowerCase()}',
  _ => '',
};

/// A short name for a request: what the app called it, the GraphQL operation,
/// or a guess from the method and the path. Shows the method and the path when
/// a guess would be unsure.
String nameOf(Entry entry) {
  if (entry.name.isNotEmpty) return entry.name;
  if (entry.operation case final operation?) {
    return operation.isEmpty ? 'GraphQL request' : _operationWords(operation);
  }
  if (entry.method == 'WS') return 'WebSocket message';
  return _fromPath(entry.method, entry.path) ?? '${entry.method} ${entry.path}';
}

/// The part of the app a request belongs to, for the timeline.
String areaOf(Entry entry) {
  final operation = entry.operation;
  if (operation != null && operation.isNotEmpty) {
    final words = _operationWords(operation).split(' ');
    return _capital(
      words.length > 1 && _verbs.contains(words.first.toLowerCase())
          ? words.skip(1).join(' ')
          : words.join(' '),
    );
  }
  if (operation == null) {
    final words = _parts(entry.path).where((part) => part.isWord);
    if (words.isNotEmpty) return _capital(words.first.text);
  }
  return entry.name.isNotEmpty
      ? entry.name
      : entry.host.isEmpty
      ? 'Other'
      : entry.host;
}

String _operationWords(String operation) => _capital(
  splitWords(
    operation.replaceFirst(RegExp(r'(?<=.)(Query|Mutation|Subscription)$'), ''),
  ),
);

/// Verbs that say what is done with the thing after them.
const _verbs = {
  'get', 'load', 'fetch', 'list', 'find', 'create', 'add', 'update', 'edit', //
  'set', 'save', 'delete', 'remove', 'cancel', 'submit',
};

/// Paths that name an action instead of a thing.
const _actions = {
  'login', 'logout', 'signin', 'signout', 'signup', 'register', 'refresh', //
  'search', 'verify', 'validate', 'ping', 'health', 'sync', 'checkout',
};

/// One part of a path.
class _Part {
  const _Part(this.text, {this.isWord = false, this.isId = false});

  factory _Part.of(String raw) {
    String text;
    try {
      text = Uri.decodeComponent(raw);
    } catch (_) {
      text = raw;
    }
    // `oauth2` is a word, `x9f3a` is not.
    if (RegExp(r'^[a-zA-Z]{3}[a-zA-Z_-]*\d?$').hasMatch(text)) {
      return _Part(splitWords(text), isWord: true);
    }
    final isId =
        RegExp(r'^\d+$').hasMatch(text) ||
        text.length > 7 && RegExp(r'^(?=.*\d)[\w~-]+$').hasMatch(text);
    return _Part(text, isId: isId);
  }

  final String text;
  final bool isWord;
  final bool isId;
}

/// The parts of [path] without versions such as `/api/v1`.
List<_Part> _parts(String path) {
  final parts = [
    for (final part in path.split('/'))
      if (part.isNotEmpty && !RegExp(r'^v\d+([._]\d+)*$').hasMatch(part)) part,
  ];
  if (parts.length > 1 && const {'api', 'rest'}.contains(parts.first)) {
    parts.removeAt(0);
  }
  return [for (final part in parts) _Part.of(part)];
}

String? _fromPath(String method, String path) {
  final parts = _parts(path);
  final hasId = parts.isNotEmpty && parts.last.isId;
  final id = hasId && parts.last.text.length <= 12 ? ' ${parts.last.text}' : '';
  if (hasId) parts.removeLast();
  if (parts.isEmpty || !parts.last.isWord) return null;

  final thing = parts.last.text;
  final previous = parts.length < 2
      ? null
      : parts.reversed.skip(1).where((part) => !part.isId).firstOrNull;
  // Anything else in front would make it a guess.
  if (previous != null && !previous.isWord) return null;
  final owner = previous == null ? '' : '${singular(previous.text)} ';
  final isMany = singular(thing) != thing;

  if (_actions.contains(thing.replaceAll(' ', ''))) {
    return _capital('$owner$thing$id');
  }
  // An id belongs to the last thing only, so its owner is not needed.
  final one = '${hasId ? '' : owner}${singular(thing)}$id';
  return switch (method) {
    'GET' => 'Load ${hasId ? one : '$owner$thing'}',
    'PUT' || 'PATCH' => 'Update ${hasId ? one : '$owner$thing'}',
    'DELETE' => 'Delete ${hasId ? one : '$owner$thing'}',
    'POST' when isMany && !hasId => 'Create $one',
    'POST' => _capital(hasId ? one : '$owner$thing'),
    _ => null,
  };
}

String _capital(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

/// `basketItems`, `basket-items` and `basket_items` become `basket items`.
String splitWords(String name) => name
    .replaceAllMapped(
      RegExp(r'([a-z\d])([A-Z])|([A-Z])([A-Z][a-z])'),
      (match) => '${match[1] ?? match[3]} ${match[2] ?? match[4]}',
    )
    .replaceAll(RegExp('[_-]+'), ' ')
    .trim()
    .split(' ')
    .map((word) => _isShort(word) ? word.toUpperCase() : word.toLowerCase())
    .join(' ');

/// The name of a field in words. A name that is not made of words stays as it
/// is.
String labelOf(String field) =>
    RegExp(r'^[a-zA-Z][a-zA-Z\d]*([_-][a-zA-Z\d]+)*$').hasMatch(field)
    ? _capital(splitWords(field))
    : field;

bool _isShort(String word) => const {
  'id', 'ids', 'url', 'uri', 'api', 'sms', 'otp', 'qr', 'ip', 'pdf', 'uuid', //
  'faq', 'gps', 'html',
}.contains(word.toLowerCase());

/// The last word of [words] for one thing: `basket items` is `basket item`.
String singular(String words) {
  final space = words.lastIndexOf(' ') + 1;
  return words.substring(0, space) + _singularWord(words.substring(space));
}

String _singularWord(String word) {
  if (_irregular[word] case final one?) return one;
  if (word.length < 4 || !word.endsWith('s')) return word;
  if (RegExp(r'(ss|us|is|news|series|sms|gps)$').hasMatch(word)) return word;
  if (word.endsWith('ies')) return '${word.substring(0, word.length - 3)}y';
  // Boxes, branches, dishes, addresses, statuses and heroes, but not cases.
  if (RegExp(r'(x|ch|sh|ss|[^aeo]us|o)es$').hasMatch(word)) {
    return word.substring(0, word.length - 2);
  }
  return word.substring(0, word.length - 1);
}

const _irregular = {
  'people': 'person',
  'children': 'child',
  'men': 'man',
  'women': 'woman',
  'movies': 'movie',
  'cookies': 'cookie',
  'caches': 'cache',
  'shoes': 'shoe',
  'shelves': 'shelf',
};
