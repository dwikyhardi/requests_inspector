import assert from 'node:assert/strict';
import { test } from 'node:test';
import { documentOf } from '../../src/dart.ts';
import { decodeExactly, Lines } from '../../src/lines.ts';

/** The lines left when the blocks in `folded` are closed, with their indent, as the page shows them. */
function shown(lines: Lines, folded: ReadonlySet<number> = new Set()) {
  const texts: string[] = [];
  for (let i = 0; i < lines.length; i++) {
    texts.push('  '.repeat(lines.depthOf(i)) + lines.textOf(i));
    if (lines.opensBlock(i) && folded.has(i)) i = lines.closingLine(i);
  }
  return texts;
}

test('formats JSON like an encoder with indent', () => {
  const value = {
    a: 1,
    text: 'with "quotes", {braces}, \\ and\nlines: 🙂',
    empty: { map: {}, list: [] },
    list: [1, [true, null], { b: -1.5e10 }],
  };
  const pretty = JSON.stringify(value, null, 2);
  assert.equal(Lines.json(JSON.stringify(value)).format(), pretty);
  // White space in the source makes no difference.
  assert.equal(Lines.json(pretty).format(), pretty);
  for (const text of ['1', 'null', '"a"', '[]', '{}']) assert.equal(Lines.json(text).format(), text);
});

test('keeps large numbers exact', () => {
  const json = '{"id":12345678901234567890123,"price":1.10}';
  assert.equal(Lines.json(json).textOf(1), '"id":12345678901234567890123,');
  assert.deepEqual(decodeExactly(json), { id: '12345678901234567890123', price: '1.10' });
  assert.deepEqual(decodeExactly(String.raw`{"a\"1":"2, 3","b":[4]}`), { 'a"1': '2, 3', b: ['4'] });
});

test('folds blocks and finds lines', () => {
  const lines = Lines.json('{"a":{"b":[1,2],"c":3},"d":4}');
  assert.deepEqual(shown(lines), ['{', '  "a":{', '    "b":[', '      1,', '      2', '    ],', '    "c":3', '  },', '  "d":4', '}']);
  assert.deepEqual(shown(lines, new Set([1])), ['{', '  "a":{', '  "d":4', '}']);
  assert.equal(lines.countChildren(0), 2);
  assert.equal(lines.countChildren(1), 2);
  assert.deepEqual(lines.innerBlocks, new Set([1, 2]));
  assert.equal(lines.lineAt(lines.text.indexOf('"c"')), 6);
  assert.equal(lines.lineAt(0), 0);
});

test('a line never holds a line break, also when an empty block is written over several', () => {
  const lines = Lines.json('{"c":[\r\n],"d":{ },"e":[\n  ]}');
  assert.deepEqual(shown(lines), ['{', '  "c":[', '  ],', '  "d":{ },', '  "e":[', '  ]', '}']);
  assert.equal(lines.countChildren(1), 0);
});

test('a text keeps its lines', () => {
  const plain = Lines.plain(`a\nx${'🙂'.repeat(1500)}\n\nb`);
  assert.equal(plain.length, 4);
  assert.equal(plain.format(), plain.text);
});

test('knows which blocks are lists or inside one', () => {
  const lines = Lines.json('{"user":{"tags":["a"]},"orders":[{"id":1,"items":[]}],"none":[]}');
  assert.deepEqual(shown(lines, lines.listBlocks), ['{', '  "user":{', '    "tags":[', '  },', '  "orders":[', '  "none":[]', '}']);
});

test('formats a GraphQL document', () => {
  const document = documentOf(JSON.stringify({ query: 'query Get($id: ID!) { user(id: $id) { name ... on Admin { role } } }' }));
  const lines = Lines.graphql(document!);
  assert.equal(lines.format(), `query Get($id: ID!) {
  user(id: $id) {
    name
    ... on Admin {
      role
    }
  }
}`);
  assert.deepEqual(shown(lines, new Set([1])), ['query Get($id: ID!) {', '  user(id: $id) {', '}']);
});

test('broken text never makes the scanner fail or loop', () => {
  const text = String.raw`{"a":[1,{"b":"c\"d"},[]],"e":"\\"}`;
  for (let end = 0; end <= text.length; end++) {
    Lines.json(text.slice(0, end)).format();
    Lines.json(text.slice(end)).format();
  }
});
