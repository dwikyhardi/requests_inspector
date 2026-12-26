// What the fields of the editors make: the changed parts of a request, and a rule. Without React, for the tests.
import { formOf } from './dart.ts';
import { PausedEntry, type Edits, type Entry } from './model.ts';
import { bodyTextOf, maxEditableLength, Rule, type RuleJson, type RuleType } from './rules.ts';

/** A long address wraps in its field, but it is one line. */
export const oneLine = (text: string) => text.replace(/[\r\n]+/g, '');

/** A whole number, or null. */
export const integerOf = (text: string) => (/^[+-]?\d+$/.test(text.trim()) ? Number(text.trim()) : null);

/** One part of a request in the editor, as text. */
export interface EditorPart {
  name: string;
  label: string;
  /** The part is text instead of JSON. */
  isText: boolean;
  /** What is shown instead of a field, when the part can not be edited here. */
  note: string | null;
  /** The text in the field at first. */
  before: string;
}

/** The parts of `entry` that the editor shows. `parts` come from `model.loadParts`. */
export function editorParts(entry: Entry, parts: readonly string[]): EditorPart[] {
  const part = (name: string, label: string, json: string): EditorPart => {
    const isTooLarge = json.length > maxEditableLength;
    return {
      name, label,
      isText: json.startsWith('"'),
      note: formOf(json)
        ? `${label}: form data can not be edited here. It is sent unchanged.`
        : entry.binary.includes(name) ? `${label}: binary data can not be edited here. It is sent unchanged.`
        : isTooLarge || entry.cut.includes(name) ? `${label}: too large to edit here. It is sent unchanged.` : null,
      before: isTooLarge ? '' : bodyTextOf(json),
    };
  };
  if (entry instanceof PausedEntry && entry.isResponse) return [part('responseHeaders', 'Headers', parts[4]!), part('responseBody', 'Response body', parts[5]!)];
  return [
    part('headers', 'Headers', parts[0]!),
    part('queryParameters', 'Query parameters', parts[1]!),
    ...(entry.operation !== null && !formOf(parts[2]!) ? [part('graphqlRequestVars', 'Variables', parts[3]!)] : []),
    part('requestBody', 'Request body', parts[2]!),
  ];
}

/** The JSON text of what was typed into `part`, or why it can not be used. */
export function partJsonOf(part: EditorPart, text: string): { json: string } | { error: string } {
  if (part.isText) return { json: JSON.stringify(text) };
  if (!text.trim()) return { json: 'null' };
  try {
    JSON.parse(text);
    // As typed, so that no number is rounded.
    return { json: text };
  } catch (error) {
    // There was no body, so any text is a new one.
    if (!part.before && part.name === 'requestBody') return { json: JSON.stringify(text) };
    return { error: `This is not valid JSON: ${(error as Error).message}` };
  }
}

export interface EditorFields {
  /** The text of each of `parts`, in the same order. */
  texts: readonly string[];
  method: string;
  url: string;
  status: string;
}

/**
 * Only the parts that changed, so that the phone keeps every masked value that was left alone.
 * `edits` is null when something can not be used: then `errors` (of each part) or `error` say why.
 */
export function editsOf(entry: Entry, parts: readonly EditorPart[], fields: EditorFields) {
  const edits: Edits = {};
  const errors = parts.map((part, at) => {
    const text = fields.texts[at]!;
    if (part.note || text === part.before) return null;
    const value = partJsonOf(part, text);
    if ('error' in value) return value.error;
    edits[part.name] = value.json;
    return null;
  });
  let error: string | null = null;
  if (entry instanceof PausedEntry && entry.isResponse) {
    const status = integerOf(fields.status);
    if (status === null || status < 100 || status > 599) error = 'The status must be a number from 100 to 599.';
    else if (status !== entry.status) edits.statusCode = `${status}`;
  } else {
    const url = fields.url.trim();
    if (fields.method !== entry.method) edits.requestMethod = JSON.stringify(fields.method);
    if (url !== entry.url) edits.url = JSON.stringify(url);
  }
  return { edits: error || errors.some(Boolean) ? null : edits, errors, error };
}

/** What the fields of the rule editor hold. An empty method is every method. */
export interface RuleFields {
  method: string;
  address: string;
  operation: string;
  /** Only counts without an `operation`. */
  unnamedGraphQL: boolean;
  // Fake
  status: string;
  delay: string;
  headers: string;
  body: string;
  // Redirect
  to: string;
  removePrefix: string;
  /** In small letters. */
  allowed: readonly string[];
  allowUnchecked: boolean;
  // Slow
  kilobits: number | null;
  failures: string;
  offline: boolean;
}

/** The body of a fake response that is too large for a field. It stays as it was. */
export const isBodyTooLarge = (rule: Rule) => (rule.json.body ?? '').length > maxEditableLength;

const textOf = (value: unknown) => `${value ?? ''}`;

/** "1.5" for 1500 milliseconds. */
export const secondsOf = (milliseconds: unknown) => (typeof milliseconds === 'number' && milliseconds > 0 ? `${milliseconds / 1000}` : '');

export function fieldsOf(rule: Rule): RuleFields {
  const { json } = rule;
  return {
    method: rule.match.method ?? '',
    address: textOf(json.match.address),
    operation: textOf(json.match.operation),
    unnamedGraphQL: rule.match.unnamedGraphQL,
    status: textOf(json.status),
    delay: secondsOf(json.delay),
    headers: JSON.stringify(json.headers ?? {}, null, 2),
    body: isBodyTooLarge(rule) ? '' : json.body ?? '',
    to: textOf(json.to),
    removePrefix: textOf(json.removePrefix),
    allowed: [...new Set((json.allowed ?? []).map((name) => name.toLowerCase()))],
    allowUnchecked: json.allowUnchecked === true,
    kilobits: json.kilobits ?? null,
    failures: textOf(json.failures),
    offline: json.offline === true,
  };
}

type MatchFields = Pick<RuleFields, 'method' | 'address' | 'operation' | 'unnamedGraphQL'>;

/** The match of the fields, which the matcher cleans. */
export const matchOf = ({ method, address, operation, unnamedGraphQL }: MatchFields): RuleJson['match'] => {
  const text = (field: string) => field.trim() || undefined;
  return { ...(method && { method }), ...(text(address) && { address: text(address) }), ...(text(operation) ? { operation: text(operation) } : unnamedGraphQL && { unnamedGraphQL }) };
};

/** `rule` as the fields hold it now. Throws an error that says which field can not be used. */
export function ruleOf(rule: Rule, fields: RuleFields): Rule {
  const text = (field: string) => field.trim() || null;
  /** `value` when it is from 0 to `most`. When the fields are off, because it is offline, a wrong one stays as it was `before`. */
  const checked = (value: number | null, most: number, before: number, message: string) => {
    if (value !== null && value >= 0 && value <= most) return value;
    if (rule.type === 'slow' && fields.offline) return before;
    throw new Error(message);
  };
  const milliseconds = () => Math.round(1000 * checked(
    Number((text(fields.delay) ?? '0').replace(',', '.')), 3600, (rule.json.delay ?? 0) / 1000, 'The delay must be a number of seconds, up to 3600.',
  ));
  const json: RuleJson = { id: rule.id, type: rule.type, match: matchOf(fields) };
  switch (rule.type) {
    case 'fake': {
      const status = integerOf(fields.status);
      if (status === null || status < 100 || status > 599) throw new Error('The status must be a number from 100 to 599.');
      Object.assign(json, { status, delay: milliseconds(), headers: headersOf(fields.headers), body: isBodyTooLarge(rule) ? rule.json.body : fields.body });
      break;
    }
    case 'redirect':
      Object.assign(json, {
        to: text(fields.to) ?? '',
        ...(text(fields.removePrefix) && { removePrefix: text(fields.removePrefix) }),
        allowed: [...fields.allowed],
        allowUnchecked: fields.allowUnchecked,
      });
      break;
    case 'slow': {
      const delay = milliseconds();
      const failures = checked(integerOf(text(fields.failures) ?? '0'), 100, rule.json.failures ?? 0, 'The part that fails must be a number from 0 to 100.');
      Object.assign(json, { delay, kilobits: fields.kilobits, offline: fields.offline, failures });
      break;
    }
  }
  return new Rule(json);
}

function headersOf(text: string): Record<string, unknown> {
  if (!text.trim()) return {};
  try {
    const headers = JSON.parse(text);
    if (headers && typeof headers === 'object' && !Array.isArray(headers)) return headers;
  } catch {
    // Said below.
  }
  throw new Error('The headers must be a JSON object, such as {"x-name": "value"}.');
}

/** How many of the requests of `source` so far a rule with these fields is for, and how many are `unknown`: see `Rule.fits`. */
export function matchCountOf(type: RuleType, fields: MatchFields, entries: readonly Entry[], source: string) {
  const rule = new Rule({ id: '', type, match: matchOf(fields) });
  let count = 0, unknown = 0, all = 0;
  for (const entry of entries) {
    if (entry.source !== source) continue;
    all++;
    // The app added it itself, or it is a WebSocket message: no rule changes these.
    if (entry.viewOnly === 'manual' || entry.viewOnly === 'websocket') continue;
    const fits = rule.fits(entry);
    if (fits) count++;
    else if (fits === null) unknown++;
  }
  return { count, unknown, all, isForAll: rule.match.isForAll };
}

/** The names a redirect leaves out, each with where it was found: the allowed ones first, in small letters. */
export function foundNamesOf(allowed: readonly string[], removed: Record<string, string[]>) {
  const found = new Map<string, string[]>(allowed.map((name) => [name, []]));
  for (const [place, names] of Object.entries(removed)) {
    for (const name of names) {
      const places = found.get(name.toLowerCase()) ?? [];
      if (!places.includes(place)) places.push(place);
      found.set(name.toLowerCase(), places);
    }
  }
  return found;
}

/** The speeds of a slowdown, in kilobits a second. */
export const speeds: readonly (readonly [number | null, string])[] = [
  [null, 'As fast as it is'],
  [50, 'Very slow, 50 kbit/s'],
  [400, 'Slow mobile, 400 kbit/s'],
  [1600, 'Mobile, 1,600 kbit/s'],
  [10000, 'Fast mobile, 10,000 kbit/s'],
];
