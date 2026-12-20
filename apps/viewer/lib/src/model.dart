import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'backend.dart';
import 'rules.dart';
import 'words.dart';

/// What the list shows about a request. The rest is loaded when it is opened.
class Entry {
  Entry(Map<String, dynamic> json)
    : id = json['id'] as int? ?? 0,
      source = json['source'] as String,
      method = json['method'] as String,
      url = json['url'] as String,
      query = json['query'] as String,
      name = json['name'] as String,
      operation = json['operation'] as String?,
      status = json['status'] as int?,
      duration = json['duration'] as int?,
      sentAt = DateTime.fromMillisecondsSinceEpoch(json['sentAt'] as int),
      requestSize = json['requestSize'] as int,
      responseSize = json['responseSize'] as int,
      viewOnly = json['viewOnly'] as String?,
      hasErrors = json['hasErrors'] as bool,
      labels = (json['labels'] as List).cast(),
      cut = (json['cut'] as List).cast(),
      againOf = json['againOf'] as int?;

  final int id;
  final String source;
  final String method;
  final String url;

  /// The query as text, shortened. All of it is in the parts.
  final String query;

  /// The name the app gave this request, or empty.
  final String name;

  /// The GraphQL operation, empty when it has no name. `null` for another
  /// request.
  final String? operation;

  /// 0 when the server could not be reached.
  final int? status;
  final int? duration;
  final DateTime sentAt;
  final int requestSize;
  final int responseSize;

  /// Why this request can only be viewed, or `null` when it can be sent again.
  final String? viewOnly;

  /// The GraphQL server reported errors, usually with status 200.
  final bool hasErrors;

  /// What was changed from the computer, such as "Edited".
  final List<String> labels;

  /// The parts that were too large to send completely.
  final List<String> cut;

  /// The request this one repeats.
  final int? againOf;

  late final _uri = Uri.tryParse(url);
  late final String host = _uri?.authority ?? '';

  /// Address without the server.
  late final String path = host.isEmpty
      ? url
      : _uri!.path.isEmpty
      ? '/'
      : _uri.path;
  late final String title = nameOf(this);
  late final Result result = Result.of(this);
  late final String area = areaOf(this);
  late final _searchText = '$url?$query\n$title\n${operation ?? ''}'
      .toLowerCase();
}

/// A request that waits on the phone until somebody answers.
class PausedEntry extends Entry {
  PausedEntry(super.json)
    : key = json['key'] as String,
      isResponse = json['isResponse'] as bool,
      expiresAt = DateTime.fromMillisecondsSinceEpoch(json['expiresAt'] as int);

  final String key;
  final bool isResponse;
  final DateTime expiresAt;
}

/// A phone, or a session opened from a file.
class Source {
  Source(this.id);

  final String id;
  String name = '';
  String platform = '';
  bool isPhone = false;
  bool isOnline = false;

  /// "Control from computer" is on.
  bool control = false;
  Map<String, dynamic> pause = const {};
  int dropped = 0;

  /// What the person made for this phone, in order, also what is off.
  List<Rule> rules = const [];

  /// The ids of the rules that are on, as the phone said last.
  Set<String> activeIds = const {};

  List<Rule> get activeRules => [
    for (final rule in rules)
      if (activeIds.contains(rule.id)) rule,
  ];

  /// How much the clock of this computer is ahead of the phone, when that is
  /// enough to matter.
  Duration clockOffset = Duration.zero;

  /// How many requests went to each domain.
  final hosts = <String, int>{};
  int count = 0;

  bool get pausesAnything =>
      pause['requests'] == true || pause['responses'] == true;

  void _update(Map<String, dynamic> json) {
    name = json['name'] as String;
    platform = json['platform'] as String? ?? '';
    isPhone = json['isPhone'] == true;
    isOnline = json['isOnline'] == true;
    control = json['control'] == true;
    pause = json['pause'] as Map<String, dynamic>? ?? const {};
    dropped = json['dropped'] as int? ?? 0;
    activeIds = {...?(json['activeRules'] as List?)?.cast<String>()};
  }
}

/// What "Show only" on the left can choose.
enum Only {
  problems('Problems'),
  slow('Slow'),
  changed('Changed');

  const Only(this.title);

  final String title;

  bool matches(Entry entry) => switch (this) {
    problems => Result.isProblem(entry),
    slow => entry.result.kind == Kind.slow,
    changed => entry.labels.isNotEmpty,
  };
}

/// What is chosen on the left: everything, a phone, a domain, or [Only].
typedef Scope = ({String? source, String? host, Only? only});

const Scope everything = (source: null, host: null, only: null);

class Filter {
  const Filter({
    this.text = '',
    this.methods = const {},
    this.statuses = const {},
    this.operations = const {},
  });

  /// Part of the address, name or GraphQL operation.
  final String text;
  final Set<String> methods;

  /// The first digit of the status, or 0 for no answer.
  final Set<int> statuses;
  final Set<String> operations;

  bool get isEmpty => text.isEmpty && choices == 0;

  int get choices => methods.length + statuses.length + operations.length;

  bool matches(Entry entry) =>
      (text.isEmpty || entry._searchText.contains(text)) &&
      (methods.isEmpty || methods.contains(entry.method)) &&
      (statuses.isEmpty || statuses.contains((entry.status ?? 0) ~/ 100)) &&
      (operations.isEmpty || operations.contains(entry.operation));

  Filter copyWith({
    String? text,
    Set<String>? methods,
    Set<int>? statuses,
    Set<String>? operations,
  }) => Filter(
    text: text?.trim().toLowerCase() ?? this.text,
    methods: methods ?? this.methods,
    statuses: statuses ?? this.statuses,
    operations: operations ?? this.operations,
  );
}

/// How a phone can pair, as printed by the command too.
class PairingInfo {
  PairingInfo(Map<String, dynamic> json)
    : isOpen = json['isOpen'] as bool,
      isLocked = json['isLocked'] as bool,
      expiresAt = DateTime.fromMillisecondsSinceEpoch(json['expiresAt'] as int),
      code = json['code'] as String,
      addresses = (json['addresses'] as List).cast(),
      knownPhones = [
        for (final phone in json['known'] as List)
          (
            id: phone['id'] as String,
            name: phone['name'] as String,
            isConnected: phone['isConnected'] as bool,
          ),
      ],
      qrRows = (json['qr'] as List).cast();

  final bool isOpen;
  final bool isLocked;
  final DateTime expiresAt;
  final String code;
  final List<String> addresses;

  /// The phones that connect without a code.
  final List<({String id, String name, bool isConnected})> knownPhones;
  final List<String> qrRows;
}

typedef _Answer = ({String? error, Object? data});

/// Everything the page knows. The viewer command is the owner of the data.
class ViewerModel extends ChangeNotifier {
  ViewerModel(this._backend) {
    _loadSettings();
    _backend.listen(
      onMessage: (text) => onMessage(jsonDecode(text) as Map<String, dynamic>),
      onConnection: _onConnection,
    );
  }

  final Backend _backend;

  /// `null` until the first attempt ended.
  bool? isConnected;
  List<Source> sources = [];
  List<PausedEntry> paused = [];
  PairingInfo? pairing;

  /// All requests, oldest first. [shown] holds the ones for the list.
  final entries = <Entry>[];
  List<Entry> shown = [];
  Entry? selected;

  /// The first of two requests to compare, while the person looks for the
  /// second one.
  Entry? comparing;

  Filter _filter = const Filter();
  Scope _scope = everything;
  final pinnedHosts = <String>{};
  final hiddenHosts = <String>{};
  final _operations = <String, int>{};
  final _onlyCounts = <Only, int>{};

  /// Changes when [shown] became another list, not when it only grew.
  int shownVersion = 0;

  final _waitingForList = <Entry>[];
  bool _isListPaused = false;
  int _lastId = 0;

  final _commands = <String, Completer<_Answer>>{};
  int _lastCommand = 0;

  // What to show -----------------------------------------------------------

  Filter get filter => _filter;

  set filter(Filter filter) {
    _filter = filter;
    _updateShown();
  }

  Scope get scope => _scope;

  set scope(Scope scope) {
    _scope = scope;
    _updateShown();
  }

  /// A hidden domain is only in the list when it is chosen itself.
  bool _isShown(Entry entry) =>
      (_scope.source == null || _scope.source == entry.source) &&
      (_scope.host == null
          ? !hiddenHosts.contains(entry.host)
          : _scope.host == entry.host) &&
      (_scope.only?.matches(entry) ?? true) &&
      _filter.matches(entry);

  void _updateShown() {
    shown = entries.where(_isShown).toList();
    shownVersion++;
    notifyListeners();
  }

  /// Names for the operation filter.
  List<String> get operations => _operations.keys.toList()..sort();

  int countOf(Only only) => _onlyCounts[only] ?? 0;

  /// All domains with the number of their requests, from every phone.
  Map<String, int> get hosts {
    final hosts = <String, int>{};
    for (final source in sources) {
      source.hosts.forEach((host, count) => _count(hosts, host, count));
    }
    return hosts;
  }

  void togglePinned(String host) {
    if (!pinnedHosts.remove(host)) pinnedHosts.add(host);
    hiddenHosts.remove(host);
    _saveSettings();
    _updateShown();
  }

  void toggleHidden(String host) {
    if (!hiddenHosts.remove(host)) hiddenHosts.add(host);
    pinnedHosts.remove(host);
    if (_scope.host == host) _scope = everything;
    _saveSettings();
    _updateShown();
  }

  void _loadSettings() {
    try {
      final settings = jsonDecode(_backend.loadSettings() ?? '{}') as Map;
      pinnedHosts.addAll((settings['pinned'] as List? ?? []).cast());
      hiddenHosts.addAll((settings['hidden'] as List? ?? []).cast());
    } catch (_) {
      // Settings of another version.
    }
  }

  void _saveSettings() => _backend.saveSettings(
    jsonEncode({
      'pinned': pinnedHosts.toList(),
      'hidden': hiddenHosts.toList(),
    }),
  );

  /// New requests are kept aside while the list is paused.
  bool get isListPaused => _isListPaused;

  int get waitingForListCount => _waitingForList.length;

  set isListPaused(bool isPaused) {
    _isListPaused = isPaused;
    if (!isPaused) {
      _waitingForList
        ..forEach(_add)
        ..clear();
    }
    notifyListeners();
  }

  void select(Entry? entry) {
    selected = entry;
    notifyListeners();
  }

  void compare(Entry? entry) {
    comparing = entry;
    notifyListeners();
  }

  /// Moves the selection by [rows], down the list and so to older requests.
  void moveSelection(int rows) {
    if (shown.isEmpty) return;
    final current = selected == null ? -1 : indexInShown(selected!.id);
    final next = current < 0 ? shown.length - 1 : current - rows;
    select(shown[next.clamp(0, shown.length - 1)]);
  }

  /// The place of a request in [shown], or -1.
  int indexInShown(int id) {
    var low = 0, high = shown.length - 1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      if (shown[middle].id == id) return middle;
      if (shown[middle].id < id) {
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    return -1;
  }

  /// When [entry] was sent, by the clock of this computer.
  DateTime startOf(Entry entry) => switch (sourceOf(entry)?.clockOffset) {
    final offset? when offset != Duration.zero => entry.sentAt.add(offset),
    _ => entry.sentAt,
  };

  /// A request arrives as soon as it is answered, so a new one tells how far
  /// the clock of its phone is off. One that had to wait for the connection
  /// seems too late, so only an earlier time replaces what is known.
  void _checkClock(Entry entry) {
    final source = sourceOf(entry);
    if (source == null || !source.isPhone) return;
    final end = entry.sentAt.add(Duration(milliseconds: entry.duration ?? 0));
    final offset = DateTime.now().difference(end);
    const tolerance = Duration(seconds: 2);
    final isFirst = source.count == 0;
    if (source.clockOffset - offset > tolerance ||
        isFirst && offset > tolerance) {
      source.clockOffset = offset;
      shownVersion++;
    }
  }

  Entry? entryWithId(int? id) =>
      entries.where((entry) => entry.id == id).firstOrNull;

  Source? sourceOf(Entry entry) => _sourceWithId(entry.source);

  Source? _sourceWithId(String id) {
    for (final source in sources) {
      if (source.id == id) return source;
    }
    return null;
  }

  /// Why [entry] can not be sent again now, or `null` when it can.
  String? whyNotSend(Entry entry) {
    final source = sourceOf(entry);
    return switch (entry.viewOnly) {
      'manual' =>
        'View only: the app added this request itself, so it can not be '
            'controlled from here.',
      'websocket' => 'View only: a WebSocket message can not be sent again.',
      'stream' || 'upload' =>
        'View only: the body was a stream or a file, which the app can send '
            'only once.',
      'session' => 'View only: this request comes from a file.',
      _ when source == null || !source.isPhone =>
        'The phone of this request is not connected.',
      _ => whyNotControl(source),
    };
  }

  /// Why the phone [source] does nothing for this page now, or `null`.
  String? whyNotControl(Source source) => !source.isOnline
      ? '${source.name} is offline.'
      : !source.control
      ? 'Turn on "Control from computer" on ${source.name} first.'
      : null;

  // Actions ----------------------------------------------------------------

  void clear() {
    selected = null;
    comparing = null;
    _waitingForList.clear();
    _send({'t': 'clear'});
  }

  void newCode() => _send({'t': 'newCode'});

  void forgetPhone(String id) => _send({'t': 'forgetPhone', 'phone': id});

  void removePhone(Source source) =>
      _send({'t': 'removePhone', 'source': source.id});

  void setPause(Source source, Map<String, dynamic> settings) =>
      _send({'t': 'pause', 'source': source.id, 'settings': settings});

  /// Gives the person more time to edit [entry].
  void hold(PausedEntry entry) => _send({'t': 'hold', 'key': entry.key});

  /// Lets [entry] continue. [edits] holds JSON text for each changed part.
  /// Returns an error, or `null`.
  Future<String?> resume(
    PausedEntry entry, [
    Map<String, String> edits = const {},
  ]) => _command({'t': 'resume', 'key': entry.key, 'edits': edits});

  /// Sends [entry] again from its phone. Returns an error, or `null`.
  Future<String?> sendAgain(
    Entry entry, [
    Map<String, String> edits = const {},
  ]) => _command({'t': 'send', 'id': entry.id, 'edits': edits});

  /// Gives [source] these rules, of which the ones in [active] are on. Returns
  /// an error, or `null`.
  Future<String?> setRules(
    Source source,
    List<Rule> rules,
    Set<String> active,
  ) => _command({
    't': 'rules',
    'source': source.id,
    'items': [
      for (final rule in rules)
        {...rule.json, 'isOn': active.contains(rule.id)},
    ],
  });

  /// What another server would get from [entry], without values.
  Future<({String? error, Object? data})> previewRedirect(
    Entry entry,
    Rule rule,
  ) => _ask({'t': 'preview', 'id': entry.id, 'rule': rule.json});

  /// The JSON text of headers, query parameters, request body, GraphQL
  /// variables, response headers and response body.
  Future<List<String>> loadParts(Entry entry) async {
    final text = await _backend.get(
      entry is PausedEntry ? 'paused/${entry.key}' : 'requests/${entry.id}',
    );
    return text.split('\n');
  }

  void saveSession() => _backend.saveSession();

  Future<String?> openSession() => _backend.openSession();

  Future<String?> openText() => _backend.openText();

  void saveText(String fileName, String text) =>
      _backend.saveText(fileName, text);

  void _send(Map<String, dynamic> message) =>
      _backend.send(jsonEncode(message));

  Future<String?> _command(Map<String, dynamic> message) async =>
      (await _ask(message)).error;

  Future<_Answer> _ask(Map<String, dynamic> message) {
    if (isConnected != true) return Future.value(_stopped);
    final id = '${++_lastCommand}';
    final answer = _commands[id] = Completer();
    _send({...message, 'command': id});
    return answer.future;
  }

  static const _stopped = (
    error: 'The viewer command is not running.',
    data: null,
  );

  // Messages ---------------------------------------------------------------

  void _onConnection(bool isConnected) {
    this.isConnected = isConnected;
    if (!isConnected) {
      for (final answer in _commands.values) {
        answer.complete(_stopped);
      }
      _commands.clear();
      paused = [];
    }
    notifyListeners();
  }

  @visibleForTesting
  void onMessage(Map<String, dynamic> message) {
    Iterable<Map<String, dynamic>> items() =>
        (message['items'] as List).cast<Map<String, dynamic>>();

    switch (message['t']) {
      case 'sources':
        _updateSources(items());
      case 'pairing':
        pairing = PairingInfo(message);
      case 'paused':
        paused = [for (final item in items()) PausedEntry(item)];
      case 'all':
        _lastId = 0;
        _waitingForList.clear();
        entries.clear();
        shown = [];
        shownVersion++;
        _operations.clear();
        _onlyCounts.clear();
        for (final source in sources) {
          source
            ..hosts.clear()
            ..count = 0;
        }
        items().map(Entry.new).forEach(_add);
      case 'entries':
        for (final item in items()) {
          final entry = Entry(item);
          if (entry.id <= _lastId) continue;
          _lastId = entry.id;
          _checkClock(entry);
          if (_isListPaused) {
            _waitingForList.add(entry);
          } else {
            _add(entry);
          }
        }
      case 'removed':
        _remove((message['ids'] as List).toSet());
      case 'rules':
        _sourceWithId(message['source'] as String)?.rules = [
          for (final item in items()) Rule(item),
        ];
      case 'result':
        _commands.remove(message['command'])?.complete((
          error: message['error'] as String?,
          data: message['data'],
        ));
    }
    notifyListeners();
  }

  void _updateSources(Iterable<Map<String, dynamic>> items) {
    final known = {for (final source in sources) source.id: source};
    sources = [
      for (final item in items)
        (known[item['id']] ?? Source(item['id'] as String)).._update(item),
    ];
    if (_scope.source != null && _sourceWithId(_scope.source!) == null) {
      _scope = everything;
      _updateShown();
    }
  }

  void _add(Entry entry) {
    if (entry.id > _lastId) _lastId = entry.id;
    entries.add(entry);
    if (_isShown(entry)) shown.add(entry);
    _countEntry(entry, 1);
  }

  void _countEntry(Entry entry, int change) {
    if (entry.operation case final operation?) {
      _count(_operations, operation, change);
    }
    for (final only in Only.values) {
      if (only.matches(entry)) _count(_onlyCounts, only, change);
    }
    final source = sourceOf(entry);
    if (source == null) return;
    source.count += change;
    _count(source.hosts, entry.host, change);
  }

  void _remove(Set<Object?> ids) {
    bool isRemoved(Entry entry) => ids.contains(entry.id);
    _waitingForList.removeWhere(isRemoved);
    for (final entry in entries.where(isRemoved)) {
      _countEntry(entry, -1);
    }
    entries.removeWhere(isRemoved);
    shown.removeWhere(isRemoved);
    shownVersion++;
  }

  static void _count<K>(Map<K, int> counts, K key, int change) {
    final count = (counts[key] ?? 0) + change;
    if (count > 0) {
      counts[key] = count;
    } else {
      counts.remove(key);
    }
  }
}
