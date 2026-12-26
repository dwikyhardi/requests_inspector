import { test } from 'node:test';
import { openViewer, source } from './viewer.ts';

test('the page opens under its strict policy, and says when the command stopped', async () => {
  const { page, receive, disconnect } = await openViewer({ sources: null });
  await page.locator('h1', { hasText: 'Connect a phone' }).waitFor();
  await receive({ t: 'sources', items: [source('a')] });
  await disconnect();
  await page.getByRole('alert').filter({ hasText: 'The viewer command is not running' }).waitFor();
});
