import { harOf } from './dart.ts';
import type { EntryJson } from './model.ts';

export interface HarJob { entries: EntryJson[]; /** Where the parts of each one are. */ urls: string[] }
/** How many are read, then the file, or null when it could not be made. */
export type HarProgress = number | Blob | null;

const scope = self as unknown as { onmessage: (event: MessageEvent<HarJob>) => void; postMessage(message: HarProgress): void };
const atOnce = 50;

scope.onmessage = async ({ data: { entries, urls } }) => {
  try {
    const found: EntryJson[] = [], parts: string[] = [];
    for (let i = 0; i < urls.length; i += atOnce) {
      scope.postMessage(i);
      const texts = await Promise.all(urls.slice(i, i + atOnce).map(async (url) => {
        const response = await fetch(url);
        // Removed in the meantime.
        if (response.status === 404) return null;
        if (!response.ok) throw new Error(`Status ${response.status}`);
        return response.text();
      }));
      texts.forEach((text, at) => {
        if (text === null) return;
        found.push(entries[i + at]!);
        parts.push(text);
      });
    }
    scope.postMessage(new Blob([harOf(found, parts)]));
  } catch {
    scope.postMessage(null);
  }
};
