// The logic of the old body_view_test.dart. What is drawn is checked in tests/browser/details.test.ts.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Lines } from '../../src/lines.ts';
import { breaksOf, queryFor, readableValue, Section, type Metrics } from '../../src/tabs.ts';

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
  const lines = Lines.json('{"big":12345678901234567890,"text":"a \\"b\\"","empty":"","list":[],"object":{},"item":{"id":1,"name":"Cake"},"other":{"a":"x","b":2},"cut":"abc');
  const values = Array.from({ length: lines.length }, (_, line) => readableValue(lines, line))
    .filter((_, line) => line > 0 && !lines.closesBlock(line) && lines.depthOf(line) === 1)
    .map(({ text, isQuiet }) => (isQuiet ? `(${text})` : text));
  assert.deepEqual(values, ['12345678901234567890', 'a "b"', '(Empty text)', '(0 items)', '(Empty)', '(Cake)', '(x)', '"abc']);
});
