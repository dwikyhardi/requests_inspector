// Turns what developers see in a request into plain words.
import type { Entry } from './model.ts';

/** From here on a request counts as slow, in milliseconds. */
const slowAfter = 2000;

/** What a result means, for its color and for "Show only". Also the name of its CSS class. */
export type Kind = 'worked' | 'slow' | 'problem' | 'changed';
/** How a request ended. `details` is the same as `text` with more room. */
export interface Result { kind: Kind; text: string; details: string }

type Facts = Pick<Entry, 'method' | 'status' | 'duration' | 'hasErrors' | 'labels'>;

export function resultOf(entry: Facts): Result {
  const is = (kind: Kind, text: string, details = text) => ({ kind, text, details });
  if (entry.labels.length) {
    // "Redirected to http://…" says where, for the details.
    const words = entry.labels.map((label) => label.split(' to ')[0]!);
    const most = changes.find((change) => words.includes(change)) ?? words[0]!;
    const all = [words[0]!, ...words.slice(1).map((word) => word.toLowerCase())].join(' and ');
    return is('changed', `${most} by you`, `${all} by you`);
  }
  const problem = problemOf(entry);
  if (problem) return is('problem', problem);
  if ((entry.duration ?? 0) >= slowAfter) return is('slow', 'Slow');
  return is('worked', entry.status === 304 ? 'No change' : entry.status && Math.floor(entry.status / 100) === 3 ? 'Moved' : 'Worked');
}

/** The one that changes the result the most comes first. */
const changes = ['Faked', 'Redirected', 'Edited', 'Slowed'];

const problems: Record<number, string> = {
  0: 'No connection', 400: 'Not accepted', 422: 'Not accepted', 401: 'Not signed in', 403: 'Not allowed', 404: 'Not found', 410: 'Not found',
  408: 'Timed out', 504: 'Timed out', 409: 'Conflict', 413: 'Too large', 429: 'Too many tries',
};
/** Why the request failed, whoever caused it, or null. */
export function problemOf({ method, status, hasErrors }: Facts): string | null {
  if (method === 'WS') return null;
  if (status === null) return 'No answer';
  return problems[status] ?? (status >= 500 ? 'Server problem' : status >= 400 ? 'Refused' : hasErrors ? 'Had errors' : null);
}

type Named = Pick<Entry, 'method' | 'path' | 'host' | 'name' | 'operation'>;

/**
 * A short name for a request: what the app called it, the GraphQL operation, or a guess from the
 * method and the path. Shows the method and the path when a guess would be unsure.
 */
export function nameOf(entry: Named): string {
  if (entry.name) return entry.name;
  if (entry.operation !== null) return entry.operation ? operationWords(entry.operation) : 'GraphQL request';
  if (entry.method === 'WS') return 'WebSocket message';
  return fromPath(entry.method, entry.path) ?? `${entry.method} ${entry.path}`;
}

/** The part of the app a request belongs to, for the timeline. */
export function areaOf(entry: Named): string {
  if (entry.operation) {
    const words = operationWords(entry.operation).split(' ');
    return capital((words.length > 1 && verbs.has(words[0]!.toLowerCase()) ? words.slice(1) : words).join(' '));
  }
  if (entry.operation === null) {
    const word = partsOf(entry.path).find((part) => part.isWord);
    if (word) return capital(word.text);
  }
  return entry.name || entry.host || 'Other';
}

const operationWords = (operation: string) => capital(splitWords(operation.replace(/(?<=.)(Query|Mutation|Subscription)$/, '')));

/** Verbs that say what is done with the thing after them. */
const verbs = new Set(['get', 'load', 'fetch', 'list', 'find', 'create', 'add', 'update', 'edit', 'set', 'save', 'delete', 'remove', 'cancel', 'submit']);
/** Paths that name an action instead of a thing. */
const actions = new Set(['login', 'logout', 'signin', 'signout', 'signup', 'register', 'refresh', 'search', 'verify', 'validate', 'ping', 'health', 'sync', 'checkout']);

interface Part { text: string; isWord?: boolean; isId?: boolean }

function partOf(raw: string): Part {
  let text = raw;
  try {
    text = decodeURIComponent(raw);
  } catch {
    // Not encoded well, so it stays as it is.
  }
  // `oauth2` is a word, `x9f3a` is not.
  if (/^[a-zA-Z]{3}[a-zA-Z_-]*\d?$/.test(text)) return { text: splitWords(text), isWord: true };
  return { text, isId: /^\d+$/.test(text) || (text.length > 7 && /^(?=.*\d)[\w~-]+$/.test(text)) };
}

/** The parts of `path` without versions such as `/api/v1`. */
function partsOf(path: string): Part[] {
  const parts = path.split('/').filter((part) => part && !/^v\d+([._]\d+)*$/.test(part));
  if (parts.length > 1 && (parts[0] === 'api' || parts[0] === 'rest')) parts.shift();
  return parts.map(partOf);
}

function fromPath(method: string, path: string): string | null {
  const parts = partsOf(path);
  const last = parts.at(-1);
  const hasId = !!last?.isId;
  const id = hasId && last!.text.length <= 12 ? ` ${last!.text}` : '';
  if (hasId) parts.pop();
  const thing = parts.at(-1);
  if (!thing?.isWord) return null;

  const previous = parts.slice(0, -1).findLast((part) => !part.isId);
  // Anything else in front would make it a guess.
  if (previous && !previous.isWord) return null;
  const owner = previous ? `${singular(previous.text)} ` : '';
  if (actions.has(thing.text.replaceAll(' ', ''))) return capital(`${owner}${thing.text}${id}`);

  // An id belongs to the last thing only, so its owner is not needed.
  const one = `${hasId ? '' : owner}${singular(thing.text)}${id}`;
  const what = hasId ? one : `${owner}${thing.text}`;
  switch (method) {
    case 'GET': return `Load ${what}`;
    case 'PUT': case 'PATCH': return `Update ${what}`;
    case 'DELETE': return `Delete ${what}`;
    case 'POST': return singular(thing.text) !== thing.text && !hasId ? `Create ${one}` : capital(what);
    default: return null;
  }
}

const capital = (text: string) => text.charAt(0).toUpperCase() + text.slice(1);

const short = new Set(['id', 'url', 'uri', 'api', 'sms', 'otp', 'qr', 'ip', 'pdf', 'uuid', 'faq', 'gps', 'html']);
/** `basketItems`, `basket-items` and `basket_items` become `basket items`. */
const splitWords = (name: string) => name
  .replace(/([a-z\d])([A-Z])|([A-Z])([A-Z][a-z])/g, (_, a, b, c, d) => `${a ?? c} ${b ?? d}`)
  .replace(/[_-]+/g, ' ')
  .trim()
  .split(' ')
  .map((word) => (short.has(word.toLowerCase()) ? word.toUpperCase() : word.toLowerCase() === 'ids' ? 'IDs' : word.toLowerCase()))
  .join(' ');

/** The name of a field in words. A name that is not made of words stays as it is. */
export const labelOf = (field: string) => (/^[a-zA-Z][a-zA-Z\d]*([_-][a-zA-Z\d]+)*$/.test(field) ? capital(splitWords(field)) : field);

/** The last word of `words` for one thing: `basket items` is `basket item`. */
function singular(words: string): string {
  const space = words.lastIndexOf(' ') + 1;
  return words.slice(0, space) + singularWord(words.slice(space));
}

function singularWord(word: string): string {
  const one = irregular.get(word);
  if (one) return one;
  if (word.length < 4 || !word.endsWith('s')) return word;
  if (/(ss|us|is|news|series|sms|gps)$/.test(word)) return word;
  if (word.endsWith('ies')) return `${word.slice(0, -3)}y`;
  // Boxes, branches, dishes, addresses, statuses and heroes, but not cases.
  if (/(x|ch|sh|ss|[^aeo]us|o)es$/.test(word)) return word.slice(0, -2);
  return word.slice(0, -1);
}

const irregular = new Map(Object.entries({
  IDs: 'ID', people: 'person', children: 'child', men: 'man', women: 'woman', movies: 'movie', cookies: 'cookie', caches: 'cache', shoes: 'shoe', shelves: 'shelf',
}));
