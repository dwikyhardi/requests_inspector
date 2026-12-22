// The built page with the real command, as a person starts it. Needs the page in
// packages/requests_inspector_viewer/lib/src/page: `dart tool/build_page.dart` there.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { existsSync, mkdtempSync, rmSync } from 'node:fs';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { after, test } from 'node:test';
import { chromium } from 'playwright-core';

const viewerPackage = join(import.meta.dirname, '../../../../packages/requests_inspector_viewer');

const freePort = () => new Promise<number>((resolve) => {
  const server = createServer().listen(0, '127.0.0.1', () => {
    const { port } = server.address() as { port: number };
    server.close(() => resolve(port));
  });
});

test('the command serves the page, which pairs, under its strict policy', { skip: !existsSync(join(viewerPackage, 'lib/src/page/index.html')) && 'the page is not built' }, async () => {
  // Its own home folder, so that the phones saved by a real viewer stay untouched.
  const home = mkdtempSync(join(tmpdir(), 'viewer-home-'));
  const [phonePort, pagePort] = [await freePort(), await freePort()];
  const command = spawn('dart', ['run', 'bin/requests_inspector_viewer.dart', '--no-open', '--port', `${phonePort}`, '--page-port', `${pagePort}`], {
    cwd: viewerPackage, env: { ...process.env, HOME: home, USERPROFILE: home, APPDATA: home, XDG_CONFIG_HOME: home }, stdio: ['ignore', 'pipe', 'inherit'],
  });
  after(() => {
    command.kill();
    rmSync(home, { recursive: true, force: true });
  });
  let url = '', code = '';
  for await (const line of createInterface({ input: command.stdout! })) {
    url ||= line.match(/http:\/\/127\.0\.0\.1:\d+\/\?key=\S+/)?.[0] ?? '';
    code = line.match(/Code\s+(\S+)/)?.[1] ?? code;
    if (url && code) break;
  }
  assert.ok(url.includes(`:${pagePort}/`), 'the page port that was asked for');

  const browser = await chromium.launch({ channel: 'chrome' });
  after(() => browser.close());
  const page = await browser.newPage();
  const problems: string[] = [];
  page.on('console', (message) => message.type() === 'error' && problems.push(message.text()));
  page.on('pageerror', (error) => problems.push(error.message));
  page.on('request', (request) => new URL(request.url()).origin !== new URL(url).origin && problems.push(`Loaded ${request.url()}`));
  const types = new Map<string, string>();
  page.on('response', (response) => types.set(new URL(response.url()).pathname.split('.').pop()!, response.headers()['content-type'] ?? ''));

  const response = await page.goto(url);
  const policy = response!.headers()['content-security-policy']!;
  assert.match(policy, /script-src 'self';/);
  assert.match(policy, /require-trusted-types-for 'script'/);
  assert.doesNotMatch(policy, /unsafe|https?:/);
  // The code the command printed is on the page, with the real connection.
  await page.getByRole('heading', { name: 'Connect a phone' }).waitFor();
  await page.getByText(code, { exact: true }).waitFor();
  assert.equal(types.get('css'), 'text/css; charset=utf-8');
  assert.equal(types.get('js'), 'text/javascript; charset=utf-8');
  assert.equal(types.get('ttf'), 'font/ttf');
  // Text never becomes HTML, even when code tries.
  assert.match(await page.evaluate(() => {
    try {
      document.body.insertAdjacentHTML('beforeend', '<img src=x>');
      return 'allowed';
    } catch (error) {
      return String(error);
    }
  }), /TrustedHTML/);
  // The files of the page are public; what the viewer holds needs the key.
  assert.equal((await page.request.get(new URL('/api/session', url).href)).status(), 401);
  assert.deepEqual(problems.filter((problem) => !problem.includes('TrustedHTML')), []);
});
