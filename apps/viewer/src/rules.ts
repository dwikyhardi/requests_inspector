import { matcherOf, type Matcher } from './dart.ts';
import { Lines } from './lines.ts';
import type { Entry } from './model.ts';

export const ruleTypes = {
  fake: { title: 'Fake the response', stop: 'Stop faking', doing: 'Faking' },
  redirect: { title: 'Redirect to a server', stop: 'Stop redirecting', doing: 'Redirecting' },
  slow: { title: 'Slow down', stop: 'Stop slowing down', doing: 'Slowing down' },
} as const;
export type RuleType = keyof typeof ruleTypes;

/** What the phone reads and what a file holds. */
export interface RuleJson {
  id: string;
  type: RuleType;
  match: { method?: string | null; address?: string | null; operation?: string | null; /** Only GraphQL requests whose operation has no name. */ unnamedGraphQL?: boolean };
  // fake
  status?: number;
  headers?: Record<string, unknown>;
  body?: string;
  // fake and slow, in milliseconds
  delay?: number;
  // redirect
  to?: string;
  removePrefix?: string;
  allowed?: string[];
  allowUnchecked?: boolean;
  // slow
  kilobits?: number | null;
  offline?: boolean;
  failures?: number;
}

/** Changes what happens to some requests of one phone. */
export class Rule {
  readonly json: RuleJson;
  readonly match: Matcher;

  constructor(json: RuleJson) {
    if (!Object.hasOwn(ruleTypes, json.type) || typeof json.id !== 'string') throw new Error('Not a rule');
    this.json = json;
    this.match = matcherOf(json.match);
  }

  /** For requests like `entry`, whose `parts` fill in the response. */
  static from(type: RuleType, entry?: Entry, parts?: readonly string[]): Rule {
    return new Rule({
      id: newId(),
      type,
      match: entry ? { method: entry.method, address: entry.url, ...(entry.operation === '' ? { unnamedGraphQL: true } : entry.operation && { operation: entry.operation }) } : {},
      ...(type === 'fake'
        ? {
            status: entry?.status || 200,
            headers: parts ? headersToFake(parts[4]!) : { 'content-type': 'application/json' },
            body: !parts || entry!.cut.includes('responseBody') ? '' : bodyTextOf(parts[5]!),
          }
        : type === 'redirect' ? { to: '' } : { delay: 2000 }),
    });
  }

  get id() { return this.json.id; }
  get type() { return this.json.type; }

  /** Whether a captured request is one this rule is for. */
  matches(entry: Entry) { return this.match.matches(entry.method, entry.url, entry.query, entry.operation); }

  hasSameMatch(other: Rule) {
    return this.match.method === other.match.method && this.match.address === other.match.address && this.match.operation === other.match.operation
      && this.match.unnamedGraphQL === other.match.unnamedGraphQL;
  }

  /** "GET /orders", without the server to keep it short. */
  get target() {
    if (this.match.isForAll) return 'all requests';
    const { method, address, operation, unnamedGraphQL } = this.match;
    return [method, address?.replace(/^https?:\/\/[^/*]+(?=\/)/, ''), operation && `“${operation}”`, unnamedGraphQL && '(GraphQL without a name)'].filter(Boolean).join(' ');
  }

  /** "Faking GET /orders". */
  get summary() {
    return `${ruleTypes[this.type].doing} ${this.target}${this.type === 'redirect' ? ` to ${this.json.to}` : ''}`;
  }
}

let lastId = 0;
const newId = () => `${Date.now().toString(36)}${Math.random().toString(36).slice(2, 8)}-${++lastId}`;

/** These belong to the connection or the moment of the real answer. */
const notToFake = new Set(['set-cookie', 'content-length', 'content-encoding', 'transfer-encoding', 'connection', 'date']);

function headersToFake(json: string): Record<string, unknown> {
  const headers = JSON.parse(json) as Record<string, unknown> | null;
  if (!headers || typeof headers !== 'object' || Array.isArray(headers)) return {};
  return Object.fromEntries(Object.entries(headers).filter(([name]) => !notToFake.has(name.toLowerCase())));
}

/** A text field gets slow with more. */
export const maxEditableLength = 200000;

/** A body as text. JSON is written over several lines, so that it can be changed. */
export const bodyTextOf = (json: string): string =>
  json === 'null' ? '' : json.startsWith('"') ? JSON.parse(json) : json.length > maxEditableLength ? json : Lines.json(json).format();

const fileKey = 'requests_inspector_rules';

export const writeRules = (rules: readonly Rule[]) => JSON.stringify({ [fileKey]: 1, rules: rules.map((rule) => rule.json) }, null, 2);

/** Throws when `text` is not a file of `writeRules`. The phone checks the rest of a rule when it is turned on. */
export function readRules(text: string): Rule[] {
  try {
    const file = JSON.parse(text);
    if (file[fileKey] === 1) return file.rules.map((rule: RuleJson) => new Rule({ ...rule, id: newId() }));
  } catch {
    // Said below.
  }
  throw new Error('This is not a file with rules of the viewer.');
}
