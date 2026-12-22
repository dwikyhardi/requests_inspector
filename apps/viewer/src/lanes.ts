// The rows of the timeline and what is drawn in them. Times are in milliseconds since 1970.
import type { Entry } from './model.ts';
import type { Kind } from './words.ts';

/** The requests of one area of the app, by the time they were sent. */
export class Lane {
  readonly area: string;
  readonly entries: Entry[] = [];
  #starts: number[] = [];
  /** To find bars that began before the visible time. */
  #longest = 0;
  #pills: Pill[] | null = null;
  #gap = 0;

  constructor(area: string) { this.area = area; }

  add(entry: Entry, start: number) {
    // Requests arrive when they end, so a slow one belongs before others.
    const index = this.indexAfter(start);
    this.entries.splice(index, 0, entry);
    this.#starts.splice(index, 0, start);
    this.#longest = Math.max(this.#longest, entry.duration ?? 0);
    this.#pills = null;
  }

  startOf(index: number) { return this.#starts[index]!; }

  /** The number of requests that were sent at `time` or before. */
  indexAfter(time: number) {
    let low = 0, high = this.#starts.length;
    while (low < high) {
      const middle = (low + high) >> 1;
      if (this.#starts[middle]! <= time) low = middle + 1;
      else high = middle;
    }
    return low;
  }

  /** Requests that start less than `gap` after each other become one, because their dots would cover each other. */
  pills(gap: number): readonly Pill[] {
    if (this.#pills && this.#gap === gap) return this.#pills;
    this.#gap = gap;
    const pills: Pill[] = [];
    this.entries.forEach((entry, index) => {
      const start = this.#starts[index]!;
      if (!pills.length || start - pills.at(-1)!.start >= gap) pills.push(new Pill(start));
      pills.at(-1)!.add(entry, start + (entry.duration ?? 0));
    });
    return (this.#pills = pills);
  }

  /** The `pills` with a part between `from` and `to`. */
  pillsBetween(from: number, to: number, gap: number) {
    const all = this.pills(gap), first = from - this.#longest - gap, found: Pill[] = [];
    let low = 0, high = all.length;
    while (low < high) {
      const middle = (low + high) >> 1;
      if (all[middle]!.start < first) low = middle + 1;
      else high = middle;
    }
    for (let i = low; i < all.length && all[i]!.start <= to; i++) {
      if (Math.max(all[i]!.end, all[i]!.start + gap / 2) >= from) found.push(all[i]!);
    }
    return found;
  }
}

const worst: Kind[] = ['worked', 'slow', 'changed', 'problem'];

/** One request, or several that were sent at nearly the same moment. */
export class Pill {
  readonly start: number;
  end: number;
  readonly entries: Entry[] = [];
  /** The one that needs attention the most. */
  kind: Kind = 'worked';

  constructor(start: number) { this.start = this.end = start; }

  add(entry: Entry, end: number) {
    this.entries.push(entry);
    this.end = Math.max(this.end, end);
    if (worst.indexOf(entry.result.kind) > worst.indexOf(this.kind)) this.kind = entry.result.kind;
  }
}

/** The lanes of the shown requests, in the order their areas first appeared. */
export class Lanes {
  list: Lane[] = [];
  /** When the newest request ended. */
  latest = 0;
  #byArea = new Map<string, Lane>();
  #count = 0;
  #version = -1;

  /** Adds what is new in `shown`, or starts again when it became another list. `startOf` is by the clock of this computer. */
  update(shown: readonly Entry[], version: number, startOf: (entry: Entry) => number) {
    if (version !== this.#version || shown.length < this.#count) {
      this.#version = version;
      this.list = [];
      this.#byArea = new Map();
      this.latest = this.#count = 0;
    }
    for (; this.#count < shown.length; this.#count++) {
      const entry = shown[this.#count]!;
      let lane = this.#byArea.get(entry.area);
      if (!lane) {
        lane = new Lane(entry.area);
        this.#byArea.set(entry.area, lane);
        this.list.push(lane);
      }
      const start = startOf(entry);
      lane.add(entry, start);
      this.latest = Math.max(this.latest, start + (entry.duration ?? 0));
    }
  }

  laneOf(entry: Entry) { return this.#byArea.get(entry.area) ?? null; }

  /**
   * What a key chooses: the arrow keys move in time and to the next lane, Home and End to the ends of
   * the lane, and without a selection to `last`. Undefined when the key does nothing here, null when
   * there is nothing further.
   */
  next(selected: Entry | null, key: string, last: Entry | undefined): Entry | null | undefined {
    const [time, area] = ({ ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1], Home: [-Infinity, 0], End: [Infinity, 0] } as Record<string, [number, number]>)[key] ?? [0, 0];
    if ((!time && !area) || !this.list.length) return undefined;
    const lane = selected && this.laneOf(selected);
    const index = lane ? lane.entries.findIndex((entry) => entry.id === selected!.id) : -1;
    if (!lane || index < 0) return last ?? null;
    if (!area) return lane.entries[Math.min(lane.entries.length - 1, Math.max(0, index + time))]!;
    const other = this.list[this.list.indexOf(lane) + area];
    if (!other) return null;
    // The nearest one in time.
    const start = lane.startOf(index), after = other.indexAfter(start);
    const isBeforeNearer = after === other.entries.length || (after > 0 && start - other.startOf(after - 1) <= other.startOf(after) - start);
    return other.entries[isBeforeNearer ? after - 1 : after]!;
  }
}
