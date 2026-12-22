import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Entry, type EntryJson } from '../../src/model.ts';
import { areaOf, labelOf, nameOf, resultOf } from '../../src/words.ts';

const entry = (method: string, path: string, change: Partial<EntryJson> = {}) => new Entry({
  id: 1, source: 'a', method, url: `https://api.example${path}`, query: '', name: '', operation: null, status: 200, duration: 100,
  sentAt: 0, requestSize: 0, responseSize: 0, viewOnly: null, hasErrors: false, labels: [], cut: [], againOf: null, ...change,
});

test('the name of a request comes from the method and the path', () => {
  for (const [method, path, name] of [
    ['GET', '/v1/cakes', 'Load cakes'],
    ['GET', '/api/v2/promo-banner', 'Load promo banner'],
    ['GET', '/cakes/12', 'Load cake 12'],
    ['GET', '/users/12/orders', 'Load user orders'],
    ['GET', '/orders/5/items', 'Load order items'],
    ['GET', '/orderHistory', 'Load order history'],
    ['GET', '/categories/7', 'Load category 7'],
    ['GET', '/order-statuses/3', 'Load order status 3'],
    ['GET', '/auth/logout', 'Auth logout'],
    ['GET', '/v1.2/news', 'Load news'],
    ['PATCH', '/v1/basket-items/3', 'Update basket item 3'],
    ['PUT', '/profile', 'Update profile'],
    ['DELETE', '/v1/basket-items/1', 'Delete basket item 1'],
    ['DELETE', '/addresses/9', 'Delete address 9'],
    ['POST', '/v1/orders', 'Create order'],
    ['POST', '/basket_items', 'Create basket item'],
    ['POST', '/login', 'Login'],
    ['POST', '/auth/login', 'Auth login'],
    ['POST', '/orders/5/cancel', 'Order cancel'],
    ['POST', '/orders/search', 'Order search'],
    // A long id says nothing.
    ['GET', '/orders/3f2a91c0-aaaa-4bbb-8ccc-0123456789ab', 'Load order'],
  ] as const) {
    assert.equal(nameOf(entry(method, path)), name, `${method} ${path}`);
  }
});

test('the name of a request is the method and the path when a guess is unsure', () => {
  for (const [method, path] of [['GET', '/'], ['GET', '/v1'], ['GET', '/a/b'], ['GET', '/x9f/cakes'], ['GET', '/12'], ['OPTIONS', '/cakes']]) {
    assert.equal(nameOf(entry(method!, path!)), `${method} ${path}`);
  }
});

test('the name of a request is the one of the app, then the GraphQL operation', () => {
  assert.equal(nameOf(entry('GET', '/a', { name: 'Cake photo' })), 'Cake photo');
  assert.equal(nameOf(entry('POST', '/graphql', { operation: 'GetUserProfile' })), 'Get user profile');
  assert.equal(nameOf(entry('POST', '/graphql', { operation: 'orderByIDQuery' })), 'Order by ID');
  assert.equal(nameOf(entry('POST', '/graphql', { operation: '' })), 'GraphQL request');
});

test('a request belongs to an area of the app', () => {
  assert.equal(areaOf(entry('GET', '/api/v1/pickup-times/3')), 'Pickup times');
  assert.equal(areaOf(entry('POST', '/graphql', { operation: 'GetProfile' })), 'Profile');
  assert.equal(areaOf(entry('GET', '/')), 'api.example');
});

const result = (change: Partial<EntryJson> = {}) => resultOf(entry('GET', '/a', change)).text;

test('the result in words follows the status', () => {
  for (const [status, text] of [
    [200, 'Worked'], [204, 'Worked'], [302, 'Moved'], [304, 'No change'], [401, 'Not signed in'], [403, 'Not allowed'],
    [404, 'Not found'], [418, 'Refused'], [429, 'Too many tries'], [500, 'Server problem'], [0, 'No connection'], [null, 'No answer'],
  ] as const) {
    assert.equal(result({ status }), text, `${status}`);
  }
});

test('the result is slow from two seconds, but a problem comes first', () => {
  assert.equal(result({ duration: 1999 }), 'Worked');
  assert.equal(result({ duration: 2000 }), 'Slow');
  assert.equal(result({ duration: 2000, status: 500 }), 'Server problem');
});

test('a GraphQL answer with errors did not work, although it is 200', () => {
  assert.equal(result({ hasErrors: true }), 'Had errors');
});

test('the result says what the person changed', () => {
  assert.deepEqual(resultOf(entry('GET', '/a', { status: 500, labels: ['Slowed', 'Faked'] })), {
    kind: 'changed', text: 'Faked by you', details: 'Slowed and faked by you',
  });
  assert.equal(resultOf(entry('GET', '/a', { labels: ['Redirected to http://b:1'] })).details, 'Redirected by you');
});

test('field names become words, others stay as they are', () => {
  for (const [field, label] of [
    ['pickup_time', 'Pickup time'], ['createdAt', 'Created at'], ['imageURL', 'Image URL'], ['id', 'ID'], ['line2', 'Line2'],
    ['a b', 'a b'], ['3f2a', '3f2a'], ['größe', 'größe'],
  ]) {
    assert.equal(labelOf(field!), label, field);
  }
});
