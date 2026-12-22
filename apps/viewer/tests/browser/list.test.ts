// The bar, the list, the requests that wait and the sidebar, in real Chrome. Replaces the matching tests
// of the old page_test.dart.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { Page } from 'playwright-core';
import { entry, openViewer, someEntries, source, type Viewer } from './viewer.ts';

/** How many requests the list shows, also those that are not drawn. */
async function shownCount({ page, frame }: Viewer) {
  await frame();
  const first = page.getByRole('option').first();
  return (await first.count()) ? Number(await first.getAttribute('aria-setsize')) : 0;
}

/** The row with this address or phone. */
const row = (page: Page, text: string) => page.getByRole('option').filter({ has: page.getByText(text, { exact: true }) });
const selectedAddress = (page: Page) => page.locator('[role=option][aria-selected=true] .address').textContent();
const sideItem = (page: Page, title: string) => page.locator('.sidebar .side-choose').filter({ has: page.getByText(title, { exact: true }) });

/** Whether `text` is in a row that is completely in view. */
async function isInView(page: Page, text: string) {
  const list = (await page.getByRole('listbox').boundingBox())!;
  const box = await row(page, text).boundingBox();
  return box !== null && box.y >= list.y - 0.5 && box.y + box.height <= list.y + list.height + 0.5;
}

/** What is cut off or sticks out sideways in the bar, the sidebar, the list and the waiting requests. */
function overflows(page: Page) {
  return page.evaluate(() => {
    const problems: string[] = [];
    if (document.documentElement.scrollWidth > innerWidth) problems.push('the page is wider than the window');
    const name = (element: Element) => `${element.tagName.toLowerCase()}.${[...element.classList].join('.')} "${element.textContent?.slice(0, 40)}"`;
    for (const element of document.querySelectorAll(':is(.bar, .sidebar, .requests, .paused), :is(.bar, .sidebar, .requests, .paused) *')) {
      const box = element.getBoundingClientRect();
      // Only for screen readers.
      if (!box.width || element.closest('.unseen')) continue;
      const style = getComputedStyle(element);
      // The sidebar as one row scrolls sideways.
      if (!element.parentElement?.closest('.side-row') && (box.left < -0.5 || box.right > innerWidth + 0.5)) problems.push(`outside: ${name(element)}`);
      const isCut = (scrolled: number, room: number) => room > 0 && scrolled > room + 1;
      if (style.textOverflow !== 'ellipsis' && style.overflowX !== 'auto' && isCut(element.scrollWidth, element.clientWidth)) problems.push(`cut sideways: ${name(element)}`);
      if (style.overflowY !== 'auto' && style.webkitLineClamp === 'none' && isCut(element.scrollHeight, element.clientHeight)) problems.push(`cut below: ${name(element)}`);
    }
    return problems;
  });
}

async function checkFits(viewer: Viewer, reason: string) {
  const { page } = viewer;
  for (const view of ['Timeline', 'List']) {
    await page.getByRole('button', { name: view, exact: true }).click();
    if (!(await page.locator('[role=option][aria-selected=true]').count())) await page.keyboard.press('ArrowDown');
    await viewer.frame();
    assert.deepEqual(await overflows(page), [], `${reason} ${view}`);
  }
}

test('fits in wide, middle and narrow windows', async () => {
  for (const [width, height] of [[1440, 900], [1024, 700], [660, 500], [390, 820], [320, 480]] as const) {
    const viewer = await openViewer({ width, height });
    await checkFits(viewer, `${width}×${height}`);
    // The narrow list has no address column.
    assert.equal(await viewer.page.locator('.request-head .address').isVisible(), width > 640, `${width}`);
    await viewer.page.close();
  }
});

test('fits with large text', async () => {
  for (const [width, height] of [[1440, 900], [390, 820]] as const) {
    const viewer = await openViewer({ width, height, textScale: 1.5 });
    await checkFits(viewer, `${width}×${height}`);
    // The rows are as high as the text needs.
    assert.equal((await row(viewer.page, '/items/29').boundingBox())?.height, 35 * 1.5);
    await viewer.page.close();
  }
});

test('connecting a phone is the next step while there is none', async () => {
  for (const [width, height] of [[1440, 900], [390, 820]] as const) {
    const { page, receive } = await openViewer({ width, height, sources: [], entries: [] });
    await page.locator('h1', { hasText: 'Connect a phone' }).waitFor();
    assert.equal(await page.locator('.bar-phones').textContent(), 'No phone yet');
    // In a narrow window Clear is in the menu.
    assert.equal(await page.locator('.bar').getByRole('button', { name: 'Clear' }).count(), width > 640 ? 1 : 0);
    assert.deepEqual(await overflows(page), [], `${width}`);

    // The phone went away: the button is in the bar.
    await receive({ t: 'sources', items: [source('a', { name: 'Phone A', isOnline: false })] });
    assert.equal(await sideItem(page, 'Phone A').locator('.side-note').textContent(), 'Offline');
    const connect = page.locator('.bar').getByRole('button', { name: 'Connect a phone' });
    await connect.click();
    assert.deepEqual(await overflows(page), [], `${width} offline`);
    await page.close();
  }
});

test('waiting requests stay visible (the paused panel)', async () => {
  const viewer = await openViewer({ width: 600, height: 700 });
  const { page, receive, parts } = viewer;
  const expiresAt = Date.now() + 60_000;
  await receive({ t: 'paused', items: Array.from({ length: 9 }, (_, i) => ({ ...entry(0), key: `${i}`, isResponse: i % 2 === 1, expiresAt })) });
  for (const view of ['Timeline', 'List']) {
    await page.getByRole('button', { name: view, exact: true }).click();
    await page.getByRole('status').filter({ hasText: '9 requests wait for you' }).waitFor();
  }
  const panel = page.locator('.paused');
  assert.ok((await panel.boundingBox())!.height <= 170);
  assert.match(await panel.textContent() ?? '', /Load item 0: the answerPhone A, continues in (1:00|0:5\d)/);
  assert.deepEqual(await overflows(page), []);

  parts.set('paused/1', null);
  await panel.getByRole('button', { name: 'Edit' }).nth(1).click();
  await page.getByRole('status').filter({ hasText: 'This request already continued.' }).waitFor();

  viewer.answer = () => ({ error: 'The phone is offline.' });
  await panel.getByRole('button', { name: 'Continue' }).nth(2).click();
  await page.getByRole('status').filter({ hasText: 'The phone is offline.' }).waitFor();
  assert.deepEqual({ ...viewer.sent.at(-1), command: undefined }, { t: 'resume', key: '2', edits: {}, command: undefined });

  // Edit loads the parts first, then the editor opens. Last, as the editor covers the page.
  const loaded = page.waitForRequest(/\/api\/paused\/0\?/);
  await panel.getByRole('button', { name: 'Edit' }).first().click();
  await loaded;
});

test('phones, domains, pins and "Show only" choose the list', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  assert.equal(await shownCount(viewer), 30);
  await sideItem(page, 'Phone A').click();
  assert.equal(await shownCount(viewer), 15);
  assert.equal(await sideItem(page, 'Phone A').getAttribute('aria-current'), 'true');
  await sideItem(page, 'Problems').click();
  assert.equal(await shownCount(viewer), 7);
  await sideItem(page, 'Changed').click();
  await page.getByText('Nothing here.').waitFor();
  await sideItem(page, 'Everything').click();

  // Both phones have this domain.
  await sideItem(page, 'two.example').click();
  assert.equal(await shownCount(viewer), 10);
  await page.getByRole('button', { name: 'More for two.example' }).click();
  await page.getByRole('menuitem', { name: 'Pin' }).click();
  await page.locator('.side-heading', { hasText: 'Pinned' }).waitFor();
  // Keys go on from where the domain went.
  const focused = () => page.evaluate(() => document.activeElement?.getAttribute('aria-label') ?? document.activeElement?.textContent);
  await page.waitForFunction(() => document.activeElement !== document.body);
  assert.equal(await focused(), 'More for two.example');

  await page.getByRole('button', { name: 'More for two.example' }).click();
  await page.getByRole('menuitem', { name: 'Hide' }).click();
  assert.equal(await shownCount(viewer), 20);
  assert.equal(await sideItem(page, 'two.example').count(), 0);
  await page.waitForFunction(() => document.activeElement !== document.body);
  assert.match(await focused() ?? '', /^Hidden/);
  await sideItem(page, 'Hidden').click();
  await sideItem(page, 'two.example').click();
  assert.equal(await shownCount(viewer), 10);

  // The browser remembers it.
  await page.reload();
  await page.locator('h1', { hasText: 'Connect a phone' }).waitFor();
  await viewer.receive({ t: 'sources', items: [source('a', { name: 'Phone A' }), source('b', { name: 'Phone B' })] });
  await viewer.receive({ t: 'all', items: someEntries() });
  assert.equal(await shownCount(viewer), 20);
  assert.equal(await sideItem(page, 'Hidden').locator('.side-count').textContent(), '1');
});

test('filters by text, method, status and operation', async () => {
  const viewer = await openViewer();
  const { page, receive } = viewer;
  const search = page.getByRole('textbox', { name: 'Search' });
  const filter = page.getByRole('button', { name: /^Filter/ });
  const choose = async (...names: string[]) => {
    await filter.click();
    for (const name of names) await page.getByRole(name === 'Reset' ? 'menuitem' : 'menuitemcheckbox', { name, exact: true }).click();
    await page.keyboard.press('Escape');
  };

  await search.fill('OTHER');
  assert.equal(await shownCount(viewer), 10);
  await choose('500 to 599, server problem');
  assert.equal(await shownCount(viewer), 2);
  assert.equal(await filter.textContent(), 'Filter (1)');

  await search.fill('');
  await choose('Reset', 'POST');
  assert.equal(await shownCount(viewer), 6);
  await choose('Reset', '500 to 599, server problem');
  assert.equal(await shownCount(viewer), 7);
  await choose('Reset', 'GetUser');
  assert.equal(await shownCount(viewer), 3);
  await filter.click();
  assert.deepEqual(await page.locator('.menu-title').allTextContents(), ['Status', 'Method', 'GraphQL']);
  await page.keyboard.press('Escape');

  // New requests are filtered too.
  await receive({ t: 'entries', items: [entry(31), entry(32, { operation: 'GetUser' })] });
  assert.equal(await shownCount(viewer), 4);
  await receive({ t: 'removed', ids: [10, 20, 30, 32] });
  await page.getByText('Nothing here.').waitFor();
  await filter.click();
  assert.deepEqual(await page.locator('.menu-title').allTextContents(), ['Status', 'Method']);
  await page.keyboard.press('Escape');
  await page.getByRole('button', { name: 'Reset the search and the filter' }).click();
  assert.equal(await shownCount(viewer), 28);
  assert.equal(await filter.textContent(), 'Filter');
});

test('a paused list keeps new requests until it continues', async () => {
  const viewer = await openViewer();
  const { page, receive } = viewer;
  await page.getByRole('button', { name: 'Pause' }).click();
  await receive({ t: 'entries', items: [entry(30), entry(31), entry(32)] });
  assert.equal(await shownCount(viewer), 30);
  await page.getByRole('button', { name: 'Continue (2 new)' }).click();
  assert.equal(await shownCount(viewer), 32);
});

test('new requests do not move the rows the person looks at', async () => {
  const viewer = await openViewer({ entries: someEntries(500) });
  const { page, receive } = viewer;
  const list = page.getByRole('listbox');
  await list.evaluate((element) => { element.scrollTop = 3005; });
  await viewer.frame();
  const visible = row(page, '/items/409');
  const before = (await visible.boundingBox())!.y;
  await receive({ t: 'entries', items: Array.from({ length: 50 }, (_, i) => entry(501 + i)) });
  assert.equal((await visible.boundingBox())!.y, before);
  // Also when the list becomes another one that still has the row.
  await receive({ t: 'removed', ids: [520, 530, 540] });
  assert.equal((await visible.boundingBox())!.y, before);
  // The search leaves out rows in between, but the first one in view stays where it is.
  const first = row(page, '/items/415');
  const firstBefore = (await first.boundingBox())!.y;
  await page.getByRole('textbox', { name: 'Search' }).fill('items');
  await viewer.frame();
  assert.equal((await first.boundingBox())!.y, firstBefore);

  // At the top the newest one comes into view.
  await list.evaluate((element) => { element.scrollTop = 0; });
  await viewer.frame();
  await receive({ t: 'entries', items: [entry(551)] });
  assert.ok(await isInView(page, '/items/551'));
});

test('the phone is in the list only when there are several', async () => {
  const viewer = await openViewer();
  const { page, receive } = viewer;
  assert.ok(await row(page, 'Phone A').count());
  await receive({ t: 'sources', items: [source('a', { name: 'Phone A' })] });
  assert.equal(await row(page, 'Phone A').count(), 0);
  assert.equal(await page.locator('.request-head .phone').count(), 0);

  // And only when the list has room for it.
  const narrow = await openViewer({ width: 660, height: 500 });
  assert.equal(await narrow.page.locator('.request > .phone').first().isVisible(), false);
});

test('keyboard moves through the list and keeps the row in view', async () => {
  const { page } = await openViewer({ entries: someEntries(200) });
  const press = (key: string) => page.keyboard.press(key);
  await press('ArrowDown');
  assert.equal(await selectedAddress(page), '/items/200');
  await press('ArrowDown');
  assert.equal(await selectedAddress(page), '/items/199');
  for (let i = 0; i < 5; i++) await press('PageDown');
  assert.equal(await selectedAddress(page), '/items/149');
  assert.ok(await isInView(page, '/items/149'));
  await press('End');
  assert.equal(await selectedAddress(page), '/items/1');
  assert.ok(await isInView(page, '/items/1'));
  await press('Home');
  assert.equal(await selectedAddress(page), '/items/200');
  assert.ok(await isInView(page, '/items/200'));
  await press('Escape');
  assert.equal(await page.locator('[role=option][aria-selected=true]').count(), 0);

  // A click selects too. The details open and make the list shorter, but the row stays in view.
  const list = (await page.getByRole('listbox').boundingBox())!;
  await page.mouse.click(list.x + 200, list.y + list.height - 20);
  const address = (await selectedAddress(page))!;
  assert.ok((await page.getByRole('listbox').boundingBox())!.height < list.height / 2);
  assert.ok(await isInView(page, address));
  // The list says which one it is.
  const id = address.split('/').at(-1);
  assert.equal(await page.getByRole('listbox', { name: 'Requests. Move with the arrow keys.' }).getAttribute('aria-activedescendant'), `request-${id}`);
});

test('keyboard: search, copy, pause and clear', async () => {
  const viewer = await openViewer();
  const { page, sent } = viewer;
  await page.keyboard.press('ArrowDown');
  await page.keyboard.press('c');
  await page.getByRole('status').filter({ hasText: 'cURL command copied' }).waitFor();
  assert.match(await viewer.clipboard(), /^curl -X POST 'https:\/\/two\.example\/other\/30/);

  await page.keyboard.press('p');
  await page.getByRole('button', { name: 'Continue (0 new)' }).waitFor();
  await page.keyboard.press('p');
  await page.getByRole('button', { name: 'Pause' }).waitFor();

  // A letter in a text field is text.
  await page.evaluate(() => navigator.clipboard.writeText('before'));
  await page.keyboard.press('/');
  await page.keyboard.press('c');
  const search = page.getByRole('textbox', { name: 'Search' });
  assert.equal(await search.inputValue(), 'c');
  assert.equal(await viewer.clipboard(), 'before');
  await page.keyboard.press('Enter');
  assert.equal(await search.evaluate((element) => element === document.activeElement), false);

  await page.keyboard.press('Control+k');
  assert.deepEqual(sent.at(-1), { t: 'clear' });
});

test('saving warns that the file may hold secrets', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  for (const [item, file] of [['Save the list as HAR…', /^requests\.har$/], ['Save everything as a session…', /\.session$/]] as const) {
    await page.getByRole('button', { name: 'More', exact: true }).click();
    await page.getByRole('menuitem', { name: item }).click();
    const dialog = page.getByRole('dialog', { name: 'This file may contain secrets' });
    await dialog.waitFor();
    const saved = viewer.nextFile();
    await dialog.getByRole('button', { name: 'Save file' }).click();
    const { name, text } = await saved;
    assert.match(name, file);
    if (name.endsWith('.har')) assert.equal(JSON.parse(text).log.entries.length, 30);
  }
});

test('a session gets the large bodies from the phone first', async () => {
  const viewer = await openViewer({ entries: someEntries().map((item) => ((item.id as number) > 28 ? { ...item, onPhone: ['responseBody'] } : item)) });
  const { page } = viewer;
  const asked: string[] = [];
  page.on('request', (request) => request.url().includes('/api/requests/') && asked.push(new URL(request.url()).pathname));
  viewer.gone.add('requests/30');
  await page.getByRole('button', { name: 'More', exact: true }).click();
  await page.getByRole('menuitem', { name: 'Save everything as a session…' }).click();
  const saved = viewer.nextFile();
  await page.getByRole('dialog', { name: 'This file may contain secrets' }).getByRole('button', { name: 'Save file' }).click();
  assert.match((await saved).name, /\.session$/);
  assert.deepEqual(asked.sort(), ['/api/requests/29', '/api/requests/30']);
  await page.getByRole('status').filter({ hasText: '1 large body could not be got from the phone. The file marks them as not available.' }).waitFor();
});

test('typing into the search with 2,000 requests updates the list at once', async () => {
  const entries = someEntries(2000);
  const viewer = await openViewer({ entries });
  const { page } = viewer;
  // Only the rows in view are drawn.
  assert.ok(await page.getByRole('option').count() < 100);
  const search = page.getByRole('textbox', { name: 'Search' });
  await search.focus();
  let typed = '';
  // Only in the addresses, not in the names.
  for (const text of ['other/', 'other/1', 'other/19']) {
    await page.keyboard.type(text.slice(typed.length));
    typed = text;
    await viewer.frame();
    const expected = entries.filter((json) => (json.url as string).includes(text));
    const first = page.getByRole('option').first();
    assert.equal(await first.getAttribute('aria-setsize'), `${expected.length}`, text);
    assert.equal(await first.locator('.address').textContent(), new URL(expected.at(-1)!.url as string).pathname, text);
  }
});
