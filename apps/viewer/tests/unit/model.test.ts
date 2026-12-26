// What the page keeps of the messages of the command.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { WebBackend } from '../../src/backend.ts';
import { ViewerModel, type EntryJson } from '../../src/model.ts';
import { json } from './entry.ts';

function open() {
  const model = new ViewerModel({ listen: () => {}, loadSettings: () => null, send: () => {} } as unknown as WebBackend);
  const phone = (change: object = {}) => model.receive({ t: 'sources', items: [{ id: 'a', name: 'Phone A', isPhone: true, isOnline: true, control: true, ...change }] });
  phone();
  return { model, phone };
}
/** A request that ended now, on a phone whose clock is `behind` milliseconds behind. */
const live = (id: number, behind = 0): EntryJson => json({ id, sentAt: Date.now() - behind, duration: 0 });
const offsetOf = (model: ViewerModel) => Math.round((model.sources[0]!.clockOffset ?? 0) / 1000);

test('the clock of a phone is also checked when the page opens after its first requests', () => {
  const { model } = open();
  model.receive({ t: 'all', items: [json({ id: 1, sentAt: Date.now() - 500_000 })] });
  assert.equal(offsetOf(model), 0);
  model.receive({ t: 'entries', items: [live(2, 60_000)] });
  assert.equal(offsetOf(model), 60);
  // A request that had to wait changes nothing, an earlier one does.
  model.receive({ t: 'entries', items: [live(3, 90_000)] });
  assert.equal(offsetOf(model), 60);
  model.receive({ t: 'entries', items: [live(4, 0)] });
  assert.equal(offsetOf(model), 0);
});

test('a late request does not move the clock of a phone while the list is paused', () => {
  const { model } = open();
  model.setListPaused(true);
  model.receive({ t: 'entries', items: [live(1)] });
  model.receive({ t: 'entries', items: [live(2, 60_000)] });
  assert.equal(offsetOf(model), 0);
});

test('requests that wait stay aside when the page gets everything again', () => {
  const { model } = open();
  const items = [live(1), live(2), live(3)];
  model.receive({ t: 'all', items: items.slice(0, 1) });
  model.setListPaused(true);
  model.receive({ t: 'entries', items: items.slice(1) });
  model.receive({ t: 'all', items });
  const ids = (entries: readonly { id: number }[]) => entries.map((entry) => entry.id);
  assert.deepEqual([ids(model.entries), ids(model.shown), ids(model.waiting)], [[1], [1], [2, 3]]);
  // They are not taken twice.
  model.receive({ t: 'entries', items: items.slice(2) });
  model.setListPaused(false);
  assert.deepEqual([ids(model.shown), ids(model.waiting)], [[1, 2, 3], []]);
});

test('a phone that disconnected comes back without its rules, one that is offline keeps them', () => {
  const { model, phone } = open();
  model.receive({ t: 'rules', source: 'a', items: [{ id: 'x', type: 'slow', match: {} }] });
  phone({ isOnline: false });
  phone();
  assert.equal(model.sources[0]!.rules.length, 1);
  // Only its requests stay.
  model.receive({ t: 'sources', items: [{ id: 'a', name: 'Phone A' }] });
  phone();
  assert.equal(model.sources[0]!.rules.length, 0);
});
