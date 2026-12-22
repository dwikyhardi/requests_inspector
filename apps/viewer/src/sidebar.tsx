import { memo, useMemo, useRef, useState } from 'react';
import type { ReactNode } from 'react';
import { MenuButton, MenuItem, MenuNote } from './controls.tsx';
import { everything, onlys, type Only, type Scope, type Source } from './model.ts';
import { showRules } from './rules-dialog.tsx';
import { showStopper } from './stopper.tsx';
import { model, useModel } from './store.ts';

/** Chooses what the list and the timeline show: a phone, a domain, or only problems, slow or changed requests. */
export const Sidebar = memo(function Sidebar({ isRow = false }: { isRow?: boolean }) {
  const sources = useModel((model) => model.sources);
  const scope = useModel((model) => model.scope);
  const total = useModel((model) => model.entries.length);
  const pinnedHosts = useModel((model) => model.pinnedHosts);
  const hiddenHosts = useModel((model) => model.hiddenHosts);
  const onlyCounts = useModel((model) => model.onlyCounts);
  const [showsHidden, setShowsHidden] = useState(false);
  const nav = useRef<HTMLElement>(null);

  /** All domains with the number of their requests, from every phone. */
  const hosts = useMemo(() => {
    const hosts = new Map<string, number>();
    for (const source of sources) for (const [host, count] of source.hosts) hosts.set(host, (hosts.get(host) ?? 0) + count);
    return hosts;
  }, [sources]);
  const pinned = [...pinnedHosts].sort();
  const hidden = [...hiddenHosts].sort();
  const others = [...hosts.keys()].filter((host) => !pinnedHosts.has(host) && !hiddenHosts.has(host)).sort();

  const heading = (text: string) => !isRow && <h2 className="side-heading">{text}</h2>;
  const item = (key: string, choice: Scope, title: string, count: number, { note, menu }: { note?: string; menu?: ReactNode } = {}) => (
    <Item
      key={key} title={title} count={count} note={note} menu={menu} isWide={!isRow}
      isSelected={scope.source === choice.source && scope.host === choice.host && scope.only === choice.only}
      onChoose={() => model.setScope(choice)}
    />
  );
  const host = (host: string) => item(`host ${host}`, { host }, host || 'No domain', hosts.get(host) ?? 0, {
    menu: <>
      <MenuItem onClick={() => move(host, () => model.togglePinned(host))}>{pinnedHosts.has(host) ? 'Remove the pin' : 'Pin'}</MenuItem>
      <MenuItem onClick={() => move(host, () => model.toggleHidden(host))}>{hiddenHosts.has(host) ? 'Show again' : 'Hide'}</MenuItem>
    </>,
  });
  /** The domain's row is new in its other group, so focus would be lost: it goes to the row, or to Hidden. */
  const move = (host: string, change: () => void) => {
    change();
    requestAnimationFrame(() => {
      const buttons = [...nav.current?.querySelectorAll<HTMLElement>('.side-more, .side-hidden .side-choose') ?? []];
      (buttons.find((button) => button.getAttribute('aria-label') === `More for ${host || 'No domain'}`) ?? buttons.at(-1))?.focus();
    });
  };
  const source = (source: Source) => item(`source ${source.id}`, { source: source.id }, source.name, source.count, {
    note: noteOf(source),
    menu: source.isPhone && <>
      <MenuItem disabled={!source.control || !source.isOnline} onClick={() => void showStopper(source)}>Pause and edit…</MenuItem>
      {!source.control && <MenuNote>Needs "Control from computer" on the phone.</MenuNote>}
      {source.dropped > 0 && <MenuNote>Missing: the phone kept too many requests while it waited for the viewer, and dropped its oldest ones.</MenuNote>}
      <MenuItem onClick={() => void showRules(source)}>Changes…</MenuItem>
      <MenuItem onClick={() => model.removePhone(source)}>Disconnect</MenuItem>
    </>,
  });

  return (
    <nav ref={nav} className={isRow ? 'sidebar side-row' : 'sidebar'} aria-label="What the list shows">
      {item('everything', everything, 'Everything', total)}
      {heading('Phones')}
      {sources.map(source)}
      {pinned.length > 0 && <>{heading('Pinned')}{pinned.map(host)}</>}
      {others.length > 0 && <>{heading('Domains')}{others.map(host)}</>}
      {hidden.length > 0 && <>
        <Item className="side-hidden" title={showsHidden ? 'Hide again' : 'Hidden'} count={hidden.length} isWide={!isRow} isSelected={false} onChoose={() => setShowsHidden(!showsHidden)} />
        {showsHidden && hidden.map(host)}
      </>}
      {heading('Show only')}
      {(Object.keys(onlys) as Only[]).map((only) => item(`only ${only}`, { only }, onlys[only], onlyCounts.get(only) ?? 0))}
    </nav>
  );
});

/** Something unusual about `source`, or nothing. */
function noteOf(source: Source) {
  const notes = [
    !source.isPhone ? (source.id.startsWith('phone-') ? 'Disconnected' : 'From a file') : !source.isOnline && 'Offline',
    (source.pause.requests || source.pause.responses) && 'Pausing',
    source.dropped > 0 && `${source.dropped} missing`,
  ].filter(Boolean);
  return notes.length ? notes.join(', ') : undefined;
}

/** `isWide`: takes the full width, instead of only what the title needs. */
function Item({ className = '', title, count, note, isWide, isSelected, onChoose, menu }: {
  className?: string; title: string; count: number; note?: string; isWide: boolean; isSelected: boolean; onChoose: () => void; menu?: ReactNode;
}) {
  return (
    <div className={`side-item ${className} ${isSelected ? 'selected' : ''} ${menu ? 'has-menu' : ''}`}>
      <button type="button" className="side-choose" aria-current={isSelected || undefined} data-tip={isWide ? title : undefined} onClick={onChoose}>
        <span className="side-title">
          <span className="one-line value">{title}</span>
          {note && <span className="side-note">{note}</span>}
        </span>
        <span className="side-count">{count}</span>
      </button>
      {menu && <MenuButton icon="moreVertical" tip={`More for ${title}`} className="side-more">{menu}</MenuButton>}
    </div>
  );
}
