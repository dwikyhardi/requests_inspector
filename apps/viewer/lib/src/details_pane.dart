import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:requests_inspector_plus/src/helpers/graphql_helper.dart';

import 'body_view.dart';
import 'dialogs.dart';
import 'editor_dialog.dart';
import 'export.dart';
import 'lines.dart';
import 'model.dart';
import 'rules.dart';
import 'rules_dialog.dart';
import 'style.dart';
import 'words.dart';

/// One tab of the details.
class DetailsTab {
  DetailsTab(this.title, this.sections, {this.emptyNote = ''});

  final String title;
  final List<Section> sections;
  final String emptyNote;
}

/// Copies [text] and tells the person.
Future<void> copyText(BuildContext context, String text, String what) async {
  String message;
  try {
    await Clipboard.setData(ClipboardData(text: text));
    message = '$what copied';
  } catch (_) {
    message = 'The browser did not allow copying.';
  }
  if (context.mounted) showMessage(context, message);
}

/// Copies [entry] as a command for the terminal.
Future<void> copyAsCurl(
  BuildContext context,
  ViewerModel model,
  Entry entry,
) async {
  String? command;
  try {
    command = curlOf(entry, await model.loadParts(entry));
  } catch (_) {
    // It is gone, or of a kind cURL does not know.
  }
  if (!context.mounted) return;
  if (command == null) {
    showMessage(context, 'This request can not be copied as cURL.');
  } else {
    await copyText(context, command, 'cURL command');
  }
}

/// Everything about one request.
class DetailsPane extends StatefulWidget {
  const DetailsPane(this.model, this.entry, {super.key});

  final ViewerModel model;
  final Entry entry;

  @override
  State<DetailsPane> createState() => _DetailsPaneState();
}

class _DetailsPaneState extends State<DetailsPane> {
  List<String>? _parts;
  List<DetailsTab> _tabs = [];
  bool _isMissing = false;
  bool _isSending = false;
  bool _showsWholeAddress = false;

  /// The chosen tab. It stays the same from one request to the next, like
  /// [_isRaw].
  int _tab = 0;
  bool _isRaw = false;

  bool _isSearching = false;
  final _search = TextEditingController();
  Timer? _searchTimer;
  RegExp? _query;
  List<({int tab, SectionMatch match})> _matches = [];
  int _match = 0;

  Entry get _entry => widget.entry;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(DetailsPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.id != _entry.id) _load();
  }

  Future<void> _load() async {
    final entry = _entry;
    // The previous body stays visible for the moment this takes, so that
    // moving through the list does not flicker. The buttons are off.
    _parts = null;
    _isMissing = false;
    _showsWholeAddress = false;
    try {
      final parts = await widget.model.loadParts(entry);
      if (!mounted || entry.id != _entry.id) return;
      setState(() {
        _parts = parts;
        _updateTabs();
      });
    } catch (_) {
      if (!mounted || entry.id != _entry.id) return;
      setState(() {
        _tabs = [];
        _isMissing = true;
      });
    }
  }

  void _updateTabs() {
    _tabs = tabsOf(_entry, _parts!, isRaw: _isRaw);
    _findMatches();
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _search.dispose();
    super.dispose();
  }

  // Search -----------------------------------------------------------------

  void _onSearch(String text) {
    _searchTimer?.cancel();
    _searchTimer = Timer(const Duration(milliseconds: 200), () {
      setState(() {
        _query = queryFor(text);
        _findMatches();
        if (_matches.isNotEmpty) _tab = _matches.first.tab;
      });
    });
  }

  void _closeSearch() {
    _searchTimer?.cancel();
    _search.clear();
    setState(() {
      _isSearching = false;
      _query = null;
      _findMatches();
    });
    // The keys move through the list again.
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _findMatches() {
    _match = 0;
    _matches = [
      if (_query case final query?)
        for (final (index, tab) in _tabs.indexed)
          for (final match in findMatches(tab.sections, query))
            (tab: index, match: match),
    ];
  }

  void _nextMatch(int step) {
    if (_matches.isEmpty) return;
    setState(() {
      _match = (_match + step) % _matches.length;
      _tab = _matches[_match].tab;
    });
  }

  // Actions ----------------------------------------------------------------

  Future<void> _saveHar() async {
    final entry = _entry, parts = _parts!;
    if (!await confirmSave(context, what: 'this request')) return;
    widget.model.saveText(
      'request-${entry.id}.har',
      harOf([detailsOf(entry, parts)]),
    );
  }

  Future<void> _sendAgain() async {
    final entry = _entry;
    final isConfirmed = await confirmSendAgain(
      context,
      method: entry.method,
      address: _address,
      phone: widget.model.sourceOf(entry)?.name ?? 'The phone',
    );
    if (!isConfirmed || !mounted) return;
    setState(() => _isSending = true);
    final error = await widget.model.sendAgain(entry);
    if (!mounted) return;
    setState(() => _isSending = false);
    showMessage(context, error ?? 'Sent again. The result is in the list.');
  }

  String get _address => switch (_parts) {
    final parts? => fullAddress(_entry.url, parts[1]),
    null when _entry.query.isEmpty => _entry.url,
    null => '${_entry.url}?${_entry.query}',
  };

  // Layout -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Scrolls in a short window, so that the text below keeps its room.
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (constraints.maxHeight * 0.6).clamp(0, 320),
          ),
          child: SingleChildScrollView(
            child: _header(context, isNarrow: constraints.maxWidth < 600),
          ),
        ),
        _tabBar(context),
        const Divider(),
        if (_isSearching) _searchBar(context),
        Expanded(child: _body()),
      ],
    ),
  );

  Widget _body() {
    if (_isMissing) {
      return const Center(
        child: Text('This request is no longer in the viewer.'),
      );
    }
    if (_tabs.isEmpty) return const SizedBox();
    final tab = _tabs[_tab];
    final active = _matches.isEmpty ? null : _matches[_match];
    return BodyView(
      key: ValueKey(_tab),
      sections: tab.sections,
      emptyNote: tab.emptyNote,
      query: _query,
      activeMatch: active?.tab == _tab ? active!.match : null,
      onFold: () => setState(() {}),
    );
  }

  Widget _header(BuildContext context, {required bool isNarrow}) {
    final title = Semantics(
      header: true,
      child: Text(
        _entry.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 20,
          height: 1.25,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isNarrow) ...[
            title,
            const SizedBox(height: 8),
            _buttons(context),
          ] else
            Row(
              spacing: 8,
              children: [
                Expanded(child: title),
                _buttons(context),
              ],
            ),
          const SizedBox(height: 8),
          _addressRow(context),
          const SizedBox(height: 12),
          _facts(),
          ..._notes(),
        ],
      ),
    );
  }

  Widget _buttons(BuildContext context) {
    final parts = _parts;
    final canSend =
        parts != null && widget.model.whyNotSend(_entry) == null && !_isSending;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        OutlinedButton(
          onPressed: canSend ? _sendAgain : null,
          child: const Text('Send again'),
        ),
        MenuButton(
          label: 'Change',
          tooltip: 'Change',
          children: [
            MenuItemButton(
              onPressed: canSend
                  ? () => showEditor(context, widget.model, _entry, parts)
                  : null,
              child: const Text('Edit and send'),
            ),
            for (final type in RuleType.values)
              _ruleItem(context, type, canSend ? parts : null),
            MenuItemButton(
              onPressed: () => widget.model.compare(_entry),
              child: const Text('Compare with another'),
            ),
          ],
        ),
      ],
    );
  }

  /// Makes a rule from this request, or ends the one that changes it.
  Widget _ruleItem(BuildContext context, RuleType type, List<String>? parts) {
    final source = widget.model.sourceOf(_entry);
    final active = {
      for (final rule in source?.activeRules ?? const <Rule>[])
        if (rule.type == type && rule.matches(_entry)) rule.id,
    };
    return MenuItemButton(
      onPressed: parts == null
          ? null
          : active.isEmpty
          ? () => showRuleFor(context, widget.model, _entry, parts, type)
          : () => turnOffRules(context, widget.model, source!, only: active),
      child: Text(active.isEmpty ? type.title : type.stop),
    );
  }

  Widget _addressRow(BuildContext context) {
    final parts = _parts;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Flexible(child: _addressText('${_entry.method} $_address')),
        SizedBox(
          height: 21,
          child: TextButton(
            onPressed: () => copyText(context, _address, 'Address'),
            child: const Text('Copy'),
          ),
        ),
        SizedBox(
          height: 21,
          child: MenuButton(
            icon: Icons.more_horiz,
            tooltip: 'Copy or save more',
            children: [
              if (_entry.method != 'WS')
                MenuItemButton(
                  onPressed: () => copyAsCurl(context, widget.model, _entry),
                  child: const Text('Copy as cURL'),
                ),
              MenuItemButton(
                onPressed: parts == null ? null : _saveHar,
                child: const Text('Save as HAR…'),
              ),
              for (final (name, part) in const [
                ('request', 2),
                ('response', 5),
              ])
                if (parts != null && !_isNothing(parts[part]))
                  MenuItemButton(
                    onPressed: () => copyText(
                      context,
                      linesOf(parts[part]).format(),
                      'Body of the $name',
                    ),
                    child: Text('Copy the $name body'),
                  ),
              MenuItemButton(
                onPressed: () => widget.model.select(null),
                child: const Text('Close these details'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// A very long address takes three lines until the person wants all of it.
  Widget _addressText(String text) => LayoutBuilder(
    builder: (context, constraints) {
      final style = bodyText.copyWith(color: Palette.quiet);
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 3,
      )..layout(maxWidth: constraints.maxWidth);
      final isLong = painter.didExceedMaxLines;
      painter.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            text,
            maxLines: isLong && !_showsWholeAddress ? 3 : null,
            style: style,
          ),
          if (isLong)
            TextButton(
              onPressed: () =>
                  setState(() => _showsWholeAddress = !_showsWholeAddress),
              child: Text(
                _showsWholeAddress ? 'Show less' : 'Show the whole address',
              ),
            ),
        ],
      );
    },
  );

  Widget _facts() {
    final result = _entry.result;
    final phone = widget.model.sources.length > 1
        ? widget.model.sourceOf(_entry)?.name
        : null;
    final facts = {
      'Result': result.details,
      if (_entry.method != 'WS')
        'Status': switch (_entry.status) {
          null || 0 => 'None',
          final status => '$status',
        },
      'Sent at': formatTime(_entry.sentAt),
      if (_entry.duration != null)
        'Took': formatTook(_entry.duration, digits: 2),
      'Size': formatBytes(_entry.responseSize),
      'Phone': ?phone,
    };
    return Wrap(
      spacing: 26,
      runSpacing: 6,
      children: [
        for (final MapEntry(:key, :value) in facts.entries)
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(key, style: smallText),
                Text(
                  value,
                  style: key == 'Result'
                      ? TextStyle(
                          fontWeight: FontWeight.w500,
                          color: Palette.of(result.kind),
                        )
                      : null,
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// What is special about this request, if anything.
  List<Widget> _notes() {
    final original = widget.model.entryWithId(_entry.againOf);
    final whyNot = widget.model.whyNotSend(_entry);
    final notes = [
      if (_entry.labels.any((label) => label.contains(' to ')))
        Text('${_entry.labels.join(', ')}.'),
      if (_entry.cut.isNotEmpty)
        const Text(
          'Too large to show completely. The phone sent only the first part.',
          style: TextStyle(color: Palette.slow),
        ),
      if (_entry.againOf != null)
        original == null
            ? const Text('You sent this again. The first one was removed.')
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('You sent this again.'),
                  TextButton(
                    onPressed: () => widget.model.select(original),
                    child: const Text('Open the first one'),
                  ),
                ],
              ),
      if (whyNot != null) Text(whyNot),
    ];
    return [
      for (final note in notes)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: Palette.quiet),
            child: note,
          ),
        ),
    ];
  }

  Widget _tabBar(BuildContext context) {
    final sections = _tabs.isEmpty ? const <Section>[] : _tabs[_tab].sections;
    final canFold = sections.any((section) => section.lines.hasInnerBlocks);
    final isFolded = sections.any((section) => section.isAnythingFolded);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 20,
                children: [
                  for (final (index, tab) in _tabs.indexed)
                    _TabButton(
                      title: tab.title,
                      matchCount: _matches
                          .where((match) => match.tab == index)
                          .length,
                      isSelected: index == _tab,
                      onTap: () => setState(() => _tab = index),
                    ),
                ],
              ),
            ),
          ),
          if (canFold)
            IconButton(
              tooltip: isFolded ? 'Open everything' : 'Close everything',
              icon: Icon(isFolded ? Icons.unfold_more : Icons.unfold_less),
              onPressed: () => setState(() {
                for (final section in sections) {
                  section.foldAll(!isFolded);
                }
              }),
            ),
          if (!_isSearching)
            IconButton(
              tooltip: 'Search in details',
              icon: const Icon(Icons.search),
              onPressed: () => setState(() => _isSearching = true),
            ),
          if (_tab < 2)
            TextButton(
              onPressed: _parts == null
                  ? null
                  : () => setState(() {
                      _isRaw = !_isRaw;
                      _updateTabs();
                    }),
              child: Text(_isRaw ? 'Readable' : 'Raw'),
            ),
        ],
      ),
    );
  }

  Widget _searchBar(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _closeSearch,
      },
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _search,
              autofocus: true,
              onChanged: _onSearch,
              onEditingComplete: () => _nextMatch(1),
              style: bodyText,
              decoration: const InputDecoration(hintText: 'Search in details'),
            ),
          ),
          const SizedBox(width: 10),
          if (_query != null)
            Text(
              _matches.isEmpty
                  ? 'Not found'
                  : '${_match + 1} of ${_matches.length}',
              style: smallText,
            ),
          IconButton(
            tooltip: 'Previous match',
            icon: const Icon(Icons.keyboard_arrow_up),
            onPressed: _matches.isEmpty ? null : () => _nextMatch(-1),
          ),
          IconButton(
            tooltip: 'Next match',
            icon: const Icon(Icons.keyboard_arrow_down),
            onPressed: _matches.isEmpty ? null : () => _nextMatch(1),
          ),
          IconButton(
            tooltip: 'Close the search (Esc)',
            icon: const Icon(Icons.close),
            onPressed: _closeSearch,
          ),
        ],
      ),
    ),
  );
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.title,
    required this.matchCount,
    required this.isSelected,
    required this.onTap,
  });

  final String title;
  final int matchCount;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: isSelected,
    child: InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.only(top: 8, bottom: 7),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              width: 2,
              color: isSelected ? Palette.link : Colors.transparent,
            ),
          ),
        ),
        child: Text(
          matchCount == 0 ? title : '$title ($matchCount)',
          style: TextStyle(
            fontWeight: FontWeight.w500,
            color: isSelected ? Palette.text : Palette.quiet,
          ),
        ),
      ),
    ),
  );
}

bool _isNothing(String json) => const {'null', '{}', '""'}.contains(json);

/// The tabs for the [parts] of [entry].
List<DetailsTab> tabsOf(Entry entry, List<String> parts, {bool isRaw = false}) {
  final [headers, query, body, variables, responseHeaders, response] = parts;

  List<Section> part(String? title, String json) {
    if (_isNothing(json)) return const [];
    if (isRaw) return [Section(title, linesOf(json))];
    final lines = linesOf(isFormData(json) ? _formAsJson(json) : json);
    return [
      lines.isJson ? Section.readable(title, lines) : Section(title, lines),
    ];
  }

  Section headerSection(String title, String json) {
    final values = _isNothing(json) ? const {} : decodeExactly(json);
    return values is! Map || values.isEmpty
        ? Section.note(title, 'None')
        : Section.readable(
            title,
            Lines.json(
              jsonEncode({
                for (final MapEntry(:key, :value) in values.entries)
                  '$key': value is List ? value.join(', ') : '$value',
              }),
            ),
            hasWords: false,
          );
  }

  final operation = entry.operation == null || isFormData(body)
      ? null
      : GraphQLHelper.parse(jsonDecode(body));

  return [
    DetailsTab(
      entry.method == 'WS' ? 'Message' : 'Response',
      part(null, response),
      emptyNote: entry.result.kind == Kind.problem && response == 'null'
          ? 'No answer came back.'
          : 'The answer was empty.',
    ),
    DetailsTab('Request', [
      ...part('Query', query),
      ...part('Variables', variables),
      if (operation == null || isRaw) ...part('Body', body),
      if (operation != null)
        Section('GraphQL document', Lines.graphql(operation.query)),
    ], emptyNote: 'Nothing was sent with this request.'),
    DetailsTab('Headers', [
      headerSection('Request', headers),
      headerSection('Response', responseHeaders),
    ]),
  ];
}

/// Form data as an object. A name can be in it more than once, so this is not
/// made from a map.
String _formAsJson(String json) {
  final form = (jsonDecode(json) as Map).values.single as Map;
  return '{${[for (final field in form['fields'] as List) '${jsonEncode('${field[0]}')}:${jsonEncode('${field[1]}')}', for (final file in form['files'] as List) '${jsonEncode('${file[0]}')}:${jsonEncode(_describeFile(file as List))}'].join(',')}}';
}

String _describeFile(List file) =>
    'File ${file[1] ?? 'without a name'}, ${formatBytes(file[2] as int)}';

/// The lines for one part, whatever is in it.
Lines linesOf(String json) {
  if (isFormData(json)) {
    final form = (jsonDecode(json) as Map).values.single as Map;
    return Lines.plain(
      [
        for (final field in form['fields'] as List) '${field[0]}: ${field[1]}',
        for (final file in form['files'] as List)
          '${file[0]}: ${_describeFile(file as List)}',
      ].join('\n'),
    );
  }
  if (!json.startsWith('"')) return Lines.json(json);
  final text = jsonDecode(json) as String;
  final start = text.trimLeft();
  if (start.startsWith('{') || start.startsWith('[')) {
    try {
      jsonDecode(text);
      return Lines.json(text);
    } on FormatException {
      // Only looks like JSON, or was cut.
    }
  }
  return Lines.plain(text);
}
