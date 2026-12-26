import type { EntryJson } from '../../src/model.ts';

export const json = (change: Partial<EntryJson> = {}): EntryJson => ({
  id: 30, source: 'a', method: 'POST', url: 'https://one.example/graphql', query: '', name: '', operation: null, status: 200, duration: 12,
  sentAt: 0, requestSize: 0, responseSize: 0, viewOnly: null, hasErrors: false, labels: [], cut: [], againOf: null, ...change,
});
