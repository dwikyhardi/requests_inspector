import { confirmSave } from './ask.tsx';
import { showMessage } from './controls.tsx';
import { copyableOf, curlOf } from './dart.ts';
import type { HarJob, HarProgress } from './har-worker.ts';
import workerUrl from './har-worker.ts?worker&url';
import type { Entry } from './model.ts';
import { model } from './store.ts';

/** Copies `text` and tells the person. `what` is the start of the message. */
export async function copyText(text: string, what: string) {
  try {
    await navigator.clipboard.writeText(copyableOf(text));
    showMessage(`${what} copied`);
  } catch {
    showMessage('The browser did not allow copying.');
  }
}

/** Copies `entry` as a command for the terminal. */
export async function copyAsCurl(entry: Entry) {
  let command: string;
  try {
    command = curlOf(entry.json, (await model.loadParts(entry)).join('\n'));
  } catch {
    // It is gone, or of a kind cURL does not know.
    return showMessage('This request can not be copied as cURL.');
  }
  await copyText(command, 'cURL command');
}

/** One string can not hold more in a browser. */
const maxHarBytes = 200 * 1024 * 1024;

/** Asks, and then saves `entries` as `name`. `onProgress` gets how many are read, and null at the end. */
export async function saveHar(entries: readonly Entry[], what: string, name: string, onProgress: (done: number | null) => void = () => {}) {
  const size = entries.reduce((sum, entry) => sum + entry.requestSize + entry.responseSize, 0);
  if (size > maxHarBytes) return showMessage('This is too much for one HAR file. Filter the list, or save a session.');
  if (!(await confirmSave(what))) return;
  onProgress(0);
  try {
    const { file, missing } = await makeHar({ entries: entries.map((entry) => entry.json), urls: entries.map((entry) => model.partsUrl(entry)) }, onProgress);
    model.saveFile(name, file);
    if (missing) showMessage(`${bodiesGone(missing)} The file says so in their place.`);
  } catch {
    showMessage('The HAR file could not be made.');
  }
  onProgress(null);
}

const bodiesGone = (count: number) => `${count === 1 ? '1 large body' : `${count} large bodies`} could not be got from the phone.`;

/** Asks, gets the large bodies the phones kept, and then saves everything as a session. `onProgress` gets how many are read, and null at the end. */
export async function saveSession(onProgress: (done: number, count: number) => void = () => {}) {
  if (!(await confirmSave(`all ${model.entries.length} requests, also the ones the list does not show,`))) return;
  // The viewer keeps what it got, so the file has it.
  const kept = model.entries.filter((entry) => entry.onPhone.length);
  let missing = 0;
  for (let i = 0; i < kept.length; i += atOnce) {
    onProgress(i, kept.length);
    await Promise.all(kept.slice(i, i + atOnce).map((entry) => model.loadParts(entry).catch(() => void missing++)));
  }
  model.saveSession();
  if (missing) showMessage(`${bodiesGone(missing)} The file marks them as not available.`);
}
const atOnce = 50;

/** In a worker, so that the page keeps answering. */
function makeHar(job: HarJob, onProgress: (done: number) => void) {
  const worker = new Worker(trusted(workerUrl), { type: 'module' });
  return new Promise<{ file: Blob; missing: number }>((resolve, reject) => {
    worker.onerror = reject;
    worker.onmessage = ({ data }: MessageEvent<HarProgress>) => {
      if (data === null) reject(new Error('No file'));
      else if (typeof data === 'number') onProgress(data);
      else resolve(data);
    };
    worker.postMessage(job);
  }).finally(() => worker.terminate());
}

/** The policy of the page allows a script address only from here, and only this one. */
function trusted(url: string): string {
  const types = (globalThis as { trustedTypes?: { createPolicy(name: string, rules: object): { createScriptURL(url: string): string } } }).trustedTypes;
  policy ??= types?.createPolicy('viewer', { createScriptURL: (wanted: string) => (wanted === workerUrl ? wanted : 'about:blank') });
  return policy?.createScriptURL(url) ?? url;
}
let policy: { createScriptURL(url: string): string } | undefined;
