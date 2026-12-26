import { memo, useLayoutEffect, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { NotThere } from './backend.ts';
import { Button, showMessage, textScale, useEverySecond } from './controls.tsx';
import { showEditor } from './editor.tsx';
import { formatTook, timeUntil } from './format.ts';
import type { Entry, PausedEntry } from './model.ts';
import { model, useModel } from './store.ts';
import './list.css';

/** Rows drawn above and below the ones in view. */
const extraRows = 8;

/** The live list, newest first. Only the rows in view are drawn. */
export const RequestList = memo(function RequestList() {
  const shown = useModel((model) => model.shown);
  const selected = useModel((model) => model.selected);
  const sources = useModel((model) => model.sources);
  const scroller = useRef<HTMLDivElement>(null);
  const [rowHeight] = useState(() => 35 * textScale());
  /** The row at the top of the view. */
  const [first, setFirst] = useState(0);
  /** What is drawn now, for the scroll position. */
  const drawn = useRef(shown);
  /**
   * The first row in view and how far it is scrolled. New requests come in above it, and what the
   * person looks at must stay where it is.
   */
  const anchor = useRef<{ id: number; offset: number } | null>(null);

  const phones = sources.length > 1 ? new Map(sources.map((source) => [source.id, source.name])) : null;

  const topOf = (id: number) => {
    const index = model.indexInShown(id);
    return index < 0 ? null : (drawn.current.length - 1 - index) * rowHeight;
  };
  const onScrolled = (element: HTMLElement) => {
    const list = drawn.current, top = element.scrollTop, row = Math.floor(top / rowHeight);
    anchor.current = top <= 0 || row >= list.length ? null : { id: list[list.length - 1 - row]!.id, offset: top - row * rowHeight };
    setFirst(row);
  };
  /** Scrolls as little as needed to show the selected row. `height` is that of the view when it was in view before. */
  const reveal = (height?: number) => {
    const element = scroller.current, top = model.selected && topOf(model.selected.id);
    if (!element || top == null) return;
    const scrolled = element.scrollTop;
    if (height !== undefined && (top < scrolled || top + rowHeight > scrolled + height)) return;
    if (top < scrolled) element.scrollTop = top;
    else if (top + rowHeight > scrolled + element.clientHeight) element.scrollTop = top + rowHeight - element.clientHeight;
    else return;
    onScrolled(element);
  };

  useLayoutEffect(() => {
    const element = scroller.current!;
    if (drawn.current !== shown) {
      drawn.current = shown;
      const top = anchor.current && topOf(anchor.current.id);
      if (top != null) element.scrollTop = top + anchor.current!.offset;
    }
    onScrolled(element);
  }, [shown]);

  useLayoutEffect(() => reveal(), [selected]);

  // When the details open or the person makes the list shorter, the selected row stays in view.
  useLayoutEffect(() => {
    const element = scroller.current!;
    let height = element.clientHeight;
    const observer = new ResizeObserver(() => {
      if (element.clientHeight < height) reveal(height);
      height = element.clientHeight;
    });
    observer.observe(element);
    return () => observer.disconnect();
  }, []);

  // As many rows as the largest window can show.
  const rows = Math.ceil(Math.max(screen.height, innerHeight) / rowHeight);
  const start = Math.max(0, first - extraRows), end = Math.min(shown.length, first + rows + extraRows);
  const drawnRows = [];
  for (let row = start; row < end; row++) {
    const entry = shown[shown.length - 1 - row]!;
    drawnRows.push(
      <Row
        key={entry.id} entry={entry} top={row * rowHeight} place={row + 1} count={shown.length}
        isSelected={entry === selected} phone={phones && (phones.get(entry.source) ?? '')}
      />,
    );
  }

  return (
    <div className="requests">
      <div className="request request-head" aria-hidden="true">
        <span className="dot" />
        <span className="name">What happened</span>
        <span className="address">Address</span>
        {phones && <span className="phone">Phone</span>}
        <span className="result">Result</span>
        <span className="took">Took</span>
      </div>
      <div
        ref={scroller} className="request-scroll" role="listbox" tabIndex={0} aria-label="Requests. Move with the arrow keys."
        aria-activedescendant={selected ? `request-${selected.id}` : undefined}
        // At once, so that no empty rows are seen while scrolling fast.
        onScroll={(event) => { const element = event.currentTarget; flushSync(() => onScrolled(element)); }}
      >
        <div role="presentation" className="request-rows" style={{ height: shown.length * rowHeight }}>{drawnRows}</div>
      </div>
    </div>
  );
});

const Row = memo(function Row({ entry, top, place, count, isSelected, phone }: {
  entry: Entry; top: number; place: number; count: number; isSelected: boolean; phone: string | null;
}) {
  const result = entry.result;
  return (
    <div
      role="option" id={`request-${entry.id}`} aria-selected={isSelected} aria-posinset={place} aria-setsize={count}
      className={isSelected ? 'request on-selected' : 'request'} style={{ top }} onClick={() => model.select(entry)}
    >
      <span className={`dot ${result.kind}`} />
      <span className="name value">{entry.title}{entry.againOf !== null && <span className="small again">again</span>}</span>
      <span className="address value">{entry.query ? `${entry.path}?${entry.query}` : entry.path}</span>
      {phone !== null && <span className="phone value">{phone}</span>}
      <span className={`result ${result.kind}`}>{result.text}</span>
      <span className="took">{formatTook(entry.duration)}</span>
    </div>
  );
});

/** Requests that wait on a phone for an answer. */
export function PausedPanel() {
  const paused = useModel((model) => model.paused);
  useEverySecond();
  return (
    <section className="paused" aria-label="Requests that wait">
      <h2 className="strong" role="status">{paused.length === 1 ? 'One request waits for you' : `${paused.length} requests wait for you`}</h2>
      {paused.map((entry) => <PausedRow key={entry.key} entry={entry} />)}
    </section>
  );
}

function PausedRow({ entry }: { entry: PausedEntry }) {
  const edit = async () => {
    let parts: string[];
    try {
      parts = await model.loadParts(entry);
    } catch (error) {
      return showMessage(error instanceof NotThere ? 'This request already continued.' : 'The viewer did not answer.');
    }
    await showEditor(entry, parts);
  };
  const resume = async () => {
    const error = await model.resume(entry);
    if (error) showMessage(error);
  };
  return (
    <div className="paused-row">
      <div className="grow">
        <div className="one-line value">{entry.isResponse ? `${entry.title}: the answer` : entry.title}</div>
        <div className="small one-line">
          <span className="value">{model.sourceOf(entry)?.name ?? ''}</span>, continues in {timeUntil(entry.expiresAt)}
        </div>
      </div>
      <Button onClick={() => void edit()}>Edit</Button>
      <Button kind="primary" onClick={() => void resume()}>Continue</Button>
    </div>
  );
}
