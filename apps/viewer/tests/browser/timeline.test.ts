// The timeline in real Chrome.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { Page } from 'playwright-core';
import { entry, openViewer, source, type Options } from './viewer.ts';

/** A request to `path` that was sent `secondsAgo`. */
const at = (id: number, secondsAgo: number, path: string, change: Record<string, unknown> = {}) =>
  entry(id, { url: `https://one.example/${path}`, sentAt: Date.now() - secondsAgo * 1000, duration: 100, ...change });

async function openTimeline(entries: Options['entries'], { isOnline = true, ...options }: Options & { isOnline?: boolean } = {}) {
  const viewer = await openViewer({ sources: [source('a', { name: 'Phone A', isOnline })], entries, ...options });
  await viewer.page.getByRole('button', { name: 'Timeline', exact: true }).click();
  return { ...viewer, timeline: viewer.page.locator('.timeline') };
}

/** The pill whose name starts with `label`. */
const pill = (page: Page, label: string) => page.locator(`.timeline .pill[aria-label^="${label}"]`);
const areas = (page: Page) => page.locator('.lane-label').allTextContents();
const selectedPill = (page: Page) => page.locator('.pill[aria-current=true]').getAttribute('aria-label');

test('has a row for each area and opens the same details', async () => {
  const { page, timeline } = await openTimeline([at(1, 200, 'orders'), at(2, 40, 'orders', { duration: 6000 }), at(3, 30, 'cakes/3', { status: 500 })]);
  assert.deepEqual(await areas(page), ['Orders', 'Cakes']);
  // A slow one is a bar in proportion to its time.
  const dot = (await pill(page, 'Load cake 3, Server problem').boundingBox())!;
  const bar = (await pill(page, 'Load orders, Slow').boundingBox())!;
  assert.equal(dot.width, 14);
  assert.ok(bar.width > 100, `${bar.width}`);
  assert.ok(bar.x < dot.x);
  await timeline.getByText('Now', { exact: true }).waitFor();

  await pill(page, 'Load cake 3').click();
  await page.locator('.details-header').getByText('Load cake 3').first().waitFor();
  assert.equal(await selectedPill(page), 'Load cake 3, Server problem, 0.1 s');

  // An older one is one step back, and "Now" returns.
  await timeline.getByRole('button', { name: '‹ 1 earlier' }).click();
  await pill(page, 'Load orders, Worked').waitFor();
  assert.equal(await timeline.getByText('1 minute ago').count(), 0);
  await timeline.getByRole('button', { name: '2 later ›' }).waitFor();
  await timeline.getByRole('button', { name: 'Now' }).click();
  await timeline.getByText('1 minute ago').waitFor();

  // Dragging sideways moves in time without choosing what it started on, and so does a sideways wheel.
  const track = (await page.locator('.track').first().boundingBox())!;
  await page.mouse.move(track.x + 300, track.y + 10);
  await page.mouse.down();
  await page.mouse.move(track.x + 700, track.y + 10, { steps: 5 });
  await page.mouse.up();
  await timeline.getByRole('button', { name: 'Now' }).waitFor();
  assert.equal(await selectedPill(page), 'Load cake 3, Server problem, 0.1 s');
  await page.mouse.wheel(2000, 0);
  await timeline.getByText('1 minute ago').waitFor();
});

test('requests at the same moment can each be chosen', async () => {
  const { page } = await openTimeline([1, 2, 3].map((id) => at(id, 20, `cakes/${id}`, { status: id === 2 ? 404 : 200 })));
  await pill(page, '3 requests').click();
  // Newest first.
  assert.deepEqual(await page.getByRole('menuitem').allTextContents(), ['Load cake 3, Worked', 'Load cake 2, Not found', 'Load cake 1, Worked']);
  await page.getByRole('menuitem', { name: 'Load cake 2, Not found' }).click();
  await page.locator('.details-header').getByText('Load cake 2').first().waitFor();
  assert.equal(await selectedPill(page), '3 requests');
  assert.equal(await page.getByRole('menu').count(), 0);
});

test('works with the keyboard', async () => {
  const { page } = await openTimeline([at(1, 50, 'orders/1'), at(2, 30, 'orders/2'), at(3, 28, 'cakes/3'), at(4, 5, 'cakes/4'), at(5, 4, 'orders/5')]);
  assert.deepEqual(await areas(page), ['Orders', 'Cakes']);
  const press = async (key: string) => {
    await page.keyboard.press(key);
    return (await selectedPill(page))?.split(',')[0];
  };
  assert.equal(await press('ArrowLeft'), 'Load order 5');

  // The parts of the details keep their own keys, and the list its other keys.
  await page.getByRole('tab', { selected: true }).focus();
  await page.keyboard.press('ArrowRight');
  assert.equal(await page.getByRole('tab', { selected: true }).textContent(), 'Request');
  assert.equal(await selectedPill(page), 'Load order 5, Worked, 0.1 s');
  // Other buttons of the details leave them to the timeline.
  await page.locator('.details').getByRole('button', { name: 'Raw' }).click();
  assert.equal(await page.evaluate(() => document.activeElement?.textContent), 'Readable');
  assert.equal(await press('ArrowLeft'), 'Load order 2');
  assert.equal(await press('ArrowRight'), 'Load order 5');
  await page.evaluate(() => (document.activeElement as HTMLElement).blur());
  assert.equal(await press('PageUp'), 'Load order 5');
  assert.equal(await press('PageDown'), 'Load order 1');
  await page.keyboard.press('Escape');
  assert.equal(await page.locator('.pill[aria-current=true]').count(), 0);
});

test('shows an opened session at its own time', async () => {
  const sentAt = (id: number) => new Date(2026, 0, 2, 10, id).getTime();
  const { page, timeline } = await openTimeline([1, 2, 3, 4].map((id) => entry(id, { url: `https://one.example/cakes/${id}`, sentAt: sentAt(id) })), { isOnline: false });
  await pill(page, 'Load cake 4').waitFor();
  assert.equal(await pill(page, 'Load cake 1').count(), 0);
  assert.equal(await timeline.getByText('Now', { exact: true }).count(), 0);
  await timeline.getByText(/10:04:0/).waitFor();
  // Choosing an older one brings it into view.
  await page.keyboard.press('Home');
  await page.keyboard.press('Home');
  await pill(page, 'Load cake 1').waitFor();
  await timeline.getByRole('button', { name: 'Latest' }).waitFor();
});

test('search and the left side apply to it too', async () => {
  const { page } = await openTimeline([at(1, 20, 'orders', { status: 500 }), at(2, 20, 'cakes')]);
  await page.locator('.sidebar .side-choose').filter({ hasText: 'Problems' }).click();
  await page.locator('.lane-label', { hasText: 'Cakes' }).waitFor({ state: 'detached' });
  assert.deepEqual(await areas(page), ['Orders']);
  await page.locator('.sidebar .side-choose').filter({ hasText: 'Everything' }).click();
  await page.getByRole('textbox', { name: 'Search' }).fill('cakes');
  await page.locator('.lane-label', { hasText: 'Orders' }).waitFor({ state: 'detached' });
  assert.deepEqual(await areas(page), ['Cakes']);
});

test('a phone with a wrong clock is still at "Now"', async () => {
  const { page, receive } = await openTimeline([]);
  await receive({ t: 'entries', items: [at(1, 3600, 'cakes'), at(2, 3599, 'orders')] });
  const track = (await page.locator('.track').first().boundingBox())!;
  for (const label of ['Load cakes', 'Load orders']) {
    const box = (await pill(page, label).boundingBox())!;
    assert.ok(box.x >= track.x && box.x + box.width <= track.x + track.width + 0.5, label);
  }
});

test('waiting requests stay visible in the timeline', async () => {
  const { page, receive, timeline } = await openTimeline([at(1, 10, 'orders')], { width: 600, height: 700 });
  const expiresAt = Date.now() + 60_000;
  await receive({ t: 'paused', items: Array.from({ length: 9 }, (_, i) => ({ ...entry(0), key: `${i}`, isResponse: i % 2 === 1, expiresAt })) });
  const panel = page.getByRole('status').filter({ hasText: '9 requests wait for you' });
  assert.ok(await panel.isVisible());
  assert.ok(await pill(page, 'Load orders').isVisible());
  assert.ok((await timeline.boundingBox())!.y + 31 < 700);
});

test('fits in wide, middle and narrow windows', async () => {
  for (const [width, height, textScale = 1] of [[1440, 900], [660, 500], [390, 820], [1440, 900, 1.5], [390, 820, 1.5], [320, 480]] as const) {
    const { page } = await openTimeline([
      at(1, 400, 'orders'), at(2, 200, 'orders'), at(3, 40, 'orders', { duration: 6000 }), at(4, 30, 'cakes/4', { status: 500 }),
      at(5, 20, 'a-very-long-name-for-an-area-of-the-app'), ...[6, 7, 8].map((id) => at(id, 0.2, `stores/${id}`)),
    ], { width, height, textScale });
    // With the details open, and moved back in time so that the axis has all its buttons.
    await page.keyboard.press('ArrowLeft');
    await page.locator('.timeline').getByRole('button', { name: /earlier/ }).click();
    await page.locator('.timeline').getByRole('button', { name: 'Now' }).waitFor();
    const problems = await page.evaluate(() => {
      const found: string[] = [];
      if (document.documentElement.scrollWidth > innerWidth) found.push('the page is wider than the window');
      const axis = document.querySelector('.timeline-axis')!;
      if (axis.scrollWidth > axis.clientWidth + 1) found.push(`the axis is cut: ${axis.textContent}`);
      const parts = [...axis.querySelectorAll(':scope > :not(.grow)')].map((part) => part.getBoundingClientRect());
      if (axis.querySelector('.axis-start > *')!.getBoundingClientRect().right > parts[0]!.right + 0.5) found.push('"earlier" is wider than its room');
      parts.slice(1).forEach((part, index) => part.left < parts[index]!.right - 0.5 && found.push(`the axis overlaps: ${axis.textContent}`));
      for (const element of document.querySelectorAll('.timeline :is(.lane, .lane-label, .track, .timeline-axis > *)')) {
        const box = element.getBoundingClientRect();
        if (box.left < -0.5 || box.right > innerWidth + 0.5) found.push(`outside: ${element.className} ${element.textContent}`);
      }
      for (const label of document.querySelectorAll('.lane-label')) {
        if (label.scrollHeight > label.clientHeight + 1) found.push(`more than one line: ${label.textContent}`);
      }
      return found;
    });
    assert.deepEqual(problems, [], `${width}×${height}, text ×${textScale}`);
    // The end of the axis is at the end of the tracks.
    const track = (await page.locator('.track').first().boundingBox())!;
    const end = (await page.locator('.timeline-axis > :last-child').boundingBox())!;
    assert.ok(Math.abs(end.x + end.width - (track.x + track.width)) < 1, `${width}`);
    await page.close();
  }
});

test('a click on another number opens its menu, and a menu closes when its pill moves', async () => {
  const { page } = await openTimeline([
    ...[1, 2, 3].map((id) => at(id, 30, `cakes/${id}`)), ...[4, 5].map((id) => at(id, 10, `cakes/${id}`)),
    ...Array.from({ length: 30 }, (_, i) => at(6 + i, 20, `area${String.fromCharCode(97 + (i % 26)).repeat(3 + Math.floor(i / 26))}`)),
  ], { height: 500 });
  const menu = (count: number) => page.getByRole('menu', { name: `${count} requests` });
  await pill(page, '3 requests').click();
  await menu(3).waitFor();
  await pill(page, '2 requests').click();
  await menu(2).waitFor();
  assert.equal(await page.getByRole('menu').count(), 1);

  await page.locator('.lanes').evaluate((element) => element.scrollBy(0, 40));
  await menu(2).waitFor({ state: 'detached' });
  await page.locator('.lanes').evaluate((element) => element.scrollTo(0, 0));
  await pill(page, '3 requests').click();
  await menu(3).waitFor();
  await page.setViewportSize({ width: 1000, height: 500 });
  await menu(3).waitFor({ state: 'detached' });
});

test('moving back before the first request stays at "Now" when that was a moment ago', async () => {
  const { page, timeline } = await openTimeline([at(1, 5, 'orders')]);
  await page.locator('.track').first().hover();
  await page.mouse.wheel(-50, 0);
  await page.waitForTimeout(100);
  await timeline.getByText('1 minute ago').waitFor();
  assert.equal(await timeline.getByRole('button', { name: 'Now' }).count(), 0);
});

test('a drag ends when the button is released outside the timeline', async () => {
  const { page, timeline } = await openTimeline([at(1, 300, 'orders'), at(2, 5, 'orders')]);
  const track = (await page.locator('.track').first().boundingBox())!;
  await page.mouse.move(track.x + 300, track.y + 10);
  await page.mouse.down();
  await page.mouse.move(track.x + 300, 5, { steps: 5 });
  await page.mouse.up();
  await page.mouse.move(track.x + 300, track.y + 10);
  await page.mouse.move(track.x + 500, track.y + 10, { steps: 5 });
  await page.waitForTimeout(100);
  await timeline.getByText('1 minute ago').waitFor();
});
