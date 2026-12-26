// The details, the body view and comparing two requests, in real Chrome.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { Page } from 'playwright-core';
import { choose, defaultParts, entry, isInView, openViewer, someEntries, source, until, type Viewer } from './viewer.ts';

const details = (page: Page) => page.locator('.details');
const text = (page: Page, shown: string) => details(page).getByText(shown, { exact: true });
const tab = (page: Page, name: string) => page.getByRole('tab', { name, exact: true });

/** All drawn rows of the body as "label: value", from top to bottom. */
const rowsOf = (page: Page) => page.evaluate(() => [...document.querySelectorAll('.body-view :is(.body-row, .body-title)')]
  .sort((a, b) => a.getBoundingClientRect().top - b.getBoundingClientRect().top)
  .map((row) => (row.matches('.body-title') ? [row] : [...row.querySelectorAll(':scope > .body-label, :scope > .body-value')])
    .map((part) => part.textContent!.trim()).filter(Boolean).join(': ')));

test('the details show the result first, then one tab', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  await viewer.receive({ t: 'entries', items: [entry(31, { duration: 2400, labels: ['Edited'], againOf: 30 })] });
  await choose(viewer);
  for (const shown of ['Load item 31', 'GET https://one.example/items/31?page=1', 'Edited by you', '2.40 s']) await text(page, shown).waitFor();
  // Readable: words for names, and the list closed.
  await text(page, 'Items').waitFor();
  await text(page, '2 items').waitFor();
  assert.equal(await details(page).getByText('needle').count(), 0);

  await tab(page, 'Request').click();
  for (const shown of ['Query', 'Page', 'Body', 'Ada']) await text(page, shown).waitFor();
  await tab(page, 'Headers').click();
  for (const shown of ['content-type', 'x-response', 'yes']) await text(page, shown).waitFor();
  assert.equal(await page.getByRole('button', { name: 'Raw' }).count(), 0);

  await tab(page, 'Response').click();
  await page.getByRole('button', { name: 'Raw' }).click();
  await text(page, '"items": [').waitFor();
  await text(page, '"text": "needle"').waitFor();

  // Raw stays for the next request.
  await page.getByRole('button', { name: 'Open the first one' }).click();
  await text(page, 'Get user').waitFor();
  await text(page, '"items": [').waitFor();
});

test('a very long address opens completely', async () => {
  const viewer = await openViewer({ width: 390, height: 820 });
  const { page } = viewer;
  await viewer.receive({ t: 'entries', items: [entry(31, { url: `https://one.example/${'long-'.repeat(100)}end` })] });
  await choose(viewer);
  const address = details(page).locator('.details-address > p');
  await address.waitFor();
  // The list keeps its own height next to the details.
  assert.equal((await page.locator('.split.column > .pane').first().boundingBox())!.height, 236);
  const before = (await address.boundingBox())!.height;
  // Three lines first.
  assert.ok(Math.abs(before - 3 * Number.parseFloat(await address.evaluate((p) => getComputedStyle(p).lineHeight))) < 1);
  await page.getByRole('button', { name: 'Show the whole address' }).click();
  assert.ok((await address.boundingBox())!.height > before * 2);
  await page.getByRole('button', { name: 'Show less' }).waitFor();
});

test('search in details opens the tab with the match', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  await choose(viewer);
  const search = page.getByRole('textbox', { name: 'Search in details' });
  assert.equal(await search.count(), 0);
  await page.getByRole('button', { name: 'Search in details' }).click();
  await search.fill('needle');
  await details(page).getByText('1 of 1', { exact: true }).waitFor();
  await tab(page, 'Response (1)').waitFor();
  // It opened the closed list and the item around the match.
  await page.locator('.body-row.active', { hasText: 'needle' }).waitFor();

  await search.fill('x response');
  await tab(page, 'Headers (1)').waitFor();
  await page.locator('.body-row', { hasText: 'x-response' }).waitFor();

  // Esc closes the search, and the next one the details.
  await page.keyboard.press('Escape');
  await search.waitFor({ state: 'detached' });
  await page.keyboard.press('Escape');
  await details(page).waitFor({ state: 'detached' });
});

test('sending again asks first, and Enter means no', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  await choose(viewer);
  const sendAgain = page.getByRole('button', { name: 'Send again', exact: true });
  await sendAgain.click();
  const dialog = page.getByRole('dialog', { name: 'Send this request again?' });
  await dialog.getByText('POST https://two.example/other/30?page=1', { exact: true }).waitFor();
  await page.keyboard.press('Enter');
  await dialog.waitFor({ state: 'detached' });
  assert.equal(viewer.sent.filter((message) => message.t === 'send').length, 0);

  await sendAgain.click();
  await dialog.getByRole('button', { name: 'Send again' }).click();
  await page.getByText('Sent again. The result is in the list.').waitFor();
  const sent = viewer.sent.filter((message) => message.t === 'send');
  assert.deepEqual(sent, [{ t: 'send', id: 30, edits: {}, command: sent[0]!.command }]);
});

test('says why a request can only be viewed', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  await viewer.receive({ t: 'entries', items: [entry(31, { viewOnly: 'manual' })] });
  await choose(viewer);
  await details(page).getByText('View only: the app added').waitFor();
  assert.ok(await page.getByRole('button', { name: 'Send again', exact: true }).isDisabled());

  await viewer.receive({ t: 'sources', items: [source('a', { name: 'Phone A', control: false })] });
  await choose(viewer, 2);
  await text(page, 'Get user').waitFor();
  await details(page).getByText('Turn on "Control from computer" on Phone A first.').waitFor();
  assert.ok(await page.getByRole('button', { name: 'Send again', exact: true }).isDisabled());
});

test('captured text is never anything but text', async () => {
  const html = '<img src=x onerror=alert(1)><script>1</script>';
  const link = 'javascript:alert(2)';
  const entries = someEntries();
  entries[29] = { ...entries[29], name: `<a href="${link}">name</a>`, url: `${link}//<img src=x>`, operation: null };
  const viewer = await openViewer({ sources: [source('a', { name: '<b onclick=alert(3)>phone</b>' }), source('b')], entries });
  const { page } = viewer;
  const alerts: string[] = [];
  page.on('dialog', (dialog) => void alerts.push(dialog.message()));
  viewer.parts.set('requests/30', [`{"<img src=x>":"<i>header</i>"}`, ...defaultParts.slice(1, 5), JSON.stringify(`${html} \u202eevil`)]);
  await choose(viewer);
  await text(page, `<a href="${link}">name</a>`).waitFor();
  await details(page).locator('.details-address', { hasText: link }).waitFor();
  await text(page, '<b onclick=alert(3)>phone</b>').waitFor();
  await page.locator('.body-row', { hasText: '<script>1</script>' }).waitFor();
  // Text that turns the direction around stays inside its own place.
  assert.equal(await page.locator('.body-row .value', { hasText: '\u202eevil' }).evaluate((element) => getComputedStyle(element).unicodeBidi), 'isolate');
  await tab(page, 'Headers').click();
  await text(page, '<i>header</i>').waitFor();

  // Compared too.
  await page.getByRole('button', { name: 'Change', exact: true }).click();
  await page.getByRole('menuitem', { name: 'Compare with another' }).click();
  await choose(viewer, 2);
  await page.getByRole('button', { name: 'Compare', exact: true }).click();
  await page.getByRole('dialog').getByText(`${link}//<img src=x>`, { exact: true }).waitFor();

  const made = await page.evaluate(() => document.querySelectorAll(':is(.details, dialog) :is(img, script, a, i, b, [href], [src], [onclick], [onerror])').length);
  assert.equal(made, 0);
  assert.deepEqual(alerts, []);
});

test('a broken request from a phone breaks only its details', async () => {
  const viewer = await openViewer({ expectedErrors: /JSON|Unexpected|Minified React error/ });
  const { page } = viewer;
  viewer.parts.set('requests/30', ['{"a":', ...defaultParts.slice(1)]);
  await choose(viewer);
  await page.getByText('This request can not be shown.').waitFor();
  assert.equal(await page.locator('.request').count() > 0, true, 'the list stays');
  await page.keyboard.press('ArrowDown');
  await tab(page, 'Response').waitFor();
});

test('says when a request is no longer there', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  viewer.parts.set('requests/30', null);
  await choose(viewer);
  await text(page, 'This request is no longer in the viewer.').waitFor();
  assert.equal(await page.getByRole('tab').count(), 0);
  assert.ok(await page.getByRole('button', { name: 'Send again', exact: true }).isDisabled());
});

test('a body the phone no longer has is marked, here and in a HAR file', async () => {
  const viewer = await openViewer({ entries: someEntries().map((item) => (item.id === 30 ? { ...item, onPhone: ['responseBody'] } : item)) });
  const { page } = viewer;
  viewer.parts.set('requests/30', [...defaultParts.slice(0, 5), 'null']);
  viewer.gone.add('requests/30');
  await choose(viewer);
  await text(page, 'The body is no longer available on the phone: it cleared its list, restarted or disconnected before the body was opened here.').waitFor();
  // What the viewer kept is still shown.
  assert.ok(await tab(page, 'Request').isVisible());

  await page.getByRole('button', { name: 'Copy or save more' }).click();
  await page.getByRole('menuitem', { name: 'Save as HAR…' }).click();
  const file = viewer.nextFile();
  await page.getByRole('dialog', { name: 'This file may contain secrets' }).getByRole('button', { name: 'Save file' }).click();
  assert.match((await file).text, /not available: the phone did not send this body/);
  await page.getByRole('status').filter({ hasText: '1 large body could not be got from the phone.' }).waitFor();
});

test('a body the phone did not send in time can be tried again', async () => {
  const viewer = await openViewer({ entries: someEntries().map((item) => (item.id === 30 ? { ...item, onPhone: ['responseBody'] } : item)) });
  const { page } = viewer;
  viewer.parts.set('requests/30', [...defaultParts.slice(0, 5), 'null']);
  viewer.late.add('requests/30');
  await choose(viewer);
  await text(page, 'The phone did not send the body in time. Open the request again to try again.').waitFor();
});

test('saving a request warns that the file may hold secrets', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  let isSaved = false;
  page.on('download', () => (isSaved = true));
  await choose(viewer);
  await page.getByRole('button', { name: 'Copy or save more' }).click();
  await page.getByRole('menuitem', { name: 'Save as HAR…' }).click();
  const dialog = page.getByRole('dialog', { name: 'This file may contain secrets' });
  await dialog.waitFor();
  assert.equal(isSaved, false);
  const file = viewer.nextFile();
  await dialog.getByRole('button', { name: 'Save file' }).click();
  const { name, text: har } = await file;
  assert.equal(name, 'request-30.har');
  assert.match(har, /"url": ?"https:\/\/two.example\/other\/30/);
});

test('two requests can be compared', async () => {
  for (const [width, height] of [[1440, 900], [390, 820]] as const) {
    const viewer = await openViewer({ width, height });
    const { page } = viewer;
    viewer.parts.set('requests/28', [...defaultParts.slice(0, 5), '{"b":2,"a":1}']);
    viewer.parts.set('requests/27', [...defaultParts.slice(0, 5), '{"a":1,"b":3,"c":[1]}']);
    await choose(viewer, 3);
    await text(page, 'Load item 28').waitFor();
    await page.getByRole('button', { name: 'Change', exact: true }).click();
    await page.getByRole('menuitem', { name: 'Compare with another' }).click();
    await page.getByText('Choose another request').waitFor();
    await choose(viewer, 4);
    await text(page, 'Load other 27').waitFor();
    await page.getByRole('button', { name: 'Compare', exact: true }).click();
    const dialog = page.getByRole('dialog', { name: 'Differences' });
    await dialog.getByText('The same in both: query', { exact: false }).waitFor();
    const names = await dialog.locator('.comparison-list .comparison-row > :first-child').allTextContents();
    assert.deepEqual(names, ['Address', 'Status', 'b', 'c']);
    assert.equal(await dialog.getByText('Not there').count(), 1);
    assert.equal(await page.evaluate(() => document.activeElement?.textContent), 'Close');
    const fits = await dialog.evaluate((element) => element.scrollWidth <= element.clientWidth);
    assert.ok(fits, `${width}`);
    await dialog.getByRole('button', { name: 'Close' }).click();
    await dialog.waitFor({ state: 'detached' });
    assert.equal(await page.getByText('Choose another request').count(), 0);
  }
});

test('nested data opens and closes, and no value changes', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  viewer.parts.set('requests/30', [...defaultParts.slice(0, 5),
    '{"order_id":12345678901234567890123,"total":1.10,"isPaid":true,"customer":{"fullName":"Sample \\"S\\" customer","phone":null},' +
    '"basketItems":[{"id":"a1","name":"Cake","sizes":["S","M"]},{"note":""}],"tags":[],"more":{}}']);
  await choose(viewer);
  await page.locator('.body-row', { hasText: 'Order ID' }).waitFor();
  assert.deepEqual(await rowsOf(page), [
    'Order ID: 12345678901234567890123', 'Total: 1.10', 'Is paid: true', 'Customer', 'Full name: Sample "S" customer', 'Phone: null',
    'Basket items: 2 items', 'Tags: 0 items', 'More: Empty',
  ]);

  await page.locator('.body-row', { hasText: '2 items' }).click();
  assert.deepEqual((await rowsOf(page)).slice(6, 9), ['Basket items: 2 items', 'Item 1: Cake', 'Item 2: 1 fields']);
  await page.locator('.body-row', { hasText: 'Item 1' }).click();
  assert.deepEqual((await rowsOf(page)).slice(7, 12), ['Item 1', 'ID: a1', 'Name: Cake', 'Sizes: 2 items', 'Item 2: 1 fields']);
  // With the keyboard too.
  await page.getByRole('button', { name: 'Item 1', expanded: true }).focus();
  await page.keyboard.press('Enter');
  assert.equal((await rowsOf(page))[7], 'Item 1: Cake');
  // An open object closes too.
  await page.locator('.body-row', { hasText: 'Customer' }).first().click();
  assert.equal((await rowsOf(page))[3], 'Customer: Sample "S" customer');
});

test('a list outside and single values are readable', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  viewer.parts.set('requests/29', [defaultParts[0]!, 'null', '1.50', '[{"a":1},2]', ...defaultParts.slice(4)]);
  await choose(viewer, 2);
  await tab(page, 'Request').click();
  await page.locator('.body-title', { hasText: 'Variables' }).waitFor();
  assert.deepEqual(await rowsOf(page), ['Variables', 'Item 1: 1 fields', 'Item 2: 2', 'Body', '1.50']);
});

test('long values wrap completely, in both views', async () => {
  const words = Array.from({ length: 80 }, (_, i) => `word${i}`).join(' ');
  const long = 'x'.repeat(700);
  const viewer = await openViewer({ width: 700, height: 2000 });
  const { page } = viewer;
  viewer.parts.set('requests/30', [...defaultParts.slice(0, 5), JSON.stringify({ words, long, end: 'last' })]);
  viewer.parts.set('requests/29', [...defaultParts.slice(0, 5), JSON.stringify(`${words}\n${long}\nlast`)]);
  const check = async (view: string) => {
    await page.locator('.body-row', { hasText: 'last' }).waitFor();
    const shown = (await rowsOf(page)).join('');
    assert.ok(shown.split('x').length - 1 >= 700, view);
    for (let i = 0; i < 80; i++) assert.ok(shown.includes(`word${i}`), `${view}: word${i}`);
    // Every row fits. A space at the end of a row may stick out.
    const cut = await page.evaluate(() => [...document.querySelectorAll('.body-row.raw, .body-label, .body-row.readable > .body-value')].filter((element) => {
      const end = element.getBoundingClientRect().right - parseFloat(getComputedStyle(element).paddingRight);
      const texts = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
      const range = document.createRange();
      range.setStart(element, 0);
      for (let node = texts.nextNode(); node; node = texts.nextNode()) {
        const at = node.textContent!.trimEnd().length;
        if (at) range.setEnd(node, at);
      }
      return range.getBoundingClientRect().right > end + 1;
    }).map((element) => element.textContent));
    assert.deepEqual(cut, [], view);
  };
  await choose(viewer);
  await check('readable');
  await page.getByRole('button', { name: 'Raw' }).click();
  await check('raw');
  await choose(viewer, 2);
  await check('text');
});

test('a search match far down is shown', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  const body = JSON.stringify(Array.from({ length: 5000 }, (_, i) => ({ created_at: `day ${i}`, text: 'y'.repeat(90) })));
  viewer.parts.set('requests/30', [...defaultParts.slice(0, 5), body]);
  await choose(viewer);
  await page.getByRole('button', { name: 'Search in details' }).click();
  await page.getByRole('textbox', { name: 'Search in details' }).fill('day 4321');
  await details(page).getByText('1 of 1', { exact: true }).waitFor();
  await until(page, () => isInView(page.locator('.body-view'), page.locator('.body-row', { hasText: 'day 4321' }).first()), 'the match in readable view');
  await page.getByRole('button', { name: 'Raw' }).click();
  await page.locator('.body-row.raw', { hasText: 'day 4321' }).waitFor();
  await until(page, () => isInView(page.locator('.body-view'), page.locator('.body-row', { hasText: 'day 4321' }).first()), 'the match in raw view');
});

test('a body of 5 MB opens and scrolls to its end', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  const count = 800000;
  const body = JSON.stringify({ items: Array.from({ length: count }, (_, i) => i) });
  viewer.parts.set('requests/30', [...defaultParts.slice(0, 5), body]);
  const started = Date.now();
  await choose(viewer);
  await text(page, `${count} items`).waitFor();
  assert.ok(Date.now() - started < 5000, `opened after ${Date.now() - started} ms`);

  const view = page.locator('.body-view');
  /** Where the first drawn row in view starts in the content, and its text. */
  const top = () => view.evaluate((element) => {
    const at = element.getBoundingClientRect().top;
    const row = [...element.querySelectorAll('.body-row')].find((each) => each.getBoundingClientRect().bottom > at + 1);
    // Not drawn yet.
    if (!row) return { offset: NaN, text: '', height: element.scrollHeight };
    const index = Number(row.getAttribute('data-place')!.split(':')[1]);
    return { offset: 14 + index * 20 - (row.getBoundingClientRect().top - at), text: row.textContent!.trim(), height: element.scrollHeight };
  });
  const lastInView = async (shown: string) => {
    const box = await view.boundingBox();
    const row = await page.locator('.body-row', { hasText: new RegExp(`^${shown}$`) }).boundingBox();
    return row !== null && row.y + row.height <= box!.y + box!.height + 0.5;
  };

  await page.getByRole('button', { name: 'Raw' }).click();
  await text(page, '"items": [').waitFor();
  await view.focus();
  await page.keyboard.press('End');
  await until(page, () => lastInView('}'), 'the end in raw view');
  assert.ok(await page.locator('.body-row', { hasText: `${count - 1}` }).count());
  // Higher than a browser allows.
  assert.ok((await top()).height <= 10000000);

  await page.keyboard.press('Home');
  await until(page, async () => (await top()).offset === 0, 'the start');
  // Small steps are exact.
  await page.mouse.move(800, 700);
  await page.mouse.wheel(0, 200);
  await until(page, async () => (await top()).offset === 200, 'a step of 200 pixels');
  await page.keyboard.press('ArrowDown');
  await until(page, async () => (await top()).offset === 240, 'a step of 40 pixels');
  // The scroll bar goes in proportion.
  await view.evaluate((element) => (element.scrollTop = element.scrollHeight / 2));
  await until(page, async () => Math.abs(Number((await top()).text.replace(',', '')) - count / 2) < count / 50, 'the middle');

  await page.getByRole('button', { name: 'Readable' }).click();
  await page.getByRole('button', { name: 'Open everything' }).click();
  await view.focus();
  await page.keyboard.press('End');
  await until(page, async () => (await page.locator('.body-row', { hasText: `Item ${count}` }).count()) > 0, 'the end in readable view');
});

test('copied text has no control characters, only tabs and line breaks', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  viewer.parts.set('requests/30', [...defaultParts.slice(0, 5), JSON.stringify('one\u001b[31m\ttwo\r\nthree\u0000\u007f\u009b four\rfive 👩‍💻')]);
  await choose(viewer);
  const clean = 'one[31m\ttwo\nthree four\nfive 👩‍💻';
  await page.getByRole('button', { name: 'Copy or save more' }).click();
  await page.getByRole('menuitem', { name: 'Copy the response body' }).click();
  await page.getByText('Body of the response copied').waitFor();
  assert.equal(await viewer.clipboard(), clean);

  await page.evaluate(() => navigator.clipboard.writeText('before'));
  await page.evaluate(() => {
    const rows = [...document.querySelectorAll('.body-row')];
    const last = rows.at(-1)!;
    getSelection()!.setBaseAndExtent(rows[0]!, 0, last, last.childNodes.length);
  });
  await page.keyboard.press('ControlOrMeta+C');
  // A row draws its tabs and line breaks as spaces, but the text keeps them.
  assert.equal(await viewer.clipboard(), clean);
});

test('copying a selection takes the rows that are not drawn, and no breaks of wrapped rows', async () => {
  const viewer = await openViewer({ width: 1000, height: 900 });
  const { page } = viewer;
  const lines = Array.from({ length: 3000 }, (_, i) => `line ${i}: ${Array.from({ length: 30 }, (_, word) => `word${word}`).join(' ')}`);
  const whole = lines.join('\n');
  viewer.parts.set('requests/30', [...defaultParts.slice(0, 5), JSON.stringify(whole)]);
  await choose(viewer);
  const first = page.locator('.body-row', { hasText: 'line 3:' });
  await first.waitFor();
  const place = (await first.getAttribute('data-place'))!;
  const box = (await first.boundingBox())!;
  await page.mouse.move(box.x + 120, box.y + 10);
  await page.mouse.down();
  await page.mouse.move(box.x + 300, box.y + 50, { steps: 5 });
  await page.mouse.up();
  await page.keyboard.press('End');
  const last = page.locator('.body-row', { hasText: 'line 2998:' });
  await last.waitFor();
  // The row where the selection starts is still there.
  assert.equal(await page.locator(`[data-place="${place}"]`).count(), 1);
  const end = (await last.boundingBox())!;
  await page.keyboard.down('Shift');
  await page.mouse.click(end.x + 200, end.y + 10);
  await page.keyboard.up('Shift');
  await page.keyboard.press('ControlOrMeta+C');
  const copied = await viewer.clipboard();
  assert.ok(copied.length > 100000, `${copied.length} characters`);
  assert.ok(copied.includes('line 1500: word0 word1'));
  const at = whole.indexOf(copied);
  assert.ok(at > 0, 'the copied text is exactly a part of the body');
  assert.ok(at < whole.indexOf('line 4:'));
});

/** Selects from the start of the row with `first` to the end of the one with `last`, and copies. */
async function copyRows({ page, clipboard }: Viewer, first: string, last: string) {
  await page.locator('.body-row', { hasText: last }).waitFor();
  await page.evaluate(([first, last]) => {
    const rows = [...document.querySelectorAll('.body-row')], row = (shown: string) => rows.find((each) => each.textContent!.includes(shown))!;
    getSelection()!.setBaseAndExtent(row(first!), 0, row(last!), row(last!).childNodes.length);
  }, [first, last]);
  await page.keyboard.press('ControlOrMeta+C');
  return clipboard();
}

test('copying readable values keeps their line breaks and adds nothing where a row was full', async () => {
  const viewer = await openViewer({ width: 1000, height: 1200 });
  const url = `https://one.example/${'abcdefghij'.repeat(30)}`, trace = 'line1 of the trace\n\tline2 of the trace\n\nline4', key = 'k'.repeat(70), value = 'v'.repeat(180);
  viewer.parts.set('requests/30', [...defaultParts.slice(0, 5), JSON.stringify({ start: 1, url, trace, [key]: value, end: 'last', lines: 'one\r\ntwo' })]);
  await choose(viewer);
  assert.equal(await copyRows(viewer, 'Start', 'last'), `Start 1\nURL ${url}\nTrace ${trace}\nK${key.slice(1)} ${value}\nEnd last`);
  assert.equal(await copyRows(viewer, 'line2', 'last'), `\tline2 of the trace\n\nline4\nK${key.slice(1)} ${value}\nEnd last`);

  assert.equal(await copyRows(viewer, 'last', 'two'), 'End last\nLines one\ntwo');

  // From inside a value only the value.
  await viewer.page.evaluate(() => {
    const rows = [...document.querySelectorAll('.body-row')], at = rows.findIndex((row) => row.textContent!.includes('Kkk'));
    getSelection()!.setBaseAndExtent(rows[at]!.querySelector('.body-value .value')!.firstChild!, 3, rows[at + 2]!.querySelector('.body-value .value')!.firstChild!, 5);
  });
  await viewer.page.keyboard.press('ControlOrMeta+C');
  assert.match(await viewer.clipboard(), /^v{50,177}$/);
});

test('a tab without headers shows a remark that is as high as its row', async () => {
  const viewer = await openViewer();
  viewer.parts.set('requests/30', ['null', 'null', 'null', 'null', 'null', 'null']);
  await choose(viewer);
  await tab(viewer.page, 'Headers').click();
  const none = viewer.page.locator('.body-row', { hasText: 'None' });
  await none.first().waitFor();
  assert.deepEqual(await none.evaluateAll((rows) => rows.map((row) => row.getBoundingClientRect().height)), [20, 20]);
});

test('the next match is shown again when it is the only one', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  viewer.parts.set('requests/30', [...defaultParts.slice(0, 5), JSON.stringify({ items: Array.from({ length: 400 }, (_, i) => ({ text: `day ${i}` })) })]);
  await choose(viewer);
  await page.getByRole('button', { name: 'Raw' }).click();
  await page.getByRole('button', { name: 'Search in details' }).click();
  const search = page.getByRole('textbox', { name: 'Search in details' });
  await search.fill('day 321');
  const view = page.locator('.body-view'), match = page.locator('.body-row.active', { hasText: 'day 321' });
  const isShown = () => isInView(view, match);
  await until(page, async () => (await match.count()) > 0 && isShown(), 'the match');
  for (const next of [() => search.press('Enter'), () => page.getByRole('button', { name: 'Next match' }).click()]) {
    await view.evaluate((element) => (element.scrollTop = 0));
    await match.waitFor({ state: 'detached' });
    await next();
    await until(page, async () => (await match.count()) > 0 && isShown(), 'the match again');
  }
  // Also when its block was closed, which stays closed until then.
  await view.evaluate((element) => (element.scrollTop = 0));
  await page.locator('.body-row', { hasText: '"items"' }).click();
  await viewer.frame();
  assert.equal(await match.count(), 0);
  await search.press('Enter');
  await until(page, async () => (await match.count()) > 0 && isShown(), 'the match in a closed block');
});

test('a request that could not be loaded can be tried again', async () => {
  const viewer = await openViewer({ expectedErrors: /status of 500/ });
  const { page } = viewer;
  viewer.failing.add('requests/30');
  await choose(viewer);
  await details(page).getByText('The viewer did not answer.').waitFor();
  assert.equal(await details(page).getByText('no longer in the viewer').count(), 0);
  viewer.failing.clear();
  await page.getByRole('button', { name: 'Try again' }).click();
  await tab(page, 'Response').waitFor();
});

test('only the request that is sent again waits for its answer', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  viewer.answer = () => null;
  await choose(viewer, 3);
  const sendAgain = page.getByRole('button', { name: 'Send again', exact: true });
  await sendAgain.click();
  await page.getByRole('dialog').getByRole('button', { name: 'Send again' }).click();
  await until(page, () => sendAgain.isDisabled(), 'the wait');
  await choose(viewer);
  await text(page, 'Get user').waitFor();
  await until(page, () => sendAgain.isEnabled(), 'the other request');
  await choose(viewer, 3);
  await text(page, 'Load item 28').waitFor();
  assert.ok(await sendAgain.isDisabled());
  await viewer.receive({ t: 'result', command: viewer.sent.at(-1)!.command, error: null });
  await until(page, () => sendAgain.isEnabled(), 'the answer');
});

test('a request that was cut is not copied as cURL, and marked in a HAR file', async () => {
  const cut = { 29: ['responseBody'], 30: ['requestBody', 'responseBody'] } as Record<number, string[]>;
  const viewer = await openViewer({ entries: someEntries().map((item) => ({ ...item, cut: cut[item.id as number] ?? [] })) });
  const { page } = viewer;
  for (const id of [29, 30]) viewer.parts.set(`requests/${id}`, [...defaultParts.slice(0, 2), '"{\\"a\\":\\"bbb"', 'null', 'null', '"{\\"c\\":\\"ddd"']);
  const save = async (item: string) => {
    await page.getByRole('button', { name: 'Copy or save more' }).click();
    await page.getByRole('menuitem', { name: item }).click();
  };
  await page.evaluate(() => navigator.clipboard.writeText('before'));
  await choose(viewer);
  await save('Copy as cURL');
  await page.getByText('Not copied: this request is too large, so only its first part is here.').waitFor();
  assert.equal(await viewer.clipboard(), 'before');
  await save('Copy the request body');
  await page.getByText('First part of the body of the request copied').waitFor();

  await save('Save as HAR…');
  const file = viewer.nextFile();
  await page.getByRole('button', { name: 'Save file' }).click();
  assert.equal(JSON.parse((await file).text).log.entries[0].comment, 'Not complete, only the first part is here: requestBody, responseBody');
  await page.getByText('1 request is too large to be here completely. The file says so in a comment.').waitFor();

  // The command has nothing of the response.
  await choose(viewer, 2);
  await save('Copy as cURL');
  await page.getByText('cURL command copied').waitFor();
});

test('binary data is a file in cURL, and a comment in a HAR file', async () => {
  const viewer = await openViewer({ entries: [entry(1, { binary: ['requestBody', 'responseBody'] })] });
  const { page } = viewer;
  viewer.parts.set('requests/1', [...defaultParts.slice(0, 2), '"<binary data, 5 bytes>"', 'null', 'null', '"<binary data, 7 bytes>"']);
  const save = async (item: string) => {
    await page.getByRole('button', { name: 'Copy or save more' }).click();
    await page.getByRole('menuitem', { name: item }).click();
  };
  await choose(viewer);
  await save('Copy as cURL');
  await page.getByText('cURL command copied').waitFor();
  assert.match(await viewer.clipboard(), /--data-binary '@5-bytes-body\.bin'/);
  await save('Save as HAR…');
  const file = viewer.nextFile();
  await page.getByRole('button', { name: 'Save file' }).click();
  const text = (await file).text;
  const [{ comment, request, response }] = JSON.parse(text).log.entries;
  assert.equal(comment, 'Binary data is not here: requestBody, responseBody');
  assert.equal(request.postData.text, '');
  assert.equal(response.content.text, '');
});

test('saving a session counts only bodies that are missing in it', async () => {
  const viewer = await openViewer({ entries: [entry(1, { onPhone: ['responseBody'] })] });
  const { page } = viewer;
  await page.route(/\/api\/session/, (route) => route.fulfill({ body: 'saved', headers: { 'content-disposition': 'attachment; filename="a.session"' } }));
  const save = async () => {
    await page.getByRole('button', { name: 'More', exact: true }).click();
    await page.getByRole('menuitem', { name: 'Save everything as a session…' }).click();
    await page.getByRole('dialog').getByText('It will hold the only request as readable text').waitFor();
    const download = page.waitForEvent('download');
    await page.getByRole('button', { name: 'Save file' }).click();
    await download;
  };
  // Removed in the meantime.
  viewer.parts.set('requests/1', null);
  await save();
  await viewer.frame();
  assert.equal(await page.locator('.message:popover-open').count(), 0);
  viewer.parts.set('requests/1', defaultParts.with(5, 'null'));
  viewer.gone.add('requests/1');
  await save();
  await page.getByText('1 large body could not be got from the phone. The file marks them as not available.').waitFor();
});

test('a key opens a menu, also after a press on its button that was not a click', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  await choose(viewer);
  const button = page.getByRole('button', { name: 'Change', exact: true });
  await button.click();
  const box = (await button.boundingBox())!;
  await page.mouse.move(box.x + 5, box.y + 5);
  await page.mouse.down();
  await page.mouse.move(box.x + 5, box.y + 300);
  await page.mouse.up();
  // By its class: without a role it is only hidden for a moment, and the button still counts it as open.
  await page.locator('.menu').waitFor({ state: 'detached' });
  await button.press('Enter');
  await page.getByRole('menu').waitFor();
  // A click on the button of an open menu closes it.
  await button.click();
  await page.getByRole('menu').waitFor({ state: 'detached' });
});
