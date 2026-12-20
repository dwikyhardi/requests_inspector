import 'package:material_ui/material_ui.dart';

import 'dialogs.dart';
import 'model.dart';
import 'rules_dialog.dart';
import 'style.dart';

/// Chooses what the list and the timeline show: a phone, a domain, or only
/// problems, slow or changed requests.
class Sidebar extends StatefulWidget {
  const Sidebar(this.model, {super.key, this.isRow = false});

  final ViewerModel model;

  /// One row that scrolls sideways, for a narrow window.
  final bool isRow;

  @override
  State<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<Sidebar> {
  bool _showsHidden = false;

  ViewerModel get _model => widget.model;

  @override
  Widget build(BuildContext context) {
    final hosts = _model.hosts;
    final hidden = _model.hiddenHosts.toList()..sort();
    final pinned = _model.pinnedHosts.toList()..sort();
    final others = [
      for (final host in hosts.keys)
        if (!pinned.contains(host) && !hidden.contains(host)) host,
    ]..sort();
    final children = [
      _item(everything, 'Everything', _model.entries.length),
      _heading('Phones'),
      for (final source in _model.sources) _source(context, source),
      if (pinned.isNotEmpty) ...[
        _heading('Pinned'),
        for (final host in pinned) _host(host, hosts[host] ?? 0),
      ],
      if (others.isNotEmpty) ...[
        _heading('Domains'),
        for (final host in others) _host(host, hosts[host]!),
      ],
      if (hidden.isNotEmpty) ...[
        _Item(
          title: _showsHidden ? 'Hide again' : 'Hidden',
          count: hidden.length,
          isSelected: false,
          onTap: () => setState(() => _showsHidden = !_showsHidden),
        ),
        if (_showsHidden)
          for (final host in hidden) _host(host, hosts[host] ?? 0),
      ],
      _heading('Show only'),
      for (final only in Only.values)
        _item(
          (source: null, host: null, only: only),
          only.title,
          _model.countOf(only),
        ),
    ];
    return ColoredBox(
      color: Palette.bar,
      child: widget.isRow
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(8),
              child: Row(spacing: 4, children: children),
            )
          : ListView(padding: const EdgeInsets.all(8), children: children),
    );
  }

  Widget _heading(String text) => widget.isRow
      ? const SizedBox()
      : Padding(
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 3),
          child: Semantics(
            header: true,
            child: Text(
              text,
              style: smallText.copyWith(fontWeight: FontWeight.w500),
            ),
          ),
        );

  Widget _item(
    Scope scope,
    String title,
    int count, {
    String? note,
    List<Widget> menu = const [],
  }) => _Item(
    key: ValueKey(scope),
    title: title,
    count: count,
    note: note,
    isWide: !widget.isRow,
    isSelected: _model.scope == scope,
    onTap: () => _model.scope = scope,
    menu: menu,
  );

  Widget _host(String host, int count) {
    final isPinned = _model.pinnedHosts.contains(host);
    final isHidden = _model.hiddenHosts.contains(host);
    return _item(
      (source: null, host: host, only: null),
      host.isEmpty ? 'No domain' : host,
      count,
      menu: [
        MenuItemButton(
          onPressed: () => _model.togglePinned(host),
          child: Text(isPinned ? 'Remove the pin' : 'Pin'),
        ),
        MenuItemButton(
          onPressed: () => _model.toggleHidden(host),
          child: Text(isHidden ? 'Show again' : 'Hide'),
        ),
      ],
    );
  }

  Widget _source(BuildContext context, Source source) {
    final note = [
      if (!source.isPhone)
        source.id.startsWith('phone-') ? 'Disconnected' : 'From a file'
      else if (!source.isOnline)
        'Offline',
      if (source.pausesAnything) 'Pausing',
      if (source.dropped > 0) '${source.dropped} missing',
    ].join(', ');
    return _item(
      (source: source.id, host: null, only: null),
      source.name,
      source.count,
      note: note.isEmpty ? null : note,
      menu: [
        if (source.isPhone) ...[
          MenuItemButton(
            onPressed: source.control && source.isOnline
                ? () => showStopper(context, _model, source)
                : null,
            child: const Text('Pause and edit…'),
          ),
          if (!source.control)
            const Padding(
              padding: EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Text(
                'Needs "Control from computer"\non the phone.',
                style: smallText,
              ),
            ),
          if (source.dropped > 0)
            const Padding(
              padding: EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Text(
                'Missing: the phone was away for long\n'
                'and dropped its oldest requests.',
                style: smallText,
              ),
            ),
          MenuItemButton(
            onPressed: () => showRules(context, _model, source),
            child: const Text('Changes…'),
          ),
          MenuItemButton(
            onPressed: () => _model.removePhone(source),
            child: const Text('Disconnect'),
          ),
        ],
      ],
    );
  }
}

class _Item extends StatefulWidget {
  const _Item({
    super.key,
    required this.title,
    required this.count,
    required this.isSelected,
    required this.onTap,
    this.note,
    this.isWide = true,
    this.menu = const [],
  });

  final String title;
  final int count;
  final bool isSelected;
  final VoidCallback onTap;

  /// A second line, only for something unusual.
  final String? note;

  /// Takes the full width, instead of only what the title needs.
  final bool isWide;
  final List<Widget> menu;

  @override
  State<_Item> createState() => _ItemState();
}

class _ItemState extends State<_Item> {
  bool _isHovered = false;
  bool _hasFocus = false;
  final _menu = MenuController();

  @override
  Widget build(BuildContext context) {
    final color = widget.isSelected ? Palette.link : Palette.quiet;
    final showsMenu =
        widget.menu.isNotEmpty &&
        (widget.isSelected || _isHovered || _hasFocus || _menu.isOpen);
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        if (widget.note case final note?)
          Text(
            note,
            maxLines: 2,
            style: smallText.copyWith(color: Palette.slow),
          ),
      ],
    );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
      child: MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: Semantics(
          selected: widget.isSelected,
          child: Material(
            color: widget.isSelected ? Palette.chosen : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              child: DefaultTextStyle.merge(
                style: TextStyle(fontSize: 14, color: color),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(8, 6, showsMenu ? 2 : 8, 6),
                  child: Row(
                    children: [
                      if (widget.isWide)
                        Expanded(
                          child: Tooltip(message: widget.title, child: title),
                        )
                      else
                        title,
                      const SizedBox(width: 8),
                      Text(
                        '${widget.count}',
                        style: const TextStyle(fontSize: 13),
                      ),
                      if (widget.menu.isNotEmpty)
                        MenuAnchor(
                          controller: _menu,
                          onOpen: () => setState(() {}),
                          onClose: () => setState(() {}),
                          menuChildren: widget.menu,
                          builder: (context, menu, _) => !showsMenu
                              ? const SizedBox()
                              : SizedBox.square(
                                  dimension: 20,
                                  child: IconButton(
                                    tooltip: 'More for ${widget.title}',
                                    padding: EdgeInsets.zero,
                                    iconSize: 16,
                                    icon: const Icon(Icons.more_vert),
                                    onPressed: () => menu.isOpen
                                        ? menu.close()
                                        : menu.open(),
                                  ),
                                ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
