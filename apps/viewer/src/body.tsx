import { memo, useEffect, useLayoutEffect, useReducer, useRef, useState } from 'react';
import type { ClipboardEvent, KeyboardEvent, ReactNode } from 'react';
import { Icon, textScale } from './controls.tsx';
import { copyableOf } from './dart.ts';
import { readableValue, side, type Metrics, type RowLayout, type Section, type SectionMatch } from './tabs.ts';

/**
 * Measures each character once, which is much faster than laying out a large text, and exact enough
 * to divide it into rows. The page turns off kerning and ligatures, so the widths add up.
 */
class TextMetrics implements Metrics {
  readonly scale: number;
  readonly cell: number;
  readonly widest: number;
  #context = document.createElement('canvas').getContext('2d')!;
  #fonts: [body: string, mono: string];
  #widths = [new Float64Array(0x10000), new Float64Array(0x10000)];
  #pairs = new Map<number, number>();

  constructor(scale: number) {
    this.scale = scale;
    this.widest = 20 * scale;
    this.#fonts = [`${14.5 * scale}px Roboto`, `${12.5 * scale}px "Roboto Mono"`];
    this.#context.fontKerning = 'none';
    this.cell = this.#measure('M'.repeat(50), true) / 50;
  }

  #measure(text: string, isMonospace: boolean) {
    this.#context.font = this.#fonts[isMonospace ? 1 : 0];
    return this.#context.measureText(text).width;
  }

  widthOf(text: string, index: number, isMonospace: boolean) {
    const unit = text.charCodeAt(index);
    if (unit >= 0xdc00 && unit < 0xe000) return 0;
    if (isMonospace && unit < 0x300) return this.cell;
    if (unit >= 0xd800 && unit < 0xdc00 && index + 1 < text.length) {
      const key = ((unit << 16) | text.charCodeAt(index + 1)) * (isMonospace ? -1 : 1);
      let width = this.#pairs.get(key);
      if (width === undefined) this.#pairs.set(key, (width = this.#measure(text.slice(index, index + 2), isMonospace)));
      return width;
    }
    const widths = this.#widths[isMonospace ? 1 : 0]!;
    return (widths[unit] ||= this.#measure(text[index]!, isMonospace));
  }
}

let fonts: Promise<unknown> | undefined;
let areFontsLoaded = false;
let metrics: TextMetrics | undefined;

/** The widths, once the fonts are there. Before, the browser would measure another font. */
function useMetrics(): Metrics | null {
  const [, setLoaded] = useState(areFontsLoaded);
  useEffect(() => {
    if (areFontsLoaded) return;
    fonts ??= Promise.allSettled([document.fonts.load('14.5px Roboto'), document.fonts.load('12.5px "Roboto Mono"')]).then(() => (areFontsLoaded = true));
    void fonts.then(() => setLoaded(true));
  }, []);
  if (!areFontsLoaded) return null;
  const scale = textScale();
  return metrics?.scale === scale ? metrics : (metrics = new TextMetrics(scale));
}

interface Piece { text: string; className?: string }

/** The label of a row, if it has a place for one, and its value in pieces, as they are copied. They are drawn `clean`. */
function piecesOf(section: Section, layout: RowLayout, row: number): { label: string | null; pieces: Piece[]; isBlock: boolean; isFolded: boolean } {
  const { line, part, label, wrappedValue } = layout.rowAt(row);
  const lines = section.lines;
  const isBlock = lines.opensBlock(line) && part === 0;
  const isFolded = isBlock && section.isFolded(line);
  const pieces: Piece[] = [];
  if (section.isReadable) {
    const readable = wrappedValue === null ? readableValue(lines, line) : null;
    const value = wrappedValue ?? (isBlock && !isFolded && !lines.opensList(line) ? '' : readable!.text);
    pieces.push({ text: value, className: readable?.isQuiet ? 'quiet' : undefined });
    return { label: lines.length > 1 ? `${label} ` : null, pieces, isBlock, isFolded };
  }
  if (!lines.isJson) {
    pieces.push({ text: wrappedValue ?? lines.textOf(line) });
  } else {
    const { key, value } = lines.splitLine(line);
    const color = colorOf(value);
    if (wrappedValue === null) {
      if (key !== null) pieces.push({ text: key, className: 'json-key' }, { text: ': ' });
      pieces.push({ text: value, className: color });
    } else {
      const inKey = Math.min(wrappedValue.length, Math.max(0, (key === null ? 0 : key.length + 2) - layout.startInLine(line, part)));
      pieces.push({ text: wrappedValue.slice(0, inKey), className: 'json-key' }, { text: wrappedValue.slice(inKey), className: color });
    }
  }
  if (isFolded) pieces.push({ text: ` ${lines.countChildren(line)} … ${lines.textOf(lines.closingLine(line))}`, className: 'quiet' });
  return { label: null, pieces, isBlock, isFolded };
}

function colorOf(value: string) {
  const char = value.charCodeAt(0);
  return char === 0x22 ? 'json-text' : Number.isNaN(char) || char === 0x7b || char === 0x5b || char === 0x7d || char === 0x5d ? undefined : 'json-other';
}

/** A row is drawn in one line. A tab would also be wider than measured. Each character stays one, so the places of a selection fit the text. */
const clean = (text: string) => text.replace(/[\n\r\t]/g, ' ');

/** `text` with the matches of the search marked. */
function marked(text: string, query: RegExp | null): ReactNode {
  if (!query || !text) return text;
  const nodes: ReactNode[] = [];
  let end = 0;
  for (const match of text.matchAll(query)) {
    if (match.index > end) nodes.push(text.slice(end, match.index));
    nodes.push(<mark key={match.index}>{match[0]}</mark>);
    end = match.index + match[0].length;
  }
  if (end < text.length) nodes.push(text.slice(end));
  return nodes;
}

interface RowProps {
  section: Section;
  index: number;
  layout: RowLayout;
  row: number;
  top: number;
  query: RegExp | null;
  isActive: boolean;
  onToggle: (index: number, line: number) => void;
}

const BodyRow = memo(function BodyRow({ section, index, layout, row, top, query, isActive, onToggle }: RowProps) {
  const { line, part } = layout.rowAt(row);
  const { label, pieces, isBlock, isFolded } = piecesOf(section, layout, row);
  const indent = layout.indentOf(line);
  const { padding, rowHeight } = layout;
  const kind = section.isNote ? 'remark' : section.isReadable ? 'readable' : 'raw';
  return (
    <div
      className={`body-row ${kind} ${isActive ? 'active' : ''} ${isBlock ? 'block' : ''}`}
      data-place={`${index}:${row}`}
      style={{ top, height: layout.offsetOf(row + 1) - layout.offsetOf(row), paddingLeft: side + indent, paddingTop: part === 0 ? padding : 0, lineHeight: `${rowHeight}px` }}
      // Only a click, not the end of a selection.
      onClick={isBlock ? () => document.getSelection()?.isCollapsed !== false && onToggle(index, line) : undefined}
    >
      {isBlock && (
        <button
          type="button" className="body-fold" aria-expanded={!isFolded} aria-label={label?.trim() || pieces[0]?.text || 'Block'}
          style={{ left: indent + 1, top: padding + (rowHeight - 18) / 2 }}
        ><Icon name={isFolded ? 'right' : 'down'} /></button>
      )}
      {label !== null && <span className="body-label value" style={{ width: Math.max(0, layout.labelWidth - indent) }}>{marked(clean(label), query)}</span>}
      <span className="body-value">{pieces.map((piece, at) => <span key={at} className={`value ${piece.className ?? ''}`}>{marked(clean(piece.text), query)}</span>)}</span>
    </div>
  );
});

const top = 14, bottom = 20;
/** Browsers can not make an element much higher. Above this, the scroll bar shows a part of the content. */
const maxSpace = 10_000_000;
/** In a very high view, rows are placed from a point near them, because positions are limited too. */
const chunk = 1_000_000;

/** A row of a section, or its title as row -1, and a character in it. */
interface Point { section: number; row: number; char: number }

const isBefore = (a: Point, b: Point) => a.section - b.section || a.row - b.row || a.char - b.char;

/**
 * Shows sections below each other and draws only the rows on the screen, so the size of a body does
 * not matter. Text can be selected and copied: the rows that hold the selection stay, and copying
 * builds the text from the lines, also of the rows that are not drawn.
 */
export function BodyView({ sections, emptyNote, query, activeMatch, searchStep, labelledBy, onFold }: {
  sections: readonly Section[];
  /** Shown when there are no sections. */
  emptyNote: string;
  query: RegExp | null;
  activeMatch: SectionMatch | null;
  /** When it changes, the match is shown again, also after the person scrolled away. */
  searchStep: number;
  /** The id of the tab. */
  labelledBy: string;
  /** A block was opened or closed. */
  onFold: () => void;
}) {
  const metrics = useMetrics();
  const scroller = useRef<HTMLDivElement>(null);
  const rows = useRef<HTMLDivElement>(null);
  const [size, setSize] = useState({ width: 0, height: 0 });
  const [view, setView] = useState({ offset: 0, top: 0 });
  /** The newest view, also before it is drawn. */
  const latest = useRef(view);
  const [, redraw] = useReducer((count: number) => count + 1, 0);
  /** The rows the selection starts and ends in. */
  const [kept, setKept] = useState<readonly Point[]>([]);
  const shownMatch = useRef<{ match: SectionMatch; searchStep: number } | null>(null);

  useLayoutEffect(() => {
    const element = scroller.current!;
    const measure = () => setSize({ width: element.clientWidth, height: element.clientHeight });
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(element);
    return () => observer.disconnect();
  }, []);

  // Where everything is.
  const scale = metrics?.scale ?? 1;
  const width = Math.max(0, size.width - 2 * side);
  const layouts = metrics && size.width ? sections.map((section) => section.layoutFor(width, metrics)) : null;
  const titleHeight = (index: number) => (sections[index]!.title === null ? 0 : (index === 0 ? 27 : 45) * scale);
  const starts: number[] = [], rowTops: number[] = [];
  let total = top;
  for (const [index, layout] of (layouts ?? []).entries()) {
    starts.push(total);
    rowTops.push(total + titleHeight(index));
    total = rowTops[index]! + layout.height;
  }
  total += bottom;

  const space = Math.min(total, maxSpace);
  const isHuge = total > maxSpace;
  const maxOffset = Math.max(0, total - size.height);
  const ratio = isHuge ? Math.max(0, space - size.height) / maxOffset : 1;
  const geometry = { isHuge, ratio, maxOffset, viewport: size.height };
  const current = useRef(geometry);
  current.current = geometry;

  /** Shows the content from `wanted` on. A high view moves its scroll bar only a part of that. */
  const moveTo = (wanted: number) => {
    const { ratio, maxOffset } = current.current;
    const element = scroller.current!;
    const offset = Math.min(maxOffset, Math.max(0, wanted));
    element.scrollTop = Math.round(offset * ratio);
    setView((latest.current = { offset: current.current.isHuge ? offset : element.scrollTop, top: element.scrollTop }));
  };

  const onScroll = () => {
    const element = scroller.current!;
    const scrollTop = element.scrollTop;
    const { isHuge, ratio, maxOffset } = current.current;
    // What `moveTo` did itself.
    if (isHuge && Math.abs(scrollTop - latest.current.top) < 1) return;
    // The scroll bar, or a selection that goes past the edge: in a high view in proportion.
    setView((latest.current = { offset: isHuge ? Math.min(maxOffset, scrollTop / ratio) : scrollTop, top: scrollTop }));
  };

  // A high view moves by exact steps itself. The scroll bar would make them a lot larger.
  useEffect(() => {
    const element = scroller.current!;
    const onWheel = (event: WheelEvent) => {
      const { isHuge, viewport } = current.current;
      if (!isHuge || event.ctrlKey || !event.deltaY) return;
      event.preventDefault();
      moveTo(latest.current.offset + event.deltaY * (event.deltaMode === 1 ? 20 : event.deltaMode === 2 ? viewport : 1));
    };
    element.addEventListener('wheel', onWheel, { passive: false });
    return () => element.removeEventListener('wheel', onWheel);
  }, []);

  const onKeyDown = (event: KeyboardEvent) => {
    if (event.altKey || event.ctrlKey || event.metaKey) return;
    const { isHuge, viewport } = current.current;
    const page = Math.max(40, viewport - 40);
    const isOwn = event.target === event.currentTarget;
    const step = ({ ArrowDown: 40, ArrowUp: -40, PageDown: page, PageUp: -page, Home: -Infinity, End: Infinity } as Record<string, number>)[event.key]
      ?? (event.key === ' ' && isOwn ? (event.shiftKey ? -page : page) : undefined);
    if (step === undefined) return;
    // These keys move through the list only outside the body.
    event.stopPropagation();
    if (!isHuge) return;
    event.preventDefault();
    moveTo(latest.current.offset + step);
  };

  // Keeps the offset when the view becomes high or low.
  useLayoutEffect(() => {
    const element = scroller.current!;
    const wanted = Math.round(Math.min(latest.current.offset, maxOffset) * ratio);
    if (Math.abs(element.scrollTop - wanted) < 1) return;
    element.scrollTop = wanted;
    setView((latest.current = { offset: isHuge ? latest.current.offset : element.scrollTop, top: element.scrollTop }));
  }, [isHuge, ratio]);

  const forgetSelection = () => {
    const selection = document.getSelection();
    if (selection?.anchorNode && rows.current?.contains(selection.anchorNode)) selection.removeAllRanges();
    setKept([]);
  };

  // Another request, or another way to show it: from the start.
  useLayoutEffect(() => {
    scroller.current!.scrollTop = 0;
    setView((latest.current = { offset: 0, top: 0 }));
    forgetSelection();
    shownMatch.current = null;
  }, [sections]);

  // The search went to another match.
  useLayoutEffect(() => {
    const match = activeMatch, shown = shownMatch.current;
    const isSame = shown?.searchStep === searchStep && shown.match.section === match?.section && shown.match.start === match.start && shown.match.end === match.end;
    if (!match || !metrics || !width || isSame) return;
    shownMatch.current = { match, searchStep };
    const section = sections[match.section]!;
    section.reveal(section.lines.lineAt(match.start));
    const layout = section.layoutFor(width, metrics);
    const offset = rowTops[match.section]! + layout.offsetOf(layout.rowOfText(match.start));
    redraw();
    const at = latest.current.offset, viewport = size.height;
    if (offset >= at + 10 && offset < at + viewport - 40) return;
    // After the new height is drawn.
    requestAnimationFrame(() => moveTo(offset - viewport / 2));
  });

  // Keeps the rows of the selection drawn while it exists.
  useEffect(() => {
    const onChange = () => {
      const selection = document.getSelection();
      const points = selection && !selection.isCollapsed ? [pointOf(selection.anchorNode, selection.anchorOffset), pointOf(selection.focusNode, selection.focusOffset)] : [];
      const places = points.filter((point) => point !== null);
      setKept((before) => (before.length === places.length && places.every((point, i) => point.section === before[i]!.section && point.row === before[i]!.row) ? before : places));
    };
    document.addEventListener('selectionchange', onChange);
    return () => document.removeEventListener('selectionchange', onChange);
  }, []);

  /** The row and the character at a point of the selection, when it is in a row. */
  function pointOf(node: Node | null, offset: number): Point | null {
    if (!node || !rows.current?.contains(node)) return null;
    let element = node instanceof Element ? node : node.parentElement;
    let char = offset;
    if (element === rows.current) {
      const children = rows.current.children;
      if (!children.length) return null;
      const isEnd = offset >= children.length;
      element = children[isEnd ? children.length - 1 : offset]!;
      char = isEnd ? element.textContent!.length : 0;
    } else {
      element = element!.closest('[data-place]');
      if (!element) return null;
      const before = document.createRange();
      before.selectNodeContents(element);
      before.setEnd(node, offset);
      char = before.toString().length;
    }
    const [section, row] = element.getAttribute('data-place')!.split(':').map(Number) as [number, number];
    return { section, row, char };
  }

  // shortcut: a selection that starts or ends outside the rows is copied by the browser, without the
  // rows that are not drawn and with a break after each wrapped row; build that text here too when it matters.
  const onCopy = (event: ClipboardEvent) => {
    const selection = document.getSelection();
    if (!selection || selection.isCollapsed || !layouts) return;
    const anchor = pointOf(selection.anchorNode, selection.anchorOffset), focus = pointOf(selection.focusNode, selection.focusOffset);
    if (!anchor || !focus) return;
    const [start, end] = isBefore(anchor, focus) <= 0 ? [anchor, focus] : [focus, anchor];
    const text: string[] = [];
    // Of one line. Both can take several rows, next to each other.
    let label = '', value = '', isInValue = false;
    for (let index = start.section; index <= end.section; index++) {
      const section = sections[index]!, layout = layouts[index]!;
      const last = index === end.section ? end.row : layout.rowCount - 1;
      for (let row = index === start.section ? start.row : -1; row <= last; row++) {
        if (row < 0 && section.title === null) continue;
        const place = row < 0 ? null : layout.rowAt(row);
        const drawn = place && piecesOf(section, layout, row);
        const before = drawn?.label ?? '', shown = drawn ? drawn.pieces.map((piece) => piece.text).join('') : section.title!;
        const from = index === start.section && row === start.row ? start.char : 0;
        const isEnd = index === end.section && row === end.row, to = isEnd ? end.char : Infinity;
        // Whole lines of JSON keep their indent.
        if (place && !section.isReadable && place.part === 0 && from === 0) value += '  '.repeat(section.lines.depthOf(place.line));
        // A selection that starts in a value takes no label next to it.
        isInValue ||= from > 0 && from >= before.length;
        // Without the space that divides them.
        if (!isInValue) label += before.slice(from, Math.min(to, before.length - 1));
        value += shown.slice(Math.max(0, from - before.length), Math.max(0, to - before.length));
        if (isEnd || !place || place.isLast) {
          text.push(label && value ? `${label} ${value}` : label + value, isEnd ? '' : '\n');
          label = value = '';
          isInValue = false;
        } else if (place.hasBreak) {
          value += '\n';
        }
      }
    }
    event.clipboardData.setData('text/plain', copyableOf(text.join('')));
    event.preventDefault();
  };

  const toggle = useRef((_index: number, _line: number) => {});
  toggle.current = (index, line) => {
    forgetSelection();
    sections[index]!.toggle(line);
    redraw();
    onFold();
  };
  // The same function always, so that rows are not drawn again for it.
  const onToggle = useRef((index: number, line: number) => toggle.current(index, line)).current;

  // What is drawn.
  const offset = Math.min(view.offset, maxOffset);
  const base = isHuge ? Math.floor(offset / chunk) * chunk : 0;
  const shift = isHuge ? view.top - offset + base : 0;
  const overscan = Math.max(200, size.height / 2);
  const from = offset - overscan, to = offset + size.height + overscan;
  const places: { section: number; row: number }[] = [];
  for (const [index, layout] of (layouts ?? []).entries()) {
    if (sections[index]!.title !== null && starts[index]! < to && rowTops[index]! > from) places.push({ section: index, row: -1 });
    if (rowTops[index]! + layout.height <= from || rowTops[index]! >= to || !layout.rowCount) continue;
    const last = layout.rowAtOffset(Math.min(layout.height, to - rowTops[index]!));
    for (let row = layout.rowAtOffset(Math.max(0, from - rowTops[index]!)); row <= last; row++) places.push({ section: index, row });
  }
  for (const point of kept) {
    const isThere = places.some((place) => place.section === point.section && place.row === point.row);
    if (!isThere && layouts && point.section < layouts.length && point.row < layouts[point.section]!.rowCount) places.push(point);
  }
  places.sort((a, b) => a.section - b.section || a.row - b.row);
  const active = activeMatch && layouts?.[activeMatch.section] ? { section: activeMatch.section, row: layouts[activeMatch.section]!.rowOfText(activeMatch.start) } : null;
  // A kept row far away must not make the view higher.
  const placeAt = (at: number, height: number) => Math.min(space - shift - height, Math.max(-shift, at - base));

  return (
    <div
      ref={scroller} className="body-view" role="tabpanel" aria-labelledby={labelledBy} tabIndex={0}
      onScroll={onScroll} onKeyDown={onKeyDown} onCopy={onCopy}
    >
      {sections.length === 0
        ? <p className="body-empty">{emptyNote}</p>
        : (
          <div className="body-space" style={{ height: layouts ? space : 0 }}>
            <div ref={rows} className="body-rows" style={{ top: shift }}>
              {layouts && places.map(({ section: index, row }) => {
                const section = sections[index]!, layout = layouts[index]!;
                if (row < 0) {
                  const height = titleHeight(index);
                  return <h3 key={`${index}:-1`} className="body-title" data-place={`${index}:-1`} style={{ top: placeAt(starts[index]!, height), height, paddingBottom: 6 * scale }}>{section.title}</h3>;
                }
                const at = rowTops[index]! + layout.offsetOf(row);
                return (
                  <BodyRow
                    key={`${index}:${row}`} section={section} index={index} layout={layout} row={row}
                    top={placeAt(at, layout.offsetOf(row + 1) - layout.offsetOf(row))} query={query}
                    isActive={active?.section === index && active.row === row} onToggle={onToggle}
                  />
                );
              })}
            </div>
          </div>
        )}
    </div>
  );
}
