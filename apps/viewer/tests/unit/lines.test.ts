import assert from 'node:assert/strict';
import { test } from 'node:test';
import { documentOf } from '../../src/dart.ts';
import { Lines } from '../../src/lines.ts';

/** The lines left when the blocks in `folded` are closed, with their indent, as the page shows them. */
function shown(lines: Lines, folded: ReadonlySet<number> = new Set()) {
  const texts: string[] = [];
  for (let i = 0; i < lines.length; i++) {
    texts.push('  '.repeat(lines.depthOf(i)) + lines.textOf(i));
    if (lines.opensBlock(i) && folded.has(i)) i = lines.closingLine(i);
  }
  return texts;
}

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
  assert.equal(shown(lines).join('\n'), `query Get($id: ID!) {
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

test('an object argument over several lines is not a block of a GraphQL document', () => {
  const document = documentOf(JSON.stringify({ query: 'mutation {\n f(input: {\n a: 1\n }) { id }\n g(ids: [\n 1\n ])\n}' }));
  const lines = Lines.graphql(document!);
  assert.deepEqual(Array.from({ length: lines.length }, (_, i) => [lines.depthOf(i), lines.textOf(i).trim(), lines.closingLine(i)]), [
    [0, 'mutation {', 9], [1, 'f(input: {', 0], [1, 'a: 1', 0], [1, '}) {', 5], [2, 'id', 0], [1, '}', 0], [1, 'g(ids: [', 0], [1, '1', 0], [1, '])', 0], [0, '}', 0],
  ]);
});
