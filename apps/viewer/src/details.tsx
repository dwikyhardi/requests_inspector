import { Fragment, useDeferredValue, useEffect, useId, useLayoutEffect, useMemo, useReducer, useRef, useState } from 'react';
import type { KeyboardEvent } from 'react';
import { confirmSendAgain } from './ask.tsx';
import { BodyView } from './body.tsx';
import { Button, IconButton, MenuButton, MenuItem, showMessage, TextField } from './controls.tsx';
import { addressOf } from './dart.ts';
import { showEditor } from './editor.tsx';
import { NotThere, PartsGone } from './backend.ts';
import { copyAsCurl, copyText, saveHar } from './exports.ts';
import { formatBytes, formatTime, formatTook } from './format.ts';
import { activeRules, type Entry } from './model.ts';
import { showRuleFor, turnOffRules } from './rules-dialog.tsx';
import { ruleTypes, type RuleType } from './rules.ts';
import { model, useModel } from './store.ts';
import { findMatches, isNothing, linesOf, queryFor, tabsOf } from './tabs.ts';
import './details.css';

export function Details({ entry }: { entry: Entry }) {
  const [loaded, setLoaded] = useState<{ entry: Entry; parts: string[]; gone?: PartsGone } | null>(null);
  const [failed, setFailed] = useState<{ id: number; isRemoved: boolean } | null>(null);
  const [attempt, retry] = useReducer((count: number) => count + 1, 0);
  // The chosen tab and the raw view stay the same from one request to the next.
  const [tab, setTab] = useState(0);
  const [isRaw, setIsRaw] = useState(false);
  const [isSearching, setIsSearching] = useState(false);
  const [search, setSearch] = useState('');
  const [matchIndex, setMatchIndex] = useState(0);
  /** Changes with each step, also one to the same match. */
  const [searchStep, countStep] = useReducer((count: number) => count + 1, 0);
  const [, redraw] = useReducer((count: number) => count + 1, 0);
  const tabsId = useId();

  useEffect(() => {
    // The previous body stays visible for the moment this takes, so that moving through the list does not flicker. The buttons are off.
    let isCurrent = true;
    model.loadParts(entry).then(
      (parts) => isCurrent && setLoaded({ entry, parts }),
      (error) => isCurrent && (error instanceof PartsGone ? setLoaded({ entry, parts: error.parts.split('\n'), gone: error }) : setFailed({ id: entry.id, isRemoved: error instanceof NotThere })),
    );
    return () => void (isCurrent = false);
  }, [entry.id, attempt]);

  const parts = loaded?.entry.id === entry.id ? loaded.parts : null;
  const failure = failed?.id === entry.id && !parts ? failed : null;
  const allTabs = useMemo(() => (loaded ? tabsOf(loaded.entry, loaded.parts, isRaw) : []), [loaded, isRaw]);
  const tabs = failure ? [] : allTabs;

  const searched = useDeferredValue(isSearching ? search : '');
  const query = useMemo(() => queryFor(searched), [searched]);
  const matches = useMemo(() => (query ? tabs.flatMap((shown, index) => findMatches(shown.sections, query).map((match) => ({ tab: index, match }))) : []), [tabs, query]);
  const active = matches[Math.min(matchIndex, matches.length - 1)] ?? null;
  useEffect(() => setMatchIndex(0), [matches]);
  useEffect(() => {
    // Not for half a word: that would open another tab while the person still types.
    const timer = setTimeout(() => matches[0] && setTab(matches[0].tab), 200);
    return () => clearTimeout(timer);
  }, [query]);

  const nextMatch = (step: number) => {
    if (!matches.length) return;
    const next = (matchIndex + step + matches.length) % matches.length;
    setMatchIndex(next);
    countStep();
    setTab(matches[next]!.tab);
  };
  const closeSearch = () => {
    setIsSearching(false);
    setSearch('');
  };

  const shown = tabs[tab];
  const sections = shown?.sections ?? [];
  const canFold = sections.some((section) => section.lines.hasInnerBlocks);
  const isFolded = sections.some((section) => section.isAnythingFolded);
  const counts = tabs.map((_, index) => matches.filter((match) => match.tab === index).length);

  const onTabKey = (event: KeyboardEvent) => {
    const step = { ArrowLeft: -1, ArrowRight: 1 }[event.key];
    if (!step || !tabs.length) return;
    const next = (tab + step + tabs.length) % tabs.length;
    setTab(next);
    document.getElementById(`${tabsId}-${next}`)?.focus();
  };

  return (
    <section className="details" aria-label="Details">
      {/* Scrolls in a short window, so that the text below keeps its room. */}
      <div className="details-header">
        <Header entry={entry} parts={parts} gone={loaded?.entry.id === entry.id ? loaded.gone : undefined} />
      </div>
      <div className="details-bar">
        <div className="details-tabs" role="tablist" aria-label="Parts of the request" onKeyDown={onTabKey}>
          {tabs.map((each, index) => (
            <button
              key={index} type="button" role="tab" id={`${tabsId}-${index}`} className="details-tab"
              aria-selected={index === tab} tabIndex={index === tab ? 0 : -1} onClick={() => setTab(index)}
            >{counts[index] ? `${each.title} (${counts[index]})` : each.title}</button>
          ))}
        </div>
        {canFold && (
          <IconButton
            icon={isFolded ? 'unfoldMore' : 'unfoldLess'} tip={isFolded ? 'Open everything' : 'Close everything'}
            onClick={() => {
              for (const section of sections) section.foldAll(!isFolded);
              redraw();
            }}
          />
        )}
        {!isSearching && <IconButton icon="search" tip="Search in details" onClick={() => setIsSearching(true)} />}
        {tab < 2 && <Button kind="text" disabled={!parts} onClick={() => setIsRaw(!isRaw)}>{isRaw ? 'Readable' : 'Raw'}</Button>}
      </div>
      {isSearching && (
        <div className="details-search">
          <TextField
            autoFocus aria-label="Search in details" placeholder="Search in details" value={search} onText={setSearch}
            onKeyDown={(event) => {
              if (event.key === 'Escape') closeSearch();
              else if (event.key === 'Enter') nextMatch(1);
              else return;
              // The list does not get it.
              event.preventDefault();
            }}
          />
          {query && <span className="small" role="status">{matches.length ? `${matches.indexOf(active!) + 1} of ${matches.length}` : 'Not found'}</span>}
          <IconButton icon="up" tip="Previous match" disabled={!matches.length} onClick={() => nextMatch(-1)} />
          <IconButton icon="down" tip="Next match" disabled={!matches.length} onClick={() => nextMatch(1)} />
          <IconButton icon="close" tip="Close the search (Esc)" onClick={closeSearch} />
        </div>
      )}
      {failure
        ? (
          <div className="details-missing">
            {failure.isRemoved ? 'This request is no longer in the viewer.' : <>The viewer did not answer.<Button kind="text" onClick={retry}>Try again</Button></>}
          </div>
        )
        : shown && (
          <BodyView
            key={tab} sections={shown.sections} emptyNote={shown.emptyNote} query={query} labelledBy={`${tabsId}-${tab}`}
            activeMatch={active?.tab === tab ? active.match : null} searchStep={searchStep} onFold={redraw}
          />
        )}
    </section>
  );
}

/** Everything above the tabs. `parts` is null while they load. `gone`: the large parts the phone kept did not come. */
function Header({ entry, parts, gone }: { entry: Entry; parts: string[] | null; gone: PartsGone | undefined }) {
  const source = useModel((model) => model.sourceOf(entry));
  const hasPhones = useModel((model) => model.sources.length > 1);
  const original = useModel((model) => (entry.againOf === null ? null : model.entryWithId(entry.againOf)));
  const isSending = useModel((model) => model.sending.has(entry.id));
  const address = useMemo(() => (parts ? addressOf(entry.url, parts[1]!) : entry.query ? `${entry.url}?${entry.query}` : entry.url), [entry, parts]);
  const whyNot = model.whyNotSend(entry);
  const canSend = parts !== null && whyNot === null && !isSending;

  const sendAgain = async () => {
    if (!(await confirmSendAgain({ method: entry.method, address, phone: source?.name ?? 'The phone' }))) return;
    const error = await model.sendAgain(entry);
    showMessage(error ?? 'Sent again. The result is in the list.');
  };

  /** Makes a rule from this request, or ends the one that changes it. */
  const ruleItem = (type: RuleType) => {
    const changing = new Set(source ? activeRules(source).filter((rule) => rule.type === type && rule.matches(entry)).map((rule) => rule.id) : []);
    return (
      <MenuItem key={type} disabled={!canSend} onClick={() => void (changing.size ? turnOffRules(source!, changing) : showRuleFor(entry, parts!, type))}>
        {changing.size ? ruleTypes[type].stop : ruleTypes[type].title}
      </MenuItem>
    );
  };

  const result = entry.result;
  const facts: [string, string, string?][] = [
    ['Result', result.details, `details-result ${result.kind}`],
    ...(entry.method === 'WS' ? [] : [['Status', entry.status ? `${entry.status}` : 'None'] as [string, string]]),
    ['Sent at', formatTime(entry.sentAt)],
    ...(entry.duration === null ? [] : [['Took', formatTook(entry.duration, 2)] as [string, string]]),
    ['Size', formatBytes(entry.responseSize)],
    ...(hasPhones && source ? [['Phone', source.name, 'value'] as [string, string, string]] : []),
  ];

  return (
    <>
      <div className="details-heading">
        <h2 className="details-title value">{entry.title}</h2>
        <div className="details-buttons">
          <Button disabled={!canSend} onClick={() => void sendAgain()}>Send again</Button>
          <MenuButton label="Change" tip="Change">
            <MenuItem disabled={!canSend} onClick={() => void showEditor(entry, parts!)}>Edit and send</MenuItem>
            {(Object.keys(ruleTypes) as RuleType[]).map(ruleItem)}
            <MenuItem onClick={() => model.compare(entry)}>Compare with another</MenuItem>
          </MenuButton>
        </div>
      </div>
      <div className="details-address-row">
        <AddressText text={`${entry.method} ${address}`} />
        <Button kind="text" className="details-small-button" onClick={() => void copyText(address, 'Address')}>Copy</Button>
        <MenuButton tip="Copy or save more" className="details-small-button">
          {entry.method !== 'WS' && <MenuItem onClick={() => void copyAsCurl(entry)}>Copy as cURL</MenuItem>}
          <MenuItem disabled={!parts} onClick={() => void saveHar([entry], 'this request', `request-${entry.id}.har`)}>Save as HAR…</MenuItem>
          {parts && ([['request', 2], ['response', 5]] as const).map(([name, part]) => !isNothing(parts[part]!) && (
            <MenuItem key={name} onClick={() => void copyText(linesOf(parts[part]!).format(), `${entry.cut.includes(part === 2 ? 'requestBody' : 'responseBody') ? 'First part of the body' : 'Body'} of the ${name}`)}>Copy the {name} body</MenuItem>
          ))}
          <MenuItem onClick={() => model.select(null)}>Close these details</MenuItem>
        </MenuButton>
      </div>
      <dl className="details-facts">
        {facts.map(([name, value, className]) => (
          <div key={name}><dt className="small">{name}</dt><dd className={className}>{value}</dd></div>
        ))}
      </dl>
      {entry.labels.some((label) => label.includes(' to ')) && <p className="details-note value">{entry.labels.join(', ')}.</p>}
      {gone && <p className="details-note warning">{gone.isLate
        ? 'The phone did not send the body in time. Open the request again to try again.'
        : 'The body is no longer available on the phone: it cleared its list, restarted or disconnected before the body was opened here.'}</p>}
      {entry.cut.length > 0 && <p className="details-note warning">Too large to show completely. The phone sent only the first part.</p>}
      {entry.againOf !== null && (original
        ? <p className="details-note">You sent this again.<Button kind="text" onClick={() => model.select(original)}>Open the first one</Button></p>
        : <p className="details-note">You sent this again. The first one was removed.</p>)}
      {whyNot && <p className="details-note value">{whyNot}</p>}
    </>
  );
}

/** A very long address takes three lines until the person wants all of it. */
function AddressText({ text }: { text: string }) {
  const element = useRef<HTMLParagraphElement>(null);
  const [isLong, setIsLong] = useState(false);
  const [isWhole, setIsWhole] = useState(false);
  useLayoutEffect(() => setIsWhole(false), [text]);
  useLayoutEffect(() => {
    if (isWhole) return;
    const shown = element.current!;
    const measure = () => setIsLong(shown.scrollHeight > shown.clientHeight + 1);
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(shown);
    return () => observer.disconnect();
  }, [text, isWhole]);
  return (
    <div className="details-address">
      <p ref={element} className={`value ${isWhole ? '' : 'clamped'}`}>
        {/* Lines may break after each slash of the path. */}
        {text.split(/(?<=[^/:]\/)(?!\/)/).map((piece, at) => <Fragment key={at}>{at > 0 && <wbr />}{piece}</Fragment>)}
      </p>
      {isLong && <Button kind="text" onClick={() => setIsWhole(!isWhole)}>{isWhole ? 'Show less' : 'Show the whole address'}</Button>}
    </div>
  );
}
