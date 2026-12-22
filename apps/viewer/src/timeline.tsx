import { memo, useEffect, useLayoutEffect, useReducer, useRef, useState } from 'react';
import type { CSSProperties, KeyboardEvent as ReactKeyboardEvent, PointerEvent } from 'react';
import { Button, MenuItem, MenuNote, textScale } from './controls.tsx';
import { formatTime, formatTook } from './format.ts';
import { isPlain, isTaken } from './keyboard.ts';
import { Lanes, type Pill } from './lanes.ts';
import type { Entry } from './model.ts';
import { model, useModel } from './store.ts';
import './timeline.css';

/** The time from the left to the right side. */
const span = 60_000;
/** In pixels at the usual text size. The label is 6.5rem wide. */
const labelWidth = 104, side = 18;
/** The smallest pill, and the room one with a number needs. */
const dotSize = 14, clusterSize = 20, gap = 22;
/** Lanes drawn above and below the ones in view. */
const extraLanes = 4;
/** Pills are placed from this far in time, so that "Now" moves them all with one shift. Then it starts again. */
const originRange = 10 * span;

/** The same requests as the list, with time from left to right and one row for each area of the app. */
export function Timeline() {
  const shown = useModel((model) => model.shown);
  const version = useModel((model) => model.shownVersion);
  const selected = useModel((model) => model.selected);
  const isPaused = useModel((model) => model.isListPaused);
  // Whether new requests can come in. A session from a file has no "Now", and then the latest request is on the right.
  const isLive = useModel(({ sources, scope }) => sources.some((source) => source.isOnline && (scope.source === undefined || source.id === scope.source)));
  const [lanes] = useState(() => new Lanes());
  lanes.update(shown, version, (entry) => model.startOf(entry));

  /** The time at the right side, or null to follow "Now". */
  const [end, setEnd] = useState<number | null>(null);
  const [trackWidth, setTrackWidth] = useState(0);
  const [laneHeight] = useState(() => 31 * textScale());
  /** The lane at the top of the view. */
  const [firstLane, setFirstLane] = useState(0);
  /** The requests of a pill with several, to choose from. */
  const [choices, setChoices] = useState<{ entries: Entry[]; pill: HTMLElement } | null>(null);
  const [, tick] = useReducer((count: number) => count + 1, 0);
  const root = useRef<HTMLElement>(null);
  const scroller = useRef<HTMLDivElement>(null);
  /** "Now" when the list was paused. */
  const pausedAt = useRef<number | null>(null);
  const origin = useRef(0);
  const drag = useRef<{ x: number; id: number; isMoving: boolean } | null>(null);

  const nowOf = () => {
    if (!isLive) return lanes.latest + span / 30;
    if (isPaused) return (pausedAt.current ??= Date.now());
    pausedAt.current = null;
    return Date.now();
  };
  const now = nowOf();
  const right = end ?? now, from = right - span;
  const followsNow = end === null && isLive;

  /** Moves the right side to the time `to` gives for the current one, but not past "Now" or far before the first request. */
  const moveTo = (to: (right: number) => number) => setEnd((current) => {
    const now = nowOf(), wanted = to(current ?? now);
    const first = lanes.list.reduce((first, lane) => Math.min(first, lane.startOf(0)), now);
    return wanted >= now ? null : Math.max(Math.round(wanted), first + span / 2);
  });
  const pan = (pixels: number) => moveTo((right) => right - (pixels / trackWidth) * span);
  const latestPan = useRef(pan);
  latestPan.current = pan;

  useEffect(() => {
    if (!followsNow || isPaused) return;
    const timer = setInterval(tick, 1000);
    return () => clearInterval(timer);
  }, [followsNow, isPaused]);

  useLayoutEffect(() => {
    const element = scroller.current!;
    const measure = () => setTrackWidth(Math.max(40, element.clientWidth - 2 * side - labelWidth * textScale()));
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(element);
    // Sideways only. Not passive, so that a swipe does not go back in the browser.
    const onWheel = (event: WheelEvent) => {
      if (Math.abs(event.deltaX) <= Math.abs(event.deltaY)) return;
      event.preventDefault();
      latestPan.current(-event.deltaX);
    };
    const container = root.current!;
    container.addEventListener('wheel', onWheel, { passive: false });
    return () => {
      observer.disconnect();
      container.removeEventListener('wheel', onWheel);
    };
  }, []);

  // The timeline gets these keys before the list does.
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      // The tabs and the body of the details, and the lines between the panes, use them themselves.
      if (isTaken(event) || !isPlain(event) || (event.target as Element).closest?.('[role=tablist], [role=tabpanel], [role=separator]')) return;
      const next = lanes.next(model.selected, event.key, model.shown.at(-1));
      if (next === undefined) return;
      event.preventDefault();
      if (next) model.select(next);
    };
    document.addEventListener('keydown', onKey, true);
    return () => document.removeEventListener('keydown', onKey, true);
  }, []);

  const onScrolled = (element: HTMLElement) => setFirstLane(Math.floor(element.scrollTop / laneHeight));

  // The selected request comes into view, also its lane. Opening the details makes the timeline smaller.
  useLayoutEffect(() => {
    const lane = selected && lanes.laneOf(selected);
    if (!lane) return;
    const start = model.startOf(selected!);
    if (start < right - span || start > right) moveTo(() => start + span / 2);
    const element = scroller.current!, top = lanes.list.indexOf(lane) * laneHeight;
    if (top < element.scrollTop) element.scrollTop = top;
    else if (top + laneHeight > element.scrollTop + element.clientHeight) element.scrollTop = top + laneHeight - element.clientHeight;
    onScrolled(element);
  }, [selected]);

  const onPointerDown = (event: PointerEvent) => {
    if (event.button === 0 && (event.target as Element).closest('.track')) drag.current = { x: event.clientX, id: event.pointerId, isMoving: false };
  };
  const onPointerMove = (event: PointerEvent) => {
    const current = drag.current;
    if (!current || current.id !== event.pointerId) return;
    const moved = event.clientX - current.x;
    // A click on a pill stays a click.
    if (!current.isMoving && Math.abs(moved) < 4) return;
    if (!current.isMoving) event.currentTarget.setPointerCapture(event.pointerId);
    current.isMoving = true;
    current.x = event.clientX;
    pan(moved);
  };
  const endDrag = () => void (drag.current = null);

  const choose = (pill: Pill, element: HTMLElement) => {
    if (pill.entries.length === 1) model.select(pill.entries[0]!);
    else setChoices({ entries: pill.entries.toReversed(), pill: element });
  };
  const latestChoose = useRef(choose);
  latestChoose.current = choose;
  const [onChoose] = useState(() => (pill: Pill, element: HTMLElement) => latestChoose.current(pill, element));

  // Only the shift changes while "Now" moves, and the pills keep their place.
  if (Math.abs(right - origin.current) > originRange) origin.current = right;
  const scale = trackWidth / span, shift = (from - origin.current) * scale;
  // The clock of a phone can be a little ahead.
  const to = end === null ? right + span : right;
  const rows = Math.ceil(Math.max(screen.height, innerHeight) / laneHeight);
  const top = Math.max(0, firstLane - extraLanes), bottom = Math.min(lanes.list.length, firstLane + rows + extraLanes);
  const drawn = trackWidth ? lanes.list.slice(top, bottom).map((lane) => lane.pillsBetween(from, to, (gap * span) / trackWidth)) : [];
  const isSelected = (pill: Pill) => selected !== null && pill.entries.some((entry) => entry.id === selected.id);
  // One pill can be reached with Tab: the selected one, or the first.
  const focusable = drawn.flat().find(isSelected) ?? drawn.flat()[0];

  const drawnLanes = [];
  for (let index = top; index < bottom; index++) {
    const lane = lanes.list[index]!;
    drawnLanes.push(
      <div key={lane.area} className="lane" style={{ top: index * laneHeight }}>
        <span className="lane-label value" data-tip={lane.area}>{lane.area}</span>
        <div className="track" role="group" aria-label={lane.area}>
          <div className="track-time">
            {drawn[index - top]?.map((pill) => {
              const least = pill.entries.length === 1 ? dotSize : clusterSize;
              return (
                <PillButton
                  key={pill.entries[0]!.id} pill={pill} isSelected={isSelected(pill)} isFocusable={pill === focusable} onChoose={onChoose}
                  width={Math.max(least, (pill.end - pill.start) * scale)}
                  // The newest one stays completely in view.
                  left={Math.min((pill.start - origin.current) * scale, shift + trackWidth - least)}
                />
              );
            })}
          </div>
        </div>
      </div>,
    );
  }

  let earlier = 0, later = 0, previous = -Infinity, next = Infinity;
  for (const lane of lanes.list) {
    const before = lane.indexAfter(from), until = lane.indexAfter(right);
    earlier += before;
    later += lane.entries.length - until;
    if (before > 0) previous = Math.max(previous, lane.startOf(before - 1));
    if (until < lane.entries.length) next = Math.min(next, lane.startOf(until));
  }

  return (
    <section ref={root} className="timeline" aria-label="Timeline" style={{ '--shift': `${-shift}px` } as CSSProperties}>
      <div
        ref={scroller} className="lanes" onScroll={(event) => onScrolled(event.currentTarget)}
        onPointerDown={onPointerDown} onPointerMove={onPointerMove} onPointerUp={endDrag} onPointerCancel={endDrag}
      >
        <div className="lanes-space" style={{ height: lanes.list.length * laneHeight }}>{drawnLanes}</div>
      </div>
      <div className="timeline-axis">
        <span className="axis-start">
          {earlier > 0 && <Button kind="text" onClick={() => moveTo(() => previous + span * 0.2)}>‹ {earlier} earlier</Button>}
        </span>
        <span className="axis-from">{followsNow ? '1 minute ago' : formatTime(from)}</span>
        <span className="grow" />
        {trackWidth > 400 && <><span>{followsNow ? '30 seconds' : formatTime(right - span / 2)}</span><span className="grow" /></>}
        {end !== null && (
          <>
            {later > 0 && <Button kind="text" onClick={() => moveTo(() => next + span * 0.8)}>{later} later ›</Button>}
            <Button kind="text" className="axis-now" onClick={() => setEnd(null)}>{isLive ? 'Now' : 'Latest'}</Button>
          </>
        )}
        <span>{followsNow ? 'Now' : formatTime(right)}</span>
      </div>
      {choices && <Choices {...choices} onClose={() => setChoices(null)} />}
    </section>
  );
}

/** A dot for one request, a bar for a slow one, or a number for several at the same moment. */
const PillButton = memo(function PillButton({ pill, left, width, isSelected, isFocusable, onChoose }: {
  pill: Pill; left: number; width: number; isSelected: boolean; isFocusable: boolean; onChoose: (pill: Pill, element: HTMLElement) => void;
}) {
  const button = useRef<HTMLButtonElement>(null);
  const count = pill.entries.length, first = pill.entries[0]!;
  const label = count === 1 ? `${first.title}, ${first.result.details}, ${formatTook(first.duration)}` : `${count} requests`;
  // The focus moves with the selection.
  useLayoutEffect(() => {
    if (isSelected && document.activeElement?.classList.contains('pill')) button.current!.focus({ preventScroll: true });
  }, [isSelected]);
  return (
    <button
      ref={button} type="button" className={`pill ${pill.kind}`} style={{ left, width }} tabIndex={isFocusable ? 0 : -1}
      aria-label={label} data-tip={label} aria-current={isSelected || undefined} onClick={(event) => onChoose(pill, event.currentTarget)}
    >
      {count > 1 && <span className="pill-count">{count > 99 ? '99+' : count}</span>}
    </button>
  );
});

const choiceLimit = 100;

/** The menu of a pill with several requests, newest first. */
function Choices({ entries, pill, onClose }: { entries: Entry[]; pill: HTMLElement; onClose: () => void }) {
  const menu = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const element = menu.current!, at = pill.getBoundingClientRect();
    element.showPopover();
    const below = innerHeight - at.bottom - 14, above = at.top - 14;
    const isBelow = below >= above || element.scrollHeight <= below;
    element.style.maxHeight = `${isBelow ? below : above}px`;
    element.style.left = `${Math.max(8, Math.min(at.left, innerWidth - element.offsetWidth - 8))}px`;
    element.style.top = isBelow ? `${at.bottom + 6}px` : `${at.top - 6 - element.offsetHeight}px`;
    element.focus();
  }, []);
  const close = () => {
    onClose();
    if (pill.isConnected) pill.focus({ preventScroll: true });
  };
  const onKeyDown = (event: ReactKeyboardEvent) => {
    const items = [...menu.current!.querySelectorAll<HTMLElement>('.menu-item')];
    const at = items.indexOf(document.activeElement as HTMLElement);
    const to = { ArrowDown: at + 1, ArrowUp: at < 0 ? -1 : at - 1, Home: 0, End: -1 }[event.key];
    if (to !== undefined) items.at(to % items.length)?.focus();
    else if (event.key === 'Escape' || event.key === 'Tab') close();
    else return;
    event.preventDefault();
    event.stopPropagation();
  };
  return (
    <div
      ref={menu} popover="auto" role="menu" aria-label={`${entries.length} requests`} tabIndex={-1} className="menu" onKeyDown={onKeyDown}
      onToggle={(event) => { if (event.newState === 'closed') onClose(); }}
    >
      {entries.slice(0, choiceLimit).map((entry) => (
        <MenuItem key={entry.id} onClick={() => { model.select(entry); close(); }}>
          <span className={`dot ${entry.result.kind}`} />
          <span className="value">{`${entry.title}, ${entry.result.details}`}</span>
        </MenuItem>
      ))}
      {entries.length > choiceLimit && <MenuNote>{entries.length - choiceLimit} more are in the list.</MenuNote>}
    </div>
  );
}
