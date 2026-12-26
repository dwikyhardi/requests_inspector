// What the fields of the editors make. The dialogs themselves are in tests/browser/dialogs.test.ts.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { editorParts, editsOf, fieldsOf, foundNamesOf, integerOf, matchCountOf, ruleOf, secondsOf } from '../../src/forms.ts';
import { Entry, PausedEntry } from '../../src/model.ts';
import { maxEditableLength, Rule } from '../../src/rules.ts';
import { json } from './entry.ts';

/** headers, queryParameters, requestBody, graphqlRequestVars, responseHeaders, responseBody */
const parts = ['{"Authorization":"***"}', '{"page":"1"}', '{"query":"query GetUser { user }","variables":{"id":7}}', '{"id":7}', '{"x-a":["1"]}', '"plain text"'];

test('the editor shows the parts of a request, or of a response', () => {
  const graphql = new Entry(json({ operation: 'GetUser' }));
  assert.deepEqual(editorParts(graphql, parts).map((part) => part.label), ['Headers', 'Query parameters', 'Variables', 'Request body']);
  assert.deepEqual(editorParts(new Entry(json()), parts).map((part) => part.name), ['headers', 'queryParameters', 'requestBody']);
  assert.equal(editorParts(graphql, parts)[0]!.before, '{\n  "Authorization": "***"\n}');

  const response = new PausedEntry(json({ key: 'k', isResponse: true, expiresAt: 0 }));
  const [headers, body] = editorParts(response, parts);
  assert.equal(headers!.label, 'Headers');
  assert.deepEqual(body, { name: 'responseBody', label: 'Response body', isText: true, note: null, before: 'plain text' });
});

test('form data, large and cut parts are sent unchanged', () => {
  const form = '{"$formData":{"fields":[["a","1"]],"files":[]}}';
  const large = `"${'x'.repeat(maxEditableLength)}"`;
  const [, , body] = editorParts(new Entry(json({ operation: 'GetUser' })), [parts[0]!, parts[1]!, form, 'null', 'null', 'null']);
  assert.equal(body!.note, 'Request body: form data can not be edited here. It is sent unchanged.');
  const [headers, query] = editorParts(new Entry(json({ cut: ['queryParameters'] })), [large, ...parts.slice(1)]);
  assert.equal(headers!.note, 'Headers: too large to edit here. It is sent unchanged.');
  assert.equal(headers!.before, '');
  assert.equal(query!.note, 'Query parameters: too large to edit here. It is sent unchanged.');
});

test('the note in place of binary data is never sent', () => {
  const note = '"<binary data, 5 bytes>"';
  const [, , body] = editorParts(new Entry(json({ binary: ['requestBody'] })), [...parts.slice(0, 2), note, 'null', 'null', 'null']);
  assert.equal(body!.note, 'Request body: binary data can not be edited here. It is sent unchanged.');
  // An older phone does not say it, but refuses nothing else.
  assert.equal(editorParts(new Entry(json()), [...parts.slice(0, 2), note, 'null', 'null', 'null'])[2]!.note, null);
});

test('only changed parts are sent, exactly as typed', () => {
  const entry = new Entry(json({ operation: 'GetUser' }));
  const fields = editorParts(entry, parts);
  const texts = fields.map((part) => part.before);
  const same = { texts, method: 'POST', url: 'https://one.example/graphql', status: '' };
  assert.deepEqual(editsOf(entry, fields, same).edits, {});

  const big = '{"id":12345678901234567890}';
  assert.deepEqual(editsOf(entry, fields, { ...same, texts: texts.with(2, big), method: 'PUT', url: ' https://two.example ' }).edits, {
    graphqlRequestVars: big, requestMethod: '"PUT"', url: '"https://two.example"',
  });
  assert.deepEqual(editsOf(entry, fields, { ...same, texts: texts.with(0, '  ') }).edits, { headers: 'null' });

  const bad = editsOf(entry, fields, { ...same, texts: texts.with(2, '{"id":') });
  assert.equal(bad.edits, null);
  assert.match(bad.errors[2]!, /^This is not valid JSON: /);
  assert.deepEqual(bad.errors.filter(Boolean).length, 1);
});

test('a new request body can be any text, a response needs a real status', () => {
  const entry = new Entry(json());
  const fields = editorParts(entry, [parts[0]!, parts[1]!, 'null', 'null', 'null', 'null']);
  const texts = fields.map((part) => part.before);
  assert.deepEqual(editsOf(entry, fields, { texts: texts.with(2, 'a=1'), method: 'POST', url: entry.url, status: '' }).edits, { requestBody: '"a=1"' });

  const response = new PausedEntry(json({ key: 'k', isResponse: true, expiresAt: 0, status: 200 }));
  const responseFields = editorParts(response, parts);
  const of = (status: string) => editsOf(response, responseFields, { texts: responseFields.map((part) => part.before), method: '', url: '', status });
  assert.deepEqual(of('200').edits, {});
  assert.deepEqual(of(' 503 ').edits, { statusCode: '503' });
  for (const status of ['99', '600', 'abc', '']) assert.equal(of(status).error, 'The status must be a number from 100 to 599.');
});

test('a rule is made from its fields, and says which field is wrong', () => {
  const fake = Rule.from('fake');
  const fields = { ...fieldsOf(fake), method: 'GET', address: ' https://one.example/items/* ', status: '503', delay: '1,5', body: 'hi' };
  assert.deepEqual(ruleOf(fake, fields).json, {
    id: fake.id, type: 'fake', match: { method: 'GET', address: 'https://one.example/items/*' },
    status: 503, delay: 1500, headers: { 'content-type': 'application/json' }, body: 'hi',
  });
  assert.throws(() => ruleOf(fake, { ...fields, status: '99' }), { message: 'The status must be a number from 100 to 599.' });
  assert.throws(() => ruleOf(fake, { ...fields, delay: '3601' }), { message: 'The delay must be a number of seconds, up to 3600.' });
  assert.throws(() => ruleOf(fake, { ...fields, headers: '[1]' }), { message: 'The headers must be a JSON object, such as {"x-name": "value"}.' });
  assert.deepEqual(ruleOf(fake, { ...fields, headers: ' ' }).json.headers, {});

  const slow = Rule.from('slow');
  assert.equal(fieldsOf(slow).delay, '2');
  assert.deepEqual(ruleOf(slow, { ...fieldsOf(slow), failures: '20', kilobits: 400 }).json, {
    id: slow.id, type: 'slow', match: {}, delay: 2000, kilobits: 400, offline: false, failures: 20,
  });
  assert.throws(() => ruleOf(slow, { ...fieldsOf(slow), failures: '101' }), { message: 'The part that fails must be a number from 0 to 100.' });

  // Offline turns the other fields off, so what is in them can not be wrong.
  assert.deepEqual(ruleOf(slow, { ...fieldsOf(slow), delay: '1.2.3', failures: '500', offline: true }).json, {
    id: slow.id, type: 'slow', match: {}, delay: 2000, kilobits: null, offline: true, failures: 0,
  });

  const redirect = Rule.from('redirect');
  assert.deepEqual(ruleOf(redirect, { ...fieldsOf(redirect), to: ' http://10.0.0.2 ', removePrefix: ' ', allowed: ['authorization'] }).json, {
    id: redirect.id, type: 'redirect', match: {}, to: 'http://10.0.0.2', allowed: ['authorization'], allowUnchecked: false,
  });
});

test('a fake body that is too large for a field stays as it was', () => {
  const body = 'x'.repeat(maxEditableLength + 1);
  const rule = new Rule({ id: 'x', type: 'fake', match: {}, status: 200, headers: {}, body });
  assert.equal(fieldsOf(rule).body, '');
  assert.equal(ruleOf(rule, fieldsOf(rule)).json.body, body);
});

test('small helpers', () => {
  assert.deepEqual([1500, 2000, 0, undefined].map(secondsOf), ['1.5', '2', '', '']);
  assert.deepEqual(['7', ' 7 ', '+7', '7.5', '', 'x'].map(integerOf), [7, 7, 7, null, null, null]);

  const entries = [1, 2, 3].map((id) => new Entry(json({ id, source: id === 3 ? 'b' : 'a', method: 'GET', url: `https://one.example/items/${id}` })));
  assert.deepEqual(matchCountOf('fake', { method: '', address: '', operation: '', unnamedGraphQL: false }, entries, 'a'), { count: 2, unknown: 0, all: 2, isForAll: true });
  assert.deepEqual(matchCountOf('fake', { method: 'GET', address: 'https://one.example/items/1', operation: '', unnamedGraphQL: false }, entries, 'a'), { count: 1, unknown: 0, all: 2, isForAll: false });
  assert.deepEqual(matchCountOf('fake', { method: '', address: '', operation: '', unnamedGraphQL: true }, entries, 'a'), { count: 0, unknown: 0, all: 2, isForAll: false });

  // A name takes the place of the condition for requests without one.
  const unnamed = new Rule({ id: 'x', type: 'slow', match: { method: 'POST', unnamedGraphQL: true } });
  assert.deepEqual(ruleOf(unnamed, fieldsOf(unnamed)).json.match, { method: 'POST', unnamedGraphQL: true });
  assert.deepEqual(ruleOf(unnamed, { ...fieldsOf(unnamed), operation: 'A' }).json.match, { method: 'POST', operation: 'A' });
  assert.deepEqual(ruleOf(unnamed, { ...fieldsOf(unnamed), unnamedGraphQL: false }).json.match, { method: 'POST' });

  const found = foundNamesOf(['x-key'], { headers: ['Authorization'], body: ['token', 'pin'], query: ['token'] });
  assert.deepEqual([...found], [['x-key', []], ['authorization', ['headers']], ['token', ['body', 'query']], ['pin', ['body']]]);
});

test('requests that rules never change do not count', () => {
  const entries = (['manual', 'websocket', 'stream', 'upload', null] as const).map((viewOnly, id) => new Entry(json({ id, viewOnly })));
  assert.deepEqual(matchCountOf('fake', { method: '', address: '*', operation: '', unnamedGraphQL: false }, entries, 'a'), { count: 3, unknown: 0, all: 5, isForAll: false });
});

test('a name that a redirect allows has one box, however it was written', () => {
  const { allowed } = fieldsOf(new Rule({ id: 'x', type: 'redirect', match: {}, to: 'http://10.0.0.2', allowed: ['Authorization', 'authorization'] }));
  assert.deepEqual(allowed, ['authorization']);
  assert.deepEqual([...foundNamesOf(allowed, { headers: ['Authorization'] })], [['authorization', ['headers']]]);
});
