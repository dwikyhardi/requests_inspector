// The old compare_test.dart.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { compareEntries, compareJson, maxDifferences } from '../../src/compare.ts';
import { Entry } from '../../src/model.ts';

async function differences(a: string, b: string, except?: string) {
  const section = await compareJson('Body', a, b, except);
  return section.differences.map(({ path, first, second }) => `${path}: ${first} | ${second}`);
}

test('ignores the order of keys and the way it is written', async () => {
  assert.deepEqual(await differences('{"a":1,"b":{"c":[1,2],"d":"é"},"e":{}}', '{ "e": {}, "b": {"d": "\\u00e9", "c": [ 1, 2 ]},\n "a": 1 }'), []);
});

test('tells where values differ, exactly', async () => {
  assert.deepEqual(
    await differences('{"id":12345678901234567,"a":{"b":[{"c":"x"},{"c":"y"}]},"old":null}', '{"id":12345678901234568,"a":{"b":[{"c":"x"},{"c":"z"}]},"new":[1]}'),
    ['id: 12345678901234567 | 12345678901234568', 'a.b[1].c: "y" | "z"', 'old: null | null', 'new: null | [1]'],
  );
  // Another kind of value is one difference.
  assert.deepEqual(await differences('{"a":{"b":1}}', '{"a":[1]}'), ['a: {"b":1} | [1]']);
  assert.deepEqual(await differences('null', '{"a":1}'), [': null | {"a":1}']);
  assert.deepEqual(await differences('[]', '[1,2]'), ['[0]: null | 1', '[1]: null | 2']);
});

test('an item that was added does not move all the others', async () => {
  assert.deepEqual(await differences('[{"id":1},{"id":2},{"id":3}]', '[{"id":1},{"id":9},{"id":2},{"id":3}]'), ['[1]: null | {"id":9}']);
  assert.deepEqual(await differences('[1,2,3,4]', '[1,9,3,8]'), ['[1]: 2 | 9', '[3]: 4 | 8']);
});

test('can leave out one field', async () => {
  assert.deepEqual(await differences('{"query":"a","variables":{"x":1}}', '{"query":"a","variables":{"x":2}}', 'variables'), []);
});

test('shows only the part of a long text that differs', async () => {
  const start = 'a'.repeat(1000), end = 'z'.repeat(1000);
  const [line] = await differences(JSON.stringify(`${start}one${end}`), JSON.stringify(`${start}second${end}`));
  assert.ok(line!.length < 300);
  assert.match(line!, /aaone/);
  assert.match(line!, /aasecondzz/);
  // An added part.
  const [added] = await differences(JSON.stringify(start + end), JSON.stringify(`${start}more${end}`));
  assert.match(added!, /aamorezz/);
});

test('compares everything about two requests', async () => {
  const entry = (url: string, status: number) => new Entry({
    id: 1, source: 'a', method: 'POST', url, query: '', name: '', operation: 'GetUser', status, duration: 1, hasErrors: false,
    sentAt: 0, requestSize: 0, responseSize: 0, viewOnly: null, labels: [], cut: [],
  });
  const sections = await compareEntries(
    entry('https://one.example/a', 200),
    ['{"Accept":"*/*","x-a":"1"}', 'null', '{"query":"q","variables":{"id":1}}', '{"id":1}', '{"content-type":["text/plain"]}', '"same"'],
    entry('https://two.example/a', 404),
    ['{"accept":"*/*","X-A":"2"}', 'null', '{"variables":{"id":2},"query":"q"}', '{"id":2}', '{"Content-Type":"text/plain"}', '"same"'],
  );
  assert.deepEqual(
    Object.fromEntries(sections.filter((section) => section.differences.length).map((section) => [section.title, section.differences.map((difference) => difference.path)])),
    { Address: ['Address'], 'Request headers': ['x-a'], 'GraphQL variables': ['id'], Result: ['Status'] },
  );
});

test(`stops after ${maxDifferences} differences`, async () => {
  const numbers = (sign: number) => JSON.stringify(Array.from({ length: 2000 }, (_, i) => (sign > 0 ? i : -1 - i)));
  const section = await compareJson('Body', numbers(1), numbers(-1));
  assert.equal(section.differences.length, maxDifferences);
  assert.equal(section.isComplete, false);
});

test('lets the page draw while it compares 5 MB', async () => {
  const body = (changed: number) => JSON.stringify({
    items: Array.from({ length: 45000 }, (_, i) => ({
      id: i, name: `Item ${i} of a list with many similar entries`, tags: ['one', 'two', i === changed ? 'three' : 'four'], price: i * 1.5,
    })),
  });
  const a = body(39000), b = body(-1);
  assert.ok(a.length > 5000000);
  let longest = 0, isDone = false;
  const ticking = (async () => {
    while (!isDone) {
      const start = performance.now();
      await new Promise((resolve) => setTimeout(resolve));
      longest = Math.max(longest, performance.now() - start);
    }
  })();
  const section = await compareJson('Body', a, b);
  isDone = true;
  await ticking;
  assert.equal(section.differences.length, 1);
  assert.equal(section.differences[0]!.path, 'items[39000].tags[2]');
  // The machine of CI is slow, so this only finds a pause that is missing.
  assert.ok(longest < 1500, `${longest} ms`);
});
