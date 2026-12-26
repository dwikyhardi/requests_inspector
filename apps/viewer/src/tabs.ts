// The tabs of the details, their sections, and how the rows of a section are laid out.
import { documentOf, formOf, type Form } from './dart.ts';
import { formatBytes } from './format.ts';
import { decodeExactly, lastWhere, Lines } from './lines.ts';
import type { Entry } from './model.ts';
import { labelOf } from './words.ts';

export interface DetailsTab { title: string; sections: Section[]; emptyNote: string }

export const isNothing = (json: string) => json === 'null' || json === '{}' || json === '""';

export function tabsOf(entry: Entry, parts: readonly string[], isRaw = false): DetailsTab[] {
  const [headers = 'null', query = 'null', body = 'null', variables = 'null', responseHeaders = 'null', response = 'null'] = parts;

  const part = (title: string | null, json: string): Section[] => {
    if (isNothing(json)) return [];
    if (isRaw) return [new Section(title, linesOf(json))];
    const form = formOf(json);
    let lines = linesOf(form ? formAsJson(form) : json);
    // Nothing in it, but written over several lines, which would leave no row to show.
    if (lines.isJson && lines.closingLine(0) === 1) lines = Lines.json(lines.opensList(0) ? '[]' : '{}');
    return [lines.isJson ? Section.readable(title, lines) : new Section(title, lines)];
  };

  const headerSection = (title: string, json: string) => {
    const values = decodeExactly(json);
    if (!values || typeof values !== 'object' || Array.isArray(values) || !Object.keys(values).length) return Section.note(title, 'None');
    // `fromEntries` also keeps a header named `__proto__` as a header.
    const texts = Object.fromEntries(Object.entries(values).map(([name, value]) => [name, Array.isArray(value) ? value.join(', ') : String(value)]));
    return Section.readable(title, Lines.json(JSON.stringify(texts)), false);
  };

  const document = entry.operation === null ? null : graphqlOf(body);

  return [
    {
      title: entry.method === 'WS' ? 'Message' : 'Response',
      sections: part(null, response),
      emptyNote: entry.result.kind === 'problem' && response === 'null' ? 'No answer came back.' : 'The answer was empty.',
    },
    {
      title: 'Request',
      sections: [
        ...part('Query', query),
        ...part('Variables', variables),
        ...(document === null || isRaw ? part('Body', body) : []),
        ...(document === null ? [] : [new Section('GraphQL document', Lines.graphql(document))]),
      ],
      emptyNote: 'Nothing was sent with this request.',
    },
    { title: 'Headers', sections: [headerSection('Request', headers), headerSection('Response', responseHeaders)], emptyNote: '' },
  ];
}

function graphqlOf(body: string) {
  try {
    return documentOf(body);
  } catch {
    // Not GraphQL after all.
    return null;
  }
}

/** Form data as an object. A name can be in it more than once, so this is not made from a map. */
const formAsJson = ({ fields, files }: Form) =>
  `{${[...fields.map(([name, value]) => `${JSON.stringify(name)}:${JSON.stringify(value)}`), ...files.map((file) => `${JSON.stringify(file[0])}:${JSON.stringify(describeFile(file))}`)].join(',')}}`;

const describeFile = ([, name, bytes]: Form['files'][number]) => `File ${name ?? 'without a name'}, ${formatBytes(bytes)}`;

/** The lines for one part, whatever is in it. */
export function linesOf(json: string): Lines {
  const form = formOf(json);
  if (form) {
    return Lines.plain([...form.fields.map(([name, value]) => `${name}: ${value}`), ...form.files.map((file) => `${file[0]}: ${describeFile(file)}`)].join('\n'));
  }
  if (!json.startsWith('"')) return Lines.json(json);
  const text = JSON.parse(json) as string;
  const start = text.trimStart();
  if (start.startsWith('{') || start.startsWith('[')) {
    try {
      JSON.parse(text);
      return Lines.json(text);
    } catch {
      // Only looks like JSON, or was cut.
    }
  }
  return Lines.plain(text);
}

/** One block of text in the details: exactly as it is, or readable as labels and values. */
export class Section {
  readonly title: string | null;
  readonly lines: Lines;
  readonly isReadable: boolean;
  /** Field names become words. */
  readonly hasWords: boolean;
  /** A remark instead of a body. */
  readonly isNote: boolean;

  /** The blocks that are closed, by the line that opens them. */
  #folded = new Set<number>();
  #layout: RowLayout | undefined;

  constructor(title: string | null, lines: Lines, { isReadable = false, hasWords = false, isNote = false } = {}) {
    this.title = title;
    this.lines = lines;
    this.isReadable = isReadable;
    this.hasWords = hasWords;
    this.isNote = isNote;
    if (isReadable) this.#folded = lines.listBlocks;
  }

  static note(title: string | null, note: string) { return new Section(title, Lines.plain(note), { isNote: true }); }
  /** `lines` must be JSON. */
  static readable(title: string | null, lines: Lines, hasWords = true) { return new Section(title, lines, { isReadable: true, hasWords }); }

  isFolded(line: number) { return this.#folded.has(line); }
  get isAnythingFolded() { return this.#folded.size > 0; }

  toggle(line: number) {
    if (!this.#folded.delete(line)) this.#folded.add(line);
    this.#layout = undefined;
  }

  foldAll(isFolded: boolean) {
    this.#folded = isFolded ? this.lines.innerBlocks : new Set();
    this.#layout = undefined;
  }

  /** Opens every block around `line`. */
  reveal(line: number) {
    for (const block of this.#folded) {
      if (block < line && this.lines.closingLine(block) >= line) {
        this.#folded.delete(block);
        this.#layout = undefined;
      }
    }
  }

  layoutFor(width: number, metrics: Metrics): RowLayout {
    const layout = this.#layout;
    return layout && layout.width === width && layout.metrics === metrics ? layout : (this.#layout = new RowLayout(this, width, metrics));
  }
}

/** The widths of characters, in pixels. */
export interface Metrics {
  /** How much larger than usual the text is. */
  readonly scale: number;
  /** The width of a character of the monospace font. */
  readonly cell: number;
  /** A width no character is wider than, to skip measuring short texts. */
  readonly widest: number;
  /** The width of the character at `index`. The second half of a pair has none. */
  widthOf(text: string, index: number, isMonospace: boolean): number;
}

/** Where the rows of `text` start, when a row is `width` wide. */
export function breaksOf(metrics: Metrics, text: string, width: number, isMonospace: boolean): number[] {
  const starts = [0];
  let used = 0;
  // The start of the word that may move to the next row.
  let word = 0, usedBeforeWord = 0;
  for (let i = 0; i < text.length; i++) {
    const unit = text.charCodeAt(i);
    if (unit === 0x0a) {
      starts.push(i + 1);
      word = i + 1;
      used = usedBeforeWord = 0;
      continue;
    }
    const size = metrics.widthOf(text, i, isMonospace);
    // Again after a word moved down, which can fill its new row. The second half of a pair has no width.
    while (size > 0 && used + size > width && i > starts.at(-1)! && unit !== 0x20) {
      if (word > starts.at(-1)!) {
        starts.push(word);
        used -= usedBeforeWord;
      } else {
        starts.push(i);
        used = 0;
      }
      word = starts.at(-1)!;
      usedBeforeWord = 0;
    }
    used += size;
    if (unit === 0x20) {
      word = i + 1;
      usedBeforeWord = used;
    }
  }
  return starts;
}

/** A text that takes more than one row. */
class Wrapped {
  readonly text: string;
  readonly starts: number[];
  constructor(text: string, starts: number[]) {
    this.text = text;
    this.starts = starts;
  }

  /** One row, without the line break at its end. */
  row(index: number) {
    if (index >= this.starts.length) return '';
    return this.text.slice(this.starts[index], this.hasBreak(index) ? this.starts[index + 1]! - 1 : this.starts[index + 1]);
  }
  /** Whether a row ends at a line break of the text, not only because it is full. */
  hasBreak(index: number) { return index + 1 < this.starts.length && this.text[this.starts[index + 1]! - 1] === '\n'; }
}

/** What one row shows. */
interface Row {
  line: number;
  /** Which row of its line this is. */
  part: number;
  /** The last row of its line. */
  isLast: boolean;
  label: string;
  /** The part of a value that takes several rows, or null when it takes one. */
  wrappedValue: string | null;
  /** The value has a line break after this row. */
  hasBreak: boolean;
}

/** The room for the arrows that open and close, left of the text. */
export const side = 20;
const indentStep = 18;

/**
 * The rows of a `Section` at a certain width. Their heights follow from their numbers, so only the
 * visible ones are ever drawn.
 */
export class RowLayout {
  readonly section: Section;
  readonly width: number;
  readonly metrics: Metrics;
  /** The row of a wrapped text that a line starts with gets this much room above, and its last row below. */
  readonly padding: number;
  readonly rowHeight: number;

  /** The lines that are not folded away. */
  #lines: number[] = [];
  /** For each of them its number in a list, or 0. */
  #numbers: number[] = [];
  #firstRows: number[] = [];
  #rowCount = 0;
  /** Texts that were too long for one row, by line. */
  #labels = new Map<number, Wrapped>();
  #values = new Map<number, Wrapped>();

  constructor(section: Section, width: number, metrics: Metrics) {
    this.section = section;
    this.width = width;
    this.metrics = metrics;
    this.padding = section.isReadable ? 5 * metrics.scale : 0;
    this.rowHeight = (section.isReadable ? 21 : 20) * metrics.scale;
    if (section.isReadable) this.#layoutReadable();
    else this.#layoutRaw();
    this.#firstRows.push(this.#rowCount);
  }

  get #text() { return this.section.lines; }
  get rowCount() { return this.#rowCount; }
  get labelWidth() { return Math.max(96, this.width * 0.3); }
  get valueWidth() { return Math.max(40, this.width - this.labelWidth - 14); }
  get height() { return this.#rowCount * this.rowHeight + 2 * this.padding * this.#lines.length; }

  get #hasOuterBlock() { return this.#text.opensBlock(0); }

  /** How far `line` is moved to the right. */
  indentOf(line: number) {
    return this.section.isReadable
      ? Math.max(0, this.#text.depthOf(line) - (this.#hasOuterBlock ? 1 : 0)) * indentStep
      : this.#text.depthOf(line) * 2 * this.metrics.cell;
  }

  #layoutRaw() {
    const text = this.#text, { cell } = this.metrics;
    for (let line = 0; line < text.length; line++) {
      const room = Math.max(20 * cell, this.width - this.indentOf(line));
      let rows = 1;
      // One more for the space that is added behind a key.
      if ((text.lengthOf(line) + 1) * 2 * cell > room) {
        const formatted = text.formatLine(line);
        const starts = breaksOf(this.metrics, formatted, room, true);
        rows = starts.length;
        if (rows > 1) this.#values.set(line, new Wrapped(formatted, starts));
      }
      this.#add(line, 0, rows);
      if (text.opensBlock(line) && this.section.isFolded(line)) line = text.closingLine(line);
    }
  }

  #layoutReadable() {
    const text = this.#text;
    const hasBreaks = text.text.includes('\\n');
    // The number of the last item in each list around the line, or -1 in an object.
    const numbers: number[] = [];
    for (let line = 0; line < text.length; line++) {
      if (text.closesBlock(line)) {
        numbers.pop();
        continue;
      }
      let number = 0;
      if (numbers.length && numbers.at(-1)! >= 0) number = ++numbers[numbers.length - 1]!;
      const isBlock = text.opensBlock(line);
      if (line > 0 || !isBlock) this.#add(line, number, this.#rowsOf(line, number, hasBreaks && text.textOf(line).includes('\\n')));
      if (!isBlock) continue;
      if (this.section.isFolded(line)) line = text.closingLine(line);
      else numbers.push(text.opensList(line) ? 0 : -1);
    }
  }

  #rowsOf(line: number, number: number, hasBreak: boolean) {
    const room = Math.max(60, this.labelWidth - this.indentOf(line));
    const { widest } = this.metrics;
    // Most lines are so short that they fit for sure.
    if (!hasBreak && this.#text.lengthOf(line) * widest <= Math.min(room, this.valueWidth)) return 1;
    let rows = 1;
    const wrap = (texts: Map<number, Wrapped>, text: string, width: number) => {
      if (text.length * widest <= width && !text.includes('\n')) return;
      const starts = breaksOf(this.metrics, text, width, false);
      if (starts.length < 2) return;
      texts.set(line, new Wrapped(text, starts));
      rows = Math.max(rows, starts.length);
    };
    wrap(this.#labels, this.#labelOf(line, number), room);
    if (!this.#text.opensBlock(line)) wrap(this.#values, readableValue(this.#text, line).text, this.valueWidth);
    return rows;
  }

  #add(line: number, number: number, rows: number) {
    this.#lines.push(line);
    this.#numbers.push(number);
    this.#firstRows.push(this.#rowCount);
    this.#rowCount += rows;
  }

  #labelOf(line: number, number: number) {
    if (number > 0) return `Item ${number}`;
    const { key } = this.#text.splitLine(line);
    if (key === null) return '';
    const name = textOfJson(key);
    return this.section.hasWords ? labelOf(name) : name;
  }

  /** The place in `#lines` that holds `row`. */
  #placeOf(row: number) { return lastWhere(this.#lines.length, (i) => this.#firstRows[i]! <= row); }

  rowAt(row: number): Row {
    const place = this.#placeOf(row);
    const line = this.#lines[place]!;
    const part = row - this.#firstRows[place]!;
    return {
      line,
      part,
      isLast: row + 1 === this.#firstRows[place + 1],
      label: !this.section.isReadable ? '' : this.#labels.get(line)?.row(part) ?? (part > 0 ? '' : this.#labelOf(line, this.#numbers[place]!)),
      wrappedValue: this.#values.get(line)?.row(part) ?? (part > 0 ? '' : null),
      hasBreak: this.#values.get(line)?.hasBreak(part) ?? false,
    };
  }

  /** Where in the formatted text of a wrapped raw line `row` starts, for the colors of the key. */
  startInLine(line: number, part: number) { return this.#values.get(line)?.starts[part] ?? 0; }

  offsetOf(row: number) {
    if (row >= this.#rowCount) return this.height;
    const place = this.#placeOf(row);
    return row * this.rowHeight + 2 * this.padding * place + (row > this.#firstRows[place]! ? this.padding : 0);
  }

  /** The row at `offset` from the top. */
  rowAtOffset(offset: number) { return lastWhere(this.#rowCount, (row) => this.offsetOf(row) <= offset); }

  /** The row with the character at `offset` of the text. Its line must not be folded away. */
  rowOfText(offset: number) {
    const text = this.#text;
    const line = text.lineAt(offset);
    const place = lastWhere(this.#lines.length, (i) => this.#lines[i]! <= line);
    const wrapped = this.#values.get(line);
    if (this.#lines[place] !== line || !wrapped) return this.#firstRows[place]!;
    // Where the value starts differs a little from the original text. The row is near enough.
    const start = this.section.isReadable ? text.lengthOf(line) - wrapped.text.length : 0;
    const inValue = Math.max(0, offset - text.startOf(line) - start);
    return this.#firstRows[place]! + lastWhere(wrapped.starts.length, (i) => wrapped.starts[i]! <= inValue);
  }
}

/** The text of a JSON string. */
const textOfJson = (json: string): string => (json.includes('\\') ? JSON.parse(json) : json.slice(1, -1));

/** The value on `line` as it is shown to read. Numbers stay as they were written. A quiet text is a remark, not the value itself. */
export function readableValue(lines: Lines, line: number): { text: string; isQuiet: boolean } {
  if (lines.opensBlock(line)) {
    const count = lines.countChildren(line);
    if (lines.opensList(line)) return { text: count === 1 ? '1 item' : `${count} items`, isQuiet: true };
    return { text: firstText(lines, line) ?? `${count} fields`, isQuiet: true };
  }
  let json = lines.splitLine(line).value;
  if (json.endsWith(',')) json = json.slice(0, -1).trimEnd();
  if (json.startsWith('"')) {
    const text = textOfJson(json);
    return text ? { text, isQuiet: false } : { text: 'Empty text', isQuiet: true };
  }
  return json.startsWith('[') ? { text: '0 items', isQuiet: true } : json.startsWith('{') ? { text: 'Empty', isQuiet: true } : { text: json, isQuiet: false };
}

const namingKeys = new Set(['"name"', '"title"', '"label"']);

/** A text directly inside the object of `line` that tells what it is. */
function firstText(lines: Lines, line: number): string | null {
  let first: string | null = null;
  for (let i = line + 1; i < lines.closingLine(line); i++) {
    if (lines.opensBlock(i)) {
      i = lines.closingLine(i);
      continue;
    }
    const { key, value } = lines.splitLine(i);
    if (key === null || !value.startsWith('"')) continue;
    const text = readableValue(lines, i);
    if (text.isQuiet) continue;
    if (namingKeys.has(key)) return text.text;
    first ??= text.text;
  }
  return first;
}

/** A match of the search: a place in the text of a section. */
export interface SectionMatch { section: number; start: number; end: number }

/** All matches of `query`, at most 10,000. */
export function findMatches(sections: readonly Section[], query: RegExp): SectionMatch[] {
  const matches: SectionMatch[] = [];
  for (const [index, section] of sections.entries()) {
    for (const match of section.lines.text.matchAll(query)) {
      matches.push({ section: index, start: match.index, end: match.index + match[0].length });
      if (matches.length === 10_000) return matches;
    }
  }
  return matches;
}

/**
 * Finds `text` anywhere. "created at" also finds `created_at` and `createdAt`, because the readable view shows them that way.
 * It looks in JSON as it was written, so each character can also be an escape there.
 */
export function queryFor(text: string): RegExp | null {
  // A sign in front of or behind a word, as in -1, is a part of it.
  const words = text.split(/\s+|(?<=[\p{L}\d])[_-]+(?=[\p{L}\d])/u).filter((word) => word !== '');
  return words.length ? new RegExp(words.map((word) => word.replace(/\\+|[^a-z\d_-]/gi, patternOf)).join('(?:[\\s_-]|\\\\[nrt])*'), 'gi') : null;
}

function patternOf(char: string) {
  // JSON writes each backslash twice. One pattern for all of them: with one for each, a search can take for ever.
  if (char[0] === '\\') return `\\\\{${char.length},${2 * char.length}}`;
  const codes = [...new Set([char, char.toLowerCase(), char.toUpperCase()])].filter((each) => each.length === 1).map((each) => each.charCodeAt(0).toString(16).padStart(4, '0'));
  const itself = /[/"]/.test(char) ? `\\\\?\\${char}` : /[.*+?^${}()|[\]]/.test(char) ? `\\${char}` : char;
  return `(?:${itself}|\\\\u(?:${codes.join('|')}))`;
}
