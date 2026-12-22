// The compiled Dart and the TypeScript give what the Dart VM gives on the phone. The expected files are
// written by core/test/export_test.dart.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { addressOf, curlOf, decodeOf, documentOf, formOf, harOf } from '../../src/dart.ts';
import { decodeExactly, Lines } from '../../src/lines.ts';

const read = (name: string) => readFileSync(new URL(`../fixtures/${name}`, import.meta.url), 'utf8');

interface Request { name: string; summary: { url: string }; parts: string[] }
const requests: Request[] = JSON.parse(read('requests.json'));
const expected: Record<string, Record<string, unknown>> = JSON.parse(read('requests.expected.json'));
const inputs: string[] = JSON.parse(read('json.json'));
const expectedJson: Record<string, { exactly: string; formatted: string }> = JSON.parse(read('json.expected.json'));

// JavaScript puts the keys of an object that are numbers first. The compiled Dart keeps the order of the
// text; the TypeScript decodeExactly does not, and is only used to show headers.
const numberKeys = 'GET with a query in the address and keys that are numbers';
// The variables are decoded without the exact text, and a JavaScript number has no ".0".
const largeVariables = 'GraphQL link with large numbers in the variables';
const numberKeysJson = '{"z":"1","10":"2","2":"3"}';
// Lines keeps the text of a line as it was written, so only white space between lines goes.
const spaces = '{"c":[\r\n],"d":{ },"e":[ 1 , 2 ]}';

function curl(request: Request) {
  try {
    return curlOf(request.summary, request.parts.join('\n'));
  } catch {
    return null;
  }
}

test('cURL, the address, the GraphQL document and form data are the same as in the Dart VM', () => {
  assert.deepEqual(requests.map((request) => request.name), Object.keys(expected));
  for (const request of requests) {
    const [, query, body] = request.parts as [string, string, string];
    const results = { curl: curl(request), address: addressOf(request.summary.url, query), document: documentOf(body), form: formOf(body) };
    const known = request.name === largeVariables ? ['curl'] : [];
    for (const [key, value] of Object.entries(results)) {
      if (!known.includes(key)) assert.deepEqual(value, expected[request.name]![key], `${request.name}: ${key}`);
    }
  }
});

test('the HAR file is the same as in the Dart VM', () => {
  const text = read('requests.har');
  assert.equal(`${harOf(requests.map((request) => request.summary), requests.map((request) => request.parts.join('\n')))}\n`, text);
});

test('the HAR file leaves out a request with broken parts, as the old page did', () => {
  const [first] = requests;
  const har = JSON.parse(harOf([first!.summary, first!.summary], [first!.parts.join('\n'), ['{"a":', ...first!.parts.slice(1)].join('\n')]));
  assert.equal(har.log.entries.length, 1);
});

test('decodeExactly and the formatting of Lines are the same as in the Dart VM', () => {
  // Sorted, because JavaScript puts the key "1" first.
  assert.deepEqual([...inputs].sort(), Object.keys(expectedJson).sort());
  for (const input of inputs) {
    const { exactly } = expectedJson[input]!;
    // The compiled Dart keeps every key and its order: marks, duplicates, __proto__, nested ones.
    assert.equal(decodeOf(input), exactly, input);
    // The TypeScript one only shows headers. A JavaScript object can not keep keys that are numbers in order.
    if (JSON.stringify(JSON.parse(exactly)) === exactly) assert.equal(JSON.stringify(decodeExactly(input)), exactly, input);
    if (input !== spaces) assert.equal(Lines.json(input).format(), expectedJson[input]!.formatted, input);
  }
});

test('differences from the Dart VM that JavaScript can not avoid', () => {
  // The address keeps the order of the phone; only what the page shows puts "2" and "10" first.
  const request = requests.find((each) => each.name === numberKeys)!;
  assert.equal(addressOf(request.summary.url, request.parts[1]!), 'https://shop.example/search?lang=en&z=1&10=2&2=3');
  assert.equal(JSON.stringify(decodeExactly(numberKeysJson)), '{"2":"3","10":"2","z":"1"}');
  // The phone writes `{"id":12345678901234567000.0,"ratio":1.0}`; both lost the exact number.
  assert.match(curl(requests.find((each) => each.name === largeVariables)!)!, /"variables":\{"id":12345678901234567000,"ratio":1\}/);
});

test('Lines keeps the white space inside a line, unlike an encoder', () => {
  assert.equal(expectedJson[spaces]!.formatted, '{\n  "c": [],\n  "d": {},\n  "e": [\n    1,\n    2\n  ]\n}');
  assert.equal(Lines.json(spaces).format(), '{\n  "c": [\n  ],\n  "d": { },\n  "e": [\n    1 ,\n    2\n  ]\n}');
});

test('cURL refuses a WebSocket message', () => {
  const request = requests.find((each) => each.summary.url.startsWith('wss:'))!;
  assert.throws(() => curlOf(request.summary, request.parts.join('\n')), /Invalid Request Method/);
});
