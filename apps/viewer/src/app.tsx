import { useEffect, useRef, useState } from 'react';
import { Bar } from './bar.tsx';
import { showComparison } from './comparison.tsx';
import { Button, Dialogs, Messages, SplitView, Tooltips, Unbroken, useIsNarrow } from './controls.tsx';
import { Details } from './details.tsx';
import { copyAsCurl } from './exports.ts';
import { isPlain, isTaken, isTyping } from './keyboard.ts';
import { PausedPanel, RequestList } from './list.tsx';
import { activeRules, noFilter, whyNotControl, type Source } from './model.ts';
import { PairingPanel } from './pairing.tsx';
import { showRules, turnOffRules } from './rules-dialog.tsx';
import { showShortcuts } from './shortcuts.tsx';
import { Sidebar } from './sidebar.tsx';
import { model, useModel } from './store.ts';
import { Timeline } from './timeline.tsx';

export function App() {
  const isNarrow = useIsNarrow();
  const isStopped = useModel((model) => model.isConnected === false);
  const isConnecting = useModel((model) => model.isConnected === null);
  const hasSources = useModel((model) => model.sources.length > 0);
  const isPausing = useModel((model) => model.paused.length > 0);
  const [isTimeline, setIsTimeline] = useState(false);
  const [search, setSearch] = useState('');
  const searchBox = useRef<HTMLInputElement>(null);

  const onSearch = (text: string) => {
    setSearch(text);
    model.setFilter({ text });
  };

  useEffect(() => {
    const focusSearch = () => searchBox.current?.select();
    const onKey = (event: KeyboardEvent) => {
      if (isTaken(event)) return;
      const action = actionOf(event);
      if (!action) return;
      event.preventDefault();
      action();
    };
    const actionOf = (event: KeyboardEvent): (() => void) | undefined => {
      if ((event.metaKey || event.ctrlKey) && !event.altKey && !event.shiftKey) {
        return { f: focusSearch, k: () => model.clear() }[event.key.toLowerCase()];
      }
      // The page itself gets the keys then.
      if (event.key === 'Escape' && isTyping(event.target)) return () => (event.target as HTMLElement).blur();
      if (!isPlain(event)) return;
      const move = { ArrowDown: 1, ArrowUp: -1, PageDown: 10, PageUp: -10, Home: -Infinity, End: Infinity }[event.key];
      if (move) return () => model.moveSelection(move);
      if (event.key === 'Escape') return () => model.select(null);
      if (event.repeat) return;
      switch (event.key) {
        case '/': return focusSearch;
        case '?': return () => void showShortcuts();
        case 'c': return () => { if (model.selected) void copyAsCurl(model.selected); };
        case 'p': return () => model.setListPaused(!model.isListPaused);
        case 't': return () => setIsTimeline((isTimeline) => !isTimeline);
      }
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, []);

  const main = (
    <Main
      isTimeline={isTimeline}
      onReset={() => {
        setSearch('');
        model.setFilter(noFilter);
      }}
    />
  );
  return (
    <div className="page">
      {isStopped && (
        <div className="stopped" role="alert">
          The viewer command is not running, or this link is old. Start requests_inspector_viewer and open the link it prints.
        </div>
      )}
      <Bar {...{ isNarrow, isTimeline, search, searchBox, onSearch }} onTimeline={setIsTimeline} />
      <ChangedBanners />
      <CompareBanner />
      {isPausing && <PausedPanel />}
      {!hasSources
        ? <main className="welcome">{!isConnecting && <div><h1>Connect a phone</h1><PairingPanel /></div>}</main>
        : isNarrow
          ? <><Sidebar isRow /><main className="main">{main}</main></>
          : <main className="main"><SplitView label="Width of the list on the left" initialSize={158} first={<Sidebar />} second={main} /></main>}
      <Dialogs />
      <Messages />
      <Tooltips />
    </div>
  );
}

function Main({ isTimeline, onReset }: { isTimeline: boolean; onReset: () => void }) {
  const selected = useModel((model) => model.selected);
  const isEmpty = useModel((model) => model.entries.length === 0);
  const hasShown = useModel((model) => model.shown.length > 0);
  const hasFilter = useModel((model) => model.filter.text !== '' || model.filter.methods.size + model.filter.statuses.size + model.filter.operations.size > 0);
  const requests = isEmpty
    ? <div className="note">Connected. New requests of the app appear here.</div>
    : !hasShown
      ? <div className="note">Nothing here.{hasFilter && <Button kind="text" onClick={onReset}>Reset the search and the filter</Button>}</div>
      : isTimeline ? <Timeline /> : <RequestList />;
  const details = selected && <Unbroken of={selected} note="This request can not be shown."><Details entry={selected} /></Unbroken>;
  return <SplitView isColumn label="Height of the list" initialSize={236} first={requests} second={details} />;
}

function ChangedBanners() {
  const sources = useModel((model) => model.sources);
  return sources.map((source) => activeRules(source).length > 0 && <ChangedBanner key={source.id} source={source} />);
}

/** Says what the rules do to `source` now, so that nobody takes it for real. */
function ChangedBanner({ source }: { source: Source }) {
  const rules = activeRules(source), more = rules.length - 2;
  return (
    <div className="banner changes">
      <span role="status" className="value">
        On {source.name}: {rules.slice(0, 2).map((rule) => rule.summary).join(', ')}{more > 0 && `, and ${more} more`}
        {source.isOnline ? '.' : '. It is offline, and turns this off after a minute.'}
      </span>
      <Button kind="text" onClick={() => void showRules(source)}>Show</Button>
      <Button kind="text" disabled={whyNotControl(source) !== null} onClick={() => void turnOffRules(source)}>Turn off</Button>
    </div>
  );
}

function CompareBanner() {
  const first = useModel((model) => model.comparing);
  const second = useModel((model) => model.selected);
  if (!first) return null;
  const canCompare = second !== null && second.id !== first.id;
  return (
    <div className="banner">
      <span role="status" className="value">
        {canCompare ? `Compare “${first.title}” with “${second.title}”?` : `Choose another request to compare with “${first.title}”.`}
      </span>
      <Button
        kind="primary" disabled={!canCompare}
        onClick={() => {
          model.compare(null);
          void showComparison(first, second!);
        }}
      >Compare</Button>
      <Button kind="text" onClick={() => model.compare(null)}>Cancel</Button>
    </div>
  );
}
