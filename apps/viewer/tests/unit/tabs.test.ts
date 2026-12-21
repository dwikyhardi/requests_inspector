// What the old details_pane.dart made of the parts of a request.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Entry, type EntryJson } from '../../src/model.ts';
import { linesOf, tabsOf, type DetailsTab } from '../../src/tabs.ts';

const entry = (change: Partial<EntryJson> = {}) => new Entry({
  id: 1, source: 'a', method: 'POST', url: 'https://one.example/a', query: '', name: '', operation: null, status: 200, duration: 1,
  hasErrors: false, sentAt: 0, requestSize: 0, responseSize: 0, viewOnly: null, labels: [], cut: [], ...change,
});
const parts = ['{"Accept":"*/*","Set-Cookie":["a=1","b=2"]}', '{"page":"1"}', '{"name":"Ada"}', 'null', 'null', '{"id":12345678901234567890}'];

/** Each tab as its title and the titles of its sections, with the kind of each. */
const outline = (tabs: DetailsTab[]) => tabs.map(({ title, sections }) =>
  `${title}: ${sections.map((section) => `${section.title ?? '-'} ${section.isNote ? 'note' : section.isReadable ? 'readable' : 'raw'}`).join(', ')}`);

test('a request has a response, what was sent, and the headers', () => {
  const tabs = tabsOf(entry(), parts);
  assert.deepEqual(outline(tabs), ['Response: - readable', 'Request: Query readable, Body readable', 'Headers: Request readable, Response note']);
  // Large numbers stay exact.
  assert.match(tabs[0]!.sections[0]!.lines.text, /12345678901234567890/);
  assert.equal(tabs[2]!.sections[0]!.lines.text, '{"Accept":"*/*","Set-Cookie":"a=1, b=2"}');
  assert.equal(tabs[2]!.sections[1]!.lines.text, 'None');
  assert.deepEqual(outline(tabsOf(entry(), parts, true)).slice(0, 2), ['Response: - raw', 'Request: Query raw, Body raw']);
});

test('says why there is nothing', () => {
  const nothing = ['null', 'null', 'null', 'null', 'null', 'null'];
  const [response, request] = tabsOf(entry({ status: null }), nothing);
  assert.deepEqual([response!.sections, response!.emptyNote, request!.sections, request!.emptyNote], [[], 'No answer came back.', [], 'Nothing was sent with this request.']);
  assert.equal(tabsOf(entry(), nothing)[0]!.emptyNote, 'The answer was empty.');
  assert.equal(tabsOf(entry({ method: 'WS', status: null }), nothing)[0]!.title, 'Message');
});

test('GraphQL shows its document, and the body only raw', () => {
  const graphql = [...parts];
  graphql[2] = '{"query":"query GetUser($id: ID) { user(id: $id) { name } }","variables":{"id":7}}';
  graphql[3] = '{"id":7}';
  const graphqlEntry = entry({ operation: 'GetUser' });
  assert.equal(outline(tabsOf(graphqlEntry, graphql))[1], 'Request: Query readable, Variables readable, GraphQL document raw');
  assert.equal(outline(tabsOf(graphqlEntry, graphql, true))[1], 'Request: Query raw, Variables raw, Body raw, GraphQL document raw');
  const document = tabsOf(graphqlEntry, graphql)[1]!.sections[2]!.lines;
  assert.equal(document.textOf(1), 'user(id: $id) {');
  assert.ok(document.opensBlock(0));
});

test('form data is readable, also with a name twice', () => {
  const form = [...parts];
  form[2] = '{"$formData":{"fields":[["title","Cake"],["title","Second"]],"files":[["photo","cake.jpg",245000],["other",null,10]]}}';
  const [body] = tabsOf(entry(), form)[1]!.sections.slice(1);
  assert.equal(body!.lines.text, '{"title":"Cake","title":"Second","photo":"File cake.jpg, 239.3 KB","other":"File without a name, 10 B"}');
  assert.ok(body!.isReadable);
  assert.equal(linesOf(form[2]).text, 'title: Cake\ntitle: Second\nphoto: File cake.jpg, 239.3 KB\nother: File without a name, 10 B');
});

test('text that is JSON is shown as JSON, other text as it is', () => {
  assert.ok(linesOf(JSON.stringify(' {"a": [1, 2]}')).isJson);
  assert.equal(linesOf(JSON.stringify('{"a": cut')).isJson, false);
  assert.equal(linesOf(JSON.stringify('one\ntwo')).length, 2);
  assert.equal(linesOf('[1,2]').length, 4);
});
