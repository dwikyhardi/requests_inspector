import { harOf } from './dart.ts';
import type { EntryJson } from './model.ts';

export interface HarJob { entries: EntryJson[]; /** Where the parts of each one are. */ urls: string[] }
/** How many are read, then the file and how many bodies the phone did not send, or null when it could not be made. */
export type HarProgress = number | { file: Blob; missing: number } | null;

const scope = self as unknown as { onmessage: (event: MessageEvent<HarJob>) => void; postMessage(message: HarProgress): void };
const atOnce = 50;
/** What the file says instead of a body the phone no longer had, or did not send in time. */
export const goneBody = JSON.stringify('<not available: the phone did not send this body>');
const partNames = ['headers', 'queryParameters', 'requestBody', 'graphqlRequestVars', 'responseHeaders', 'responseBody'];

scope.onmessage = async ({ data: { entries, urls } }) => {
  try {
    const found: EntryJson[] = [], parts: string[] = [];
    let missing = 0;
    for (let i = 0; i < urls.length; i += atOnce) {
      scope.postMessage(i);
      const texts = await Promise.all(urls.slice(i, i + atOnce).map(async (url, at) => {
        // The viewer asks the phone for a large body it kept.
        const response = await fetch(url);
        // Removed in the meantime.
        if (response.status === 404) return null;
        if (response.status === 410 || response.status === 504) {
          missing++;
          const gone = entries[i + at]!.onPhone ?? [];
          return (await response.text()).split('\n').map((line, part) => (gone.includes(partNames[part]!) ? goneBody : line)).join('\n');
        }
        if (!response.ok) throw new Error(`Status ${response.status}`);
        return response.text();
      }));
      texts.forEach((text, at) => {
        if (text === null) return;
        found.push(entries[i + at]!);
        parts.push(text);
      });
    }
    scope.postMessage({ file: new Blob([harOf(found, parts)]), missing });
  } catch {
    scope.postMessage(null);
  }
};
