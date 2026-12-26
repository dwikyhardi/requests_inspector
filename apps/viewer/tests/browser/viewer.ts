// Opens the built page in real Chrome. The files come from the real server of the viewer
// (packages/requests_inspector_viewer/tool/serve_page.dart), with its headers and security. Only the
// socket to the command and the parts of requests are made up here.
import assert from 'node:assert/strict';
import { spawn, spawnSync, type ChildProcess } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after } from 'node:test';
import { createInterface } from 'node:readline';
import { chromium, type Browser, type ConsoleMessage, type Locator, type Page, type WebSocketRoute } from 'playwright-core';

const app = join(import.meta.dirname, '../..');
const viewerPackage = join(app, '../../packages/requests_inspector_viewer');

type Json = Record<string, unknown>;

export const source = (id: string, { name = id, control = true, isOnline = true }: { name?: string; control?: boolean; isOnline?: boolean } = {}) =>
  ({ id, name, platform: 'ios', isPhone: true, isOnline, control, pause: {}, dropped: 0 });

export const entry = (id: number, change: Json = {}): Json => ({
  id, source: 'a', method: 'GET', url: `https://one.example/items/${id}`, query: '', name: '', operation: null, status: 200,
  duration: 12, hasErrors: false, sentAt: new Date(2026, 0, 1).getTime(), requestSize: 10, responseSize: 2000, viewOnly: null, labels: [], cut: [], againOf: null,
  ...change,
});

/** headers, queryParameters, requestBody, graphqlRequestVars, responseHeaders, responseBody */
export const defaultParts = [
  '{"content-type":"application/json","Authorization":"***"}',
  '{"page":"1"}',
  '{"name":"Ada"}',
  'null',
  '{"x-response":["yes"]}',
  '{"items":[{"id":1,"text":"needle"},{"id":2}]}',
];

/** The 30 requests of two phones that most tests start with. */
export const someEntries = (count = 30) => Array.from({ length: count }, (_, at) => {
  const i = at + 1;
  return entry(i, {
    source: i % 2 === 0 ? 'a' : 'b',
    url: i % 3 === 0 ? `https://two.example/other/${i}` : `https://one.example/items/${i}`,
    method: i % 5 === 0 ? 'POST' : 'GET',
    status: i % 4 === 0 ? 500 : 200,
    operation: i % 10 === 0 ? 'GetUser' : null,
  });
});

export interface Viewer {
  page: Page;
  /** What the page sent to the command, newest last. */
  sent: Json[];
  /** The parts for `requests/<id>` or `paused/<key>`: six JSON texts, or null for "no longer there". */
  parts: Map<string, string[] | null>;
  /** Paths whose large parts the phone no longer has: they answer 410 with what the viewer kept. */
  gone: Set<string>;
  /** Paths whose large parts the phone did not send in time: they answer 504. */
  late: Set<string>;
  /** Paths that answer 500. */
  failing: Set<string>;
  /** Answers a command of the page. The default answer is that it worked. With null the test sends the "result" itself. */
  answer: (message: Json) => Json | null;
  /** Sends `message` to the page as the command would, and waits until it is drawn. */
  receive(message: Json): Promise<void>;
  /** Ends the connection, as when the command stops. */
  disconnect(): Promise<void>;
  /** Waits for a file the page saves, and returns its name and text. */
  nextFile(): Promise<{ name: string; text: string }>;
  clipboard(): Promise<string>;
  /** Waits until the browser drew what was changed. */
  frame(): Promise<void>;
}

export interface Options {
  width?: number;
  height?: number;
  /** In addition to `sources` and `all`. Nothing is sent when it is null, as before the first phone. */
  sources?: Json[] | null;
  entries?: Json[];
  /** Larger text in the browser, such as 1.5. */
  textScale?: number;
  /** Errors on the console that the test expects. */
  expectedErrors?: RegExp;
}

/** `done`, or an error when it takes too long: node:test itself would wait for ever. */
async function inTime<T>(done: Promise<T>, what: string, problems: readonly string[] = []): Promise<T> {
  let timer: NodeJS.Timeout | undefined;
  const late = new Promise<never>((_, reject) => {
    timer = setTimeout(() => reject(new Error([`Waited in vain for ${what}.`, ...problems].join('\n'))), 30_000);
  });
  try {
    return await Promise.race([done, late]);
  } finally {
    clearTimeout(timer);
  }
}

/** Opens the page with `sources` and `entries`, by default two phones and 30 requests. */
export async function openViewer({ width = 1440, height = 900, sources = [source('a', { name: 'Phone A' }), source('b', { name: 'Phone B' })], entries = someEntries(), textScale = 1, expectedErrors }: Options = {}): Promise<Viewer> {
  const [url, browser] = await Promise.all([pageUrl(), launch()]);
  const context = await browser.newContext({ viewport: { width, height }, acceptDownloads: true });
  await context.grantPermissions(['clipboard-read', 'clipboard-write'], { origin: new URL(url).origin });
  const page = await context.newPage();
  const problems: string[] = [];
  page.on('pageerror', (error) => problems.push(error.message));
  // The parts of a request that are gone or late answer 404, 410 or 504, which the browser reports too.
  const isGone = (message: ConsoleMessage) => /status of (404|410|504)/.test(message.text()) && /\/api\/(requests|paused)\//.test(message.location().url);
  // The page may load nothing from anywhere else.
  page.on('request', (request) => {
    const { protocol, origin } = new URL(request.url());
    if (!['data:', 'blob:'].includes(protocol) && origin !== new URL(url).origin) problems.push(`Loaded ${origin}`);
  });
  page.on('console', (message) => message.type() === 'error' && !isGone(message) && !expectedErrors?.test(message.text()) && problems.push(message.text()));
  after(() => {
    if (problems.length) throw new Error(`The page reported:\n${problems.join('\n')}`);
  });

  const viewer: Viewer = {
    page, sent: [], parts: new Map(), gone: new Set(), late: new Set(), failing: new Set(),
    answer: () => ({ error: null }),
    async receive(message) {
      socket?.send(JSON.stringify(message));
      await viewer.frame();
    },
    async disconnect() {
      await socket?.close();
      socket = null;
      await viewer.frame();
    },
    async nextFile() {
      const download = await page.waitForEvent('download');
      return { name: download.suggestedFilename(), text: readFileSync(await download.path(), 'utf8') };
    },
    clipboard: () => page.evaluate(() => navigator.clipboard.readText()),
    frame: () => inTime(page.evaluate(() => new Promise<void>((resolve) => requestAnimationFrame(() => setTimeout(resolve)))), 'the page to draw', problems),
  };

  let socket: WebSocketRoute | null = null;
  let connected: () => void;
  const isConnected = new Promise<void>((resolve) => (connected = resolve));
  await page.routeWebSocket(/\/api\/live/, (route) => {
    socket = route;
    route.onMessage((text) => {
      const message = JSON.parse(String(text)) as Json;
      viewer.sent.push(message);
      const answer = message.command === undefined ? null : viewer.answer(message);
      if (answer) route.send(JSON.stringify({ t: 'result', command: message.command, ...answer }));
    });
    connected();
  });
  await page.route(/\/api\/(requests|paused)\//, (route) => {
    const path = new URL(route.request().url()).pathname.replace('/api/', '');
    const parts = viewer.parts.has(path) ? viewer.parts.get(path) : defaultParts;
    if (viewer.failing.has(path)) return route.fulfill({ status: 500 });
    return parts === null ? route.fulfill({ status: 404 }) : route.fulfill({ status: viewer.gone.has(path) ? 410 : viewer.late.has(path) ? 504 : 200, body: parts!.join('\n') });
  });
  // The script runs before the page has its <html> element.
  if (textScale !== 1) await page.addInitScript((scale) => new MutationObserver((_, observer) => {
    if (!document.documentElement) return;
    document.documentElement.style.setProperty('font-size', `${scale * 100}%`);
    observer.disconnect();
  }).observe(document, { childList: true }), textScale);

  await page.goto(url);
  await inTime(isConnected, 'the page to connect', problems);
  await page.waitForSelector('.page');
  if (sources) {
    await viewer.receive({ t: 'sources', items: sources });
    await viewer.receive({ t: 'all', items: entries });
  }
  return viewer;
}

/** Opens the request `steps` rows down from the newest, with the keys of the list. */
export async function choose({ page, frame }: Viewer, steps = 1) {
  await page.evaluate(() => (document.activeElement as HTMLElement | null)?.blur());
  await page.keyboard.press('Escape');
  for (let i = 0; i < steps; i++) await page.keyboard.press('ArrowDown');
  await frame();
}

/** Waits until `check` is true. */
export async function until(page: Page, check: () => boolean | Promise<boolean>, what: string) {
  for (let i = 0; i < 100; i++) {
    if (await check()) return;
    await page.waitForTimeout(50);
  }
  assert.fail(`Waited in vain for ${what}`);
}

/** Whether `item` is completely in view in `container`. */
export async function isInView(container: Locator, item: Locator) {
  const view = (await container.boundingBox())!;
  const box = await item.boundingBox();
  return box !== null && box.y >= view.y - 0.5 && box.y + box.height <= view.y + view.height + 0.5;
}

/** What the file needs closed at its end. An `after` inside a test would run after that test already. */
const cleanups: (() => unknown)[] = [];
after(() => Promise.all(cleanups.map((cleanup) => cleanup())));

/** Builds the page once for each test file, in its own folder, so that several can run at once. */
async function build() {
  if (!existsSync(join(app, 'src/generated/core.js'))) throw new Error('Compile the Dart code first: npm run core');
  const folder = mkdtempSync(join(tmpdir(), 'viewer-page-'));
  cleanups.push(() => rmSync(folder, { recursive: true, force: true }));
  // Another file can build at the same time. That is fine, because each has its own folder.
  const result = spawnSync('npx', ['vite', 'build', '--bypass-lock', '--outDir', folder, '--emptyOutDir', '--logLevel', 'error'], { cwd: app, encoding: 'utf8', timeout: 120_000 });
  if (result.status !== 0) throw new Error(`The page did not build:\n${result.error?.message ?? result.stderr}`);
  return folder;
}

let server: Promise<string> | undefined;
function pageUrl() {
  return (server ??= (async () => {
    const folder = await build();
    const process: ChildProcess = spawn('dart', ['tool/serve_page.dart', folder], { cwd: viewerPackage, stdio: ['pipe', 'pipe', 'inherit'] });
    cleanups.push(() => void process.stdin!.end());
    for await (const line of createInterface({ input: process.stdout!, signal: AbortSignal.timeout(60_000) })) {
      if (line.startsWith('http')) return line;
    }
    throw new Error('The server of the viewer did not start.');
  })());
}

let browser: Promise<Browser> | undefined;
function launch() {
  if (!browser) {
    const launched = (browser = chromium.launch({ channel: 'chrome' }));
    // Also when the file fails before Chrome is there: an open Chrome would keep the tests running for ever.
    cleanups.push(async () => (await launched).close());
  }
  return browser;
}
