import 'dart:convert';

import 'package:requests_inspector_plus/src/live_viewer/rule_match.dart';

import 'lines.dart';
import 'model.dart';

enum RuleType {
  fake('Fake the response', 'Stop faking', 'Faking'),
  redirect('Redirect to a server', 'Stop redirecting', 'Redirecting'),
  slow('Slow down', 'Stop slowing down', 'Slowing down');

  const RuleType(this.title, this.stop, this.doing);

  final String title;
  final String stop;
  final String doing;
}

/// Changes what happens to some requests of one phone. [json] is what the phone
/// reads and what a file holds.
class Rule {
  Rule(this.json)
    : id = json['id'] as String,
      type = RuleType.values.byName(json['type'] as String),
      match = RuleMatch(json['match'] as Map<String, dynamic>);

  /// For requests like [entry], whose [parts] fill in the response.
  factory Rule.from(RuleType type, {Entry? entry, List<String>? parts}) =>
      Rule({
        'id': _newId(),
        'type': type.name,
        'match': {
          'method': ?entry?.method,
          'address': ?entry?.url,
          if (entry?.operation case final name? when name.isNotEmpty)
            'operation': name,
        },
        ...switch (type) {
          RuleType.fake => {
            'status': switch (entry?.status) {
              null || 0 => 200,
              final status => status,
            },
            'headers': parts == null
                ? {'content-type': 'application/json'}
                : _headersToFake(parts[4]),
            'body': parts == null || entry!.cut.contains('responseBody')
                ? ''
                : _textOf(parts[5]),
          },
          RuleType.redirect => {'to': ''},
          RuleType.slow => {'delay': 2000},
        },
      });

  final Map<String, dynamic> json;
  final String id;
  final RuleType type;
  final RuleMatch match;

  /// Whether a captured request is one this rule is for.
  bool matches(Entry entry) => match.matches(
    method: entry.method,
    url: entry.url,
    query: entry.query,
    operation: entry.operation,
  );

  bool hasSameMatch(Rule other) =>
      match.method == other.match.method &&
      match.address == other.match.address &&
      match.operation == other.match.operation;

  /// "GET /orders", without the server to keep it short.
  String get target => match.isForAll
      ? 'all requests'
      : [
          ?match.method,
          if (match.address case final address?)
            address.replaceFirst(RegExp('^https?://[^/*]+(?=/)'), ''),
          if (match.operation case final name?) '“$name”',
        ].join(' ');

  /// "Faking GET /orders".
  String get summary => [
    '${type.doing} $target',
    if (type == RuleType.redirect) 'to ${json['to']}',
  ].join(' ');

  static int _lastId = 0;

  static String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${++_lastId}';

  /// These belong to the connection or the moment of the real answer.
  static const _notToFake = {
    'set-cookie',
    'content-length',
    'content-encoding',
    'transfer-encoding',
    'connection',
    'date',
  };

  static Map<String, dynamic> _headersToFake(String json) => {
    if (jsonDecode(json) case final Map<String, dynamic> headers)
      for (final MapEntry(:key, :value) in headers.entries)
        if (!_notToFake.contains(key.toLowerCase())) key: value,
  };

  /// A body as text. JSON is written over several lines, so that it can be
  /// changed.
  static String _textOf(String json) => json == 'null'
      ? ''
      : json.startsWith('"')
      ? jsonDecode(json) as String
      : json.length > maxEditableLength
      ? json
      : Lines.json(json).format();
}

/// A text field gets slow with more.
const maxEditableLength = 200000;

const _fileKey = 'requests_inspector_rules';

String writeRules(List<Rule> rules) =>
    const JsonEncoder.withIndent('  ').convert({
      _fileKey: 1,
      'rules': [for (final rule in rules) rule.json],
    });

/// Throws a [FormatException] when [text] is not a file of [writeRules]. The
/// phone checks the rest of a rule when it is turned on.
List<Rule> readRules(String text) {
  try {
    final file = jsonDecode(text) as Map<String, dynamic>;
    if (file[_fileKey] == 1) {
      return [
        for (final rule in file['rules'] as List)
          Rule({...rule as Map<String, dynamic>, 'id': Rule._newId()}),
      ];
    }
  } catch (_) {
    // Said below.
  }
  throw const FormatException('This is not a file with rules of the viewer.');
}
