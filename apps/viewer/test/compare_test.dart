import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer/src/compare.dart';
import 'package:viewer/src/model.dart';

void main() {
  Future<List<String>> differences(String a, String b, {String? except}) async {
    final section = await compareJson('Body', a, b, except: except);
    return [
      for (final (:path, :first, :second) in section.differences)
        '$path: $first | $second',
    ];
  }

  test('ignores the order of keys and the way it is written', () async {
    expect(
      await differences(
        r'{"a":1,"b":{"c":[1,2],"d":"é"},"e":{}}',
        '{ "e": {}, "b": {"d": "\\u00e9", "c": [ 1, 2 ]},\n "a": 1 }',
      ),
      isEmpty,
    );
  });

  test('tells where values differ, exactly', () async {
    expect(
      await differences(
        '{"id":12345678901234567,"a":{"b":[{"c":"x"},{"c":"y"}]},"old":null}',
        '{"id":12345678901234568,"a":{"b":[{"c":"x"},{"c":"z"}]},"new":[1]}',
      ),
      [
        'id: 12345678901234567 | 12345678901234568',
        'a.b[1].c: "y" | "z"',
        'old: null | null',
        'new: null | [1]',
      ],
    );
    // Another kind of value is one difference.
    expect(await differences('{"a":{"b":1}}', '{"a":[1]}'), [
      'a: {"b":1} | [1]',
    ]);
    expect(await differences('null', '{"a":1}'), [': null | {"a":1}']);
    expect(await differences('[]', '[1,2]'), [
      '[0]: null | 1',
      '[1]: null | 2',
    ]);
  });

  test('an item that was added does not move all the others', () async {
    expect(
      await differences(
        '[{"id":1},{"id":2},{"id":3}]',
        '[{"id":1},{"id":9},{"id":2},{"id":3}]',
      ),
      ['[1]: null | {"id":9}'],
    );
    expect(await differences('[1,2,3,4]', '[1,9,3,8]'), [
      '[1]: 2 | 9',
      '[3]: 4 | 8',
    ]);
  });

  test('can leave out one field', () async {
    expect(
      await differences(
        '{"query":"a","variables":{"x":1}}',
        '{"query":"a","variables":{"x":2}}',
        except: 'variables',
      ),
      isEmpty,
    );
  });

  test('shows only the part of a long text that differs', () async {
    final start = 'a' * 1000, end = 'z' * 1000;
    final [line] = await differences(
      jsonEncode('${start}one$end'),
      jsonEncode('${start}second$end'),
    );
    expect(line.length, lessThan(300));
    expect(line, contains('aaone'));
    expect(line, contains('aasecondzz'));
    // An added part.
    final [added] = await differences(
      jsonEncode(start + end),
      jsonEncode('${start}more$end'),
    );
    expect(added, contains('aamorezz'));
  });

  test('compares everything about two requests', () async {
    Entry entry(String url, int status) => Entry({
      'id': 1,
      'source': 'a',
      'method': 'POST',
      'url': url,
      'query': '',
      'name': '',
      'operation': 'GetUser',
      'status': status,
      'duration': 1,
      'hasErrors': false,
      'sentAt': 0,
      'requestSize': 0,
      'responseSize': 0,
      'labels': <String>[],
      'cut': <String>[],
    });
    final sections = await compareEntries(
      entry('https://one.example/a', 200),
      [
        '{"Accept":"*/*","x-a":"1"}',
        'null',
        '{"query":"q","variables":{"id":1}}',
        '{"id":1}',
        '{"content-type":["text/plain"]}',
        '"same"',
      ],
      entry('https://two.example/a', 404),
      [
        '{"accept":"*/*","X-A":"2"}',
        'null',
        '{"variables":{"id":2},"query":"q"}',
        '{"id":2}',
        '{"Content-Type":"text/plain"}',
        '"same"',
      ],
    );
    expect(
      {
        for (final section in sections)
          if (section.differences.isNotEmpty)
            section.title: [
              for (final difference in section.differences) difference.path,
            ],
      },
      {
        'Address': ['Address'],
        'Request headers': ['x-a'],
        'GraphQL variables': ['id'],
        'Result': ['Status'],
      },
    );
  });

  test('stops after $maxDifferences differences', () async {
    final section = await compareJson(
      'Body',
      jsonEncode([for (var i = 0; i < 2000; i++) i]),
      jsonEncode([for (var i = 0; i < 2000; i++) -1 - i]),
    );
    expect(section.differences, hasLength(maxDifferences));
    expect(section.isComplete, isFalse);
  });

  test('lets the page draw while it compares 5 MB', () async {
    String body(int changed) => jsonEncode({
      'items': [
        for (var i = 0; i < 45000; i++)
          {
            'id': i,
            'name': 'Item $i of a list with many similar entries',
            'tags': ['one', 'two', i == changed ? 'three' : 'four'],
            'price': i * 1.5,
          },
      ],
    });
    final a = body(39000), b = body(-1);
    expect(a.length, greaterThan(5000000));
    var longest = Duration.zero;
    final watch = Stopwatch()..start();
    var isDone = false;
    Future<void> tick() async {
      while (!isDone) {
        watch.reset();
        await Future<void>.delayed(Duration.zero);
        if (watch.elapsed > longest) longest = watch.elapsed;
      }
    }

    final ticking = tick();
    final section = await compareJson('Body', a, b);
    isDone = true;
    await ticking;
    expect(section.differences.single.path, 'items[39000].tags[2]');
    // The machine of CI is slow, so this only finds a pause that is missing.
    expect(longest.inMilliseconds, lessThan(1500));
    printOnFailure('$longest');
  });
}
