/// The parsing of GraphQL documents, apart from the widget that shows them, so
/// that the live viewer on the computer can use it without Flutter.
library;

/// The lines of [query], one for each field and brace. The search counts its
/// matches in this text, so it must stay in sync with what the tree shows.
String flattenGraphql(String query) {
  final nodes = parseGraphql(query);
  final lines = <String>[];

  void walk(GraphqlNode node) {
    if (!node.isBlock) {
      lines.add(node.header);
      return;
    }
    lines.add(node.openLineText);
    for (final child in node.children!) {
      walk(child);
    }
    lines.add('}');
  }

  for (final node in nodes) {
    walk(node);
  }
  return lines.join('\n');
}

List<GraphqlNode> parseGraphql(String source) =>
    _Parser(_tokenize(source)).parseDocument();

/// Splits [source] into `{`, `}`, and "word" tokens. Parentheses/brackets are
/// kept glued to their preceding name (so `field(a: 1, b: 2)` is one token),
/// while top-level whitespace and commas act as separators.
List<String> _tokenize(String source) {
  final tokens = <String>[];
  final buffer = StringBuffer();
  var depth = 0;

  void flush() {
    final value = buffer.toString().trim();
    if (value.isNotEmpty) tokens.add(value);
    buffer.clear();
  }

  for (var i = 0; i < source.length; i++) {
    final char = source[i];
    if (depth == 0) {
      if (char == '{' || char == '}') {
        flush();
        tokens.add(char);
      } else if (char == '(' || char == '[') {
        depth++;
        buffer.write(char);
      } else if (char == ',' ||
          char == ' ' ||
          char == '\n' ||
          char == '\t' ||
          char == '\r') {
        flush();
      } else {
        buffer.write(char);
      }
    } else {
      if (char == '(' || char == '[') depth++;
      if (char == ')' || char == ']') depth--;
      buffer.write(char);
    }
  }
  flush();
  return tokens;
}

class _Parser {
  _Parser(this._tokens);

  final List<String> _tokens;
  var _pos = 0;

  /// Parses the top level of a document, where definitions
  /// (`query Name { ... }`, `fragment X on Y { ... }`, shorthand `{ ... }`)
  /// carry multi-word headers.
  List<GraphqlNode> parseDocument() {
    final nodes = <GraphqlNode>[];
    final pendingWords = <String>[];

    while (_pos < _tokens.length) {
      final token = _tokens[_pos];
      if (token == '{') {
        _pos++;
        final children = _parseSelectionSet();
        nodes.add(GraphqlNode(pendingWords.join(' '), children));
        pendingWords.clear();
      } else if (token == '}') {
        _pos++;
      } else {
        pendingWords.add(token);
        _pos++;
      }
    }

    for (final word in pendingWords) {
      nodes.add(GraphqlNode(word));
    }
    return nodes;
  }

  /// Parses a selection set (the content between a matching pair of braces).
  /// Each selection is a single field; a trailing `{` turns the preceding
  /// field (or `... on Type` inline fragment) into a collapsible block.
  List<GraphqlNode> _parseSelectionSet() {
    final nodes = <GraphqlNode>[];

    while (_pos < _tokens.length) {
      final token = _tokens[_pos];
      if (token == '}') {
        _pos++;
        break;
      }
      if (token == '{') {
        _pos++;
        final children = _parseSelectionSet();
        final header = _takeHeaderFor(nodes);
        nodes.add(GraphqlNode(header, children));
        continue;
      }
      nodes.add(GraphqlNode(token));
      _pos++;
    }
    return nodes;
  }

  /// Removes and joins the trailing leaf node(s) that form the header for a
  /// block. Handles the simple `fieldName` case as well as the
  /// `... on TypeName` inline-fragment case.
  String _takeHeaderFor(List<GraphqlNode> nodes) {
    if (nodes.isEmpty || nodes.last.isBlock) return '';

    var header = nodes.removeLast().header;

    if (nodes.length >= 2 &&
        !nodes[nodes.length - 1].isBlock &&
        nodes[nodes.length - 1].header == 'on' &&
        !nodes[nodes.length - 2].isBlock &&
        nodes[nodes.length - 2].header == '...') {
      final on = nodes.removeLast().header;
      final spread = nodes.removeLast().header;
      header = '$spread $on $header';
    }
    return header;
  }
}

class GraphqlNode {
  GraphqlNode(this.header, [this.children]);

  final String header;
  final List<GraphqlNode>? children;

  int headerOffset = 0;
  int closeOffset = 0;
  int subtreeMatches = 0;

  bool get isBlock => children != null;

  String get openLineText => header.isEmpty ? '{' : '$header {';
}
