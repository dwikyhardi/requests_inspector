import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'dialogs.dart';
import 'model.dart';
import 'rules.dart';
import 'style.dart';

/// Everything the person made to change the requests of one phone.
Future<void> showRules(
  BuildContext context,
  ViewerModel model,
  Source source,
) => showDialog<void>(
  context: context,
  builder: (context) => RulesDialog(model, source),
);

/// Turns everything off on [source] and says when that did not work.
Future<void> turnOffRules(
  BuildContext context,
  ViewerModel model,
  Source source, {
  Set<String>? only,
}) async {
  final error = await model.setRules(
    source,
    source.rules,
    only == null ? const {} : source.activeIds.difference(only),
  );
  if (error != null && context.mounted) showMessage(context, error);
}

/// Opens the editor for requests like [entry]. An earlier rule for exactly the
/// same requests is changed instead of making a second one.
Future<void> showRuleFor(
  BuildContext context,
  ViewerModel model,
  Entry entry,
  List<String> parts,
  RuleType type,
) {
  final source = model.sourceOf(entry)!;
  final rule = Rule.from(type, entry: entry, parts: parts);
  final earlier = source.rules
      .where((other) => other.type == type && other.hasSameMatch(rule))
      .firstOrNull;
  return _showEditor(
    context,
    model,
    source,
    earlier ?? rule,
    example: entry,
    turnsOn: true,
  );
}

Future<void> _showEditor(
  BuildContext context,
  ViewerModel model,
  Source source,
  Rule rule, {
  Entry? example,
  required bool turnsOn,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (context) =>
      RuleEditor(model, source, rule, example: example, turnsOn: turnsOn),
);

class RulesDialog extends StatefulWidget {
  const RulesDialog(this.model, this.source, {super.key});

  final ViewerModel model;
  final Source source;

  @override
  State<RulesDialog> createState() => _RulesDialogState();
}

class _RulesDialogState extends State<RulesDialog> {
  String? _error;
  bool _isBusy = false;

  ViewerModel get _model => widget.model;
  Source get _source => widget.source;

  Future<void> _set(List<Rule> rules, [Set<String>? active]) async {
    setState(() {
      _isBusy = true;
      _error = null;
    });
    final error = await _model.setRules(
      _source,
      rules,
      active ?? _source.activeIds,
    );
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _error = error;
    });
  }

  void _move(int from, int to) {
    final rules = [..._source.rules];
    rules.insert(to, rules.removeAt(from));
    _set(rules);
  }

  Future<void> _save() async {
    if (await confirmSave(
      context,
      what: 'these ${_source.rules.length} changes and their responses',
    )) {
      _model.saveText('changes.json', writeRules(_source.rules));
    }
  }

  Future<void> _load() async {
    try {
      final text = await _model.openText();
      if (text == null || !mounted) return;
      // What comes from a file starts switched off.
      await _set([..._source.rules, ...readRules(text)]);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final rules = _source.rules;
      final whyNot = _model.sources.contains(_source)
          ? _model.whyNotControl(_source)
          : '${_source.name} is no longer connected.';
      final canChange = whyNot == null && !_isBusy;
      return AlertDialog(
        title: Text('Changes on ${_source.name}'),
        content: SizedBox(
          width: 640,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  rules.isEmpty
                      ? 'Nothing is changed. Add something here, or choose '
                            '“Change” on a request.'
                      : 'From top to bottom, the first fake or redirect that '
                            'fits a request answers it, and the first slowdown '
                            'that fits slows it down.',
                  style: const TextStyle(color: Palette.quiet),
                ),
                const SizedBox(height: 12),
                for (final (index, rule) in rules.indexed)
                  _row(rule, index, canChange: canChange),
                if (whyNot ?? _error case final problem?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      problem,
                      style: const TextStyle(color: Palette.slow),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          MenuButton(
            label: 'Add',
            tooltip: 'Add',
            isEnabled: canChange,
            children: [
              for (final type in RuleType.values)
                MenuItemButton(
                  onPressed: () => _showEditor(
                    context,
                    _model,
                    _source,
                    Rule.from(type),
                    turnsOn: true,
                  ),
                  child: Text(type.title),
                ),
            ],
          ),
          MenuButton(
            icon: Icons.more_horiz,
            tooltip: 'Files',
            children: [
              MenuItemButton(
                onPressed: rules.isEmpty ? null : _save,
                child: const Text('Save to a file…'),
              ),
              MenuItemButton(
                onPressed: canChange ? _load : null,
                child: const Text('Load from a file…'),
              ),
            ],
          ),
          if (_source.activeIds.isNotEmpty)
            TextButton(
              onPressed: canChange ? () => _set(rules, const {}) : null,
              child: const Text('Turn all off'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );

  Widget _row(Rule rule, int index, {required bool canChange}) {
    final rules = _source.rules;
    final active = _source.activeIds;
    final isOn = active.contains(rule.id);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        spacing: 4,
        children: [
          Switch(
            value: isOn,
            onChanged: canChange
                ? (value) => _set(
                    rules,
                    value ? {...active, rule.id} : active.difference({rule.id}),
                  )
                : null,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              rule.summary,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: isOn ? null : const TextStyle(color: Palette.quiet),
            ),
          ),
          MenuButton(
            icon: Icons.more_vert,
            tooltip: 'More for “${rule.summary}”',
            isEnabled: canChange,
            children: [
              MenuItemButton(
                onPressed: () =>
                    _showEditor(context, _model, _source, rule, turnsOn: false),
                child: const Text('Edit…'),
              ),
              MenuItemButton(
                onPressed: index > 0 ? () => _move(index, index - 1) : null,
                child: const Text('Move up'),
              ),
              MenuItemButton(
                onPressed: index < rules.length - 1
                    ? () => _move(index, index + 1)
                    : null,
                child: const Text('Move down'),
              ),
              MenuItemButton(
                onPressed: () => _set([
                  for (final other in rules)
                    if (other != rule) other,
                ], active.difference({rule.id})),
                child: const Text('Remove'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class RuleEditor extends StatefulWidget {
  const RuleEditor(
    this.model,
    this.source,
    this.rule, {
    super.key,
    this.example,
    required this.turnsOn,
  });

  final ViewerModel model;
  final Source source;
  final Rule rule;

  /// The request this rule is made from.
  final Entry? example;

  /// Saving also turns the rule on. Otherwise it stays as it is.
  final bool turnsOn;

  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<RuleEditor> {
  late final Map<String, dynamic> _json = widget.rule.json;
  RuleType get _type => widget.rule.type;

  late String? _method = widget.rule.match.method;
  late final _address = _field(_matchJson['address']);
  late final _operation = _field(_matchJson['operation']);

  // Fake
  late final _status = _field(_json['status']);
  late final _delay = _field(_seconds(_json['delay']));
  late final _headers = _field(
    const JsonEncoder.withIndent('  ').convert(_json['headers'] ?? const {}),
  );
  late final String _bodyBefore = _json['body'] as String? ?? '';
  late final _isBodyTooLarge = _bodyBefore.length > maxEditableLength;
  late final _body = _field(_isBodyTooLarge ? '' : _bodyBefore);

  // Redirect
  late final _to = _field(_json['to']);
  late final _removePrefix = _field(_json['removePrefix']);
  late final _allowed = {...?(_json['allowed'] as List?)?.cast<String>()};
  late bool _allowUnchecked = _json['allowUnchecked'] == true;
  Timer? _previewTimer;
  int _lastPreview = 0;
  String? _previewError;
  Map<String, dynamic>? _preview;

  // Slow
  late int? _kilobits = _json['kilobits'] as int?;
  late final _failures = _field(_json['failures']);
  late bool _isOffline = _json['offline'] == true;

  String? _error;
  bool _isSaving = false;

  final _fields = <TextEditingController>[];

  Map<String, dynamic> get _matchJson => _json['match'] as Map<String, dynamic>;

  TextEditingController _field(Object? value) {
    final field = TextEditingController(text: '${value ?? ''}');
    _fields.add(field);
    return field;
  }

  static String _seconds(Object? milliseconds) =>
      milliseconds is int && milliseconds > 0
      ? '${milliseconds / 1000}'.replaceFirst(RegExp(r'\.0$'), '')
      : '';

  @override
  void initState() {
    super.initState();
    _schedulePreview();
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  /// The rule as it is typed now. Throws a [FormatException] when a field can
  /// not be used.
  Rule _build() {
    String? text(TextEditingController field) =>
        field.text.trim().isEmpty ? null : field.text.trim();
    int milliseconds() {
      final seconds = double.tryParse(
        (text(_delay) ?? '0').replaceFirst(',', '.'),
      );
      if (seconds == null || seconds < 0 || seconds > 3600) {
        throw const FormatException(
          'The delay must be a number of seconds, up to 3600.',
        );
      }
      return (seconds * 1000).round();
    }

    return Rule({
      'id': widget.rule.id,
      'type': _type.name,
      'match': {
        'method': ?_method,
        'address': ?text(_address),
        'operation': ?text(_operation),
      },
      ...switch (_type) {
        RuleType.fake => {
          'status': switch (int.tryParse(_status.text.trim())) {
            final status? when status >= 100 && status <= 599 => status,
            _ => throw const FormatException(
              'The status must be a number from 100 to 599.',
            ),
          },
          'delay': milliseconds(),
          'headers': _readHeaders(),
          'body': _isBodyTooLarge ? _bodyBefore : _body.text,
        },
        RuleType.redirect => {
          'to': text(_to) ?? '',
          'removePrefix': ?text(_removePrefix),
          'allowed': _allowed.toList(),
          'allowUnchecked': _allowUnchecked,
        },
        RuleType.slow => {
          'delay': milliseconds(),
          'kilobits': _kilobits,
          'offline': _isOffline,
          'failures': switch (int.tryParse(text(_failures) ?? '0')) {
            final failures? when failures >= 0 && failures <= 100 => failures,
            _ => throw const FormatException(
              'The part that fails must be a number from 0 to 100.',
            ),
          },
        },
      },
    });
  }

  Map<String, dynamic> _readHeaders() {
    if (_headers.text.trim().isEmpty) return const {};
    try {
      return jsonDecode(_headers.text) as Map<String, dynamic>;
    } catch (_) {
      throw const FormatException(
        'The headers must be a JSON object, such as {"x-name": "value"}.',
      );
    }
  }

  Future<void> _save() async {
    final Rule rule;
    try {
      rule = _build();
    } on FormatException catch (error) {
      return setState(() => _error = error.message);
    }
    final source = widget.source;
    final rules = [...source.rules];
    final index = rules.indexWhere((other) => other.id == rule.id);
    if (index < 0) {
      // Before older ones, or it could seem not to work.
      rules.insert(0, rule);
    } else {
      rules[index] = rule;
    }
    setState(() {
      _isSaving = true;
      _error = null;
    });
    final error = await widget.model.setRules(source, rules, {
      ...source.activeIds,
      if (widget.turnsOn) rule.id,
    });
    if (!mounted) return;
    if (error == null) return Navigator.pop(context);
    setState(() {
      _isSaving = false;
      _error = error;
    });
  }

  // What another server gets -----------------------------------------------

  void _schedulePreview() {
    if (_type != RuleType.redirect) return;
    _previewTimer?.cancel();
    _previewTimer = Timer(const Duration(milliseconds: 300), _loadPreview);
  }

  /// A request the phone still has, to show what would happen with it.
  Entry? _exampleFor(Rule rule) {
    bool fits(Entry entry) =>
        entry.source == widget.source.id &&
        rule.matches(entry) &&
        widget.model.whyNotSend(entry) == null;
    if (widget.example case final example? when fits(example)) return example;
    return widget.model.entries.reversed.where(fits).firstOrNull;
  }

  Future<void> _loadPreview() async {
    final number = ++_lastPreview;
    final rule = _build();
    final example = _to.text.trim().isEmpty ? null : _exampleFor(rule);
    final result = example == null
        ? (error: null, data: null)
        : await widget.model.previewRedirect(example, rule);
    if (!mounted || number != _lastPreview) return;
    setState(() {
      _previewError = result.error;
      _preview = result.data as Map<String, dynamic>?;
    });
  }

  void _allow(String name, {required bool isAllowed}) {
    setState(() {
      isAllowed
          ? _allowed.add(name.toLowerCase())
          : _allowed.remove(name.toLowerCase());
    });
    _schedulePreview();
  }

  // Layout -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('${widget.source.name}: ${_type.title}'),
    content: SizedBox(
      width: 680,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 14,
          children: [
            ..._matchFields(),
            const SizedBox(height: 2),
            ...switch (_type) {
              RuleType.fake => _fakeFields(),
              RuleType.redirect => _redirectFields(),
              RuleType.slow => _slowFields(),
            },
            if (_error case final error?)
              Text(
                error,
                style: const TextStyle(color: Palette.problemOnSelected),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _isSaving ? null : _save,
        child: Text(widget.turnsOn ? 'Turn on' : 'Save'),
      ),
    ],
  );

  Widget _title(String text) => Semantics(
    header: true,
    child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
  );

  /// Two fields next to each other, or below each other in a narrow window.
  Widget _pair(Widget first, Widget second, {double firstWidth = 130}) =>
      LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth < 420
            ? Column(spacing: 14, children: [first, second])
            : Row(
                spacing: 10,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: firstWidth, child: first),
                  Expanded(child: second),
                ],
              ),
      );

  List<Widget> _matchFields() => [
    _title('For these requests'),
    _pair(
      DropdownButtonFormField<String?>(
        initialValue: _method,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Method'),
        items: [
          const DropdownMenuItem(child: Text('All')),
          for (final method in {...editableMethods, ?_method})
            DropdownMenuItem(value: method, child: Text(method)),
        ],
        onChanged: (value) {
          setState(() => _method = value);
          _schedulePreview();
        },
      ),
      TextField(
        controller: _address,
        style: monospace,
        maxLines: null,
        inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
        onChanged: (_) {
          setState(() {});
          _schedulePreview();
        },
        decoration: const InputDecoration(
          labelText: 'Address',
          hintText: 'https://example.com/orders/*',
          helperText: '* stands for any text',
        ),
      ),
    ),
    TextField(
      controller: _operation,
      onChanged: (_) {
        setState(() {});
        _schedulePreview();
      },
      decoration: const InputDecoration(
        labelText: 'Name of the GraphQL operation (optional)',
      ),
    ),
    _matchCount(),
  ];

  Widget _matchCount() {
    final rule = Rule({
      'id': '',
      'type': _type.name,
      'match': {
        'method': _method,
        'address': _address.text,
        'operation': _operation.text,
      },
    });
    var count = 0, all = 0;
    for (final entry in widget.model.entries) {
      if (entry.source != widget.source.id) continue;
      all++;
      if (rule.matches(entry)) count++;
    }
    return Text(
      rule.match.isForAll
          ? 'This is for every request of the app.'
          : 'Fits $count of the $all requests from this phone so far.',
      style: TextStyle(
        color: rule.match.isForAll || count == 0 ? Palette.slow : Palette.quiet,
      ),
    );
  }

  static final _seconds1 = FilteringTextInputFormatter.allow(RegExp('[0-9.,]'));

  List<Widget> _fakeFields() => [
    _title('The app gets'),
    _pair(
      TextField(
        controller: _status,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(3),
        ],
        decoration: const InputDecoration(labelText: 'Status'),
      ),
      TextField(
        controller: _delay,
        inputFormatters: [_seconds1],
        decoration: const InputDecoration(
          labelText: 'After this many seconds (optional)',
        ),
      ),
    ),
    TextField(
      controller: _headers,
      style: monospace,
      minLines: 2,
      maxLines: 8,
      decoration: const InputDecoration(
        labelText: 'Headers (JSON)',
        alignLabelWithHint: true,
      ),
    ),
    if (_isBodyTooLarge)
      Text(
        'Body: ${formatBytes(_bodyBefore.length)}, too large to edit here. The '
        'app gets it as it was.',
      )
    else
      TextField(
        controller: _body,
        style: monospace,
        minLines: 4,
        maxLines: 14,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          labelText: 'Body',
          alignLabelWithHint: true,
        ),
      ),
    if (widget.example?.cut.contains('responseBody') ?? false)
      const Text(
        'The real body was too large to be sent here, so write your own.',
        style: TextStyle(color: Palette.slow),
      ),
    if (_body.text.contains('***') || _bodyBefore.contains('"***"'))
      const Text(
        'The phone hid some values as ***. The app will get *** for them, so '
        'write made-up values where it needs real ones.',
        style: TextStyle(color: Palette.slow),
      ),
    const Text(
      'The real server does not get these requests.',
      style: TextStyle(color: Palette.quiet),
    ),
  ];

  List<Widget> _redirectFields() {
    final computer = widget.model.pairing?.addresses.firstOrNull
        ?.split(':')
        .first;
    // Where each name was found.
    final found = <String, Set<String>>{for (final name in _allowed) name: {}};
    final removed = _preview?['removed'] as Map<String, dynamic>? ?? const {};
    for (final MapEntry(:key, :value) in removed.entries) {
      for (final name in value as List) {
        (found['$name'.toLowerCase()] ??= {}).add(key);
      }
    }
    return [
      _title('They go to'),
      _pair(
        firstWidth: 380,
        TextField(
          controller: _to,
          style: monospace,
          onChanged: (_) => _schedulePreview(),
          decoration: InputDecoration(
            labelText: 'Server, with or without a path',
            hintText: 'http://${computer ?? '192.168.1.5'}:8080',
            helperText: computer == null
                ? 'localhost would be the phone itself'
                : 'This computer is $computer. localhost would be the phone '
                      'itself',
            helperMaxLines: 2,
          ),
        ),
        TextField(
          controller: _removePrefix,
          style: monospace,
          onChanged: (_) => _schedulePreview(),
          decoration: const InputDecoration(
            labelText: 'Leave out this start of the path',
            hintText: '/api/v1',
            helperText: 'Optional',
          ),
        ),
      ),
      if (_previewError case final error?)
        Text(error, style: const TextStyle(color: Palette.slow)),
      if (_preview case final preview?) ...[
        SelectableText.rich(
          TextSpan(
            style: const TextStyle(color: Palette.quiet),
            children: [
              const TextSpan(text: 'For example '),
              TextSpan(
                text: '${preview['address']}',
                style: monospace.copyWith(color: Palette.text),
              ),
              TextSpan(
                text: (preview['headers'] as List).isEmpty
                    ? ' without any header.'
                    : ' with the headers '
                          '${(preview['headers'] as List).join(', ')}.',
              ),
            ],
          ),
        ),
      ],
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            found.isEmpty
                ? 'Authorization, cookies and everything else that can be a '
                      'secret are left out. ${_preview == null ? 'Type the '
                                'server to see what that is in a request '
                                'the app made already.' : 'There is nothing '
                                'like that in the example.'}'
                : 'These can be secrets, so they are left out. Choose what the '
                      'other server may get:',
            style: const TextStyle(color: Palette.quiet),
          ),
          for (final MapEntry(key: name, value: places) in found.entries)
            _check(
              places.isEmpty ? name : '$name (${places.join(', ')})',
              _allowed.contains(name),
              (value) => _allow(name, isAllowed: value),
            ),
          _check(
            'Also send files and bodies that can not be checked for secrets',
            _allowUnchecked,
            (value) {
              setState(() => _allowUnchecked = value);
              _schedulePreview();
            },
          ),
        ],
      ),
    ];
  }

  Widget _check(String title, bool value, ValueChanged<bool> onChanged) =>
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        horizontalTitleGap: 6,
        visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(title, style: bodyText),
        value: value,
        onChanged: (value) => onChanged(value == true),
      );

  static const _speeds = {
    null: 'As fast as it is',
    50: 'Very slow, 50 kbit/s',
    400: 'Slow mobile, 400 kbit/s',
    1600: 'Mobile, 1,600 kbit/s',
    10000: 'Fast mobile, 10,000 kbit/s',
  };

  List<Widget> _slowFields() => [
    _title('They get slower'),
    _pair(
      firstWidth: 220,
      TextField(
        controller: _delay,
        enabled: !_isOffline,
        inputFormatters: [_seconds1],
        decoration: const InputDecoration(labelText: 'Extra seconds'),
      ),
      DropdownButtonFormField<int?>(
        initialValue: _kilobits,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Speed'),
        items: [
          for (final MapEntry(:key, :value) in {
            ..._speeds,
            if (!_speeds.containsKey(_kilobits)) _kilobits: '$_kilobits kbit/s',
          }.entries)
            DropdownMenuItem(value: key, child: Text(value)),
        ],
        onChanged: _isOffline
            ? null
            : (value) => setState(() => _kilobits = value),
      ),
    ),
    TextField(
      controller: _failures,
      enabled: !_isOffline,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(3),
      ],
      decoration: const InputDecoration(
        labelText: 'How many of 100 requests fail, by chance (optional)',
      ),
    ),
    _check(
      'Offline: every one of them fails at once',
      _isOffline,
      (value) => setState(() => _isOffline = value),
    ),
    const Text(
      'This is only close to a real slow network: the app itself waits before '
      'and after each request.',
      style: TextStyle(color: Palette.quiet),
    ),
  ];
}
