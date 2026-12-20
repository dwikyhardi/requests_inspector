import 'dart:convert';

import 'package:requests_inspector_plus/src/graphql_tree_view_widget.dart';

/// A text divided into the lines the page shows.
///
/// Only offsets into [text] are stored and nothing is decoded. That keeps a
/// body of several megabytes fast, and shows large numbers exactly, which
/// JavaScript would round.
class Lines {
  Lines._(this.text, {required this.isJson});

  /// [text] must be valid JSON.
  factory Lines.json(String text) => Lines._(text, isJson: true).._scanJson();

  factory Lines.graphql(String query) {
    final text = GraphqlTreeView.flatten(query);
    final lines = Lines._(text, isJson: false);
    var start = 0;
    for (final line in text.split('\n')) {
      if (line == '}') lines._closeBlock();
      lines._add(start, start + line.length);
      if (line.endsWith('{')) lines._openBlock();
      start += line.length + 1;
    }
    return lines;
  }

  factory Lines.plain(String text) {
    final lines = Lines._(text, isJson: false);
    var start = 0;
    while (start <= text.length) {
      var end = text.indexOf('\n', start);
      if (end < 0) end = text.length;
      lines._add(start, end);
      start = end + 1;
    }
    return lines;
  }

  final String text;
  final bool isJson;

  final _starts = <int>[];
  final _ends = <int>[];
  final _depths = <int>[];

  /// The line that closes the block opened on this line, or 0.
  final _closes = <int>[];
  final _open = <int>[];

  int get length => _starts.length;

  bool opensBlock(int line) => _closes[line] > 0;

  int closingLine(int line) => _closes[line];

  /// Whether the block opened on [line] is a list.
  bool opensList(int line) => text.codeUnitAt(_ends[line] - 1) == 0x5b;

  /// Whether [line] of a JSON text closes a block.
  bool closesBlock(int line) {
    final char = lengthOf(line) == 0 ? 0 : text.codeUnitAt(_starts[line]);
    return char == 0x7d || char == 0x5d;
  }

  int depthOf(int line) => _depths[line];

  /// The text of [line] without its indent.
  String textOf(int line) => text.substring(_starts[line], _ends[line]);

  int startOf(int line) => _starts[line];

  int lengthOf(int line) => _ends[line] - _starts[line];

  /// The line that holds the character at [offset].
  int lineAt(int offset) {
    var low = 0, high = length - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (_starts[middle] <= offset) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  /// The number of fields or items directly inside the block of [line].
  int countChildren(int line) {
    var count = 0;
    for (var i = line + 1; i < _closes[line]; i++) {
      count++;
      if (opensBlock(i)) i = _closes[i];
    }
    return count;
  }

  /// The lines left when the blocks in [folded] are closed, or `null` for all.
  List<int>? visible(Set<int> folded) {
    if (folded.isEmpty) return null;
    final visible = <int>[];
    for (var i = 0; i < length; i++) {
      visible.add(i);
      if (opensBlock(i) && folded.contains(i)) i = _closes[i];
    }
    return visible;
  }

  late final hasInnerBlocks = () {
    for (var i = 0; i < length; i++) {
      if (opensBlock(i) && _depths[i] > 0) return true;
    }
    return false;
  }();

  /// Every list, and every block inside a list, for a first look without
  /// hundreds of lines.
  Set<int> get listBlocks {
    final blocks = <int>{};
    // Whether the block around a line is a list, by depth.
    final isList = <int, bool>{};
    for (var i = 0; i < length; i++) {
      if (!opensBlock(i)) continue;
      final depth = _depths[i];
      isList[depth] = opensList(i);
      if (depth > 0 && (isList[depth]! || isList[depth - 1] == true)) {
        blocks.add(i);
      }
    }
    return blocks;
  }

  /// All blocks except the outer one.
  Set<int> get innerBlocks => {
    for (var i = 0; i < length; i++)
      if (opensBlock(i) && _depths[i] > 0) i,
  };

  /// The formatted text, to copy.
  String format() {
    if (!isJson && _depths.every((depth) => depth == 0)) return text;
    final formatted = StringBuffer();
    for (var i = 0; i < length; i++) {
      if (i > 0) formatted.write('\n');
      formatted
        ..write('  ' * _depths[i])
        ..write(formatLine(i));
    }
    return formatted.toString();
  }

  /// The text of [line] with one space behind the key.
  String formatLine(int line) {
    final (:key, :value) = splitLine(line);
    return key == null ? value : '$key: $value';
  }

  static final _key = RegExp(r'("(?:[^"\\]|\\.)*")\s*:\s*');

  /// The key of a line of JSON with its quotes, or `null`, and what follows.
  ({String? key, String value}) splitLine(int line) {
    final text = textOf(line);
    final match = isJson ? _key.matchAsPrefix(text) : null;
    return (key: match?[1], value: text.substring(match?.end ?? 0));
  }

  void _add(int start, int end) {
    _starts.add(start);
    _ends.add(end);
    _depths.add(_open.length);
    _closes.add(0);
  }

  void _openBlock() => _open.add(length - 1);

  void _closeBlock() {
    if (_open.isNotEmpty) _closes[_open.removeLast()] = length;
  }

  void _scanJson() {
    final length = text.length;
    var start = -1;

    void endLine(int end) {
      if (start < 0) return;
      while (end > start && _isSpace(text.codeUnitAt(end - 1))) {
        end--;
      }
      _add(start, end);
      start = -1;
    }

    var i = 0;
    while (i < length) {
      final char = text.codeUnitAt(i);
      if (_isSpace(char)) {
        i++;
        continue;
      }
      switch (char) {
        case 0x22: // "
          if (start < 0) start = i;
          i++;
          while (i < length && text.codeUnitAt(i) != 0x22) {
            i += text.codeUnitAt(i) == 0x5c ? 2 : 1;
          }
        case 0x7b || 0x5b: // { [
          if (start < 0) start = i;
          var next = i + 1;
          while (next < length && _isSpace(text.codeUnitAt(next))) {
            next++;
          }
          // An empty block stays on its line.
          if (next < length && text.codeUnitAt(next) == char + 2) {
            i = next;
          } else {
            endLine(i + 1);
            _openBlock();
          }
        case 0x7d || 0x5d: // } ]
          endLine(i);
          _closeBlock();
          start = i;
        case 0x2c: // ,
          if (start < 0) start = i;
          endLine(i + 1);
        default:
          if (start < 0) start = i;
      }
      i++;
    }
    endLine(length);
  }

  static bool _isSpace(int char) =>
      char == 0x20 || char == 0x0a || char == 0x0d || char == 0x09;
}

/// Decodes JSON with every number as the text it was written in, because
/// JavaScript rounds large ones.
dynamic decodeExactly(String json) => jsonDecode(
  json.replaceAllMapped(
    RegExp(r'"(?:[^"\\]|\\.)*"|-?\d[\d.eE+-]*'),
    (match) => match[0]!.startsWith('"') ? match[0]! : '"${match[0]}"',
  ),
);
