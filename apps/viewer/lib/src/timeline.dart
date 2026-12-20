import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'style.dart';
import 'words.dart';

/// The requests of one area of the app, by the time they were sent.
class Lane {
  Lane(this.area);

  final String area;
  final entries = <Entry>[];
  final _starts = <int>[];

  /// In milliseconds, to find bars that began before the visible time.
  int _longest = 0;
  List<Pill>? _pills;
  double _gap = 0;

  void add(Entry entry, int start) {
    // Requests arrive when they end, so a slow one belongs before others.
    final index = indexAfter(start);
    entries.insert(index, entry);
    _starts.insert(index, start);
    _longest = max(_longest, entry.duration ?? 0);
    _pills = null;
  }

  int startOf(int index) => _starts[index];

  /// The number of requests that were sent at [time] or before.
  int indexAfter(int time) {
    var low = 0, high = _starts.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (_starts[middle] <= time) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  /// Requests that start less than [gap] milliseconds after each other become
  /// one, because their dots would cover each other.
  List<Pill> pills(double gap) {
    if (_pills case final pills? when _gap == gap) return pills;
    _gap = gap;
    final pills = <Pill>[];
    for (final (index, entry) in entries.indexed) {
      final start = _starts[index];
      if (pills.isEmpty || start - pills.last.start >= gap) {
        pills.add(Pill(start));
      }
      pills.last.add(entry, start + (entry.duration ?? 0));
    }
    return _pills = pills;
  }

  /// The [pills] with a part between [from] and [to].
  Iterable<Pill> pillsBetween(int from, int to, double gap) sync* {
    final all = pills(gap);
    var low = 0, high = all.length;
    final first = from - _longest - gap;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (all[middle].start < first) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    for (var i = low; i < all.length && all[i].start <= to; i++) {
      if (max(all[i].end, all[i].start + gap / 2) >= from) yield all[i];
    }
  }
}

/// One request, or several that were sent at nearly the same moment.
class Pill {
  Pill(this.start) : end = start;

  final int start;
  int end;
  final entries = <Entry>[];
  Kind _kind = Kind.worked;

  void add(Entry entry, int end) {
    entries.add(entry);
    this.end = max(this.end, end);
    if (_worst.indexOf(entry.result.kind) > _worst.indexOf(_kind)) {
      _kind = entry.result.kind;
    }
  }

  static const _worst = [Kind.worked, Kind.slow, Kind.changed, Kind.problem];

  /// The one that needs attention the most.
  Kind get kind => _kind;
}

/// The same requests as the list, with time from left to right and one row for
/// each area of the app.
class Timeline extends StatefulWidget {
  const Timeline(this.model, {super.key});

  final ViewerModel model;

  @override
  State<Timeline> createState() => TimelineState();
}

class TimelineState extends State<Timeline> {
  /// The time from the left to the right side, in milliseconds.
  static const _span = 60000;

  static const _labelWidth = 104.0;
  static const _side = 18.0;

  /// The smallest pill, and the room one with a number needs.
  static const _dotSize = 14.0, _clusterSize = 20.0, _gap = 22.0;

  final _scroll = ScrollController();
  final _menu = MenuController();
  late final Timer _timer;

  final _lanes = <Lane>[];
  final _byArea = <String, Lane>{};
  int _version = -1;
  int _count = 0;
  int _latest = 0;

  /// The time at the right side, or `null` to follow "Now".
  int? _end;

  /// "Now" when the list was paused.
  int? _pausedAt;
  Entry? _lastSelected;
  double _laneHeight = 31;
  double _trackWidth = 1;

  /// The requests of a pill with several, to choose from.
  List<Entry> _choices = const [];

  ViewerModel get _model => widget.model;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_end == null && _isLive && !_model.isListPaused) setState(() {});
    });
    _model.addListener(_onModel);
    _readEntries();
    if (_model.selected case final selected?) {
      _lastSelected = selected;
      _reveal(selected);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _laneHeight = 31 * MediaQuery.textScalerOf(context).scale(1);
  }

  @override
  void dispose() {
    _timer.cancel();
    _model.removeListener(_onModel);
    _scroll.dispose();
    super.dispose();
  }

  void _onModel() {
    setState(_readEntries);
    final selected = _model.selected;
    if (selected != _lastSelected) {
      _lastSelected = selected;
      if (selected != null) _reveal(selected);
    }
  }

  void _readEntries() {
    final shown = _model.shown;
    if (_version != _model.shownVersion || shown.length < _count) {
      _version = _model.shownVersion;
      _count = _latest = 0;
      _lanes.clear();
      _byArea.clear();
    }
    for (; _count < shown.length; _count++) {
      final entry = shown[_count];
      final lane = _byArea[entry.area] ??= () {
        final lane = Lane(entry.area);
        _lanes.add(lane);
        return lane;
      }();
      final start = _model.startOf(entry).millisecondsSinceEpoch;
      lane.add(entry, start);
      _latest = max(_latest, start + (entry.duration ?? 0));
    }
  }

  // Time -------------------------------------------------------------------

  /// Whether new requests can come in. A session from a file has no "Now", and
  /// then the latest request is on the right.
  bool get _isLive {
    final chosen = _model.scope.source;
    return _model.sources.any(
      (source) => source.isOnline && (chosen == null || source.id == chosen),
    );
  }

  int get _now {
    if (!_isLive) return _latest + _span ~/ 30;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_model.isListPaused) return _pausedAt ??= now;
    _pausedAt = null;
    return now;
  }

  void _moveTo(num end) {
    final now = _now;
    final first = _lanes.fold(now, (time, lane) => min(time, lane.startOf(0)));
    setState(
      () => _end = end >= now ? null : max(end.round(), first + _span ~/ 2),
    );
  }

  void _pan(double pixels) =>
      _moveTo((_end ?? _now) - pixels / _trackWidth * _span);

  void _reveal(Entry entry) {
    final lane = _byArea[entry.area];
    if (lane == null) return;
    final start = _model.startOf(entry).millisecondsSinceEpoch;
    final end = _end ?? _now;
    if (start < end - _span || start > end) _moveTo(start + _span ~/ 2);
    final top = _lanes.indexOf(lane) * _laneHeight;
    // Opening the details makes the timeline smaller.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final lowest = top + _laneHeight - position.viewportDimension;
      if (top < position.pixels) {
        position.jumpTo(top);
      } else if (position.pixels < lowest) {
        position.jumpTo(min(lowest, position.maxScrollExtent));
      }
    });
  }

  // Choosing ---------------------------------------------------------------

  /// Moves the selection in time, or to the next area. Returns whether [key]
  /// does something here.
  bool onKey(LogicalKeyboardKey key) {
    final (time, area) = switch (key) {
      LogicalKeyboardKey.arrowLeft => (-1, 0),
      LogicalKeyboardKey.arrowRight => (1, 0),
      LogicalKeyboardKey.arrowUp => (0, -1),
      LogicalKeyboardKey.arrowDown => (0, 1),
      LogicalKeyboardKey.home => (-_count, 0),
      LogicalKeyboardKey.end => (_count, 0),
      _ => (0, 0),
    };
    if (time == 0 && area == 0 || _lanes.isEmpty) return false;
    final selected = _model.selected;
    final lane = selected == null ? null : _byArea[selected.area];
    final index = lane?.entries.indexWhere((e) => e.id == selected!.id) ?? -1;
    if (index < 0) {
      _model.select(_model.shown.last);
      return true;
    }
    if (area == 0) {
      final entries = lane!.entries;
      _model.select(entries[(index + time).clamp(0, entries.length - 1)]);
      return true;
    }
    final next = _lanes.indexOf(lane!) + area;
    if (next < 0 || next >= _lanes.length) return true;
    // The nearest one in time.
    final start = lane.startOf(index);
    final other = _lanes[next];
    final after = other.indexAfter(start);
    final isBeforeNearer =
        after == other.entries.length ||
        after > 0 &&
            start - other.startOf(after - 1) <= other.startOf(after) - start;
    _model.select(other.entries[isBeforeNearer ? after - 1 : after]);
    return true;
  }

  void _choose(Pill pill, Offset position) {
    if (pill.entries.length == 1) return _model.select(pill.entries.single);
    setState(() => _choices = pill.entries.reversed.toList());
    final box = context.findRenderObject()! as RenderBox;
    final offset = box.globalToLocal(position);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _menu.open(position: offset);
    });
  }

  // Layout -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _trackWidth = max(40, constraints.maxWidth - 2 * _side - _labelWidth);
      final end = _end ?? _now;
      return MenuAnchor(
        controller: _menu,
        menuChildren: _menuChildren(),
        child: Listener(
          onPointerSignal: (event) {
            if (event is! PointerScrollEvent) return;
            final delta = event.scrollDelta;
            if (delta.dx.abs() > delta.dy.abs()) _pan(-delta.dx);
          },
          child: GestureDetector(
            onHorizontalDragUpdate: (details) => _pan(details.delta.dx),
            child: Column(
              children: [
                const SizedBox(height: 12),
                Flexible(
                  child: SizedBox(
                    height: _lanes.length * _laneHeight,
                    child: Scrollbar(
                      controller: _scroll,
                      child: ListView.builder(
                        controller: _scroll,
                        itemExtent: _laneHeight,
                        itemCount: _lanes.length,
                        itemBuilder: (context, index) =>
                            _lane(_lanes[index], end),
                      ),
                    ),
                  ),
                ),
                _axis(end),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      );
    },
  );

  List<Widget> _menuChildren() {
    const limit = 100;
    return [
      for (final entry in _choices.take(limit))
        MenuItemButton(
          leadingIcon: Dot(Palette.of(entry.result.kind)),
          onPressed: () => _model.select(entry),
          child: Text('${entry.title}, ${entry.result.details}'),
        ),
      if (_choices.length > limit)
        Padding(
          padding: const EdgeInsets.all(10),
          child: Text(
            '${_choices.length - limit} more are in the list.',
            style: smallText,
          ),
        ),
    ];
  }

  Widget _lane(Lane lane, int end) {
    final from = end - _span;
    const gap = _gap * _span;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _side),
      child: Row(
        children: [
          SizedBox(
            width: _labelWidth,
            child: Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Tooltip(
                message: lane.area,
                child: Text(
                  lane.area,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          Expanded(
            child: Container(
              height: 20,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Palette.bar,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Stack(
                children: [
                  for (final pill in lane.pillsBetween(
                    from,
                    // The clock of a phone can be a little ahead.
                    _end == null ? end + _span : end,
                    gap / _trackWidth,
                  ))
                    _pill(pill, from),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pill(Pill pill, int from) {
    final count = pill.entries.length;
    final width = max(
      count == 1 ? _dotSize : _clusterSize,
      (pill.end - pill.start) / _span * _trackWidth,
    );
    final left = min(
      (pill.start - from) / _span * _trackWidth,
      // The newest one stays completely in view.
      _trackWidth - (count == 1 ? _dotSize : _clusterSize),
    );
    final first = pill.entries.first;
    final label = count == 1
        ? '${first.title}, ${first.result.details}, '
              '${formatTook(first.duration)}'
        : '$count requests';
    final selected = _model.selected;
    final isSelected =
        selected != null && pill.entries.any((e) => e.id == selected.id);
    return Positioned(
      key: ValueKey(first.id),
      left: left,
      top: 3,
      width: width,
      height: 14,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Semantics(
          button: true,
          selected: isSelected,
          label: label,
          excludeSemantics: true,
          onTap: () => _choose(pill, Offset.zero),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTapUp: (details) => _choose(pill, details.globalPosition),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Palette.of(pill.kind),
                  borderRadius: BorderRadius.circular(7),
                  border: isSelected
                      ? Border.all(color: Palette.text, width: 2)
                      : null,
                  // Keeps a dot apart from a bar below it.
                  boxShadow: const [
                    BoxShadow(color: Palette.bar, spreadRadius: 1),
                  ],
                ),
                child: count == 1
                    ? null
                    : Text(
                        count > 99 ? '99+' : '$count',
                        maxLines: 1,
                        softWrap: false,
                        textScaler: TextScaler.noScaling,
                        style: const TextStyle(
                          fontSize: 10,
                          height: 1,
                          fontWeight: FontWeight.w700,
                          color: Palette.page,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _axis(int end) {
    final from = end - _span;
    int? previous, next;
    var earlier = 0, later = 0;
    for (final lane in _lanes) {
      final before = lane.indexAfter(from);
      final until = lane.indexAfter(end);
      earlier += before;
      later += lane.entries.length - until;
      if (before > 0) {
        previous = max(previous ?? 0, lane.startOf(before - 1));
      }
      if (until < lane.entries.length) {
        next = min(next ?? lane.startOf(until), lane.startOf(until));
      }
    }
    String time(int time) =>
        formatTime(DateTime.fromMillisecondsSinceEpoch(time));
    final followsNow = _end == null && _isLive;
    final hasRoom = _trackWidth > 400;

    return DefaultTextStyle.merge(
      style: smallText,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(_side, 2, _side, 0),
        child: SizedBox(
          height: 24 * _laneHeight / 31,
          child: Row(
            children: [
              SizedBox(
                width: _labelWidth,
                child: earlier == 0
                    ? null
                    : Align(
                        alignment: Alignment.centerLeft,
                        child: _AxisButton(
                          '‹ $earlier earlier',
                          () => _moveTo(previous! + _span * 0.2),
                        ),
                      ),
              ),
              Text(followsNow ? '1 minute ago' : time(from)),
              const Spacer(),
              if (hasRoom) ...[
                Text(followsNow ? '30 seconds' : time(end - _span ~/ 2)),
                const Spacer(),
              ],
              if (_end != null) ...[
                if (later > 0)
                  _AxisButton(
                    '$later later ›',
                    () => _moveTo(next! + _span * 0.8),
                  ),
                const SizedBox(width: 10),
                _AxisButton(
                  _isLive ? 'Now' : 'Latest',
                  () => setState(() => _end = null),
                ),
                const SizedBox(width: 10),
              ],
              Text(followsNow ? 'Now' : time(end)),
            ],
          ),
        ),
      ),
    );
  }
}

class _AxisButton extends StatelessWidget {
  const _AxisButton(this.label, this.onTap);

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TextButton(
    style: const ButtonStyle(
      padding: WidgetStatePropertyAll(EdgeInsets.zero),
      minimumSize: WidgetStatePropertyAll(Size(0, 22)),
      textStyle: WidgetStatePropertyAll(
        TextStyle(
          fontFamily: 'Roboto',
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
      ),
    ),
    onPressed: onTap,
    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
  );
}
