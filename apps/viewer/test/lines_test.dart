import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer/src/export.dart';
import 'package:viewer/src/lines.dart';
import 'package:viewer/src/model.dart';

void main() {
  List<String> all(Lines lines, [Set<int> folded = const {}]) => [
    for (final i
        in lines.visible(folded) ?? List.generate(lines.length, (i) => i))
      '${'  ' * lines.depthOf(i)}${lines.textOf(i)}',
  ];

  test('formats JSON like an encoder with indent', () {
    final value = {
      'a': 1,
      'text': 'with "quotes", {braces}, \\ and\nlines: 🙂',
      'empty': {'map': {}, 'list': []},
      'list': [
        1,
        [true, null],
        {'b': -1.5e10},
      ],
    };
    final pretty = const JsonEncoder.withIndent('  ').convert(value);
    expect(Lines.json(jsonEncode(value)).format(), pretty);
    // White space in the source makes no difference.
    expect(Lines.json(pretty).format(), pretty);
    for (final text in ['1', 'null', '"a"', '[]', '{}']) {
      expect(Lines.json(text).format(), text);
    }
  });

  test('keeps large numbers exact', () {
    const json = '{"id":12345678901234567890123,"price":1.10}';
    expect(Lines.json(json).textOf(1), '"id":12345678901234567890123,');
    expect(decodeExactly(json), {
      'id': '12345678901234567890123',
      'price': '1.10',
    });
    expect(decodeExactly(r'{"a\"1":"2, 3","b":[4]}'), {
      'a"1': '2, 3',
      'b': ['4'],
    });
  });

  test('folds blocks and finds lines', () {
    final lines = Lines.json('{"a":{"b":[1,2],"c":3},"d":4}');
    expect(all(lines), [
      '{',
      '  "a":{',
      '    "b":[',
      '      1,',
      '      2',
      '    ],',
      '    "c":3',
      '  },',
      '  "d":4',
      '}',
    ]);
    expect(all(lines, {1}), ['{', '  "a":{', '  "d":4', '}']);
    expect(lines.countChildren(0), 2);
    expect(lines.countChildren(1), 2);
    expect(lines.innerBlocks, {1, 2});
    expect(lines.lineAt(lines.text.indexOf('"c"')), 6);
    expect(lines.lineAt(0), 0);
  });

  test('a text keeps its lines', () {
    final plain = Lines.plain('a\nx${'🙂' * 1500}\n\nb');
    expect(plain.length, 4);
    expect(plain.format(), plain.text);
  });

  test('knows which blocks are lists or inside one', () {
    final lines = Lines.json(
      '{"user":{"tags":["a"]},"orders":[{"id":1,"items":[]}],"none":[]}',
    );
    expect(all(lines, lines.listBlocks), [
      '{',
      '  "user":{',
      '    "tags":[',
      '  },',
      '  "orders":[',
      '  "none":[]',
      '}',
    ]);
  });

  test('formats a GraphQL document', () {
    final lines = Lines.graphql(
      r'query Get($id: ID!) { user(id: $id) { name ... on Admin { role } } }',
    );
    expect(lines.format(), r'''
query Get($id: ID!) {
  user(id: $id) {
    name
    ... on Admin {
      role
    }
  }
}''');
    expect(all(lines, {1}), [
      r'query Get($id: ID!) {',
      r'  user(id: $id) {',
      '}',
    ]);
  });

  test('broken text never makes the scanner fail or loop', () {
    const text = r'{"a":[1,{"b":"c\"d"},[]],"e":"\\"}';
    for (var end = 0; end <= text.length; end++) {
      Lines.json(text.substring(0, end)).format();
      Lines.json(text.substring(end)).format();
    }
  });

  group('export', () {
    final entry = Entry({
      'id': 1,
      'source': 'phone-1',
      'method': 'POST',
      'url': 'https://example.com/users',
      'query': '',
      'hasErrors': false,
      'name': '',
      'operation': null,
      'status': 200,
      'duration': 12,
      'sentAt': 0,
      'requestSize': 0,
      'responseSize': 0,
      'viewOnly': null,
      'labels': ['Faked'],
      'cut': <String>[],
    });

    test('cURL and HAR keep large numbers and quotes', () {
      final parts = [
        '{"content-type":"application/json"}',
        '{"page":12345678901234567890,"q":"a b&c"}',
        '{"id":12345678901234567890,"name":"it\'s"}',
        'null',
        '{"x-a":["1","2"]}',
        '{"id":12345678901234567890}',
      ];
      expect(
        curlOf(entry, parts),
        "curl -X POST 'https://example.com/users?page=12345678901234567890"
        "&q=a+b%26c' -H 'content-type: application/json' "
        "--data-raw '{\"id\":12345678901234567890,\"name\":\"it'\\''s\"}' "
        '-L -k ',
      );
      final har = jsonDecode(harOf([detailsOf(entry, parts)]));
      final exchange = har['log']['entries'][0];
      expect(exchange['request']['postData'], {
        'mimeType': 'application/json',
        'text': parts[2],
      });
      expect(exchange['response']['content']['mimeType'], 'application/json');
      expect(exchange['response']['content']['text'], parts[5]);
      expect(exchange['response']['headers'], [
        {'name': 'x-a', 'value': '1, 2'},
      ]);
      expect(exchange['comment'], contains('Faked'));
      expect(exchange['time'], 12);
      expect(
        fullAddress(entry.url, parts[1]),
        'https://example.com/users?page=12345678901234567890&q=a+b%26c',
      );
    });

    test('form data and form fields become arguments', () {
      expect(
        curlOf(entry, [
          'null',
          'null',
          r'{"$formData":{"fields":[["a","@/etc/passwd"]],'
              r'"files":[["file","a.txt",3]]}}',
          'null',
          'null',
          'null',
        ]),
        "curl -X POST 'https://example.com/users' "
        "--form-string 'a=@/etc/passwd' -F 'file=@a.txt' -L -k ",
      );
      expect(
        curlOf(entry, [
          '{"Content-Type":"application/x-www-form-urlencoded"}',
          'null',
          '{"id":12345678901234567890}',
          'null',
          'null',
          'null',
        ]),
        contains("--data-raw 'id=12345678901234567890'"),
      );
    });
  });
}
