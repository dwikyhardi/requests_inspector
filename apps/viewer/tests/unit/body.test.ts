// What is drawn is checked in tests/browser/details.test.ts.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Lines } from '../../src/lines.ts';
import { Entry } from '../../src/model.ts';
import { breaksOf, findMatches, queryFor, readableValue, Section, tabsOf, type Metrics } from '../../src/tabs.ts';
import { json } from './entry.ts';

/** Every character of the text font is 8 pixels wide, and a space 4. */
const metrics: Metrics = { scale: 1, cell: 7.5, widest: 20, widthOf: (text, index, isMonospace) => (isMonospace ? 7.5 : text[index] === ' ' ? 4 : 8) };

test('search finds field names in words', () => {
  for (const name of ['created_at', 'createdAt', 'created-at']) {
    assert.ok(queryFor('created at')!.test(`"${name}"`), name);
    const expected = { created_at: true, createdAt: false, 'created-at': true }[name];
    assert.equal(new RegExp(queryFor(name.toUpperCase())!).test('Created at'), expected, name);
  }
  assert.ok(queryFor('"id": 1')!.test('{"id":1}'));
  assert.equal(queryFor('a.b')!.test('axb'), false);
  assert.equal(queryFor('  '), null);
});

test('the height of the rows adds up exactly', () => {
  const lines = Lines.json(JSON.stringify(Object.fromEntries(Array.from({ length: 300 }, (_, i) => [`field${i}`, 'v '.repeat(i % 90)]))));
  for (const section of [Section.readable(null, lines), new Section(null, lines)]) {
    const layout = section.layoutFor(420, metrics);
    assert.ok(layout.rowCount > 300, 'some rows wrap');
    for (let row = 0; row < layout.rowCount; row++) {
      const offset = layout.offsetOf(row);
      assert.equal(layout.rowAtOffset(offset), row);
      assert.ok(layout.offsetOf(row + 1) > offset);
    }
    assert.equal(layout.offsetOf(layout.rowCount), layout.height);
  }
});

test('long texts break between words, or anywhere in a long word', () => {
  assert.deepEqual(breaksOf(metrics, 'aaa bbb ccc', 40, false), [0, 4, 8]);
  assert.deepEqual(breaksOf(metrics, 'x'.repeat(25), 80, false), [0, 10, 20]);
  assert.deepEqual(breaksOf(metrics, 'one\ntwo', 400, false), [0, 4]);
});

test('values are read as they were written', () => {
  const lines = Lines.json('{"big":12345678901234567890,"text":"a \\"b\\"","empty":"","list":[],"object":{},"item":{"id":1,"name":"Cake"},"other":{"a":"x","b":2}}');
  const values = Array.from({ length: lines.length }, (_, line) => readableValue(lines, line))
    .filter((_, line) => line > 0 && !lines.closesBlock(line) && lines.depthOf(line) === 1)
    .map(({ text, isQuiet }) => (isQuiet ? `(${text})` : text));
  assert.deepEqual(values, ['12345678901234567890', 'a "b"', '(Empty text)', '(0 items)', '(Empty)', '(Cake)', '(x)']);
});

test('search finds text that JSON writes with escapes', () => {
  for (const [text, body] of [
    ['say "hi"', String.raw`{"a":"say \"hi\""}`], ['c:\\temp', String.raw`{"a":"C:\\temp"}`], ['a/b', String.raw`{"a":"a\/b"}`],
    ['café', String.raw`{"a":"caf\u00e9"}`], ['café', String.raw`{"a":"CAF\u00C9"}`], ['a<b', String.raw`{"a":"a\u003cb"}`],
    ['🙂', String.raw`{"a":"\ud83d\ude42"}`], ['one two', String.raw`{"a":"one\ntwo"}`], ['one two', String.raw`{"a":"one\r\n\ttwo"}`],
  ] as const) {
    const section = Section.readable(null, Lines.json(body));
    assert.equal(findMatches([section], queryFor(text)!).length, 1, body);
    // It is also marked in what is shown.
    assert.match(readableValue(section.lines, 1).text, new RegExp(queryFor(text)!.source, 'i'), body);
  }
});

test('search for many backslashes ends in a moment', () => {
  const found = (count: number) => queryFor(`${'\\'.repeat(count)}"zz`)!.test(`${'\\'.repeat(60)}"`);
  const start = performance.now();
  assert.ok(!found(24));
  assert.ok(performance.now() - start < 1000);
  assert.ok(queryFor('a\\\\b')!.test(String.raw`{"a":"a\\\\b"}`));
});

test('search takes a sign in front of a word literally', () => {
  const found = (text: string, query: string) => [...text.matchAll(queryFor(query)!)].map((match) => match[0]);
  assert.deepEqual(found('1 -1 21', '-1'), ['-1']);
  assert.deepEqual(found('id _id', '_id'), ['_id']);
  assert.deepEqual(found('a-b_c', '-'), ['-']);
  assert.deepEqual(found('"id":-1,"id":1', '"id": -1'), ['"id":-1']);
});

test('a row never splits a character that is a pair', () => {
  const pairs: Metrics = { ...metrics, widthOf: (text, index) => (text[index] === ' ' ? 4 : /[\udc00-\udfff]/.test(text[index]!) ? 0 : /[\ud800-\udbff]/.test(text[index]!) ? 20 : 8) };
  const text = 'I xxxxxxxx🙂yy';
  assert.deepEqual(breaksOf(pairs, text, 80, false).map((start, i, starts) => text.slice(start, starts[i + 1])), ['I ', 'xxxxxxxx', '🙂yy']);
  assert.deepEqual(breaksOf(pairs, '🙂🙂', 10, false), [0, 2]);
});

test('a short value with a line break takes a row for each line, like a long one', () => {
  const layout = Section.readable(null, Lines.json(String.raw`{"a":"x\ny","b":1}`)).layoutFor(1200, metrics);
  assert.equal(layout.rowCount, 3);
  assert.deepEqual([0, 1].map((row) => layout.rowAt(row).wrappedValue), ['x', 'y']);
});

test('an empty object or list over several lines is shown as empty', () => {
  for (const [body, shown] of [['{\n}', 'Empty'], ['[\n\n]', '0 items']] as const) {
    const [section] = tabsOf(new Entry(json()), ['null', 'null', 'null', 'null', 'null', JSON.stringify(body)])[0]!.sections;
    assert.equal(section!.layoutFor(800, metrics).rowCount, 1);
    assert.equal(readableValue(section!.lines, 0).text, shown);
  }
});
