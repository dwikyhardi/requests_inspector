import 'dart:convert';
import 'dart:io' show ZLibDecoder;
import 'dart:typed_data';

/// The parts of a request, one line of JSON each. See `wire.dart` in
/// requests_inspector_plus.
const wireParts = [
  'headers',
  'queryParameters',
  'requestBody',
  'graphqlRequestVars',
  'responseHeaders',
  'responseBody',
];

const _lineBreak = 10;

/// One captured request. [parts] stays encoded: the viewer only passes it on.
class Entry {
  Entry({
    required this.id,
    required this.source,
    required this.summary,
    required this.parts,
    this.number,
    this.appRun,
  });

  final int id;

  /// The id of the phone or opened session it belongs to.
  final String source;

  /// Has `onPhone` while the large parts it names are still on the phone.
  final Map<String, dynamic> summary;

  /// A part left on the phone is `null` here.
  Uint8List parts;

  /// How the phone knows this request. `null` in an opened session.
  final int? number;
  final String? appRun;

  Map<String, dynamic> toJson() => {'id': id, 'source': source, ...summary};
}

/// The largest frame the phone makes, with room to spare: six parts of 10 MB.
const _maxFrameBytes = 100 * 1024 * 1024;

/// The frame itself, also when the phone packed it with zlib. Only a frame with
/// the first byte 0 is packed: JSON never starts with it.
Uint8List unpackFrame(Uint8List frame) {
  if (frame.isEmpty || frame[0] != 0) return frame;
  final unpacked = BytesBuilder();
  final sink = ZLibDecoder().startChunkedConversion(
    _LimitedSink(unpacked, _maxFrameBytes),
  );
  sink
    ..add(Uint8List.sublistView(frame, 1))
    ..close();
  return unpacked.takeBytes();
}

/// Stops a small packed frame that unpacks to too much.
class _LimitedSink implements Sink<List<int>> {
  _LimitedSink(this._bytes, this._limit);

  final BytesBuilder _bytes;
  final int _limit;

  @override
  void add(List<int> chunk) {
    if (_bytes.length + chunk.length > _limit) {
      throw const FormatException('The frame is too large');
    }
    _bytes.add(chunk);
  }

  @override
  void close() {}
}

/// Splits a frame in its JSON header and the encoded parts.
(Map<String, dynamic>, Uint8List) splitFrame(Uint8List frame) {
  final end = frame.indexOf(_lineBreak);
  if (end < 0) throw const FormatException('No header');
  final parts = Uint8List.sublistView(frame, end + 1);
  if (_countLines(parts) != wireParts.length) {
    throw const FormatException('Unexpected number of parts');
  }
  return (
    jsonDecode(utf8.decode(Uint8List.sublistView(frame, 0, end)))
        as Map<String, dynamic>,
    parts,
  );
}

int _countLines(Uint8List bytes) {
  var count = 1;
  for (
    var i = bytes.indexOf(_lineBreak);
    i >= 0;
    i = bytes.indexOf(_lineBreak, i + 1)
  ) {
    count++;
  }
  return count;
}

/// Why a request can only be viewed: the app added it itself, it is a WebSocket
/// message, its body can be read only once, or it comes from a file.
const _viewOnly = {'manual', 'websocket', 'stream', 'upload', 'session'};

/// Keeps only known fields of a summary that came from outside, with the types
/// the page expects.
Map<String, dynamic> cleanSummary(Map<String, dynamic> summary) => {
  for (final key in ['method', 'url', 'query', 'name'])
    key: summary[key] is String ? summary[key] : '',
  'operation': summary['operation'] is String ? summary['operation'] : null,
  for (final key in ['status', 'duration'])
    key: summary[key] is int ? summary[key] : null,
  for (final key in ['sentAt', 'requestSize', 'responseSize'])
    key: summary[key] is int ? summary[key] : 0,
  'viewOnly': _viewOnly.contains(summary['viewOnly'])
      ? summary['viewOnly']
      : null,
  'hasErrors': summary['hasErrors'] == true,
  'labels': [
    if (summary['labels'] case final List labels)
      for (final label in labels.take(10))
        if (label is String)
          label.length > 200 ? label.substring(0, 200) : label,
  ],
  'cut': [
    if (summary['cut'] case final List cut)
      for (final part in cut)
        if (wireParts.contains(part)) part,
  ],
  if (summary['onPhone'] case final List onPhone
      when onPhone.any(wireParts.contains))
    'onPhone': [
      for (final part in onPhone)
        if (wireParts.contains(part)) part,
    ],
};

/// Everything captured, in memory only.
class Store {
  Store({this.maxEntries = 20000, this.maxBytes = 512 * 1024 * 1024});

  final int maxEntries;
  final int maxBytes;

  // Insertion order is age order.
  final _entries = <int, Entry>{};
  int _bytes = 0;
  int _lastId = 0;

  Iterable<Entry> get entries => _entries.values;

  Entry? operator [](Object? id) => _entries[id];

  int nextId() => ++_lastId;

  /// Adds [entry] and returns the ids of old ones that had to make room.
  List<int> add(Entry entry) {
    _entries[entry.id] = entry;
    _bytes += entry.parts.length;
    final removed = <int>[];
    while (_entries.length > maxEntries ||
        _bytes > maxBytes && _entries.length > 1) {
      final oldest = _entries.keys.first;
      _remove(oldest);
      removed.add(oldest);
    }
    return removed;
  }

  /// Puts in all parts of [entry], once the phone sent them.
  // shortcut: the next add makes room, when the body pushed the total over.
  void replaceParts(Entry entry, Uint8List parts) {
    if (_entries[entry.id] != entry) return;
    _bytes += parts.length - entry.parts.length;
    entry.parts = parts;
  }

  void removeWhere(bool Function(Entry entry) test) {
    for (final entry in _entries.values.where(test).toList()) {
      _remove(entry.id);
    }
  }

  void _remove(int id) {
    final entry = _entries.remove(id);
    if (entry != null) _bytes -= entry.parts.length;
  }
}

/// A session file is a line of JSON that describes it, then one line of JSON
/// for each request.
class SessionFile {
  static const _format = 'requests_inspector_session';
  static const _version = 1;

  static Iterable<List<int>> write(
    Iterable<Entry> entries,
    String Function(String source) nameOf,
  ) sync* {
    yield utf8.encode(
      '${jsonEncode({'format': _format, 'version': _version, 'savedAt': DateTime.now().toUtc().toIso8601String()})}\n',
    );
    for (final entry in entries) {
      final head = jsonEncode({
        'id': entry.id,
        'source': nameOf(entry.source),
        'summary': entry.summary,
      });
      yield utf8.encode(head.substring(0, head.length - 1));
      var start = 0;
      for (final part in wireParts) {
        var end = entry.parts.indexOf(_lineBreak, start);
        if (end < 0) end = entry.parts.length;
        yield utf8.encode(',"$part":');
        yield Uint8List.sublistView(entry.parts, start, end);
        start = end + 1;
      }
      yield const [125, _lineBreak]; // }
    }
  }

  /// Reads a session. Throws a [FormatException] when [lines] is not one.
  ///
  /// The ids are the ones of the viewer that saved it.
  static Stream<
    ({
      Object? id,
      Object? againOf,
      String source,
      Map<String, dynamic> summary,
      Uint8List parts,
    })
  >
  read(Stream<String> lines) async* {
    var isFirst = true;
    await for (final line in lines) {
      if (line.trim().isEmpty) continue;
      final json = jsonDecode(line);
      if (json is! Map<String, dynamic>) {
        throw const FormatException('Not a session file');
      }
      if (isFirst) {
        if (json['format'] != _format || json['version'] != _version) {
          throw const FormatException('Not a session file');
        }
        isFirst = false;
        continue;
      }
      final summary = json['summary'];
      if (summary is! Map<String, dynamic>) {
        throw const FormatException('A request has no summary');
      }
      yield (
        id: json['id'],
        againOf: summary['againOf'],
        source: json['source'] is String ? json['source'] as String : '',
        // Nothing in a file can be sent again: no phone knows it.
        summary: {...cleanSummary(summary), 'viewOnly': 'session'},
        parts: utf8.encode(
          [for (final part in wireParts) jsonEncode(json[part])].join('\n'),
        ),
      );
    }
    if (isFirst) throw const FormatException('The file is empty');
  }
}
