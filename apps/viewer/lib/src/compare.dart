import 'dart:convert';
import 'dart:math';

import 'lines.dart';
import 'model.dart';

/// One place where two requests are not the same. A value is the text as it was
/// sent, so a large number is never rounded, or `null` when there is none.
typedef Difference = ({String path, String? first, String? second});

class ComparedSection {
  ComparedSection(this.title, this.differences, {this.isComplete = true});

  final String title;
  final List<Difference> differences;

  /// Whether these are all differences.
  final bool isComplete;
}

/// More than anybody reads.
const maxDifferences = 500;

/// Compares two requests and their [ViewerModel.loadParts]. The order of the
/// keys in JSON makes no difference.
Future<List<ComparedSection>> compareEntries(
  Entry first,
  List<String> firstParts,
  Entry second,
  List<String> secondParts,
) async {
  final isGraphQL = first.operation != null && second.operation != null;
  ComparedSection values(String title, Map<String, (Object?, Object?)> pairs) =>
      ComparedSection(title, [
        for (final MapEntry(:key, :value) in pairs.entries)
          if (value.$1 != value.$2)
            (path: key, first: '${value.$1}', second: '${value.$2}'),
      ]);
  Future<ComparedSection> part(
    String title,
    int index, {
    String Function(String json)? prepare,
    String? except,
  }) {
    final [a, b] = [
      for (final parts in [firstParts, secondParts])
        prepare == null ? parts[index] : prepare(parts[index]),
    ];
    return compareJson(title, a, b, except: except);
  }

  return [
    values('Address', {
      'Method': (first.method, second.method),
      'Address': (first.url, second.url),
    }),
    await part('Query', 1),
    await part('Request headers', 0, prepare: _withSmallNames),
    if (isGraphQL) await part('GraphQL variables', 3),
    await part('Request body', 2, except: isGraphQL ? 'variables' : null),
    values('Result', {'Status': (first.status ?? 0, second.status ?? 0)}),
    await part('Response headers', 4, prepare: _withSmallNames),
    await part('Response body', 5),
  ];
}

/// The names of headers are the same in small and capital letters.
String _withSmallNames(String json) {
  final headers = decodeExactly(json);
  if (headers is! Map) return json;
  return jsonEncode({
    for (final MapEntry(:key, :value) in headers.entries)
      '$key'.toLowerCase(): value is List && value.length == 1
          ? value.single
          : value,
  });
}

/// Compares two JSON texts, without the field [except] of the outer object.
Future<ComparedSection> compareJson(
  String title,
  String first,
  String second, {
  String? except,
}) async {
  if (first == second) return ComparedSection(title, const []);
  if (first.startsWith('"') && second.startsWith('"')) {
    // Two bodies that are text.
    final (a, b) = _excerpts(
      jsonDecode(first) as String,
      jsonDecode(second) as String,
    );
    return ComparedSection(title, [(path: '', first: a, second: b)]);
  }
  final comparison = _Comparison(
    Lines.json(first),
    await _pause().then((_) => Lines.json(second)),
    except,
  );
  await comparison.run();
  return ComparedSection(
    title,
    comparison.differences,
    isComplete: comparison.isComplete,
  );
}

Future<void> _pause() => Future<void>.delayed(Duration.zero);

/// The place where two long texts differ, with a little of what is around it.
(String, String) _excerpts(String first, String second) {
  const around = 40, most = 2000;
  final shortest = min(first.length, second.length);
  if (max(first.length, second.length) <= 300) return (first, second);
  var start = 0;
  while (start < shortest &&
      first.codeUnitAt(start) == second.codeUnitAt(start)) {
    start++;
  }
  var same = 0;
  while (same < shortest - start &&
      first.codeUnitAt(first.length - 1 - same) ==
          second.codeUnitAt(second.length - 1 - same)) {
    same++;
  }
  String cut(String text) {
    final from = max(0, start - around);
    final to = min(text.length, text.length - same + around);
    final end = min(to, from + most);
    return [
      if (from > 0) '… ',
      text.substring(from, end),
      if (end < text.length) ' … (${text.length - end} more characters)',
    ].join();
  }

  return (cut(first), cut(second));
}

/// Walks through two JSON texts at the same time. It works on the text and
/// takes a break regularly, so that large bodies do not block the page.
class _Comparison {
  _Comparison(this._first, this._second, this._except);

  final Lines _first;
  final Lines _second;
  final String? _except;

  final differences = <Difference>[];
  bool isComplete = true;

  /// What is left to compare, the next one last.
  final _open = <({String path, int first, int second})>[
    (path: '', first: 0, second: 0),
  ];
  final _watch = Stopwatch()..start();

  Future<void> run() async {
    while (_open.isNotEmpty) {
      if (differences.length >= maxDifferences) {
        isComplete = false;
        return;
      }
      if (_watch.elapsedMilliseconds > 8) {
        await _pause();
        _watch.reset();
      }
      final (:path, :first, :second) = _open.removeLast();
      if (first < 0 || second < 0) {
        _add(path, first, second);
        continue;
      }
      final a = _valueOf(_first, first), b = _valueOf(_second, second);
      if (a == b) continue;
      if (a.startsWith('{') && b.startsWith('{')) {
        _compareObjects(path, first, second);
      } else if (a.startsWith('[') && b.startsWith('[')) {
        await _compareLists(path, first, second);
      } else if (!_isSameText(a, b)) {
        _add(path, first, second);
      }
    }
  }

  /// The same text can be written with and without escapes.
  static bool _isSameText(String a, String b) =>
      a.startsWith('"') &&
      b.startsWith('"') &&
      (a.contains(r'\') || b.contains(r'\')) &&
      jsonDecode(a) == jsonDecode(b);

  void _add(String path, int first, int second) {
    final (a, b) = _excerpts(
      first < 0 ? '' : _valueOf(_first, first),
      second < 0 ? '' : _valueOf(_second, second),
    );
    differences.add((
      path: path,
      first: first < 0 ? null : a,
      second: second < 0 ? null : b,
    ));
  }

  void _compareObjects(String path, int first, int second) {
    final a = _fields(_first, first), b = _fields(_second, second);
    if (path.isEmpty && _except != null) {
      a.remove(_except);
      b.remove(_except);
    }
    final next = [
      for (final key in {...a.keys, ...b.keys})
        (
          path: path.isEmpty ? key : '$path.$key',
          first: a[key] ?? -1,
          second: b[key] ?? -1,
        ),
    ];
    _open.addAll(next.reversed);
  }

  /// Items that were added or removed in one place do not move all the others.
  ///
  /// shortcut: only the common start and end are found, so two changes of the
  /// length in one list show the items between them as different; use a real
  /// diff when that bothers somebody.
  Future<void> _compareLists(String path, int first, int second) async {
    final a = _items(_first, first), b = _items(_second, second);
    final shortest = min(a.length, b.length);
    Future<bool> isSame(int i, int j) async {
      if (_watch.elapsedMilliseconds > 8) {
        await _pause();
        _watch.reset();
      }
      return _valueOf(_first, a[i]) == _valueOf(_second, b[j]);
    }

    var start = 0;
    var end = 0;
    if (a.length != b.length) {
      while (start < shortest && await isSame(start, start)) {
        start++;
      }
      while (end < shortest - start &&
          await isSame(a.length - 1 - end, b.length - 1 - end)) {
        end++;
      }
    }
    final endA = a.length - end, endB = b.length - end;
    final next = [
      for (var i = start; i < max(endA, endB); i++)
        (
          path: '$path[$i]',
          first: i < endA ? a[i] : -1,
          second: i < endB ? b[i] : -1,
        ),
    ];
    _open.addAll(next.reversed);
  }

  /// The value that starts on [line], over all its lines.
  static String _valueOf(Lines lines, int line) {
    final value = lines.splitLine(line).value;
    final start = lines.startOf(line) + lines.lengthOf(line) - value.length;
    final last = lines.opensBlock(line) ? lines.closingLine(line) : line;
    var end = lines.startOf(last) + lines.lengthOf(last);
    if (line > 0 && lines.text.codeUnitAt(end - 1) == 0x2c) end--;
    return lines.text.substring(start, end).trimRight();
  }

  static List<int> _items(Lines lines, int line) => [
    if (lines.opensBlock(line))
      for (
        var i = line + 1;
        i < lines.closingLine(line);
        i = lines.opensBlock(i) ? lines.closingLine(i) + 1 : i + 1
      )
        i,
  ];

  static Map<String, int> _fields(Lines lines, int line) => {
    for (final item in _items(lines, line))
      if (lines.splitLine(item).key case final key?)
        jsonDecode(key) as String: item,
  };
}
