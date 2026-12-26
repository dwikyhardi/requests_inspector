/**
 * A text divided into the lines the page shows.
 *
 * Only offsets into `text` are stored and nothing is decoded. That keeps a body of several megabytes
 * fast, and shows large numbers exactly, which JavaScript would round.
 */
export class Lines {
  readonly text: string;
  readonly isJson: boolean;

  #starts: number[] = [];
  #ends: number[] = [];
  #depths: number[] = [];
  /** The line that closes the block opened on this line, or 0. */
  #closes: number[] = [];
  /** Where the colon after the key of a line is, or 0. */
  #colons: number[] = [];
  #open: number[] = [];

  private constructor(text: string, isJson: boolean) {
    this.text = text;
    this.isJson = isJson;
  }

  /** `text` must be valid JSON. */
  static json(text: string): Lines {
    const lines = new Lines(text, true);
    lines.#scanJson();
    return lines;
  }

  /** `document` has one field or brace on each line, as `documentOf` gives it. */
  static graphql(document: string): Lines {
    const lines = new Lines(document, false);
    // How many brackets are open. An argument can take several lines, and its braces are not blocks.
    let start = 0, depth = 0;
    for (const line of document.split('\n')) {
      if (line === '}' && !depth) lines.#closeBlock();
      lines.#add(start, start + line.length);
      for (const char of line) {
        if (char === '(' || char === '[') depth++;
        else if (depth && (char === ')' || char === ']')) depth--;
      }
      if (line.endsWith('{') && !depth) lines.#openBlock();
      start += line.length + 1;
    }
    return lines;
  }

  static plain(text: string): Lines {
    const lines = new Lines(text, false);
    let start = 0;
    while (start <= text.length) {
      let end = text.indexOf('\n', start);
      if (end < 0) end = text.length;
      lines.#add(start, end);
      start = end + 1;
    }
    return lines;
  }

  get length() { return this.#starts.length; }
  opensBlock(line: number) { return this.#closes[line]! > 0; }
  closingLine(line: number) { return this.#closes[line]!; }
  /** Whether the block opened on `line` is a list. */
  opensList(line: number) { return this.text.charCodeAt(this.#ends[line]! - 1) === 0x5b; }
  /** Whether `line` of a JSON text closes a block. */
  closesBlock(line: number) {
    const char = this.text.charCodeAt(this.#starts[line]!);
    return char === 0x7d || char === 0x5d;
  }
  depthOf(line: number) { return this.#depths[line]!; }
  /** The text of `line` without its indent. */
  textOf(line: number) { return this.text.slice(this.#starts[line], this.#ends[line]); }
  startOf(line: number) { return this.#starts[line]!; }
  lengthOf(line: number) { return this.#ends[line]! - this.#starts[line]!; }

  lineAt(offset: number) {
    return lastWhere(this.length, (line) => this.#starts[line]! <= offset);
  }

  /** The number of fields or items directly inside the block of `line`. */
  countChildren(line: number) {
    let count = 0;
    for (let i = line + 1; i < this.#closes[line]!; i++) {
      count++;
      if (this.opensBlock(i)) i = this.#closes[i]!;
    }
    return count;
  }

  #hasInner: boolean | undefined;
  get hasInnerBlocks() {
    return (this.#hasInner ??= this.#closes.some((close, i) => close > 0 && this.#depths[i]! > 0));
  }

  /** Every list, and every block inside a list, for a first look without hundreds of lines. */
  get listBlocks(): Set<number> {
    const blocks = new Set<number>();
    // Whether the block around a line is a list, by depth.
    const isList: boolean[] = [];
    for (let i = 0; i < this.length; i++) {
      if (!this.opensBlock(i)) continue;
      const depth = this.#depths[i]!;
      isList[depth] = this.opensList(i);
      if (depth > 0 && (isList[depth] || isList[depth - 1])) blocks.add(i);
    }
    return blocks;
  }

  /** All blocks except the outer one. */
  get innerBlocks(): Set<number> {
    const blocks = new Set<number>();
    for (let i = 0; i < this.length; i++) if (this.opensBlock(i) && this.#depths[i]! > 0) blocks.add(i);
    return blocks;
  }

  /** The formatted text, to copy. */
  format(): string {
    if (!this.isJson) return this.text;
    const formatted: string[] = [];
    for (let i = 0; i < this.length; i++) formatted.push('  '.repeat(this.#depths[i]!) + this.formatLine(i));
    return formatted.join('\n');
  }

  /** The text of `line` with one space behind the key. */
  formatLine(line: number): string {
    const { key, value } = this.splitLine(line);
    return key === null ? value : `${key}: ${value}`;
  }

  /** The key of a line of JSON with its quotes, or null, and what follows. */
  splitLine(line: number): { key: string | null; value: string } {
    const colon = this.#colons[line]!;
    if (!colon) return { key: null, value: this.textOf(line) };
    return {
      key: this.text.slice(this.#starts[line], colon).trimEnd(),
      value: this.text.slice(colon + 1, this.#ends[line]).trimStart(),
    };
  }

  #add(start: number, end: number, colon = 0) {
    this.#starts.push(start);
    this.#ends.push(end);
    this.#depths.push(this.#open.length);
    this.#closes.push(0);
    this.#colons.push(colon);
  }

  #openBlock() { this.#open.push(this.length - 1); }
  #closeBlock() {
    const block = this.#open.pop();
    if (block !== undefined) this.#closes[block] = this.length;
  }

  #scanJson() {
    const { text } = this;
    const { length } = text;
    let start = -1, colon = 0;
    const endLine = (end: number) => {
      if (start < 0) return;
      while (end > start && isSpace(text.charCodeAt(end - 1))) end--;
      this.#add(start, end, colon);
      start = -1;
      colon = 0;
    };

    for (let i = 0; i < length; i++) {
      const char = text.charCodeAt(i);
      if (isSpace(char)) continue;
      switch (char) {
        case 0x22: // "
          if (start < 0) start = i;
          i++;
          while (i < length && text.charCodeAt(i) !== 0x22) i += text.charCodeAt(i) === 0x5c ? 2 : 1;
          break;
        case 0x7b: // {
        case 0x5b: { // [
          if (start < 0) start = i;
          let next = i + 1;
          while (next < length && (text.charCodeAt(next) === 0x20 || text.charCodeAt(next) === 0x09)) next++;
          // An empty block stays on its line, unless it is written over several: a line never holds a line break.
          if (next < length && text.charCodeAt(next) === char + 2) {
            i = next;
          } else {
            endLine(i + 1);
            this.#openBlock();
          }
          break;
        }
        case 0x7d: // }
        case 0x5d: // ]
          endLine(i);
          this.#closeBlock();
          start = i;
          break;
        case 0x2c: // ,
          if (start < 0) start = i;
          endLine(i + 1);
          break;
        case 0x3a: // :
          if (start < 0) start = i;
          else if (!colon && text.charCodeAt(start) === 0x22) colon = i;
          break;
        default:
          if (start < 0) start = i;
      }
    }
    endLine(length);
  }
}

const isSpace = (char: number) => char === 0x20 || char === 0x0a || char === 0x0d || char === 0x09;

/** The last number below `count` for which `test` is true, or 0. */
export function lastWhere(count: number, test: (i: number) => boolean): number {
  let low = 0, high = count - 1;
  while (low < high) {
    const middle = (low + high + 1) >> 1;
    if (test(middle)) low = middle;
    else high = middle - 1;
  }
  return low;
}

/** Decodes JSON with every number as the text it was written in, because JavaScript rounds large ones. */
export const decodeExactly = (json: string): unknown =>
  JSON.parse(json.replace(/"(?:[^"\\]|\\.)*"|-?\d[\d.eE+-]*/g, (match) => (match[0] === '"' ? match : `"${match}"`)));
