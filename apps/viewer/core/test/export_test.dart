import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_core/export.dart';

/// What the Dart code makes of the inputs in `tests/fixtures`, in the VM as on
/// the phone. `tests/unit/dart.test.ts` checks the compiled code and the
/// TypeScript against the same files.
///
/// `flutter test --dart-define=WRITE_FIXTURES=true test/export_test.dart`
/// writes the expected files instead of checking them.
void main() {
  const write = bool.fromEnvironment('WRITE_FIXTURES');
  final fixtures = Directory('../tests/fixtures');
  String read(String name) => File('${fixtures.path}/$name').readAsStringSync();
  final requests = [
    for (final request in jsonDecode(read('requests.json')) as List)
      (
        name: request['name'] as String,
        summary: request['summary'] as Map<String, dynamic>,
        parts: (request['parts'] as List).cast<String>(),
      ),
  ];
  final inputs = (jsonDecode(read('json.json')) as List).cast<String>();

  final results = {
    for (final (:name, :summary, :parts) in requests)
      name: {
        'curl': _curl(summary, parts.join('\n')),
        'address': addressOf(summary['url'] as String, parts[1]),
        'document': documentOf(parts[2]),
        'form': _form(parts[2]),
      },
  };
  final har = harOf([
    for (final request in requests)
      detailsOf(request.summary, request.parts.join('\n')),
  ]);
  final json = {
    for (final input in inputs)
      input: {
        'exactly': jsonEncode(decodeExactly(input)),
        'formatted': _formatted(input),
      },
  };

  if (write) {
    void save(String name, String text) =>
        File('${fixtures.path}/$name').writeAsStringSync('$text\n');
    save('requests.expected.json', _pretty(results));
    save('requests.har', har);
    save('json.expected.json', _pretty(json));
  }

  group('the expected files hold what the Dart code gives', () {
    test('for requests', () {
      final expected = jsonDecode(read('requests.expected.json')) as Map;
      expect(expected.keys, results.keys);
      for (final MapEntry(:key, :value) in results.entries) {
        expect(expected[key], value, reason: key);
      }
      expect(read('requests.har'), '$har\n');
    });

    test('for JSON', () {
      final expected = jsonDecode(read('json.expected.json')) as Map;
      expect(expected.keys, json.keys);
      for (final MapEntry(:key, :value) in json.entries) {
        expect(expected[key], value, reason: key);
      }
    });
  });

  group('the results make sense', () {
    Map<String, dynamic> of(String name) => results[name]!;
    final exchanges = jsonDecode(har)['log']['entries'] as List;
    Map<String, dynamic> exchangeOf(String name) =>
        exchanges[requests.indexWhere((request) => request.name == name)];

    test('cURL and HAR keep large numbers and quotes', () {
      const name = 'POST JSON as in the old test';
      expect(
        of(name)['curl'],
        "curl -X POST 'https://example.com/users?page=12345678901234567890"
        "&q=a+b%26c' -H 'content-type: application/json' "
        "--data-raw '{\"id\":12345678901234567890,\"name\":\"it'\\''s\"}' "
        '-L -k ',
      );
      expect(
        of(name)['address'],
        'https://example.com/users?page=12345678901234567890&q=a+b%26c',
      );
      final exchange = exchangeOf(name);
      expect(exchange['request']['postData'], {
        'mimeType': 'application/json',
        'text': '{"id":12345678901234567890,"name":"it\'s"}',
      });
      expect(exchange['response']['content']['mimeType'], 'application/json');
      expect(
        exchange['response']['content']['text'],
        '{"id":12345678901234567890}',
      );
      expect(exchange['response']['headers'], [
        {'name': 'x-a', 'value': '1, 2'},
      ]);
      expect(exchange['comment'], contains('Faked'));
      expect(exchange['time'], 12);
    });

    test('form data and form fields become arguments', () {
      expect(
        of('Form data with files')['curl'],
        allOf(
          contains("--form-string 'a=@/etc/passwd'"),
          contains("-F 'file=@\"a.txt\"'"),
        ),
      );
      expect(of('Form data with files')['form'], {
        'fields': [
          ['a', '@/etc/passwd'],
          ['note', "it's"],
        ],
        'files': [
          ['file', 'a.txt', 3],
          ['photo', null, 12],
        ],
      });
      expect(
        of('Form fields')['curl'],
        contains(
          "--data-raw 'id=12345678901234567890&q=a+b%26c&ids=1&ids=2&n'",
        ),
      );
    });

    test('numbers stay as they were written', () {
      expect(
        of('POST JSON with numbers at the edges')['address'],
        'https://example.com/measure'
        '?tiny=0.1e400&negative=-0&small=1E-7&exp=-2.5e%2B3',
      );
      expect(json[r'{"id":12345678901234567890123,"price":1.10}'], {
        'exactly': '{"id":"12345678901234567890123","price":"1.10"}',
        'formatted': '{\n  "id": 12345678901234567890123,\n  "price": 1.10\n}',
      });
    });

    test('a GraphQL document has one field on each line', () {
      expect(
        of('GraphQL with variables in the body')['document'],
        'query GetUser(\$id: ID!) {\nuser(id: \$id) {\nname\n'
        '... on Admin {\nrole\n}\n}\n}',
      );
      expect(of('Text body')['document'], isNull);
    });

    test('a GraphQL document that was sent as it is stays so', () {
      const name = 'GraphQL document that was sent as it is';
      const document = 'query GetUser { user { name } }';
      expect(of(name)['curl'], contains("--data-raw '$document'"));
      expect(exchangeOf(name)['request']['postData']['text'], document);
    });

    test('a WebSocket message has no cURL, but is in the HAR', () {
      expect(of('WebSocket')['curl'], isNull);
      expect(exchangeOf('WebSocket')['request']['method'], 'WS');
    });

    test('a cut part stays the text that came', () {
      final exchange = exchangeOf('Cut parts');
      expect(
        exchange['response']['content']['text'],
        '[{"a":12345678901234567890},{"b"',
      );
      expect(
        of('Cut parts')['curl'],
        contains(r'''--data-raw '{"items":[{"id":1},{"id"' '''),
      );
    });

    test('form fields are form fields in the HAR', () {
      expect(exchangeOf('Form fields')['request']['postData'], {
        'mimeType': 'application/x-www-form-urlencoded',
        'params': [
          {'name': 'id', 'value': '12345678901234567890'},
          {'name': 'q', 'value': 'a b&c'},
          {'name': 'ids', 'value': '1'},
          {'name': 'ids', 'value': '2'},
          {'name': 'n', 'value': ''},
        ],
      });
    });

    test('the variables of a GraphQL document keep large numbers', () {
      const name = 'GraphQL document with large numbers in the variables';
      const variables = '"variables":{"id":12345678901234567890,"ratio":1.0}';
      expect(of(name)['curl'], contains(variables));
      expect(
        exchangeOf(name)['request']['postData']['text'],
        contains(variables),
      );
    });
  });
}

String? _curl(Map<String, dynamic> summary, String parts) {
  try {
    return curlOf(summary, parts);
  } on Exception {
    return null;
  }
}

/// The same as `form` in `web/core.dart`.
Map<String, dynamic>? _form(String part) {
  final form = formOf(part);
  if (form == null) return null;
  return {
    'fields': [
      for (final field in form.fields) [field.key, field.value],
    ],
    'files': [
      for (final file in form.files)
        [file.key, file.value.filename, file.value.length],
    ],
  };
}

/// [json] as the encoder of Dart writes it with an indent, but with every
/// string and number as it was written, as the viewer shows it.
String _formatted(String json) {
  final tokens = <String>[];
  final marked = json.replaceAllMapped(
    RegExp(r'"(?:[^"\\]|\\.)*"|-?\d[\d.eE+-]*'),
    (match) => '"\\u0000${(tokens..add(match[0]!)).length - 1}"',
  );
  return const JsonEncoder.withIndent('  ')
      .convert(jsonDecode(marked))
      .replaceAllMapped(
        RegExp(r'"\\u0000(\d+)"'),
        (match) => tokens[int.parse(match[1]!)],
      );
}

String _pretty(Object value) =>
    const JsonEncoder.withIndent('  ').convert(value);
