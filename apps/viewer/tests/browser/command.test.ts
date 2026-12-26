// The built page with the real command, as a person starts it. Needs the page in
// packages/requests_inspector_viewer/lib/src/page: `dart tool/build_page.dart` there.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { chmodSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { delimiter, join } from 'node:path';
import { createInterface } from 'node:readline';
import { after, test } from 'node:test';
import { setTimeout as wait } from 'node:timers/promises';
import { chromium } from 'playwright-core';

const viewerPackage = join(import.meta.dirname, '../../../../packages/requests_inspector_viewer');

const freePort = () => new Promise<number>((resolve) => {
  const server = createServer().listen(0, '127.0.0.1', () => {
    const { port } = server.address() as { port: number };
    server.close(() => resolve(port));
  });
});

const isBuilt = existsSync(join(viewerPackage, 'lib/src/page/index.html'));

test('a browser that runs in the front neither blocks the command nor ends with it', { skip: !isBuilt ? 'the page is not built' : process.platform === 'win32' && 'needs a shell script' }, async () => {
  const home = mkdtempSync(join(tmpdir(), 'viewer-home-'));
  const opened = join(home, 'opened');
  for (const name of ['open', 'xdg-open']) {
    writeFileSync(join(home, name), `#!/bin/sh\necho "$1" > "${opened}"\nsleep 4\necho closed >> "${opened}"\n`);
    chmodSync(join(home, name), 0o755);
  }
  const command = spawn('dart', ['bin/requests_inspector_viewer.dart', '--port', `${await freePort()}`, '--page-port', `${await freePort()}`], {
    cwd: viewerPackage, env: { ...process.env, PATH: `${home}${delimiter}${process.env.PATH}`, HOME: home, XDG_CONFIG_HOME: home },
    // A group of its own, which gets Ctrl+C as in a terminal.
    detached: true, stdio: 'ignore',
  });
  const ended = new Promise<number | null>((resolve) => command.on('exit', resolve));
  after(() => {
    command.kill('SIGKILL');
    rmSync(home, { recursive: true, force: true });
  });
  const openedText = () => (existsSync(opened) ? readFileSync(opened, 'utf8') : '');
  const until = async (test: () => boolean) => {
    for (let i = 0; !test(); i++) {
      assert.ok(i < 600, 'in time');
      await wait(50);
    }
  };
  await until(() => openedText().includes('?key='));
  process.kill(-command.pid!, 'SIGINT');
  assert.equal(await ended, 0);
  assert.doesNotMatch(openedText(), /closed/);
  await until(() => openedText().includes('closed'));
});

test('the command serves the page, which pairs, under its strict policy', { skip: !isBuilt && 'the page is not built' }, async () => {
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
  // Ends after a minute too: the command itself never does.
  for await (const line of createInterface({ input: command.stdout!, signal: AbortSignal.timeout(60_000) })) {
    url ||= line.match(/http:\/\/127\.0\.0\.1:\d+\/\?key=\S+/)?.[0] ?? '';
    code = line.match(/Code\s+(\S+)/)?.[1] ?? code;
    if (url && code) break;
  }
  assert.ok(url.includes(`:${pagePort}/`), 'the page port that was asked for');
  assert.ok(code, 'a code for the phone');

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
  assert.deepEqual(problems.filter((problem) => !problem.includes('TrustedHTML')), []);
});
