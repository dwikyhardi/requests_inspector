import 'dart:convert';
import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'lines.dart';
import 'style.dart';
import 'words.dart';

/// One block of text in the details: exactly as it is, or readable as labels
/// and values.
class Section {
  Section(this.title, this.lines)
    : isReadable = false,
      hasWords = false,
      isNote = false;

  /// A remark instead of a body.
  Section.note(this.title, String note)
    : lines = Lines.plain(note),
      isReadable = false,
      hasWords = false,
      isNote = true;

  /// [lines] must be JSON. Field names become words, unless [hasWords] is
  /// false.
  Section.readable(this.title, this.lines, {this.hasWords = true})
    : isReadable = true,
      isNote = false {
    _folded.addAll(lines.listBlocks);
  }

  /// `null` when there is only one section.
  final String? title;
  final Lines lines;
  final bool isReadable;
  final bool hasWords;
  final bool isNote;

  /// The blocks that are closed, by the line that opens them.
  final _folded = <int>{};
  RowLayout? _layout;

  bool isFolded(int line) => _folded.contains(line);

  void toggle(int line) {
    if (!_folded.remove(line)) _folded.add(line);
    _layout = null;
  }

  bool get isAnythingFolded => _folded.isNotEmpty;

  void foldAll(bool isFolded) {
    _folded.clear();
    if (isFolded) _folded.addAll(lines.innerBlocks);
    _layout = null;
  }

  /// Opens every block around [line].
  void reveal(int line) {
    final before = _folded.length;
    _folded.removeWhere(
      (block) => block < line && lines.closingLine(block) >= line,
    );
    if (_folded.length != before) _layout = null;
  }

  RowLayout layoutFor(double width, TextMetrics metrics) {
    final layout = _layout;
    return layout != null && layout.width == width && layout.metrics == metrics
        ? layout
        : _layout = RowLayout(this, width, metrics);
  }
}

/// The widths of characters. Measuring each one once is much faster than
/// laying out a large text, and exact enough to divide it into rows.
class TextMetrics {
  TextMetrics(this.scaler);

  final TextScaler scaler;
  late final double scale = scaler.scale(1);
  final _widths = <int, double>{};

  late final double cell = _measure('M' * 50, monospace) / 50;

  double _measure(String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  /// The width of a character. The second half of a pair has none.
  double widthOf(String text, int index, {required bool isMonospace}) {
    final unit = text.codeUnitAt(index);
    if (_isSecondHalf(unit)) return 0;
    if (isMonospace && unit < 0x300) return cell;
    final isPair = unit >= 0xd800 && unit < 0xdc00 && index + 1 < text.length;
    final key = isPair ? unit << 16 | text.codeUnitAt(index + 1) : unit;
    return _widths[isMonospace ? -key : key] ??= _measure(
      text.substring(index, index + (isPair ? 2 : 1)),
      isMonospace ? monospace : bodyText,
    );
  }

  /// A width no character is wider than, to skip measuring short texts.
  late final double widest = 20 * scale;

  /// Where the rows of [text] start, when a row is [width] wide.
  List<int> breaksOf(String text, double width, {required bool isMonospace}) {
    final starts = [0];
    var used = 0.0;
    // The start of the word that may move to the next row.
    var word = 0, usedBeforeWord = 0.0;
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (unit == 0x0a) {
        starts.add(i + 1);
        word = i + 1;
        used = usedBeforeWord = 0;
        continue;
      }
      final size = widthOf(text, i, isMonospace: isMonospace);
      if (used + size > width && i > starts.last && unit != 0x20) {
        if (word > starts.last) {
          starts.add(word);
          used -= usedBeforeWord;
        } else {
          starts.add(i);
          used = 0;
        }
        word = starts.last;
        usedBeforeWord = 0;
      }
      used += size;
      if (unit == 0x20) {
        word = i + 1;
        usedBeforeWord = used;
      }
    }
    return starts;
  }

  static bool _isSecondHalf(int unit) => unit >= 0xdc00 && unit < 0xe000;
}

/// A text that takes more than one row.
class _Wrapped {
  _Wrapped(this.text, this.starts);

  final String text;
  final List<int> starts;

  /// One row, without the line break at its end.
  String row(int index) {
    if (index >= starts.length) return '';
    final end = index + 1 < starts.length ? starts[index + 1] : text.length;
    final row = text.substring(starts[index], end);
    return row.endsWith('\n') ? row.substring(0, row.length - 1) : row;
  }
}

/// The rows of a [Section] at a certain width. Their heights follow from their
/// numbers, so only the visible ones are ever built.
class RowLayout {
  RowLayout(this.section, this.width, this.metrics) {
    section.isReadable ? _layoutReadable() : _layoutRaw();
    _firstRows.add(_rowCount);
  }

  final Section section;
  final double width;
  final TextMetrics metrics;

  /// The lines that are not folded away.
  final _lines = <int>[];

  /// For each of them its number in a list, or 0.
  final _numbers = <int>[];
  final _firstRows = <int>[];
  int _rowCount = 0;

  /// Texts that were too long for one row, by line.
  final _labels = <int, _Wrapped>{};
  final _values = <int, _Wrapped>{};

  /// The row of a wrapped text that a line of a list item or a field starts
  /// with gets this much space above, and the last row below.
  late final double padding = section.isReadable ? 5 * metrics.scale : 0;
  late final double rowHeight = (section.isReadable ? 21 : 20) * metrics.scale;

  static const _indent = 18.0;

  double get labelWidth => max(96, width * 0.3);
  double get valueWidth => max(40, width - labelWidth - 14);

  Lines get _text => section.lines;

  int get rowCount => _rowCount;

  double get height => _rowCount * rowHeight + 2 * padding * _lines.length;

  bool get _hasOuterBlock => _text.length > 0 && _text.opensBlock(0);

  /// How far [line] is moved to the right.
  double indentOf(int line) => section.isReadable
      ? max(0, _text.depthOf(line) - (_hasOuterBlock ? 1 : 0)) * _indent
      : _text.depthOf(line) * 2 * metrics.cell;

  void _layoutRaw() {
    for (var line = 0; line < _text.length; line++) {
      final room = max(20 * metrics.cell, width - indentOf(line));
      var rows = 1;
      // One more for the space that is added behind a key.
      if ((_text.lengthOf(line) + 1) * 2 * metrics.cell > room) {
        final text = _text.formatLine(line);
        final starts = metrics.breaksOf(text, room, isMonospace: true);
        rows = starts.length;
        if (rows > 1) _values[line] = _Wrapped(text, starts);
      }
      _add(line, 0, rows);
      if (_text.opensBlock(line) && section.isFolded(line)) {
        line = _text.closingLine(line);
      }
    }
  }

  void _layoutReadable() {
    // The number of the last item in each list around the line, or -1 in an
    // object.
    final numbers = <int>[];
    for (var line = 0; line < _text.length; line++) {
      if (_text.closesBlock(line)) {
        if (numbers.isNotEmpty) numbers.removeLast();
        continue;
      }
      var number = 0;
      if (numbers.isNotEmpty && numbers.last >= 0) number = ++numbers.last;
      final isBlock = _text.opensBlock(line);
      if (line > 0 || !isBlock) _add(line, number, _rowsOf(line, number));
      if (!isBlock) continue;
      if (section.isFolded(line)) {
        line = _text.closingLine(line);
      } else {
        numbers.add(_text.opensList(line) ? 0 : -1);
      }
    }
  }

  int _rowsOf(int line, int number) {
    final room = max(60.0, labelWidth - indentOf(line));
    // Most lines are so short that they fit for sure.
    if (_text.lengthOf(line) * metrics.widest <= min(room, valueWidth)) {
      return 1;
    }
    var rows = 1;
    void wrap(Map<int, _Wrapped> texts, String text, double width) {
      if (text.length * metrics.widest <= width && !text.contains('\n')) return;
      final starts = metrics.breaksOf(text, width, isMonospace: false);
      if (starts.length < 2) return;
      texts[line] = _Wrapped(text, starts);
      rows = max(rows, starts.length);
    }

    wrap(_labels, _labelOf(line, number), room);
    if (!_text.opensBlock(line)) {
      wrap(_values, readableValue(_text, line).text, valueWidth);
    }
    return rows;
  }

  void _add(int line, int number, int rows) {
    _lines.add(line);
    _numbers.add(number);
    _firstRows.add(_rowCount);
    _rowCount += rows;
  }

  String _labelOf(int line, int number) {
    if (number > 0) return 'Item $number';
    final key = _text.splitLine(line).key;
    if (key == null) return '';
    final name = textOfJson(key);
    return section.hasWords ? labelOf(name) : name;
  }

  /// The place in [_lines] that holds [row].
  int _placeOf(int row) => _last(_lines.length, (i) => _firstRows[i] <= row);

  ({int line, int part, bool isLast, String label, String? wrappedValue}) rowAt(
    int row,
  ) {
    final place = _placeOf(row);
    final line = _lines[place];
    final part = row - _firstRows[place];
    return (
      line: line,
      part: part,
      isLast: row + 1 == _firstRows[place + 1],
      label: !section.isReadable
          ? ''
          : _labels[line]?.row(part) ??
                (part > 0 ? '' : _labelOf(line, _numbers[place])),
      wrappedValue: _values[line]?.row(part) ?? (part > 0 ? '' : null),
    );
  }

  double offsetOf(int row) {
    if (row >= _rowCount) return height;
    final place = _placeOf(row);
    return row * rowHeight +
        2 * padding * place +
        (row > _firstRows[place] ? padding : 0);
  }

  /// The row at [offset] from the top.
  int rowAtOffset(double offset) =>
      _last(_rowCount, (row) => offsetOf(row) <= offset);

  /// The row with the character at [offset] of the text. Its line must not be
  /// folded away.
  int rowOfText(int offset) {
    final line = _text.lineAt(offset);
    final place = _last(_lines.length, (i) => _lines[i] <= line);
    final wrapped = _values[line];
    if (_lines.isEmpty) return 0;
    if (_lines[place] != line || wrapped == null) return _firstRows[place];
    // Where the value starts differs a little from the original text. The row
    // is near enough.
    final start = section.isReadable
        ? _text.lengthOf(line) - wrapped.text.length
        : 0;
    final inValue = max(0, offset - _text.startOf(line) - start);
    return _firstRows[place] +
        _last(wrapped.starts.length, (i) => wrapped.starts[i] <= inValue);
  }

  /// The last number below [count] for which [test] is true, or 0.
  static int _last(int count, bool Function(int) test) {
    var low = 0, high = count - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (test(middle)) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }
}

/// The text of a JSON string.
String textOfJson(String json) => json.contains(r'\')
    ? jsonDecode(json) as String
    : json.substring(1, json.length - 1);

/// The value on [line] as it is shown to read. Numbers stay as they were
/// written. A quiet text is a remark, not the value itself.
({String text, bool isQuiet}) readableValue(Lines lines, int line) {
  if (lines.opensBlock(line)) {
    final count = lines.countChildren(line);
    if (lines.opensList(line)) {
      return (text: count == 1 ? '1 item' : '$count items', isQuiet: true);
    }
    return (text: _firstText(lines, line) ?? '$count fields', isQuiet: true);
  }
  var json = lines.splitLine(line).value;
  if (json.endsWith(',')) json = json.substring(0, json.length - 1).trimRight();
  if (json.startsWith('"')) {
    // A text that was cut has no end.
    final isWhole = json.length > 1 && json.endsWith('"');
    final text = isWhole ? textOfJson(json) : json;
    return text.isEmpty
        ? (text: 'Empty text', isQuiet: true)
        : (text: text, isQuiet: false);
  }
  return json.startsWith('[')
      ? (text: '0 items', isQuiet: true)
      : json.startsWith('{')
      ? (text: 'Empty', isQuiet: true)
      : (text: json, isQuiet: false);
}

/// A text directly inside the object of [line] that tells what it is.
String? _firstText(Lines lines, int line) {
  String? first;
  for (var i = line + 1; i < lines.closingLine(line); i++) {
    if (lines.opensBlock(i)) {
      i = lines.closingLine(i);
      continue;
    }
    final (:key, :value) = lines.splitLine(i);
    if (key == null || !value.startsWith('"')) continue;
    final text = readableValue(lines, i);
    if (text.isQuiet) continue;
    if (const {'"name"', '"title"', '"label"'}.contains(key)) return text.text;
    first ??= text.text;
  }
  return first;
}

/// A match of the search: a place in the text of a section.
typedef SectionMatch = ({int section, int start, int end});

/// All matches of [query], at most [limit].
List<SectionMatch> findMatches(
  List<Section> sections,
  RegExp query, {
  int limit = 10000,
}) {
  final matches = <SectionMatch>[];
  for (final (index, section) in sections.indexed) {
    for (final match in query.allMatches(section.lines.text)) {
      matches.add((section: index, start: match.start, end: match.end));
      if (matches.length == limit) return matches;
    }
  }
  return matches;
}

/// Finds [text] anywhere. "created at" also finds `created_at` and
/// `createdAt`, because the readable view shows them that way.
RegExp? queryFor(String text) {
  final words = text.split(RegExp(r'[\s_-]+')).where((word) => word != '');
  return words.isEmpty
      ? null
      : RegExp(words.map(RegExp.escape).join(r'[\s_-]*'), caseSensitive: false);
}

/// Shows sections below each other and builds only the rows on the screen, so
/// the size of a body does not matter.
class BodyView extends StatefulWidget {
  const BodyView({
    super.key,
    required this.sections,
    this.query,
    this.activeMatch,
    this.emptyNote = '',
    required this.onFold,
  });

  final List<Section> sections;
  final RegExp? query;
  final SectionMatch? activeMatch;

  /// Shown when there are no sections.
  final String emptyNote;

  /// A block was opened or closed.
  final VoidCallback onFold;

  @override
  State<BodyView> createState() => _BodyViewState();
}

class _BodyViewState extends State<BodyView> {
  final _scroll = ScrollController();
  TextMetrics? _metrics;
  double _width = 0;

  /// The room for the arrows that open and close, left of the text.
  static const _side = 20.0;
  static const _top = 14.0;

  double get _scale => _metrics!.scale;

  double _titleHeight(int index) => widget.sections[index].title == null
      ? 0
      : (index == 0 ? 27 : 45) * _scale;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scaler = MediaQuery.textScalerOf(context);
    if (_metrics?.scaler != scaler) _metrics = TextMetrics(scaler);
  }

  @override
  void initState() {
    super.initState();
    if (widget.activeMatch case final match?) _show(match);
  }

  @override
  void didUpdateWidget(BodyView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sections != oldWidget.sections && _scroll.hasClients) {
      // Another request: start at its beginning.
      _scroll.jumpTo(0);
    }
    final match = widget.activeMatch;
    if (match != null && match != oldWidget.activeMatch) _show(match);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _show(SectionMatch match) {
    final section = widget.sections[match.section];
    section.reveal(section.lines.lineAt(match.start));
    // The width and the new height are known after this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      var offset = _top + _titleHeight(match.section);
      for (var i = 0; i < match.section; i++) {
        offset +=
            _titleHeight(i) +
            widget.sections[i].layoutFor(_width, _metrics!).height;
      }
      final layout = section.layoutFor(_width, _metrics!);
      offset += layout.offsetOf(layout.rowOfText(match.start));
      final position = _scroll.position;
      final isVisible =
          offset >= position.pixels + 10 &&
          offset < position.pixels + position.viewportDimension - 40;
      if (isVisible) return;
      position.jumpTo(
        (offset - position.viewportDimension / 2).clamp(
          0,
          position.maxScrollExtent,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.sections.isEmpty) {
      return Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(_side, _top, _side, 0),
          child: Text(
            widget.emptyNote,
            style: const TextStyle(color: Palette.quiet),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = max(0, constraints.maxWidth - 2 * _side);
        return Scrollbar(
          controller: _scroll,
          child: SelectionArea(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(scrollbars: false),
              child: CustomScrollView(
                controller: _scroll,
                slivers: [
                  const SliverToBoxAdapter(child: SizedBox(height: _top)),
                  for (final (index, section) in widget.sections.indexed) ...[
                    if (section.title case final title?)
                      SliverToBoxAdapter(
                        child: Container(
                          height: _titleHeight(index),
                          padding: EdgeInsets.fromLTRB(
                            _side,
                            0,
                            _side,
                            6 * _scale,
                          ),
                          alignment: Alignment.bottomLeft,
                          child: Semantics(
                            header: true,
                            child: Text(
                              '$title\n',
                              maxLines: 1,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    _rows(index, section),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 20)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _rows(int index, Section section) {
    final layout = section.layoutFor(_width, _metrics!);
    final active = switch (widget.activeMatch) {
      final match? when match.section == index => layout.rowOfText(match.start),
      _ => -1,
    };
    return _SliverRows(
      layout: layout,
      delegate: SliverChildBuilderDelegate(
        (context, row) => _row(section, layout, row, isActive: row == active),
        childCount: layout.rowCount,
        addAutomaticKeepAlives: false,
      ),
    );
  }

  Widget _row(
    Section section,
    RowLayout layout,
    int row, {
    required bool isActive,
  }) {
    final place = layout.rowAt(row);
    final line = place.line;
    final lines = section.lines;
    final indent = layout.indentOf(line);
    final isBlock = lines.opensBlock(line) && place.part == 0;
    final isFolded = isBlock && section.isFolded(line);
    // So that copied lines stay separate lines, and wrapped ones do not.
    final end = place.isLast ? '\n' : '';

    final Widget text;
    if (section.isReadable) {
      final value =
          place.wrappedValue ??
          (isBlock && !isFolded && !lines.opensList(line)
              ? ''
              : readableValue(lines, line).text);
      final isQuiet =
          place.wrappedValue == null && readableValue(lines, line).isQuiet;
      text = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (lines.length > 1) ...[
            SizedBox(
              width: max(0, layout.labelWidth - indent),
              child: _line(
                _marked('${place.label} '),
                bodyText.copyWith(color: Palette.quiet),
              ),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: _line([
              ..._marked(value),
              TextSpan(text: end),
            ], isQuiet ? bodyText.copyWith(color: Palette.quiet) : bodyText),
          ),
        ],
      );
    } else {
      text = _line([
        ..._rawSpans(lines, line, layout, place.wrappedValue, place.part),
        if (isFolded)
          TextSpan(
            text:
                ' ${lines.countChildren(line)} … '
                '${lines.textOf(lines.closingLine(line))}',
            style: const TextStyle(color: Palette.quiet),
          ),
        TextSpan(text: end),
      ], section.isNote ? bodyText.copyWith(color: Palette.quiet) : monospace);
    }

    final content = Padding(
      padding: EdgeInsets.only(
        left: _side + indent,
        right: _side,
        top: place.part == 0 ? layout.padding : 0,
      ),
      child: text,
    );
    return ColoredBox(
      color: isActive ? Palette.selected : Colors.transparent,
      child: !isBlock
          ? content
          : Semantics(
              button: true,
              expanded: !isFolded,
              child: InkWell(
                onTap: () {
                  setState(() => section.toggle(line));
                  widget.onFold();
                },
                child: Stack(
                  children: [
                    Positioned(
                      left: indent + 1,
                      top: layout.padding + (layout.rowHeight - 18) / 2,
                      child: Icon(
                        isFolded ? Icons.chevron_right : Icons.expand_more,
                        size: 18,
                        color: Palette.quiet,
                      ),
                    ),
                    content,
                  ],
                ),
              ),
            ),
    );
  }

  Widget _line(List<InlineSpan> spans, TextStyle style) => Text.rich(
    TextSpan(children: spans),
    style: style,
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.clip,
  );

  /// A row of JSON with its colors, or of another text.
  List<InlineSpan> _rawSpans(
    Lines lines,
    int line,
    RowLayout layout,
    String? wrapped,
    int part,
  ) {
    if (!lines.isJson) return _marked(wrapped ?? lines.textOf(line));
    final (:key, :value) = lines.splitLine(line);
    final keyLength = key == null ? 0 : key.length + 2;
    final color = switch (value.isEmpty ? 0 : value.codeUnitAt(0)) {
      0x22 => Palette.worked,
      0x7b || 0x5b || 0x7d || 0x5d || 0 => null,
      _ => Palette.slow,
    };
    if (wrapped == null) {
      return [
        if (key != null) ...[
          ..._marked(key, Palette.changed),
          const TextSpan(text: ': '),
        ],
        ..._marked(value, color),
      ];
    }
    final start = layout._values[line]!.starts[part];
    final inKey = (keyLength - start).clamp(0, wrapped.length);
    return [
      ..._marked(wrapped.substring(0, inKey), Palette.changed),
      ..._marked(wrapped.substring(inKey), color),
    ];
  }

  /// [text] with the matches of the search marked.
  List<TextSpan> _marked(String text, [Color? color]) {
    final clean = text.replaceAll(RegExp(r'[\n\r\t]'), ' ');
    final style = color == null ? null : TextStyle(color: color);
    final spans = <TextSpan>[];
    var end = 0;
    for (final match in widget.query?.allMatches(clean) ?? <RegExpMatch>[]) {
      if (match.start > end) {
        spans.add(
          TextSpan(text: clean.substring(end, match.start), style: style),
        );
      }
      spans.add(
        TextSpan(
          text: match[0],
          style: TextStyle(color: color, backgroundColor: Palette.match),
        ),
      );
      end = match.end;
    }
    if (end < clean.length) {
      spans.add(TextSpan(text: clean.substring(end), style: style));
    }
    return spans;
  }
}

class _SliverRows extends SliverMultiBoxAdaptorWidget {
  const _SliverRows({required this.layout, required super.delegate});

  final RowLayout layout;

  @override
  RenderSliverMultiBoxAdaptor createRenderObject(BuildContext context) =>
      _RenderSliverRows(
        layout,
        childManager: context as SliverMultiBoxAdaptorElement,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSliverRows renderObject,
  ) => renderObject.rows = layout;
}

/// Asks the [RowLayout] where a row is, instead of adding up all rows before
/// it.
class _RenderSliverRows extends RenderSliverFixedExtentBoxAdaptor {
  _RenderSliverRows(this._rows, {required super.childManager});

  RowLayout _rows;

  set rows(RowLayout rows) {
    if (rows == _rows) return;
    _rows = rows;
    markNeedsLayout();
  }

  @override
  double? get itemExtent => null;

  @override
  ItemExtentBuilder get itemExtentBuilder =>
      (row, _) => row < 0 || row >= _rows.rowCount
      ? null
      : _rows.offsetOf(row + 1) - _rows.offsetOf(row);

  @override
  double indexToLayoutOffset(double itemExtent, int index) =>
      _rows.offsetOf(index);

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset, double itemExtent) =>
      _rows.rowAtOffset(scrollOffset);

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset, double itemExtent) =>
      _rows.rowAtOffset(scrollOffset);

  @override
  double computeMaxScrollOffset(
    SliverConstraints constraints,
    double itemExtent,
  ) => _rows.height;

  @override
  double estimateMaxScrollOffset(
    SliverConstraints constraints, {
    int? firstIndex,
    int? lastIndex,
    double? leadingScrollOffset,
    double? trailingScrollOffset,
  }) => _rows.height;
}
