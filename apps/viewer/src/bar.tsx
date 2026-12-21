import { useMemo, useState } from 'react';
import type { ReactNode, RefObject } from 'react';
import { Button, MenuButton, MenuCheck, MenuItem, MenuLine, MenuTitle, showMessage, TextField } from './controls.tsx';
import { saveHar, saveSession } from './exports.ts';
import { choicesIn, editableMethods, toggled, type Filter } from './model.ts';
import { showPairing } from './pairing.tsx';
import { showRules } from './rules-dialog.tsx';
import { showShortcuts } from './shortcuts.tsx';
import { model, useModel } from './store.ts';

/** The phone, the search and the buttons above the list. */
export function Bar({ isNarrow, isTimeline, onTimeline, search, searchBox, onSearch }: {
  isNarrow: boolean; isTimeline: boolean; onTimeline: (isTimeline: boolean) => void;
  search: string; searchBox: RefObject<HTMLInputElement | null>; onSearch: (text: string) => void;
}) {
  const isPaused = useModel((model) => model.isListPaused);
  const waiting = useModel((model) => model.waiting.length);
  const isEmpty = useModel((model) => model.entries.length === 0);
  /** What a running export does. */
  const [progress, setProgress] = useState<string | null>(null);

  const saveList = () => {
    const entries = model.shown, count = entries.length;
    const what = count === 1 ? 'this request' : `all ${count} requests in the list`;
    void saveHar(entries, what, 'requests.har', (done) => setProgress(done === null ? null : `Saving ${done} of ${count}`));
  };
  const saveAll = () => void saveSession((done, count) => setProgress(`Getting large bodies from the phone: ${done} of ${count}`)).finally(() => setProgress(null));

  const searchField = (
    <TextField
      ref={searchBox} aria-label="Search" placeholder="Search" value={search} onText={onSearch}
      onKeyDown={(event) => { if (event.key === 'Enter') event.currentTarget.blur(); }}
    />
  );
  const pause = <Button onClick={togglePause}>{isPaused ? `Continue (${waiting} new)` : 'Pause'}</Button>;
  const progressText = progress && <span className="small bar-progress" role="status">{progress}</span>;
  const views = (
    <div className="views" role="group" aria-label="View">
      {([['List', false], ['Timeline', true]] as const).map(([label, value]) => (
        <button key={label} type="button" aria-pressed={value === isTimeline} onClick={() => onTimeline(value)}>{label}</button>
      ))}
    </div>
  );
  const more = (
    <MenuButton tip="More">
      <MoreItems isNarrow={isNarrow} isSaving={progress !== null} onSaveList={saveList} onSaveAll={saveAll} />
    </MenuButton>
  );
  const filter = <FilterMenu />;

  return isNarrow
    ? (
      <header className="bar narrow">
        <div className="bar-row"><Phones />{views}{filter}{more}</div>
        <div className="bar-row">{searchField}{progressText}{isPaused && pause}</div>
      </header>
    )
    : (
      <header className="bar">
        <Phones />
        {searchField}
        {progressText}
        {views}
        {filter}
        {pause}
        <Button disabled={isEmpty} onClick={() => model.clear()}>Clear</Button>
        {more}
      </header>
    );
}

const togglePause = () => model.setListPaused(!model.isListPaused);

/** Which phone is connected, or the button to connect one. */
function Phones() {
  const sources = useModel((model) => model.sources);
  const online = sources.filter((source) => source.isPhone && source.isOnline);
  if (!online.length && sources.length) return (
    <Button kind="primary" className="bar-connect" onClick={() => void showPairing()}><span className="one-line">Connect a phone</span></Button>
  );
  const name = online.length === 0 ? 'No phone yet' : online.length === 1 ? online[0]!.name : `${online.length} phones`;
  return (
    <div className="bar-phones">
      <span className={online.length ? 'dot worked' : 'dot off'} />
      <span className="one-line value">{online.length > 0 && <span className="unseen">Connected: </span>}{name}</span>
    </div>
  );
}

const statuses: readonly (readonly [number, string])[] = [
  [2, '200 to 299, worked'], [3, '300 to 399, moved'], [4, '400 to 499, refused'], [5, '500 to 599, server problem'], [0, 'No answer'],
];
const methods = [...editableMethods, 'WS'].map((method) => [method, method] as const);

function FilterMenu() {
  const choices = useModel((model) => choicesIn(model.filter));
  return <MenuButton label={choices ? `Filter (${choices})` : 'Filter'} tip="Filter"><FilterChoices /></MenuButton>;
}

/** Only drawn while the menu is open. */
function FilterChoices() {
  const filter = useModel((model) => model.filter);
  const operations = useModel((model) => model.operations);
  const names = useMemo(() => [...operations.keys()].sort().map((name) => [name, name || 'Without a name'] as const), [operations]);
  const group = <T,>(title: string, options: readonly (readonly [T, string])[], key: 'statuses' | 'methods' | 'operations') => {
    const chosen = filter[key] as ReadonlySet<T>;
    return options.length > 0 && <>
      <MenuTitle>{title}</MenuTitle>
      {options.map(([value, text]) => (
        <MenuCheck key={String(value)} isChecked={chosen.has(value)} onClick={() => model.setFilter({ [key]: toggled(chosen, value) } as Partial<Filter>)}>
          <span className="value">{text}</span>
        </MenuCheck>
      ))}
    </>;
  };
  return (
    <>
      {choicesIn(filter) > 0 && <MenuItem staysOpen onClick={() => model.setFilter({ statuses: new Set(), methods: new Set(), operations: new Set() })}>Reset</MenuItem>}
      {group('Status', statuses, 'statuses')}
      {group('Method', methods, 'methods')}
      {group('GraphQL', names, 'operations')}
    </>
  );
}

/** Only drawn while the menu is open. */
function MoreItems({ isNarrow, isSaving, onSaveList, onSaveAll }: { isNarrow: boolean; isSaving: boolean; onSaveList: () => void; onSaveAll: () => void }) {
  const sources = useModel((model) => model.sources);
  const isEmpty = useModel((model) => model.entries.length === 0);
  const hasShown = useModel((model) => model.shown.length > 0);
  const isPaused = useModel((model) => model.isListPaused);
  const item = (text: ReactNode, onClick: () => unknown, isEnabled = true) => <MenuItem disabled={!isEnabled} onClick={() => void onClick()}>{text}</MenuItem>;
  return (
    <>
      {isNarrow && <>
        {item(isPaused ? 'Continue' : 'Pause', togglePause)}
        {item('Clear', () => model.clear(), !isEmpty)}
        <MenuLine />
      </>}
      {item('Connect a phone…', showPairing)}
      {sources.filter((source) => source.isPhone).map((source) => (
        <MenuItem key={source.id} onClick={() => void showRules(source)}><span>Changes on <span className="value">{source.name}</span>…</span></MenuItem>
      ))}
      <MenuLine />
      {item('Save the list as HAR…', onSaveList, hasShown && !isSaving)}
      {item('Save everything as a session…', onSaveAll, !isEmpty && !isSaving)}
      {item('Open a session…', openSession)}
      <MenuLine />
      {item('Keyboard shortcuts', showShortcuts)}
    </>
  );
}

async function openSession() {
  const error = await model.openSession();
  if (error) showMessage(error);
}
