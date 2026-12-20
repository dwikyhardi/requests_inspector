import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'compare_dialog.dart';
import 'details_pane.dart';
import 'dialogs.dart';
import 'export.dart';
import 'model.dart';
import 'request_list.dart';
import 'rules_dialog.dart';
import 'sidebar.dart';
import 'split_view.dart';
import 'style.dart';
import 'timeline.dart';

class ViewerApp extends StatelessWidget {
  const ViewerApp(this.model, {super.key});

  final ViewerModel model;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Requests',
    debugShowCheckedModeBanner: false,
    theme: viewerTheme,
    home: HomePage(model),
  );
}

class HomePage extends StatefulWidget {
  const HomePage(this.model, {super.key});

  final ViewerModel model;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _timeline = GlobalKey<TimelineState>();
  Timer? _searchTimer;
  bool _isTimeline = false;

  /// What a running export does, or `null`.
  String? _progress;

  ViewerModel get _model => widget.model;

  @override
  void dispose() {
    _searchTimer?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  // Keyboard ---------------------------------------------------------------

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    final hasCommand = keyboard.isMetaPressed || keyboard.isControlPressed;
    final focus = FocusManager.instance.primaryFocus;
    final isTyping =
        focus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    final key = event.logicalKey;
    if (!isTyping &&
        !hasCommand &&
        !keyboard.isAltPressed &&
        (_timeline.currentState?.onKey(key) ?? false)) {
      return KeyEventResult.handled;
    }
    final action = switch (key) {
      LogicalKeyboardKey.keyF when hasCommand => _focusSearch,
      LogicalKeyboardKey.keyK when hasCommand => _model.clear,
      // The page itself gets the keys then.
      LogicalKeyboardKey.escape when isTyping => focus!.unfocus,
      _ when isTyping || hasCommand || keyboard.isAltPressed => null,
      LogicalKeyboardKey.escape => () => _model.select(null),
      LogicalKeyboardKey.arrowDown => () => _model.moveSelection(1),
      LogicalKeyboardKey.arrowUp => () => _model.moveSelection(-1),
      LogicalKeyboardKey.pageDown => () => _model.moveSelection(10),
      LogicalKeyboardKey.pageUp => () => _model.moveSelection(-10),
      LogicalKeyboardKey.home => () => _model.moveSelection(
        -_model.shown.length,
      ),
      LogicalKeyboardKey.end => () => _model.moveSelection(_model.shown.length),
      _ => switch (event.character) {
        '/' => _focusSearch,
        '?' => () => showShortcuts(context),
        'c' => _copySelected,
        'p' => _togglePause,
        't' => () => setState(() => _isTimeline = !_isTimeline),
        _ => null,
      },
    };
    if (action == null) return KeyEventResult.ignored;
    action();
    return KeyEventResult.handled;
  }

  void _focusSearch() {
    _searchFocus.requestFocus();
    _search.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _search.text.length,
    );
  }

  void _copySelected() {
    final selected = _model.selected;
    if (selected != null) copyAsCurl(context, _model, selected);
  }

  void _togglePause() => _model.isListPaused = !_model.isListPaused;

  void _onSearch(String text) {
    _searchTimer?.cancel();
    _searchTimer = Timer(
      const Duration(milliseconds: 150),
      () => _model.filter = _model.filter.copyWith(text: text),
    );
  }

  void _resetFilter() {
    _searchTimer?.cancel();
    _search.clear();
    _model.filter = const Filter();
  }

  // Files ------------------------------------------------------------------

  /// One string can not hold more in a browser.
  static const _maxHarBytes = 200 * 1024 * 1024;

  Future<void> _saveHar() async {
    final entries = _model.shown.toList();
    final size = entries.fold(
      0,
      (sum, entry) => sum + entry.requestSize + entry.responseSize,
    );
    if (size > _maxHarBytes) {
      return showMessage(
        context,
        'This is too much for one HAR file. Filter the list, or save a '
        'session.',
      );
    }
    if (!await confirmSave(
      context,
      what: entries.length == 1
          ? 'this request'
          : 'all ${entries.length} requests in the list',
    )) {
      return;
    }
    try {
      final requests = [];
      for (var i = 0; i < entries.length; i += 50) {
        if (!mounted) return;
        setState(() => _progress = 'Saving $i of ${entries.length}');
        requests.addAll(
          await Future.wait([
            for (final entry in entries.skip(i).take(50))
              _model
                  .loadParts(entry)
                  .then((parts) => detailsOf(entry, parts))
                  // Removed in the meantime.
                  .then<Object?>((details) => details, onError: (_) => null),
          ]),
        );
      }
      _model.saveText('requests.har', harOf(requests.nonNulls.cast()));
    } catch (_) {
      if (mounted) showMessage(context, 'The HAR file could not be made.');
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  Future<void> _saveSession() async {
    if (await confirmSave(
      context,
      what:
          'all ${_model.entries.length} requests, also the ones the list does '
          'not show,',
    )) {
      _model.saveSession();
    }
  }

  Future<void> _openSession() async {
    final error = await _model.openSession();
    if (error != null && mounted) showMessage(context, error);
  }

  // Layout -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) => FocusScope(
    autofocus: true,
    onKeyEvent: _onKey,
    child: ListenableBuilder(
      listenable: _model,
      builder: (context, _) => Scaffold(
        body: LayoutBuilder(
          builder: (context, constraints) {
            final isNarrow = constraints.maxWidth < 640;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_model.isConnected == false) _stoppedBanner(),
                _bar(context, isNarrow: isNarrow),
                const Divider(),
                for (final source in _model.sources)
                  if (source.activeRules.isNotEmpty) ...[
                    _ChangedBanner(_model, source),
                    const Divider(),
                  ],
                if (_model.comparing case final first?) ...[
                  _compareBanner(context, first),
                  const Divider(),
                ],
                if (_model.paused.isNotEmpty) ...[
                  PausedPanel(_model),
                  const Divider(),
                ],
                if (_model.sources.isEmpty)
                  Expanded(child: _welcome())
                else if (isNarrow) ...[
                  Sidebar(_model, isRow: true),
                  const Divider(),
                  Expanded(child: _main()),
                ] else
                  Expanded(
                    child: SplitView(
                      key: const ValueKey('sidebar'),
                      axis: Axis.horizontal,
                      initialSize: 158,
                      first: Sidebar(_model),
                      second: _main(),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );

  Widget _main() {
    final selected = _model.selected;
    final requests = _model.entries.isEmpty
        ? const _Note('Connected. New requests of the app appear here.')
        : _model.shown.isEmpty
        ? _Note(
            'Nothing here.',
            action: _model.filter.isEmpty
                ? null
                : TextButton(
                    onPressed: _resetFilter,
                    child: const Text('Reset the search and the filter'),
                  ),
          )
        : _isTimeline
        ? Timeline(_model, key: _timeline)
        : RequestList(_model);
    return selected == null
        ? requests
        : SplitView(
            key: const ValueKey('details'),
            axis: Axis.vertical,
            initialSize: 236,
            first: requests,
            second: DetailsPane(_model, selected),
          );
  }

  Widget _stoppedBanner() => const ColoredBox(
    color: Palette.raised,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Text(
        'The viewer command is not running, or this link is old. Start '
        'requests_inspector_viewer and open the link it prints.',
        style: TextStyle(color: Palette.problemOnSelected),
      ),
    ),
  );

  Widget _compareBanner(BuildContext context, Entry first) {
    final second = _model.selected;
    final canCompare = second != null && second.id != first.id;
    return _Banner(
      color: Palette.chosen,
      text: canCompare
          ? 'Compare “${first.title}” with “${second.title}”?'
          : 'Choose another request to compare with “${first.title}”.',
      actions: [
        FilledButton(
          onPressed: canCompare
              ? () {
                  _model.compare(null);
                  showComparison(context, _model, first, second);
                }
              : null,
          child: const Text('Compare'),
        ),
        TextButton(
          onPressed: () => _model.compare(null),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _welcome() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: const Text(
              'Connect a phone',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 12),
          PairingPanel(_model),
        ],
      ),
    ),
  );

  Widget _bar(BuildContext context, {required bool isNarrow}) {
    final search = TextField(
      controller: _search,
      focusNode: _searchFocus,
      onChanged: _onSearch,
      onSubmitted: (_) => _searchFocus.unfocus(),
      style: bodyText,
      decoration: const InputDecoration(
        hintText: 'Search',
        // As high as the buttons next to it.
        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
    );
    final pause = OutlinedButton(
      onPressed: _togglePause,
      child: Text(
        _model.isListPaused
            ? 'Continue (${_model.waitingForListCount} new)'
            : 'Pause',
      ),
    );
    final views = _Views(
      isTimeline: _isTimeline,
      onChanged: (isTimeline) => setState(() => _isTimeline = isTimeline),
    );
    final more = MenuButton(
      icon: Icons.more_horiz,
      tooltip: 'More',
      children: _moreMenu(context, isNarrow: isNarrow),
    );
    return ColoredBox(
      color: Palette.bar,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: isNarrow
            ? Column(
                spacing: 10,
                children: [
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(child: _phones(context)),
                      views,
                      _filterMenu(),
                      more,
                    ],
                  ),
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(child: search),
                      if (_model.isListPaused) pause,
                    ],
                  ),
                ],
              )
            : Row(
                spacing: 10,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: _phones(context),
                  ),
                  Expanded(child: search),
                  if (_progress case final progress?)
                    Text(progress, style: smallText),
                  views,
                  _filterMenu(),
                  pause,
                  OutlinedButton(
                    onPressed: _model.entries.isEmpty ? null : _model.clear,
                    child: const Text('Clear'),
                  ),
                  more,
                ],
              ),
      ),
    );
  }

  /// Which phone is connected, or the button to connect one.
  Widget _phones(BuildContext context) {
    final online = [
      for (final source in _model.sources)
        if (source.isPhone && source.isOnline) source.name,
    ];
    if (online.isEmpty && _model.sources.isNotEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        child: FilledButton(
          onPressed: () => showPairing(context, _model),
          child: const Text('Connect a phone', maxLines: 1),
        ),
      );
    }
    final name = switch (online) {
      [] => 'No phone yet',
      [final name] => name,
      _ => '${online.length} phones',
    };
    return Semantics(
      label: online.isEmpty ? name : 'Connected: $name',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 9,
        children: [
          Dot(online.isEmpty ? Palette.edge : Palette.worked),
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterMenu() {
    final filter = _model.filter;
    List<Widget> choices<T>(
      String title,
      Map<T, String> options,
      Set<T> selected,
      Filter Function(Set<T> selected) change,
    ) => [
      if (options.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
          child: Text(title, style: smallText),
        ),
      for (final MapEntry(:key, :value) in options.entries)
        CheckboxMenuButton(
          closeOnActivate: false,
          value: selected.contains(key),
          onChanged: (isChecked) => _model.filter = change(
            isChecked == true ? {...selected, key} : selected.difference({key}),
          ),
          child: Text(value),
        ),
    ];
    return MenuButton(
      label: filter.choices == 0 ? 'Filter' : 'Filter (${filter.choices})',
      tooltip: 'Filter',
      children: [
        if (filter.choices > 0)
          MenuItemButton(
            closeOnActivate: false,
            onPressed: () => _model.filter = Filter(text: filter.text),
            child: const Text('Reset'),
          ),
        ...choices(
          'Status',
          const {
            2: '200 to 299, worked',
            3: '300 to 399, moved',
            4: '400 to 499, refused',
            5: '500 to 599, server problem',
            0: 'No answer',
          },
          filter.statuses,
          (statuses) => filter.copyWith(statuses: statuses),
        ),
        ...choices(
          'Method',
          {
            for (final method in [...editableMethods, 'WS']) method: method,
          },
          filter.methods,
          (methods) => filter.copyWith(methods: methods),
        ),
        ...choices(
          'GraphQL',
          {
            for (final name in _model.operations)
              name: name.isEmpty ? 'Without a name' : name,
          },
          filter.operations,
          (operations) => filter.copyWith(operations: operations),
        ),
      ],
    );
  }

  List<Widget> _moreMenu(BuildContext context, {required bool isNarrow}) => [
    if (isNarrow) ...[
      MenuItemButton(
        onPressed: _togglePause,
        child: Text(_model.isListPaused ? 'Continue' : 'Pause'),
      ),
      MenuItemButton(
        onPressed: _model.entries.isEmpty ? null : _model.clear,
        child: const Text('Clear'),
      ),
      const Divider(height: 9),
    ],
    MenuItemButton(
      onPressed: () => showPairing(context, _model),
      child: const Text('Connect a phone…'),
    ),
    for (final source in _model.sources)
      if (source.isPhone)
        MenuItemButton(
          onPressed: () => showRules(context, _model, source),
          child: Text('Changes on ${source.name}…'),
        ),
    const Divider(height: 9),
    MenuItemButton(
      onPressed: _model.shown.isEmpty || _progress != null ? null : _saveHar,
      child: const Text('Save the list as HAR…'),
    ),
    MenuItemButton(
      onPressed: _model.entries.isEmpty ? null : _saveSession,
      child: const Text('Save everything as a session…'),
    ),
    MenuItemButton(
      onPressed: _openSession,
      child: const Text('Open a session…'),
    ),
    const Divider(height: 9),
    MenuItemButton(
      onPressed: () => showShortcuts(context),
      child: const Text('Keyboard shortcuts'),
    ),
  ];
}

/// Something to know above the list, with what can be done about it.
class _Banner extends StatelessWidget {
  const _Banner({
    required this.color,
    required this.text,
    required this.actions,
    this.textColor,
  });

  final Color color;
  final Color? textColor;
  final String text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: color,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: textColor),
              ),
            ),
          ),
          ...actions,
        ],
      ),
    ),
  );
}

/// Says what the rules do to [source] now, so that nobody takes it for real.
class _ChangedBanner extends StatelessWidget {
  const _ChangedBanner(this.model, this.source);

  final ViewerModel model;
  final Source source;

  @override
  Widget build(BuildContext context) {
    final rules = source.activeRules;
    final more = rules.length - 2;
    final style = TextButton.styleFrom(
      foregroundColor: Palette.changedBannerText,
    );
    return _Banner(
      color: Palette.changedBanner,
      textColor: Palette.changedBannerText,
      text: [
        'On ${source.name}: ',
        rules.take(2).map((rule) => rule.summary).join(', '),
        if (more > 0) ', and $more more',
        source.isOnline
            ? '.'
            : '. It is offline, and turns this off after a minute.',
      ].join(),
      actions: [
        TextButton(
          style: style,
          onPressed: () => showRules(context, model, source),
          child: const Text('Show'),
        ),
        TextButton(
          style: style,
          onPressed: model.whyNotControl(source) == null
              ? () => turnOffRules(context, model, source)
              : null,
          child: const Text('Turn off'),
        ),
      ],
    );
  }
}

/// A short text instead of the list.
class _Note extends StatelessWidget {
  const _Note(this.text, {this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    child: Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(text, style: const TextStyle(color: Palette.quiet)),
        ?action,
      ],
    ),
  );
}

/// The switch between the list and the timeline.
class _Views extends StatelessWidget {
  const _Views({required this.isTimeline, required this.onChanged});

  final bool isTimeline;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Palette.page,
      border: Border.all(color: Palette.edge),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.all(3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (label, value) in const [
            ('List', false),
            ('Timeline', true),
          ])
            Semantics(
              button: true,
              selected: value == isTimeline,
              child: Material(
                color: value == isTimeline ? Palette.raised : Palette.page,
                borderRadius: BorderRadius.circular(4),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onChanged(value),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: value == isTimeline
                            ? Palette.text
                            : Palette.quiet,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
