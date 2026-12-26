import type { WebBackend } from './backend.ts';
import { urlOf } from './format.ts';
import { lastWhere } from './lines.ts';
import { Rule, type RuleJson } from './rules.ts';
import { areaOf, nameOf, problemOf, resultOf, type Result } from './words.ts';

/** A request in the list, as the command sends it. */
export interface EntryJson {
  id?: number;
  source: string;
  method: string;
  url: string;
  query: string;
  name: string;
  operation: string | null;
  status: number | null;
  duration: number | null;
  sentAt: number;
  requestSize: number;
  responseSize: number;
  viewOnly: string | null;
  hasErrors: boolean;
  labels: string[];
  cut: string[];
  /** Parts that are only a note, such as "<binary data, 5 bytes>". Not from phones with plus 1.2.0. */
  binary?: string[];
  /** Large parts the phone kept until somebody opens them. */
  onPhone?: string[];
  againOf?: number | null;
  // Only of a request that waits.
  key?: string;
  isResponse?: boolean;
  expiresAt?: number;
}

/** What the list shows about a request. The rest is loaded when it is opened. Never changes. */
export class Entry {
  readonly json: EntryJson;
  constructor(json: EntryJson) { this.json = json; }

  get id() { return this.json.id ?? 0; }
  get source() { return this.json.source; }
  get method() { return this.json.method; }
  get url() { return this.json.url; }
  /** The query as text, shortened. All of it is in the parts. */
  get query() { return this.json.query; }
  /** The name the app gave this request, or empty. */
  get name() { return this.json.name; }
  /** The GraphQL operation, empty when it has no name. Null for another request. */
  get operation() { return this.json.operation; }
  /** 0 when the server could not be reached, null without an answer. */
  get status() { return this.json.status; }
  /** In milliseconds, like every time here. */
  get duration() { return this.json.duration; }
  get sentAt() { return this.json.sentAt; }
  get requestSize() { return this.json.requestSize; }
  get responseSize() { return this.json.responseSize; }
  /** Why this request can only be viewed, or null when it can be sent again. */
  get viewOnly() { return this.json.viewOnly; }
  /** The GraphQL server reported errors, usually with status 200. */
  get hasErrors() { return this.json.hasErrors; }
  /** What was changed from the computer, such as "Edited". */
  get labels() { return this.json.labels; }
  /** The parts that were too large to send completely. */
  get cut() { return this.json.cut; }
  /** The parts with binary data, which the phone does not send. */
  get binary() { return this.json.binary ?? []; }
  /** The large parts the phone kept when it sent this request. */
  get onPhone() { return this.json.onPhone ?? []; }
  /** The request this one repeats. */
  get againOf() { return this.json.againOf ?? null; }

  // The phone ends what it shortened for the list with "…".
  get isUrlCut() { return isCut(this.url, 8000); }
  get isQueryCut() { return isCut(this.query, 500); }
  get isOperationCut() { return isCut(this.operation ?? '', 200); }

  #place: { host: string; path: string } | undefined;
  #title: string | undefined;
  #area: string | undefined;
  #result: Result | undefined;
  #searchText: string | undefined;

  get #parsed() { return (this.#place ??= placeOf(this.json.url)); }
  get host() { return this.#parsed.host; }
  /** The address without the server. */
  get path() { return this.#parsed.path; }
  get title() { return (this.#title ??= nameOf(this)); }
  get area() { return (this.#area ??= areaOf(this)); }
  get result() { return (this.#result ??= resultOf(this)); }
  get searchText() { return (this.#searchText ??= `${this.url}?${this.query}\n${this.title}\n${this.operation ?? ''}`.toLowerCase()); }
}

const isCut = (text: string, length: number) => text.length > length && text.endsWith('…');

function placeOf(url: string) {
  const parsed = urlOf(url);
  return parsed?.host ? { host: parsed.host, path: parsed.pathname || '/' } : { host: '', path: url };
}

/** A request that waits on the phone until somebody answers. */
export class PausedEntry extends Entry {
  get key() { return this.json.key!; }
  get isResponse() { return this.json.isResponse!; }
  get expiresAt() { return this.json.expiresAt!; }
}

export interface Pause { requests?: boolean; responses?: boolean; method?: string | null; url?: string; status?: number | null }

/** A phone, or a session opened from a file. A change makes a new object. */
export interface Source {
  readonly id: string;
  readonly name: string;
  readonly isPhone: boolean;
  readonly isOnline: boolean;
  /** "Control from computer" is on. */
  readonly control: boolean;
  readonly pause: Pause;
  readonly dropped: number;
  /** What the person made for this phone, in order, also what is off. */
  readonly rules: readonly Rule[];
  /** The ids of the rules that are on, as the phone said last. */
  readonly activeIds: ReadonlySet<string>;
  /** Whether it knows rules for GraphQL requests without a name. An older version ignores that condition. */
  readonly unnamedGraphQL: boolean;
  /** How much the clock of this computer is ahead of the phone, or 0 when that is too little to matter. Null until a new request tells. */
  readonly clockOffset: number | null;
  /** How many requests went to each domain. */
  readonly hosts: ReadonlyMap<string, number>;
  readonly count: number;
}

export const activeRules = (source: Source) => source.rules.filter((rule) => source.activeIds.has(rule.id));

/** What "Show only" on the left can choose. */
export const onlys = { problems: 'Problems', slow: 'Slow', changed: 'Changed' } as const;
export type Only = keyof typeof onlys;
const isOnly: Record<Only, (entry: Entry) => boolean> = {
  problems: (entry) => problemOf(entry) !== null,
  slow: (entry) => entry.result.kind === 'slow',
  changed: (entry) => entry.labels.length > 0,
};

/** What is chosen on the left: one of these, or nothing for everything. */
export interface Scope { readonly source?: string; readonly host?: string; readonly only?: Only }
export const everything: Scope = {};

export interface Filter {
  /** Part of the address, name or GraphQL operation, in small letters. */
  readonly text: string;
  readonly methods: ReadonlySet<string>;
  /** The first digit of the status, or 0 for no answer. */
  readonly statuses: ReadonlySet<number>;
  readonly operations: ReadonlySet<string>;
}
export const noFilter: Filter = { text: '', methods: new Set(), statuses: new Set(), operations: new Set() };
export const choicesIn = (filter: Filter) => filter.methods.size + filter.statuses.size + filter.operations.size;

const fits = (filter: Filter, entry: Entry) =>
  (!filter.text || entry.searchText.includes(filter.text)) &&
  (!filter.methods.size || filter.methods.has(entry.method)) &&
  (!filter.statuses.size || filter.statuses.has(Math.floor((entry.status ?? 0) / 100))) &&
  (!filter.operations.size || (entry.operation !== null && filter.operations.has(entry.operation)));

/** How a phone can pair, as printed by the command too. */
export interface Pairing {
  isOpen: boolean;
  isLocked: boolean;
  expiresAt: number;
  code: string;
  addresses: string[];
  /** The phones that connect without a code. */
  known: { id: string; name: string; isConnected: boolean }[];
  /** The QR code: "1" is dark. */
  qr: string[];
}

export interface Answer { error: string | null; data?: unknown }
/** Changed parts of a request, each as JSON text, so that no number is rounded. */
export type Edits = Record<string, string>;

export const editableMethods = ['GET', 'POST', 'PUT', 'PATCH', 'DELETE'];

type SourceJson = Partial<Omit<Source, 'activeIds' | 'rules' | 'hosts'>> & { id: string; name: string; activeRules?: string[] };
type Message =
  | { t: 'sources'; items: SourceJson[] }
  | ({ t: 'pairing' } & Pairing)
  | { t: 'paused' | 'all' | 'entries'; items: EntryJson[] }
  | { t: 'removed'; ids: number[] }
  | { t: 'rules'; source: string; items: RuleJson[] }
  | ({ t: 'result'; command: string } & Answer);

/**
 * Everything the page knows. The viewer command is the owner of the data.
 *
 * Lists, maps and sources never change: a change puts a new one in their place. So `useModel` can
 * compare them, and a part of the page is only drawn again when what it uses changed.
 */
export class ViewerModel {
  /** Null until the first attempt ended. */
  isConnected: boolean | null = null;
  sources: readonly Source[] = [];
  paused: readonly PausedEntry[] = [];
  pairing: Pairing | null = null;

  /** All requests, oldest first. `shown` holds the ones for the list. */
  entries: readonly Entry[] = [];
  shown: readonly Entry[] = [];
  /** Changes when `shown` became another list, not when it only grew at the end. */
  shownVersion = 0;
  selected: Entry | null = null;
  /** The first of two requests to compare, while the person looks for the second one. */
  comparing: Entry | null = null;

  filter: Filter = noFilter;
  scope: Scope = everything;
  pinnedHosts: ReadonlySet<string> = new Set();
  hiddenHosts: ReadonlySet<string> = new Set();
  /** How many requests each GraphQL operation has. */
  operations: ReadonlyMap<string, number> = new Map();
  onlyCounts: ReadonlyMap<Only, number> = new Map();

  /** The ids of the requests that are being sent again. */
  sending: ReadonlySet<number> = new Set();

  isListPaused = false;
  /** New requests are kept aside while the list is paused. */
  waiting: readonly Entry[] = [];

  #backend: WebBackend;
  #listeners = new Set<() => void>();
  #lastId = 0;
  #commands = new Map<string, (answer: Answer) => void>();
  #lastCommand = 0;

  constructor(backend: WebBackend) {
    this.#backend = backend;
    try {
      const { pinned = [], hidden = [] } = JSON.parse(backend.loadSettings() ?? '{}');
      this.pinnedHosts = new Set(pinned);
      this.hiddenHosts = new Set(hidden);
    } catch {
      // Settings of another version.
    }
    backend.listen((text) => this.receive(JSON.parse(text)), (isConnected) => this.#onConnection(isConnected));
  }

  subscribe = (listener: () => void) => {
    this.#listeners.add(listener);
    return () => void this.#listeners.delete(listener);
  };
  #notify() { for (const listener of this.#listeners) listener(); }

  setFilter(change: Partial<Filter>) {
    this.filter = { ...this.filter, ...change, ...(change.text !== undefined && { text: change.text.trim().toLowerCase() }) };
    this.#updateShown();
    this.#notify();
  }

  setScope(scope: Scope) {
    this.scope = scope;
    this.#updateShown();
    this.#notify();
  }

  /** A hidden domain is only in the list when it is chosen itself. */
  #isShown(entry: Entry) {
    const { source, host, only } = this.scope;
    return (source === undefined || source === entry.source) &&
      (host === undefined ? !this.hiddenHosts.has(entry.host) : host === entry.host) &&
      (!only || isOnly[only](entry)) &&
      fits(this.filter, entry);
  }

  #updateShown() {
    this.shown = this.entries.filter((entry) => this.#isShown(entry));
    this.shownVersion++;
  }

  togglePinned(host: string) {
    this.pinnedHosts = toggled(this.pinnedHosts, host);
    this.hiddenHosts = without(this.hiddenHosts, host);
    this.#saveHosts();
  }

  toggleHidden(host: string) {
    this.hiddenHosts = toggled(this.hiddenHosts, host);
    this.pinnedHosts = without(this.pinnedHosts, host);
    if (this.scope.host === host) this.scope = everything;
    this.#saveHosts();
  }

  #saveHosts() {
    this.#backend.saveSettings(JSON.stringify({ pinned: [...this.pinnedHosts], hidden: [...this.hiddenHosts] }));
    this.#updateShown();
    this.#notify();
  }

  setListPaused(isPaused: boolean) {
    this.isListPaused = isPaused;
    if (!isPaused) {
      this.#add(this.waiting);
      this.waiting = [];
    }
    this.#notify();
  }

  select(entry: Entry | null) {
    this.selected = entry;
    this.#notify();
  }

  compare(entry: Entry | null) {
    this.comparing = entry;
    this.#notify();
  }

  /** Moves the selection by `rows`, down the list and so to older requests. */
  moveSelection(rows: number) {
    if (!this.shown.length) return;
    const last = this.shown.length - 1;
    const current = this.selected ? this.indexInShown(this.selected.id) : -1;
    this.select(this.shown[current < 0 ? last : Math.min(last, Math.max(0, current - rows))]!);
  }

  /** The place of a request in `shown`, or -1. */
  indexInShown(id: number) {
    const at = lastWhere(this.shown.length, (i) => this.shown[i]!.id <= id);
    return this.shown[at]?.id === id ? at : -1;
  }

  entryWithId(id: number) { return this.entries.find((entry) => entry.id === id) ?? null; }
  sourceWithId(id: string) { return this.sources.find((source) => source.id === id) ?? null; }
  sourceOf(entry: Entry) { return this.sourceWithId(entry.source); }

  /** When `entry` was sent, by the clock of this computer. */
  startOf(entry: Entry) { return entry.sentAt + (this.sourceOf(entry)?.clockOffset ?? 0); }

  /** Why `entry` can not be sent again now, or null when it can. */
  whyNotSend(entry: Entry): string | null {
    switch (entry.viewOnly) {
      case 'manual': return 'View only: the app added this request itself, so it can not be controlled from here.';
      case 'websocket': return 'View only: a WebSocket message can not be sent again.';
      case 'stream': case 'upload': return 'View only: the body was a stream or a file, which the app can send only once.';
      case 'session': return 'View only: this request comes from a file.';
    }
    const source = this.sourceOf(entry);
    return source?.isPhone ? whyNotControl(source) : 'The phone of this request is not connected.';
  }

  clear() {
    this.selected = this.comparing = null;
    this.waiting = [];
    this.#send({ t: 'clear' });
    this.#notify();
  }

  newCode() { this.#send({ t: 'newCode' }); }
  forgetPhone(id: string) { this.#send({ t: 'forgetPhone', phone: id }); }
  removePhone(source: Source) { this.#send({ t: 'removePhone', source: source.id }); }
  /** Gives the person more time to edit `entry`. */
  hold(entry: PausedEntry) { this.#send({ t: 'hold', key: entry.key }); }

  /** Changes what `source` pauses. Returns an error, or null. */
  async setPause(source: Source, settings: Pause) { return (await this.#ask({ t: 'pause', source: source.id, settings })).error; }

  /** Lets `entry` continue. Returns an error, or null. */
  async resume(entry: PausedEntry, edits: Edits = {}) { return (await this.#ask({ t: 'resume', key: entry.key, edits })).error; }

  /** Sends `entry` again from its phone. Returns an error, or null. */
  async sendAgain(entry: Entry, edits: Edits = {}) {
    this.sending = new Set([...this.sending, entry.id]);
    this.#notify();
    const { error } = await this.#ask({ t: 'send', id: entry.id, edits });
    this.sending = without(this.sending, entry.id);
    this.#notify();
    return error;
  }

  /** Gives `source` these rules, of which the ones in `active` are on. Returns an error, or null. */
  async setRules(source: Source, rules: readonly Rule[], active: ReadonlySet<string>) {
    const items = rules.map((rule) => ({ ...rule.json, isOn: active.has(rule.id) }));
    return (await this.#ask({ t: 'rules', source: source.id, items })).error;
  }

  /** What another server would get from `entry`, without values. */
  previewRedirect(entry: Entry, rule: Rule) { return this.#ask({ t: 'preview', id: entry.id, rule: rule.json }); }

  /** The address with the parts of `entry`: one line of JSON for each of headers, queryParameters, requestBody, graphqlRequestVars, responseHeaders and responseBody. */
  partsUrl(entry: Entry) { return this.#backend.url(partsPath(entry)); }
  /** The JSON text of each of these six parts. Throws when `entry` is gone. */
  async loadParts(entry: Entry): Promise<string[]> { return (await this.#backend.get(partsPath(entry))).split('\n'); }

  saveSession() { this.#backend.saveSession(); }
  openSession() { return this.#backend.openSession(); }
  openText() { return this.#backend.openText(); }
  saveFile(name: string, content: string | Blob) { this.#backend.saveFile(name, content); }

  #send(message: object) { this.#backend.send(JSON.stringify(message)); }

  #ask(message: object): Promise<Answer> {
    if (!this.isConnected) return Promise.resolve(stopped);
    const command = `${++this.#lastCommand}`;
    return new Promise((resolve) => {
      this.#commands.set(command, resolve);
      this.#send({ ...message, command });
    });
  }

  #onConnection(isConnected: boolean) {
    this.isConnected = isConnected;
    if (!isConnected) {
      for (const answer of this.#commands.values()) answer(stopped);
      this.#commands.clear();
      this.paused = [];
    }
    this.#notify();
  }

  receive(message: Message) {
    switch (message.t) {
      case 'sources':
        this.#updateSources(message.items);
        break;
      case 'pairing':
        this.pairing = message;
        break;
      case 'paused':
        this.paused = message.items.map((item) => new PausedEntry(item));
        break;
      case 'all': {
        const lastInList = this.entries.at(-1)?.id ?? 0;
        this.waiting = this.entries = this.shown = [];
        this.shownVersion++;
        this.operations = this.onlyCounts = new Map();
        this.sources = this.sources.map((source) => ({ ...source, hosts: new Map(), count: 0 }));
        const entries = message.items.map((item) => new Entry(item));
        this.#lastId = entries.at(-1)?.id ?? 0;
        // What waited still does.
        if (this.isListPaused) this.waiting = entries.filter((entry) => entry.id > lastInList);
        this.#add(this.isListPaused ? entries.filter((entry) => entry.id <= lastInList) : entries);
        // After a new connection the same request stays open.
        const same = (old: Entry | null) => old && this.entryWithId(old.id);
        this.selected = same(this.selected);
        this.comparing = same(this.comparing);
        break;
      }
      case 'entries': {
        const entries = message.items.filter((item) => item.id! > this.#lastId).map((item) => new Entry(item));
        if (!entries.length) break;
        this.#lastId = entries.at(-1)!.id;
        this.#checkClocks(entries);
        if (this.isListPaused) this.waiting = [...this.waiting, ...entries];
        else this.#add(entries);
        break;
      }
      case 'removed':
        this.#remove(new Set(message.ids));
        break;
      case 'rules':
        this.#changeSource(message.source, { rules: message.items.map((item) => new Rule(item)) });
        break;
      case 'result':
        this.#commands.get(message.command)?.(message);
        this.#commands.delete(message.command);
        break;
    }
    this.#notify();
  }

  #changeSource(id: string, change: Partial<Source>) {
    this.sources = this.sources.map((source) => (source.id === id ? { ...source, ...change } : source));
  }

  #updateSources(items: SourceJson[]) {
    this.sources = items.map(({ activeRules, ...item }) => ({
      ...(this.sourceWithId(item.id) ?? { rules: [], hosts: new Map(), count: 0, clockOffset: null }),
      // The command forgets the rules of a phone that disconnected.
      ...(!item.isPhone && { rules: [] }),
      isPhone: false, isOnline: false, control: false, pause: {}, dropped: 0, unnamedGraphQL: false,
      ...item,
      activeIds: new Set(activeRules),
    }));
    if (this.scope.source !== undefined && !this.sourceWithId(this.scope.source)) {
      this.scope = everything;
      this.#updateShown();
    }
  }

  /**
   * A request arrives as soon as it is answered, so a new one tells how far the clock of its phone is
   * off. One that had to wait for the connection seems too late, so only an earlier time replaces what
   * is known.
   */
  #checkClocks(entries: Entry[]) {
    const tolerance = 2000;
    for (const entry of entries) {
      const source = this.sourceOf(entry);
      if (!source?.isPhone) continue;
      const offset = Date.now() - entry.sentAt - (entry.duration ?? 0);
      const known = source.clockOffset;
      if (known !== null && known - offset <= tolerance) continue;
      this.#changeSource(source.id, { clockOffset: Math.abs(offset) > tolerance ? offset : 0 });
      this.shownVersion++;
    }
  }

  #add(entries: readonly Entry[]) {
    if (!entries.length) return;
    this.entries = [...this.entries, ...entries];
    const shown = entries.filter((entry) => this.#isShown(entry));
    if (shown.length) this.shown = [...this.shown, ...shown];
    this.#count(entries, 1);
  }

  #remove(ids: ReadonlySet<number>) {
    const stays = (entry: Entry) => !ids.has(entry.id);
    this.waiting = this.waiting.filter(stays);
    this.#count(this.entries.filter((entry) => ids.has(entry.id)), -1);
    this.entries = this.entries.filter(stays);
    this.shown = this.shown.filter(stays);
    this.shownVersion++;
  }

  #count(entries: readonly Entry[], change: 1 | -1) {
    const operations = new Map(this.operations), onlyCounts = new Map(this.onlyCounts);
    const bySource = new Map<string, { count: number; hosts: Map<string, number> }>();
    for (const entry of entries) {
      if (entry.operation !== null) count(operations, entry.operation, change);
      for (const only of Object.keys(onlys) as Only[]) if (isOnly[only](entry)) count(onlyCounts, only, change);
      let totals = bySource.get(entry.source);
      if (!totals) {
        const source = this.sourceOf(entry);
        bySource.set(entry.source, (totals = { count: source?.count ?? 0, hosts: new Map(source?.hosts) }));
      }
      totals.count += change;
      count(totals.hosts, entry.host, change);
    }
    this.operations = operations;
    this.onlyCounts = onlyCounts;
    this.sources = this.sources.map((source) => ({ ...source, ...bySource.get(source.id) }));
  }
}

const stopped: Answer = { error: 'The viewer command is not running.' };

const partsPath = (entry: Entry) => (entry instanceof PausedEntry ? `paused/${entry.key}` : `requests/${entry.id}`);

/** Why the phone `source` does nothing for this page now, or null. */
export const whyNotControl = (source: Source) =>
  !source.isOnline ? `${source.name} is offline.` : !source.control ? `Turn on "Control from computer" on ${source.name} first.` : null;

function count<K>(counts: Map<K, number>, key: K, change: number) {
  const next = (counts.get(key) ?? 0) + change;
  if (next > 0) counts.set(key, next);
  else counts.delete(key);
}

const without = <T,>(set: ReadonlySet<T>, item: T) => new Set([...set].filter((other) => other !== item));
export const toggled = <T,>(set: ReadonlySet<T>, item: T): ReadonlySet<T> => (set.has(item) ? without(set, item) : new Set([...set, item]));
