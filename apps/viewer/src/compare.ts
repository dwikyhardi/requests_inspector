// What is different between two requests.
import { decodeExactly, Lines } from './lines.ts';
import type { Entry } from './model.ts';

/** One place where two requests are not the same. A value is the text as it was sent, so a large number is never rounded, or null when there is none. */
export interface Difference { path: string; first: string | null; second: string | null }

export interface ComparedSection {
  title: string;
  differences: Difference[];
  /** Whether these are all differences. */
  isComplete: boolean;
}

/** More than anybody reads. */
export const maxDifferences = 500;

/** Compares two requests and their `model.loadParts`. The order of the keys in JSON makes no difference. */
export async function compareEntries(first: Entry, firstParts: readonly string[], second: Entry, secondParts: readonly string[]): Promise<ComparedSection[]> {
  const isGraphQL = first.operation !== null && second.operation !== null;
  const values = (title: string, pairs: Record<string, [unknown, unknown]>): ComparedSection => ({
    title,
    differences: Object.entries(pairs).filter(([, [a, b]]) => a !== b).map(([path, [a, b]]) => ({ path, first: `${a}`, second: `${b}` })),
    isComplete: true,
  });
  const part = (title: string, index: number, prepare = (json: string) => json, except?: string) =>
    compareJson(title, prepare(firstParts[index]!), prepare(secondParts[index]!), except);

  return [
    values('Address', { Method: [first.method, second.method], Address: [first.url, second.url] }),
    await part('Query', 1),
    await part('Request headers', 0, withSmallNames),
    ...(isGraphQL ? [await part('GraphQL variables', 3)] : []),
    await part('Request body', 2, undefined, isGraphQL ? 'variables' : undefined),
    values('Result', { Status: [first.status ?? 0, second.status ?? 0] }),
    await part('Response headers', 4, withSmallNames),
    await part('Response body', 5),
  ];
}

/** The names of headers are the same in small and capital letters. */
function withSmallNames(json: string): string {
  const headers = decodeExactly(json);
  if (!headers || typeof headers !== 'object' || Array.isArray(headers)) return json;
  return JSON.stringify(Object.fromEntries(Object.entries(headers).map(([name, value]) =>
    [name.toLowerCase(), Array.isArray(value) && value.length === 1 ? value[0] : value])));
}

/** Compares two JSON texts, without the field `except` of the outer object. */
export async function compareJson(title: string, first: string, second: string, except?: string): Promise<ComparedSection> {
  if (first === second) return { title, differences: [], isComplete: true };
  if (first.startsWith('"') && second.startsWith('"')) {
    // Two bodies that are text.
    const [a, b] = excerpts(JSON.parse(first), JSON.parse(second));
    return { title, differences: [{ path: '', first: a, second: b }], isComplete: true };
  }
  const firstLines = Lines.json(first);
  await pause();
  const comparison = new Comparison(firstLines, Lines.json(second), except);
  await comparison.run();
  return { title, differences: comparison.differences, isComplete: comparison.isComplete };
}

const pause = () => new Promise<void>((resolve) => setTimeout(resolve));

/** The place where two long texts differ, with a little of what is around it. */
function excerpts(first: string, second: string): [string, string] {
  const around = 40, most = 2000;
  const shortest = Math.min(first.length, second.length);
  if (Math.max(first.length, second.length) <= 300) return [first, second];
  let start = 0;
  while (start < shortest && first.charCodeAt(start) === second.charCodeAt(start)) start++;
  let same = 0;
  while (same < shortest - start && first.charCodeAt(first.length - 1 - same) === second.charCodeAt(second.length - 1 - same)) same++;
  const cut = (text: string) => {
    const from = Math.max(0, start - around);
    const to = Math.min(text.length, text.length - same + around);
    const end = Math.min(to, from + most);
    return `${from > 0 ? '… ' : ''}${text.slice(from, end)}${end < text.length ? ` … (${text.length - end} more characters)` : ''}`;
  };
  return [cut(first), cut(second)];
}

/**
 * Walks through two JSON texts at the same time. It works on the text and takes a break regularly,
 * so that large bodies do not block the page.
 */
class Comparison {
  readonly differences: Difference[] = [];
  isComplete = true;

  #first: Lines;
  #second: Lines;
  #except: string | undefined;
  /** What is left to compare, the next one last. -1 is a value that is not there. */
  #open: { path: string; first: number; second: number }[] = [{ path: '', first: 0, second: 0 }];
  #since = performance.now();

  constructor(first: Lines, second: Lines, except: string | undefined) {
    this.#first = first;
    this.#second = second;
    this.#except = except;
  }

  async #breathe() {
    if (performance.now() - this.#since <= 8) return;
    await pause();
    this.#since = performance.now();
  }

  async run() {
    while (this.#open.length) {
      if (this.differences.length >= maxDifferences) {
        this.isComplete = false;
        return;
      }
      await this.#breathe();
      const { path, first, second } = this.#open.pop()!;
      if (first < 0 || second < 0) {
        this.#add(path, first, second);
        continue;
      }
      const a = valueOf(this.#first, first), b = valueOf(this.#second, second);
      if (a === b) continue;
      if (a.startsWith('{') && b.startsWith('{')) this.#compareObjects(path, first, second);
      else if (a.startsWith('[') && b.startsWith('[')) await this.#compareLists(path, first, second);
      else if (!isSameText(a, b)) this.#add(path, first, second);
    }
  }

  #add(path: string, first: number, second: number) {
    const [a, b] = excerpts(first < 0 ? '' : valueOf(this.#first, first), second < 0 ? '' : valueOf(this.#second, second));
    this.differences.push({ path, first: first < 0 ? null : a, second: second < 0 ? null : b });
  }

  #compareObjects(path: string, first: number, second: number) {
    const a = fieldsOf(this.#first, first), b = fieldsOf(this.#second, second);
    if (!path && this.#except !== undefined) {
      a.delete(this.#except);
      b.delete(this.#except);
    }
    this.#push([...new Set([...a.keys(), ...b.keys()])].map((key) => ({ path: path ? `${path}.${key}` : key, first: a.get(key) ?? -1, second: b.get(key) ?? -1 })));
  }

  /**
   * Items that were added or removed in one place do not move all the others.
   *
   * shortcut: only the common start and end are found, so two changes of the length in one list show
   * the items between them as different; use a real diff when that bothers somebody.
   */
  async #compareLists(path: string, first: number, second: number) {
    const a = itemsOf(this.#first, first), b = itemsOf(this.#second, second);
    const shortest = Math.min(a.length, b.length);
    const isSame = async (i: number, j: number) => {
      await this.#breathe();
      return valueOf(this.#first, a[i]!) === valueOf(this.#second, b[j]!);
    };
    let start = 0, end = 0;
    if (a.length !== b.length) {
      while (start < shortest && (await isSame(start, start))) start++;
      while (end < shortest - start && (await isSame(a.length - 1 - end, b.length - 1 - end))) end++;
    }
    const endA = a.length - end, endB = b.length - end;
    const next = [];
    for (let i = start; i < Math.max(endA, endB); i++) next.push({ path: `${path}[${i}]`, first: i < endA ? a[i]! : -1, second: i < endB ? b[i]! : -1 });
    this.#push(next);
  }

  /** So that the first of `next` is compared first. */
  #push(next: { path: string; first: number; second: number }[]) {
    for (let i = next.length - 1; i >= 0; i--) this.#open.push(next[i]!);
  }
}

/** The same text can be written with and without escapes. */
const isSameText = (a: string, b: string) =>
  a.startsWith('"') && b.startsWith('"') && (a.includes('\\') || b.includes('\\')) && JSON.parse(a) === JSON.parse(b);

/** The value that starts on `line`, over all its lines. */
function valueOf(lines: Lines, line: number): string {
  const { value } = lines.splitLine(line);
  const start = lines.startOf(line) + lines.lengthOf(line) - value.length;
  const last = lines.opensBlock(line) ? lines.closingLine(line) : line;
  let end = lines.startOf(last) + lines.lengthOf(last);
  if (line > 0 && lines.text.charCodeAt(end - 1) === 0x2c) end--;
  return lines.text.slice(start, end).trimEnd();
}

function itemsOf(lines: Lines, line: number): number[] {
  const items: number[] = [];
  if (!lines.opensBlock(line)) return items;
  for (let i = line + 1; i < lines.closingLine(line); i = lines.opensBlock(i) ? lines.closingLine(i) + 1 : i + 1) items.push(i);
  return items;
}

function fieldsOf(lines: Lines, line: number): Map<string, number> {
  const fields = new Map<string, number>();
  for (const item of itemsOf(lines, line)) {
    const { key } = lines.splitLine(item);
    if (key !== null) fields.set(JSON.parse(key), item);
  }
  return fields;
}
