// The lanes of the timeline, as the old timeline.dart made them.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Lane, Lanes } from '../../src/lanes.ts';
import { Entry, type EntryJson } from '../../src/model.ts';

const entry = (id: number, path: string, sentAt: number, change: Partial<EntryJson> = {}) => new Entry({
  id, source: 'a', method: 'GET', url: `https://one.example/${path}`, query: '', name: '', operation: null, status: 200, duration: 100,
  sentAt, requestSize: 0, responseSize: 0, viewOnly: null, hasErrors: false, labels: [], cut: [], againOf: null, ...change,
});
const ids = (entries: readonly Entry[]) => entries.map((entry) => entry.id);

test('a slow request that arrives late goes before the ones sent after it', () => {
  const lane = new Lane('Orders');
  lane.add(entry(1, 'orders', 1000), 1000);
  lane.add(entry(2, 'orders', 3000), 3000);
  lane.add(entry(3, 'orders', 2000, { duration: 5000 }), 2000);
  assert.deepEqual(ids(lane.entries), [1, 3, 2]);
  assert.equal(lane.indexAfter(999), 0);
  assert.equal(lane.indexAfter(2000), 2);
  assert.equal(lane.indexAfter(5000), 3);
});

test('requests close in time become one pill, with the worst result', () => {
  const lane = new Lane('Cakes');
  lane.add(entry(1, 'cakes/1', 0), 0);
  lane.add(entry(2, 'cakes/2', 100, { status: 404 }), 100);
  lane.add(entry(3, 'cakes/3', 300, { duration: 2500 }), 300);
  lane.add(entry(4, 'cakes/4', 5000), 5000);
  const pills = lane.pills(1000);
  assert.deepEqual(pills.map((pill) => ids(pill.entries)), [[1, 2, 3], [4]]);
  assert.deepEqual(pills.map((pill) => pill.kind), ['problem', 'worked']);
  assert.deepEqual([pills[0]!.start, pills[0]!.end], [0, 2800]);
  // Another gap, as after the window became wider.
  assert.equal(lane.pills(50).length, 4);
});

test('a long bar that began before the visible time is still drawn', () => {
  const lane = new Lane('Orders');
  lane.add(entry(1, 'orders', 0, { duration: 20_000 }), 0);
  lane.add(entry(2, 'orders', 1000), 1000);
  lane.add(entry(3, 'orders', 70_000), 70_000);
  const visible = (from: number, to: number) => lane.pillsBetween(from, to, 10).map((pill) => pill.entries[0]!.id);
  assert.deepEqual(visible(10_000, 70_000), [1, 3]);
  assert.deepEqual(visible(25_000, 69_000), []);
  assert.deepEqual(visible(0, 1000), [1, 2]);
});

test('lanes follow the shown requests, and start again for another list', () => {
  const lanes = new Lanes();
  const shown = [entry(1, 'orders', 0), entry(2, 'cakes/2', 10), entry(3, 'orders', 20)];
  lanes.update(shown, 1, (each) => each.sentAt);
  assert.deepEqual(lanes.list.map((lane) => lane.area), ['Orders', 'Cakes']);
  assert.equal(lanes.latest, 120);
  lanes.update([...shown, entry(4, 'stores', 30)], 1, (each) => each.sentAt);
  assert.deepEqual(lanes.list.map((lane) => lane.area), ['Orders', 'Cakes', 'Stores']);
  lanes.update([shown[1]!], 2, (each) => each.sentAt);
  assert.deepEqual(lanes.list.map((lane) => lane.area), ['Cakes']);
});

test('the keys move in time, to the nearest one in the next lane, and to the ends of a lane', () => {
  const lanes = new Lanes();
  const shown = [entry(1, 'orders/1', 0), entry(2, 'orders/2', 20), entry(3, 'cakes/3', 22), entry(4, 'cakes/4', 45), entry(5, 'orders/5', 46)];
  lanes.update(shown, 1, (each) => each.sentAt * 1000);
  const [one, two, three, four, five] = shown;
  assert.equal(lanes.next(null, 'ArrowLeft', five), five);
  assert.equal(lanes.next(five!, 'ArrowLeft', five), two);
  assert.equal(lanes.next(two!, 'ArrowDown', five), three);
  assert.equal(lanes.next(three!, 'ArrowRight', five), four);
  assert.equal(lanes.next(four!, 'ArrowUp', five), five);
  assert.equal(lanes.next(five!, 'Home', five), one);
  assert.equal(lanes.next(one!, 'End', five), five);
  // At the top there is nothing further, and the key is still used.
  assert.equal(lanes.next(five!, 'ArrowUp', five), null);
  assert.equal(lanes.next(five!, 'PageUp', five), undefined);
});
