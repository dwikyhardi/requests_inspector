import { Fragment, useEffect, useState } from 'react';
import { NotThere } from './backend.ts';
import { compareEntries, maxDifferences, type ComparedSection } from './compare.ts';
import { Button, Dialog, show } from './controls.tsx';
import { formatTime } from './format.ts';
import type { Entry } from './model.ts';
import { model } from './store.ts';
import './details.css';

/** What is different between two requests. */
export async function showComparison(first: Entry, second: Entry): Promise<void> {
  await show((close) => <Comparison first={first} second={second} onClose={close} />);
}

function Comparison({ first, second, onClose }: { first: Entry; second: Entry; onClose: () => void }) {
  const [sections, setSections] = useState<ComparedSection[] | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    (async () => {
      try {
        const [a, b] = await Promise.all([model.loadParts(first), model.loadParts(second)]);
        const compared = await compareEntries(first, a, second, b);
        setSections(compared);
      } catch (error) {
        setError(error instanceof NotThere ? 'One of these requests is no longer in the viewer.' : 'These requests can not be compared now.');
      }
    })();
  }, [first, second]);

  const different = sections?.filter((section) => section.differences.length) ?? [];
  const same = sections?.filter((section) => !section.differences.length) ?? [];
  return (
    <Dialog title="Differences" className="comparison" onClose={onClose} actions={<Button kind="text" autoFocus onClick={onClose}>Close</Button>}>
      <div className="comparison-row comparison-head">
        <div />
        <Title place="First" entry={first} />
        <Title place="Second" entry={second} />
      </div>
      {!sections
        ? <p className="comparison-wait">{error ?? 'Comparing…'}</p>
        : (
          <div className="comparison-list">
            {!different.length
              ? <p className="comparison-note">These two are the same.</p>
              : same.length > 0 && <p className="comparison-note quiet">The same in both: {same.map((section) => section.title.toLowerCase()).join(', ')}.</p>}
            {different.map((section) => (
              <Fragment key={section.title}>
                <h2 className="comparison-title">{section.title}</h2>
                {section.differences.map((difference, at) => (
                  <div key={at} className="comparison-row">
                    <div className="quiet value">{difference.path || section.title}</div>
                    <Value place="First" value={difference.first} />
                    <Value place="Second" value={difference.second} />
                  </div>
                ))}
                {!section.isComplete && <p className="comparison-more">There are more differences. Only the first {maxDifferences} are shown.</p>}
              </Fragment>
            ))}
          </div>
        )}
    </Dialog>
  );
}

function Title({ place, entry }: { place: string; entry: Entry }) {
  const details = [formatTime(entry.sentAt), model.sourceOf(entry)?.name, entry.result.details].filter(Boolean).join(', ');
  return (
    <div>
      <p className="strong value">{place}: {entry.title}</p>
      <p className="small value">{details}</p>
    </div>
  );
}

/** `place` is said only when the values are below each other. */
const Value = ({ place, value }: { place: string; value: string | null }) => (
  <div>
    <span className="small place">{place}: </span>
    {value === null ? <span className="warning">Not there</span> : <span className="mono value">{value || '(empty)'}</span>}
  </div>
);
