import 'package:material_ui/material_ui.dart';

import 'dialogs.dart';
import 'editor_dialog.dart';
import 'model.dart';
import 'style.dart';

/// The live list, newest first.
class RequestList extends StatefulWidget {
  const RequestList(this.model, {super.key});

  final ViewerModel model;

  @override
  State<RequestList> createState() => _RequestListState();
}

class _RequestListState extends State<RequestList> {
  final _scroll = ScrollController();
  double _rowHeight = 35;

  /// The first row in view and how far it is scrolled. New requests come in
  /// above it, and what the person looks at must stay where it is.
  ({int id, double offset})? _anchor;
  Entry? _lastSelected;

  List<Entry> get _shown => widget.model.shown;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateAnchor);
    widget.model.addListener(_onModel);
    _lastSelected = widget.model.selected;
    _revealSelected();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rowHeight = 35 * MediaQuery.textScalerOf(context).scale(1);
  }

  @override
  void dispose() {
    widget.model.removeListener(_onModel);
    _scroll.dispose();
    super.dispose();
  }

  void _updateAnchor() {
    final row = _scroll.offset ~/ _rowHeight;
    _anchor = _scroll.offset <= 0 || row >= _shown.length
        ? null
        : (
            id: _shown[_shown.length - 1 - row].id,
            offset: _scroll.offset - row * _rowHeight,
          );
  }

  double? _topOf(int id) {
    final index = widget.model.indexInShown(id);
    return index < 0 ? null : (_shown.length - 1 - index) * _rowHeight;
  }

  void _onModel() {
    if (_scroll.hasClients) {
      final anchor = _anchor;
      final top = anchor == null ? null : _topOf(anchor.id);
      if (top != null) _moveTo(top + anchor!.offset);
    }
    final selected = widget.model.selected;
    if (selected != _lastSelected) {
      _lastSelected = selected;
      _revealSelected();
    }
    setState(() {});
  }

  void _moveTo(double offset) {
    final position = _scroll.position;
    if (offset == position.pixels) return;
    if (position.isScrollingNotifier.value) {
      // Does not stop the movement, whose next step draws the list again.
      position.correctBy(offset - position.pixels);
    } else {
      position.jumpTo(offset);
    }
  }

  /// Waits for the next frame, because opening the details makes the list
  /// smaller.
  void _revealSelected() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final selected = widget.model.selected;
    if (!mounted || selected == null || !_scroll.hasClients) return;
    final top = _topOf(selected.id);
    if (top == null) return;
    final position = _scroll.position;
    final lowest = top + _rowHeight - position.viewportDimension;
    if (top < position.pixels) {
      position.jumpTo(top);
    } else if (position.pixels < lowest) {
      position.jumpTo(lowest);
    }
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = _Columns(
        isNarrow: constraints.maxWidth < 480,
        hasPhone: constraints.maxWidth > 640 && widget.model.sources.length > 1,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!columns.isNarrow) ...[
            ExcludeSemantics(
              child: DefaultTextStyle.merge(
                style: smallText,
                child: SizedBox(
                  height: _rowHeight - 2,
                  child: columns.row(
                    dot: const SizedBox(width: 8),
                    name: const Text('What happened'),
                    address: const Text('Address'),
                    phone: const Text('Phone'),
                    result: const Text('Result'),
                    took: const Text('Took'),
                  ),
                ),
              ),
            ),
            const Divider(),
          ],
          Expanded(
            child: Semantics(
              label: 'Requests. Move with the arrow keys.',
              child: Scrollbar(
                controller: _scroll,
                child: ListView.builder(
                  controller: _scroll,
                  itemExtent: _rowHeight,
                  itemCount: _shown.length,
                  itemBuilder: (context, row) => _EntryRow(
                    widget.model,
                    _shown[_shown.length - 1 - row],
                    columns,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Leaves columns out when there is little room.
class _Columns {
  const _Columns({required this.isNarrow, required this.hasPhone});

  final bool isNarrow;
  final bool hasPhone;

  Widget row({
    required Widget dot,
    required Widget name,
    required Widget address,
    required Widget phone,
    required Widget result,
    required Widget took,
  }) => Padding(
    padding: EdgeInsets.symmetric(horizontal: isNarrow ? 16 : 18),
    child: Row(
      spacing: 12,
      children: [
        dot,
        Expanded(flex: 12, child: name),
        if (!isNarrow) Expanded(flex: 10, child: address),
        if (hasPhone) SizedBox(width: 110, child: phone),
        if (isNarrow) result else SizedBox(width: 122, child: result),
        if (!isNarrow) SizedBox(width: 48, child: took),
      ],
    ),
  );
}

class _EntryRow extends StatelessWidget {
  const _EntryRow(this.model, this.entry, this.columns);

  final ViewerModel model;
  final Entry entry;
  final _Columns columns;

  @override
  Widget build(BuildContext context) {
    final isSelected = model.selected?.id == entry.id;
    final result = entry.result;
    final color = Palette.of(result.kind, isSelected: isSelected);

    Widget text(String text, [TextStyle? style]) =>
        Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);

    const quiet = TextStyle(color: Palette.quiet);
    return MergeSemantics(
      child: Semantics(
        selected: isSelected,
        child: Material(
          color: isSelected ? Palette.selected : Palette.page,
          child: InkWell(
            // Thousands of rows are no tab stops. The arrow keys move through
            // them.
            canRequestFocus: false,
            hoverColor: isSelected ? Palette.selected : null,
            onTap: () => model.select(entry),
            child: columns.row(
              dot: Dot(color),
              name: Text.rich(
                TextSpan(
                  text: entry.title,
                  children: [
                    if (entry.againOf != null)
                      const TextSpan(text: '  again', style: smallText),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              address: text(
                entry.query.isEmpty
                    ? entry.path
                    : '${entry.path}?${entry.query}',
                quiet,
              ),
              phone: text(model.sourceOf(entry)?.name ?? '', quiet),
              result: text(
                result.text,
                TextStyle(color: color, fontWeight: FontWeight.w500),
              ),
              took: text(formatTook(entry.duration), quiet),
            ),
          ),
        ),
      ),
    );
  }
}

/// Requests that wait on a phone for an answer.
class PausedPanel extends StatelessWidget {
  const PausedPanel(this.model, {super.key});

  final ViewerModel model;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    container: true,
    child: Material(
      color: Palette.chosen,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 170),
        child: EverySecond(
          builder: (context) => ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            children: [
              Text(
                model.paused.length == 1
                    ? 'One request waits for you'
                    : '${model.paused.length} requests wait for you',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              for (final paused in model.paused) _row(context, paused),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _row(BuildContext context, PausedEntry paused) => Padding(
    key: ValueKey(paused.key),
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      spacing: 8,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                paused.isResponse
                    ? '${paused.title}: the answer'
                    : paused.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                '${model.sourceOf(paused)?.name ?? ''}, continues in '
                '${timeUntil(paused.expiresAt)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: smallText,
              ),
            ],
          ),
        ),
        OutlinedButton(
          onPressed: () async {
            try {
              final parts = await model.loadParts(paused);
              if (context.mounted) showEditor(context, model, paused, parts);
            } catch (_) {
              if (context.mounted) {
                showMessage(context, 'This request already continued.');
              }
            }
          },
          child: const Text('Edit'),
        ),
        FilledButton(
          onPressed: () async {
            final error = await model.resume(paused);
            if (error != null && context.mounted) showMessage(context, error);
          },
          child: const Text('Continue'),
        ),
      ],
    ),
  );
}
