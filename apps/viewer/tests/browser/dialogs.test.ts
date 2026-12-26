// The dialogs in real Chrome: pairing, shortcuts, the stopper, the editor of a request, and the changes
// of a phone.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { Locator, Page } from 'playwright-core';
import { choose, defaultParts, entry, openViewer, source, until, type Viewer } from './viewer.ts';

type Json = Record<string, any>;

/** Chooses `what` in the "Change" menu of the newest request. */
async function change(viewer: Viewer, what: string) {
  await choose(viewer);
  const menu = viewer.page.getByRole('button', { name: 'Change', exact: true });
  // As a person does in a small window: a scroll while the menu is open closes it.
  await menu.scrollIntoViewIfNeeded();
  await viewer.frame();
  await menu.click();
  await viewer.page.getByRole('menuitem', { name: what, exact: true }).click();
}

const dialog = (page: Page, name: string) => page.getByRole('dialog', { name, exact: true });
/** The text box, text area or dropdown with `label` on its border. */
const field = (scope: Locator, label: string) =>
  scope.locator('label.field').filter({ has: scope.page().getByText(label, { exact: true }) }).locator('input, textarea, select');
const button = (scope: Locator | Page, name: string) => scope.getByRole('button', { name, exact: true });

/** The last message of type `t` that `action` made the page send. */
async function sent(viewer: Viewer, t: string, action: () => Promise<unknown>): Promise<Json> {
  const before = viewer.sent.length;
  await action();
  let message: Json | undefined;
  await until(viewer.page, () => !!(message = viewer.sent.slice(before).findLast((other) => other.t === t)), `a "${t}" message`);
  return message!;
}

/**
 * Answers like the server and a phone that takes the rules: they come back with the sources, before
 * the result. `error` is what the phone says instead, and `data` the answer to a preview.
 */
function phone(viewer: Viewer, { error = null, data }: { error?: string | null; data?: Json } = {}) {
  viewer.answer = (message) => {
    if (message.t === 'rules' && !error) {
      const items = message.items as Json[];
      const active = items.filter((rule) => rule.isOn).map((rule) => rule.id);
      const sources = [source('a', { name: 'Phone A' }), source('b', { name: 'Phone B' })];
      // Sent at once and in this order. Waiting for them to be drawn is not needed here.
      void viewer.receive({ t: 'sources', items: sources.map((one) => (one.id === message.source ? { ...one, activeRules: active } : one)) }).catch(() => {});
      void viewer.receive({ t: 'rules', source: message.source, items: items.map(({ isOn, ...rule }) => rule) }).catch(() => {});
    }
    return { error, ...(message.t === 'preview' && !error && { data }) };
  };
}

const rulesIn = (message: Json) => message.items as Json[];

test('only changed parts are sent, and bad JSON is refused', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  viewer.parts.set('requests/30', defaultParts.with(2, '{"query":"query GetUser { user }","variables":{"id":7}}').with(3, '{"id":7}'));
  await change(viewer, 'Edit and send');
  const editor = dialog(page, 'Edit and send again');
  await editor.getByText('A masked value such as *** that you leave alone keeps its real value on the phone.').waitFor();
  assert.equal(await field(editor, 'Address without query parameters').inputValue(), 'https://two.example/other/30');
  viewer.sent.length = 0;

  const variables = field(editor, 'Variables (JSON)');
  await variables.fill('{"id":');
  await button(editor, 'Send again…').click();
  await editor.getByText(/^This is not valid JSON: /).waitFor();
  assert.deepEqual(viewer.sent, []);

  await variables.fill('{"id":12345678901234567890}');
  await button(editor, 'Send again…').click();
  const question = dialog(page, 'Send this request again?');
  await question.getByText('POST https://two.example/other/30?page=1', { exact: true }).waitFor();
  // The phone says no: the editor stays open with the reason.
  viewer.answer = () => ({ error: 'Phone A is offline.' });
  await button(question, 'Send again').click();
  await editor.getByText('Phone A is offline.', { exact: true }).waitFor();
  assert.deepEqual(viewer.sent.map(({ t, id, edits }) => ({ t, id, edits })), [{ t: 'send', id: 30, edits: { graphqlRequestVars: '{"id":12345678901234567890}' } }]);

  viewer.answer = () => ({ error: null });
  await button(editor, 'Send again…').click();
  await button(question, 'Send again').click();
  await editor.waitFor({ state: 'hidden' });
});

test('a paused request is held while it is edited', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  const expiresAt = Date.now() + 60_000;
  const paused = (key: string, isResponse: boolean) => ({ ...entry(0), key, isResponse, expiresAt });
  await viewer.receive({ t: 'paused', items: [paused('0', false), paused('1', true)] });
  const edit = (at: number) => page.locator('.paused').getByRole('button', { name: 'Edit', exact: true }).nth(at).click();

  await edit(0);
  const request = dialog(page, 'Edit the request');
  await request.getByText(/^Continues unchanged in (1:00|0:5\d)$/).waitFor();
  assert.deepEqual(viewer.sent.at(-1), { t: 'hold', key: '0' });
  await field(request, 'Headers (JSON)').fill('{"a": 1}');
  const resume = await sent(viewer, 'resume', () => button(request, 'Continue with changes').click());
  assert.deepEqual({ ...resume, command: undefined }, { t: 'resume', key: '0', edits: { headers: '{"a": 1}' }, command: undefined });
  await request.waitFor({ state: 'hidden' });

  await edit(1);
  const response = dialog(page, 'Edit the response');
  await field(response, 'Status').fill('99');
  await button(response, 'Continue with changes').click();
  await response.getByText('The status must be a number from 100 to 599.').waitFor();
  await field(response, 'Status').fill('201');
  assert.deepEqual((await sent(viewer, 'resume', () => button(response, 'Continue with changes').click())).edits, { statusCode: '201' });

  // It continued on the phone in the meantime.
  await edit(0);
  await viewer.receive({ t: 'paused', items: [] });
  await request.getByText('This one already continued, so it can not be changed any more.').waitFor();
  assert.equal(await button(request, 'Continue with changes').isDisabled(), true);
  await button(request, 'Close').click();
});

test('a broken request from a phone never blanks the page from a dialog', async () => {
  const viewer = await openViewer({ expectedErrors: /^Error|JSON|Unexpected|Minified React error/ });
  const { page } = viewer;
  const broken = [
    ['{"a":', ...defaultParts.slice(1)],
    [...defaultParts.slice(0, 2), '{"$formData":{"fields":1,"files":[]}}', ...defaultParts.slice(3)],
    [...defaultParts.slice(0, 5), '"unterminated'],
  ];
  await viewer.receive({ t: 'paused', items: broken.map((_, key) => ({ ...entry(0), key: `${key}`, isResponse: key === 2, expiresAt: Date.now() + 60_000 })) });
  for (const [key, parts] of broken.entries()) {
    viewer.parts.set(`paused/${key}`, parts);
    // The message of the one before would stay for some seconds.
    await page.locator('.message').evaluate((message: HTMLElement) => message.hidePopover());
    await page.locator('.paused').getByRole('button', { name: 'Edit', exact: true }).nth(key).click();
    // Broken headers can still be edited as text. The page around it stays.
    await (key === 0 ? dialog(page, 'Edit the request') : page.locator('.message:popover-open', { hasText: 'This can not be shown.' })).waitFor();
    await page.keyboard.press('Escape');
    assert.ok(await page.getByRole('button', { name: 'Clear', exact: true }).isVisible(), `parts ${key}`);
  }
});

test('connecting a phone shows the address, the code and the phones that need none', async () => {
  for (const [width, height] of [[1440, 900], [390, 820]] as const) {
    const viewer = await openViewer({ width, height, sources: null });
    const { page } = viewer;
    const pairing = (change: Json = {}) => viewer.receive({
      t: 'pairing', isOpen: true, isLocked: false, expiresAt: Date.now() + 600_000, code: 'AAAA-BBBB', addresses: ['192.168.1.5:9394'],
      qr: ['101', '010', '101'], known: [{ id: 'k1', name: 'My phone', isConnected: false }], ...change,
    });
    await viewer.receive({ t: 'sources', items: [] });
    await pairing();
    await page.locator('h1', { hasText: 'Connect a phone' }).waitFor();
    for (const shown of ['AAAA-BBBB', '192.168.1.5:9394', 'No phone yet']) await page.getByText(shown, { exact: true }).waitFor();
    await page.getByText(/^Works for (10:00|9:5\d)$/).waitFor();
    // Dark modules on white, with a border of four.
    const qr = page.getByRole('img', { name: 'QR code with the address and the code' });
    assert.equal(await qr.getAttribute('viewBox'), '0 0 11 11');
    assert.equal(await qr.locator('path').getAttribute('d'), 'M4 4h1v1h-1zM6 4h1v1h-1zM5 5h1v1h-1zM4 6h1v1h-1zM6 6h1v1h-1z');

    await button(page, 'Forget My phone').click();
    assert.deepEqual(viewer.sent.at(-1), { t: 'forgetPhone', phone: 'k1' });
    await button(page, 'New code').click();
    assert.deepEqual(viewer.sent.at(-1), { t: 'newCode' });
    await pairing({ expiresAt: Date.now() - 1000 });
    await page.getByText('The code has expired.', { exact: true }).waitFor();
    assert.equal(await qr.count(), 0);
    await pairing({ isOpen: false, isLocked: true });
    await page.getByText('Too many wrong codes were tried.', { exact: true }).waitFor();
    await pairing();

    // The phone went away: the button is in the bar.
    await viewer.receive({ t: 'sources', items: [source('a', { name: 'Phone A', isOnline: false })] });
    await button(page, 'Connect a phone').click();
    const shown = dialog(page, 'Connect a phone');
    await shown.getByText('AAAA-BBBB', { exact: true }).waitFor();
    const box = (await shown.boundingBox())!;
    assert.ok(box.x >= 0 && box.x + box.width <= width && box.y >= 0 && box.y + box.height <= height, `${width}: ${JSON.stringify(box)}`);
    // Nothing has the focus first, so Enter does not make a new code by accident.
    const count = viewer.sent.length;
    await page.keyboard.press('Enter');
    await viewer.frame();
    assert.equal(viewer.sent.length, count);
    await page.keyboard.press('Escape');
    await shown.waitFor({ state: 'hidden' });
    await page.close();
  }
});

test('the keyboard shortcuts, with the licenses', async () => {
  const { page } = await openViewer();
  await page.keyboard.press('?');
  const shortcuts = dialog(page, 'Keyboard shortcuts');
  await shortcuts.getByRole('row', { name: 'Ctrl/⌘ K Clear' }).waitFor();
  assert.equal(await page.evaluate(() => document.activeElement?.textContent), 'Close');
  // A fixed address of the page, which its build writes.
  const licenses = shortcuts.getByRole('link', { name: 'Licenses' });
  assert.deepEqual(await licenses.evaluate((link: HTMLAnchorElement) => [link.getAttribute('href'), link.target, link.rel]), ['/licenses.txt', '_blank', 'noopener noreferrer']);
  await page.keyboard.press('Escape');
  await shortcuts.waitFor({ state: 'hidden' });
});

test('the stopper chooses what a phone pauses', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  // The menu of a phone is there when it is chosen.
  await page.locator('.sidebar .side-choose').filter({ has: page.getByText('Phone A', { exact: true }) }).click();
  await button(page, 'More for Phone A').click();
  await page.getByRole('menuitem', { name: 'Pause and edit…' }).click();
  const stopper = dialog(page, 'Pause and edit on Phone A');
  await stopper.getByRole('switch', { name: 'Pause requests before they are sent' }).check();
  await field(stopper, 'Only when the address contains (optional)').fill(' orders ');
  await field(stopper, 'Method of requests').selectOption('POST');
  await field(stopper, 'Status of responses').fill('5x034');
  assert.equal(await field(stopper, 'Status of responses').inputValue(), '503');
  // The phone turned control off in the meantime.
  viewer.answer = () => ({ error: 'Phone A says no.' });
  const pause = await sent(viewer, 'pause', () => button(stopper, 'Apply').click());
  assert.deepEqual({ ...pause, command: undefined }, { t: 'pause', source: 'a', settings: { requests: true, responses: false, method: 'POST', url: 'orders', status: 503 }, command: undefined });
  await stopper.getByText('Phone A says no.', { exact: true }).waitFor();
  viewer.answer = () => ({ error: null });
  await button(stopper, 'Apply').click();
  await stopper.waitFor({ state: 'hidden' });
});

test('changes: a response is faked from the request, and real again', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  viewer.parts.set('requests/30', [
    '{"Authorization":"***"}', 'null', 'null', 'null',
    '{"content-type":["application/json"],"Set-Cookie":["a"],"content-length":["9"],"x-a":["1"]}',
    '{"id":12345678901234567,"token":"***"}',
  ]);
  phone(viewer);
  await change(viewer, 'Fake the response');
  const editor = dialog(page, 'Phone A: Fake the response');
  await editor.getByText('Fits 1 of the 15 requests from this phone so far.', { exact: true }).waitFor();
  await editor.getByText(/hid some values/).waitFor();
  viewer.sent.length = 0;
  await field(editor, 'Status').fill('99');
  await button(editor, 'Turn on').click();
  await editor.getByText(/from 100 to 599/).waitFor();
  assert.deepEqual(viewer.sent, []);

  await field(editor, 'Status').fill('503');
  await field(editor, 'After this many seconds (optional)').fill('1.5');
  const message = await sent(viewer, 'rules', () => button(editor, 'Turn on').click());
  assert.equal(message.source, 'a');
  const [rule] = rulesIn(message);
  assert.equal(rulesIn(message).length, 1);
  assert.deepEqual({ ...rule, id: undefined }, {
    id: undefined, type: 'fake', isOn: true,
    match: { method: 'POST', address: 'https://two.example/other/30', operation: 'GetUser' },
    status: 503, delay: 1500, headers: { 'content-type': ['application/json'], 'x-a': ['1'] },
    body: '{\n  "id": 12345678901234567,\n  "token": "***"\n}',
  });
  await editor.waitFor({ state: 'hidden' });

  // The banner stays in both views.
  const banner = page.getByText(/^On Phone A: Faking/);
  for (const view of ['Timeline', 'List']) {
    await button(page, view).click();
    await banner.waitFor();
  }

  await button(page, 'Change').click();
  assert.equal(await page.getByRole('menuitem', { name: 'Fake the response' }).count(), 0);
  const off = await sent(viewer, 'rules', () => page.getByRole('menuitem', { name: 'Stop faking' }).click());
  assert.deepEqual(rulesIn(off).map((rule) => rule.isOn), [false]);
  await banner.waitFor({ state: 'hidden' });

  // It is still there, so the same request does not make a second one.
  await change(viewer, 'Fake the response');
  assert.equal(await field(editor, 'Status').inputValue(), '503');
  phone(viewer, { error: 'The phone says no.' });
  assert.equal(rulesIn(await sent(viewer, 'rules', () => button(editor, 'Turn on').click())).length, 1);
  await editor.getByText('The phone says no.', { exact: true }).waitFor();
});

test('changes: a rule from a GraphQL request without a name is only for such requests', async () => {
  const graphql = { source: 'a', method: 'POST', url: 'https://one.example/graphql' };
  const viewer = await openViewer({ entries: [
    entry(1, { source: 'b' }), entry(2, { ...graphql, operation: 'GetCards' }), entry(3, { ...graphql, operation: '' }), entry(4, graphql), entry(5, { ...graphql, operation: '' }),
  ] });
  const { page } = viewer;
  phone(viewer);
  await change(viewer, 'Slow down');
  const editor = dialog(page, 'Phone A: Slow down');
  const check = editor.getByRole('checkbox', { name: 'Only GraphQL requests without an operation name' });
  const older = editor.getByText(/older requests_inspector_plus/);
  assert.equal(await check.isChecked(), true);
  await editor.getByText('Fits 2 of the 4 requests from this phone so far.', { exact: true }).waitFor();

  // An older phone ignores the condition. That does not stop the person.
  await older.waitFor();
  await check.uncheck();
  await editor.getByText('Fits 4 of the 4 requests from this phone so far.', { exact: true }).waitFor();
  assert.equal(await older.count(), 0);
  await check.check();
  await older.waitFor();
  await viewer.receive({ t: 'sources', items: [{ ...source('a', { name: 'Phone A' }), unnamedGraphQL: true }, source('b')] });
  await older.waitFor({ state: 'hidden' });

  // A name takes its place.
  await field(editor, 'Name of the GraphQL operation (optional)').fill('GetCards');
  assert.equal(await check.count(), 0);
  await field(editor, 'Name of the GraphQL operation (optional)').fill('');
  assert.equal(await check.isChecked(), true);

  const [rule] = rulesIn(await sent(viewer, 'rules', () => button(editor, 'Turn on').click()));
  assert.deepEqual(rule!.match, { method: 'POST', address: 'https://one.example/graphql', unnamedGraphQL: true });
});

test('changes: a redirect shows what the other server gets', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  phone(viewer, {
    data: {
      address: 'http://10.0.0.2:8080/items/30', headers: ['accept', 'x-app'],
      removed: { headers: ['Authorization'], body: ['token', 'pin'], query: ['token'] },
    },
  });
  await change(viewer, 'Redirect to a server');
  const editor = dialog(page, 'Phone A: Redirect to a server');
  await editor.getByText(/left out/).first().waitFor();
  viewer.sent.length = 0;
  await field(editor, 'Server, with or without a path').fill('http://10.0.0.2:8080');
  await editor.getByText(/with the headers accept, x-app\.$/).waitFor();
  assert.deepEqual(viewer.sent.map(({ t, id }) => ({ t, id })), [{ t: 'preview', id: 30 }]);
  await editor.getByText('token (body, query)', { exact: true }).waitFor();

  phone(viewer, { error: 'Can not be checked.' });
  const preview = await sent(viewer, 'preview', () => editor.getByText('authorization (headers)', { exact: true }).click());
  assert.deepEqual(preview.rule.allowed, ['authorization']);
  await editor.getByText('Can not be checked.', { exact: true }).waitFor();

  phone(viewer);
  const [rule] = rulesIn(await sent(viewer, 'rules', () => button(editor, 'Turn on').click()));
  assert.deepEqual([rule!.to, rule!.allowed, rule!.allowUnchecked], ['http://10.0.0.2:8080', ['authorization'], false]);
  await page.getByText(/to http:\/\/10\.0\.0\.2:8080\.$/).waitFor();
});

test('changes: are listed for each phone, with order and files', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  phone(viewer);
  await button(page, 'More').click();
  await page.getByRole('menuitem', { name: 'Changes on Phone B…' }).click();
  const list = dialog(page, 'Changes on Phone B');
  await list.getByText(/^Nothing is changed/).waitFor();

  const add = async (type: string) => {
    await button(list, 'Add').click();
    await page.getByRole('menuitem', { name: type }).click();
    return dialog(page, `Phone B: ${type}`);
  };
  const slow = await add('Slow down');
  await slow.getByText('This is for every request of the app.', { exact: true }).waitFor();
  assert.equal(await field(slow, 'Extra seconds').inputValue(), '2');
  const failures = field(slow, 'How many of 100 requests fail, by chance (optional)');
  await failures.fill('101');
  await button(slow, 'Turn on').click();
  await slow.getByText(/from 0 to 100/).waitFor();
  await failures.fill('20');
  await sent(viewer, 'rules', () => button(slow, 'Turn on').click());
  await slow.waitFor({ state: 'hidden' });

  const fake = await add('Fake the response');
  await field(fake, 'Address').fill('https://one.example/items/*');
  await fake.getByText('Fits 10 of the 15 requests from this phone so far.', { exact: true }).waitFor();
  let message = await sent(viewer, 'rules', () => button(fake, 'Turn on').click());
  const types = () => rulesIn(message).map((rule) => rule.type);
  assert.deepEqual(types(), ['fake', 'slow']);
  assert.equal(message.source, 'b');
  await list.getByText('Faking /items/*', { exact: true }).waitFor();

  const choose = async (rule: string, action: string) => {
    await button(list, `More for “${rule}”`).click();
    message = await sent(viewer, 'rules', () => page.getByRole('menuitem', { name: action }).click());
  };
  await choose('Faking /items/*', 'Move down');
  assert.deepEqual(types(), ['slow', 'fake']);
  await until(page, async () => (await list.getByRole('switch').first().getAttribute('aria-label')) === 'Slowing down all requests', 'the new order');
  message = await sent(viewer, 'rules', () => list.getByRole('switch').first().click());
  assert.deepEqual(rulesIn(message).map((rule) => rule.isOn), [false, true]);

  await button(list, 'Files').click();
  await page.getByRole('menuitem', { name: 'Save to a file…' }).click();
  await dialog(page, 'This file may contain secrets').getByText(/these 2 changes and their responses/).waitFor();
  const file = viewer.nextFile();
  await button(page, 'Save file').click();
  const { name, text } = await file;
  assert.equal(name, 'changes.json');
  assert.doesNotMatch(text, /isOn/);

  await choose('Slowing down all requests', 'Remove');
  assert.deepEqual(types(), ['fake']);
  await button(list, 'Files').click();
  await page.getByRole('menuitem', { name: 'Save to a file…' }).click();
  const one = dialog(page, 'This file may contain secrets');
  await one.getByText(/hold this change and its response as/).waitFor();
  await button(one, 'Cancel').click();

  const load = async (content: string) => {
    const chooser = page.waitForEvent('filechooser');
    await button(list, 'Files').click();
    await page.getByRole('menuitem', { name: 'Load from a file…' }).click();
    await (await chooser).setFiles({ name: 'changes.json', mimeType: 'application/json', buffer: Buffer.from(content) });
  };
  await load('{"other":1}');
  await list.getByText(/not a file with rules/).waitFor();
  message = await sent(viewer, 'rules', () => load(text));
  assert.deepEqual(types(), ['fake', 'slow', 'fake']);
  // What comes from a file starts switched off.
  assert.deepEqual(rulesIn(message).map((rule) => rule.isOn), [true, false, false]);
  assert.equal(new Set(rulesIn(message).map((rule) => rule.id)).size, 3);

  message = await sent(viewer, 'rules', () => button(list, 'Turn all off').click());
  assert.deepEqual(rulesIn(message).map((rule) => rule.isOn), [false, false, false]);
  await button(list, 'Turn all off').waitFor({ state: 'hidden' });
  assert.equal(await page.getByText(/^On Phone B:/).count(), 0);
});

test('changes: need a phone that allows them', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  await viewer.receive({ t: 'sources', items: [source('a', { name: 'Phone A', control: false })] });
  await choose(viewer);
  await button(page, 'Change').click();
  for (const title of ['Edit and send', 'Fake the response', 'Redirect to a server', 'Slow down']) {
    assert.equal(await page.getByRole('menuitem', { name: title }).isDisabled(), true, title);
  }
  await page.keyboard.press('Escape');

  // The list of changes says why too, and changes nothing.
  await button(page, 'More').click();
  await page.getByRole('menuitem', { name: 'Changes on Phone A…' }).click();
  const list = dialog(page, 'Changes on Phone A');
  await list.getByText('Turn on "Control from computer" on Phone A first.', { exact: true }).waitFor();
  assert.equal(await button(list, 'Add').isDisabled(), true);
  await viewer.receive({ t: 'sources', items: [] });
  await list.getByText('Phone A is no longer connected.', { exact: true }).waitFor();
});

test('changes: that are on stay visible while the phone is offline', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  phone(viewer);
  await change(viewer, 'Slow down');
  const [rule] = rulesIn(await sent(viewer, 'rules', () => button(dialog(page, 'Phone A: Slow down'), 'Turn on').click()));
  await viewer.receive({ t: 'sources', items: [{ ...source('a', { name: 'Phone A', isOnline: false }), activeRules: [rule!.id] }] });
  await page.getByText(/turns this off after a minute/).waitFor();
  assert.equal(await button(page, 'Turn off').isDisabled(), true);
});

test('changes: fit in every window, also with large text', async () => {
  for (const [width, height, textScale] of [[1440, 900, 1], [1024, 700, 1.5], [390, 820, 1], [320, 480, 1]] as const) {
    const viewer = await openViewer({ width, height, textScale });
    const { page } = viewer;
    phone(viewer, { data: { address: `http://10.0.0.2/${'long'.repeat(100)}`, headers: ['x-a'], removed: { headers: ['Authorization'] } } });
    /** Nothing sticks out, and the buttons can be reached. */
    const fits = async (shown: Locator, primary: string, what: string) => {
      const box = (await shown.boundingBox())!;
      assert.ok(box.x >= 0 && box.x + box.width <= width && box.y >= 0 && box.y + box.height <= height, `${what}: ${JSON.stringify(box)}`);
      // A label on the border of a field may end with "…", and a text box scrolls its text.
      assert.deepEqual(await shown.evaluate((element) => [...element.querySelectorAll('*'), element]
        .filter((part) => part.scrollWidth > part.clientWidth + 1 && getComputedStyle(part).overflowX !== 'visible' && !part.matches('.one-line, input'))
        .map((part) => part.className)), [], what);
      await button(shown, primary).click({ trial: true });
    };
    for (const type of ['Fake the response', 'Redirect to a server', 'Slow down']) {
      await change(viewer, type);
      const editor = dialog(page, `Phone A: ${type}`);
      await fits(editor, 'Turn on', `${width} ${type}`);
      if (type === 'Redirect to a server') {
        await field(editor, 'Server, with or without a path').fill('http://10.0.0.2');
        await editor.getByText(/with the headers x-a\.$/).waitFor();
        await fits(editor, 'Turn on', `${width} ${type} with an example`);
      }
      await sent(viewer, 'rules', () => button(editor, 'Turn on').click());
      await editor.waitFor({ state: 'hidden' });
    }
    await button(page, 'Show').click();
    const list = dialog(page, 'Changes on Phone A');
    await until(page, async () => (await list.getByRole('switch').count()) === 3, 'three changes');
    await fits(list, 'Close', `${width} list`);
    await button(list, 'Close').click();
    await page.close();
  }
});

test('a refusal is said also when its dialog was closed before it came', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  await viewer.receive({ t: 'paused', items: [{ ...entry(0), key: '0', isResponse: false, expiresAt: Date.now() + 60_000 }] });
  await viewer.receive({ t: 'rules', source: 'a', items: [{ id: 'x', type: 'slow', match: {}, delay: 2000 }] });
  viewer.answer = () => null;
  /** Closes `shown` after `action`, before the answer of the phone. */
  const refuse = async (t: string, shown: Locator, close: string, action: () => Promise<unknown>) => {
    const { command } = await sent(viewer, t, action);
    await button(shown, close).click();
    await shown.waitFor({ state: 'hidden' });
    await viewer.receive({ t: 'result', command, error: `Refused: ${t} ${command}` });
    await page.getByText(`Refused: ${t} ${command}`, { exact: true }).waitFor();
  };
  await page.locator('.paused').getByRole('button', { name: 'Edit', exact: true }).click();
  const editor = dialog(page, 'Edit the request');
  await field(editor, 'Headers (JSON)').fill('{"a": 1}');
  await refuse('resume', editor, 'Back', () => button(editor, 'Continue with changes').click());

  await change(viewer, 'Fake the response');
  const rule = dialog(page, 'Phone A: Fake the response');
  await refuse('rules', rule, 'Cancel', () => button(rule, 'Turn on').click());

  await button(page, 'More').click();
  await page.getByRole('menuitem', { name: 'Changes on Phone A…' }).click();
  const list = dialog(page, 'Changes on Phone A');
  await refuse('rules', list, 'Close', () => list.getByRole('switch').click());
});

test('changes: the warning about *** is there as long as the app gets one', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  viewer.parts.set('requests/30', ['null', 'null', 'null', 'null', '{"x-token":["***"]}', '{"token":"***"}']);
  await change(viewer, 'Fake the response');
  const editor = dialog(page, 'Phone A: Fake the response');
  const warning = editor.getByText(/hid some values/);
  await warning.waitFor();
  await field(editor, 'Body').fill('{"token":"made up"}');
  await warning.waitFor();
  await field(editor, 'Headers (JSON)').fill('{}');
  await warning.waitFor({ state: 'detached' });
});

test('changes: a redirect without an example says why', async () => {
  const viewer = await openViewer();
  const { page } = viewer;
  await change(viewer, 'Redirect to a server');
  const editor = dialog(page, 'Phone A: Redirect to a server');
  await editor.getByText(/Type the server to see/).waitFor();
  await field(editor, 'Address').fill('https://none.example/');
  await field(editor, 'Server, with or without a path').fill('http://10.0.0.2:8080');
  await editor.getByText(/No request so far can show an example/).waitFor();
  assert.equal(await editor.getByText(/Type the server/).count(), 0);
});

test('changes: a request that the phone shortened makes a rule that fits it', async () => {
  const url = `https://one.example/${'a'.repeat(7980)}…`, query = `q=${'b'.repeat(498)}…`;
  const viewer = await openViewer({ entries: [entry(1, { url }), entry(2, { query })] });
  const { page } = viewer;
  await change(viewer, 'Slow down');
  const editor = dialog(page, 'Phone A: Slow down');
  await field(editor, 'Address').fill('*?*page=2');
  await editor.getByText('Fits 0 of the 2 requests from this phone so far. Of 2, the address is too long to tell.', { exact: true }).waitFor();
  await button(editor, 'Cancel').click();

  await choose(viewer, 2);
  await button(page, 'Change').click();
  await page.getByRole('menuitem', { name: 'Slow down' }).click();
  await editor.getByText('Fits 1 of the 2 requests from this phone so far.', { exact: true }).waitFor();
  const [rule] = rulesIn(await sent(viewer, 'rules', () => button(editor, 'Turn on').click()));
  assert.equal(rule!.match.address, `${url.slice(0, -1)}*`);

  await button(page, 'Change').click();
  await page.getByRole('menuitem', { name: 'Edit and send' }).click();
  const request = dialog(page, 'Edit and send again');
  await request.getByText('Too long to edit here. It is sent unchanged.', { exact: true }).waitFor();
  assert.ok(await field(request, 'Address without query parameters').isDisabled());
});
