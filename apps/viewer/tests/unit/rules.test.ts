import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Entry, type EntryJson } from '../../src/model.ts';
import { maxEditableLength, readRules, Rule, wholeOf, writeRules, type RuleJson } from '../../src/rules.ts';
import { json } from './entry.ts';

const entry = (change: Partial<EntryJson> = {}) => new Entry(json({ method: 'GET', url: 'https://one.example/items/30', ...change }));
/** headers, queryParameters, requestBody, graphqlRequestVars, responseHeaders, responseBody */
const parts = (responseHeaders: string, responseBody: string) => ['{"Authorization":"***"}', 'null', 'null', 'null', responseHeaders, responseBody];
const rule = (type: RuleJson['type'], match: RuleJson['match'], change: Partial<RuleJson> = {}) => new Rule({ id: 'x', type, match, ...change });
const withoutId = ({ json: { id, ...json } }: Rule) => json;

test('a fake response is made from the request and its response', () => {
  const graphql = entry({ method: 'POST', url: 'https://one.example/graphql', operation: 'GetUser', status: 503 });
  const headers = '{"content-type":["application/json"],"Set-Cookie":["a"],"content-length":["9"],"x-a":["1"]}';
  assert.deepEqual(withoutId(Rule.from('fake', graphql, parts(headers, '{"id":12345678901234567,"token":"***"}'))), {
    type: 'fake',
    match: { method: 'POST', address: 'https://one.example/graphql', operation: 'GetUser' },
    status: 503,
    headers: { 'content-type': ['application/json'], 'x-a': ['1'] },
    body: '{\n  "id": 12345678901234567,\n  "token": "***"\n}',
  });
});

test('a fake response without a request, or with a response that can not be used', () => {
  assert.deepEqual(withoutId(Rule.from('fake')), { type: 'fake', match: {}, status: 200, headers: { 'content-type': 'application/json' }, body: '' });
  for (const status of [0, null]) assert.equal(Rule.from('fake', entry({ status }), parts('null', 'null')).json.status, 200);

  const { json } = Rule.from('fake', entry({ operation: '' }), parts('null', 'null'));
  assert.deepEqual(json.match, { method: 'GET', address: 'https://one.example/items/30', unnamedGraphQL: true });
  assert.deepEqual(json.headers, {});
  assert.equal(json.body, '');

  assert.equal(Rule.from('fake', entry(), parts('"cut"', '"Not JSON"')).json.body, 'Not JSON');
  assert.deepEqual(Rule.from('fake', entry(), parts('"cut"', '"x"')).json.headers, {});
  assert.equal(Rule.from('fake', entry({ cut: ['responseBody'] }), parts('null', '"{\\"a\\":"')).json.body, '');
  assert.equal(Rule.from('fake', entry({ binary: ['responseBody'] }), parts('null', '"<binary data, 7 bytes>"')).json.body, '');
  const long = `[${'1,'.repeat(maxEditableLength / 2)}1]`;
  assert.equal(Rule.from('fake', entry(), parts('null', long)).json.body, long);
});

test('a redirect and a slow down start empty and with two seconds', () => {
  assert.deepEqual(withoutId(Rule.from('redirect', entry())), { type: 'redirect', match: { method: 'GET', address: 'https://one.example/items/30' }, to: '' });
  assert.deepEqual(withoutId(Rule.from('slow')), { type: 'slow', match: {}, delay: 2000 });
  assert.notEqual(Rule.from('slow').id, Rule.from('slow').id);
});

test('a rule is for the requests its match fits', () => {
  const items = rule('fake', { address: 'HTTPS://ONE.example/items/*' });
  assert.ok(items.matches(entry()));
  assert.ok(!items.matches(entry({ url: 'https://two.example/items/30' })));
  assert.ok(rule('slow', { method: ' get ' }).matches(entry()));
  assert.ok(!rule('slow', { method: 'POST' }).matches(entry()));

  const graphql = rule('fake', { operation: 'GetUser' });
  assert.ok(graphql.matches(entry({ operation: 'GetUser' })));
  assert.ok(!graphql.matches(entry({ operation: 'GetCart' })));
  assert.ok(!graphql.matches(entry()));

  // Made from a GraphQL request without a name.
  const unnamed = Rule.from('fake', entry({ operation: '' }));
  assert.ok(unnamed.matches(entry({ operation: '' })));
  assert.ok(!unnamed.matches(entry({ operation: 'GetCards' })));
  assert.ok(!unnamed.matches(entry()));
  assert.ok(!unnamed.matches(entry({ operation: '', method: 'POST' })));
  assert.ok(readRules(writeRules([unnamed]))[0]!.hasSameMatch(unnamed));
  // Without the condition a rule is for all of them, as before.
  for (const operation of ['', 'GetCards', null]) assert.ok(rule('fake', { method: 'GET' }).matches(entry({ operation })));

  // The query only counts when the pattern has a "?".
  const page = rule('fake', { address: 'https://one.example/items/*?*page=2*' });
  assert.ok(page.matches(entry({ query: 'page=2&q=a' })));
  assert.ok(!page.matches(entry({ query: 'page=3' })));
  assert.ok(!page.matches(entry()));
  assert.ok(rule('fake', { address: 'https://one.example/items/30' }).matches(entry({ query: 'page=3' })));

  const all = rule('slow', { method: ' ', address: '', operation: null });
  assert.ok(all.match.isForAll);
  assert.ok(all.matches(entry({ method: 'DELETE', url: 'https://any.example/' })));
});

test('two rules have the same match after the match is cleaned', () => {
  const fake = Rule.from('fake', entry());
  assert.ok(fake.hasSameMatch(Rule.from('slow', entry())));
  assert.ok(fake.hasSameMatch(rule('fake', { method: 'get', address: ' https://ONE.example/items/30 ' })));
  assert.ok(!fake.hasSameMatch(Rule.from('fake', entry({ url: 'https://one.example/items/31' }))));
  assert.ok(!fake.hasSameMatch(Rule.from('fake', entry({ operation: 'GetUser' }))));
  assert.ok(!fake.hasSameMatch(Rule.from('fake', entry({ operation: '' }))));
  assert.ok(Rule.from('slow').hasSameMatch(rule('slow', { method: '', address: ' ' })));
});

test('a summary says what is changed for which requests, without the server', () => {
  assert.equal(rule('fake', { address: 'https://one.example/items/*' }).summary, 'Faking /items/*');
  assert.equal(Rule.from('slow').summary, 'Slowing down all requests');
  assert.equal(rule('redirect', { method: 'GET', address: 'https://one.example/items/30' }, { to: 'http://10.0.0.2:8080' }).summary, 'Redirecting GET /items/30 to http://10.0.0.2:8080');
  assert.equal(Rule.from('fake', entry({ method: 'POST', url: 'http://one.example/graphql', operation: 'GetUser' })).summary, 'Faking POST /graphql “GetUser”');
  assert.equal(rule('slow', { operation: 'GetUser' }).summary, 'Slowing down “GetUser”');
  assert.equal(rule('slow', { address: 'https://one.example/graphql', unnamedGraphQL: true }).summary, 'Slowing down /graphql (GraphQL without a name)');
  // As it was written, although small and capital letters are the same.
  assert.equal(rule('fake', { address: ' HTTPS://one.example/api/getUser ' }).summary, 'Faking /api/getUser');
  // Without a path, or with a pattern for the server, the server stays.
  assert.equal(rule('fake', { address: 'https://one.example' }).target, 'https://one.example');
  assert.equal(rule('fake', { address: 'https://*.example/items' }).target, 'https://*.example/items');
  assert.equal(rule('fake', { address: '*/items' }).target, '*/items');
});

test('rules are saved to a file and loaded again with new ids', () => {
  const rules = [
    Rule.from('fake', entry(), parts('{"x-a":["1"]}', '{"a":1}')),
    rule('redirect', { address: 'https://one.example/*' }, { to: 'http://10.0.0.2:8080', allowed: ['authorization'], allowUnchecked: false }),
    Rule.from('slow'),
  ];
  const file = writeRules(rules);
  assert.deepEqual(JSON.parse(file), { requests_inspector_rules: 1, rules: rules.map((each) => each.json) });
  assert.equal(file, JSON.stringify(JSON.parse(file), null, 2));

  const loaded = readRules(file);
  assert.deepEqual(loaded.map(withoutId), rules.map(withoutId));
  const ids = new Set([...rules, ...loaded].map((each) => each.id));
  assert.equal(ids.size, 6);
  assert.deepEqual(readRules(writeRules([])), []);
});

test('only a file of rules is loaded', () => {
  for (const text of [
    '{"other":1}',
    'null',
    '1',
    'not JSON',
    '',
    '{"requests_inspector_rules":2,"rules":[]}',
    '{"requests_inspector_rules":1}',
    '{"requests_inspector_rules":1,"rules":[{"type":"other","match":{}}]}',
    '{"requests_inspector_rules":1,"rules":[{"type":"slow"}]}',
  ]) {
    assert.throws(() => readRules(text), { message: 'This is not a file with rules of the viewer.' }, text);
  }
});

/** As the phone shortens a text that is longer than `length`. */
const short = (text: string, length: number) => `${text.slice(0, length)}…`;

test('a rule from a request with a shortened address or operation fits the real request too', () => {
  const url = `https://one.example/${'a'.repeat(9000)}/end`, operation = 'Get'.padEnd(250, 'x');
  const cut = entry({ url: short(url, 8000), operation: short(operation, 200) });
  const made = Rule.from('slow', wholeOf(cut, ['null', 'null', JSON.stringify({ query: `query ${operation} { a }` }), 'null', 'null', 'null'])!);
  assert.equal(made.json.match.operation, operation);
  assert.ok(made.matches(entry({ url, operation })));
  assert.ok(made.matches(cut));
  // Without the body nothing says how the name goes on.
  assert.equal(wholeOf(cut, parts('null', 'null')), null);
});

test('says when a shortened query can not tell whether a rule fits', () => {
  const query = `q=${'a'.repeat(600)}&page=2`;
  const cut = entry({ query: short(query, 500) });
  const fits = (address: string, change: Partial<RuleJson['match']> = {}) => rule('slow', { address, ...change }).fits(cut);
  assert.equal(fits('*?*page=2'), null);
  assert.equal(fits('https://one.example/items/*?q=a*'), true);
  assert.equal(fits('https://one.example/orders?*page=2'), false);
  assert.equal(fits('*?*page=2', { method: 'POST' }), false);
  // Without a "?" the query does not matter.
  assert.equal(fits('*page=2'), false);
  const whole = wholeOf(cut, ['null', JSON.stringify({ q: 'a'.repeat(600), page: '2' }), 'null', 'null', 'null', 'null'])!;
  assert.equal(rule('slow', { address: '*?*page=2' }).fits(whole), true);
});
