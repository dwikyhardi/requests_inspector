import { useEffect, useMemo, useState } from 'react';
import { confirmSendAgain } from './ask.tsx';
import { Button, Dialog, Select, show, showMessage, TextArea, TextField, useEverySecond } from './controls.tsx';
import { addressOf } from './dart.ts';
import { timeUntil } from './format.ts';
import { editorParts, editsOf, oneLine } from './forms.ts';
import { editableMethods, PausedEntry, type Entry } from './model.ts';
import { useIsOpen } from './rules-dialog.tsx';
import { model, useModel } from './store.ts';
import './dialogs.css';

/**
 * Edits a paused request or response, or a request to send again. `parts` come from `model.loadParts`.
 * Only the parts that changed go to the phone, which keeps every masked value that was left alone.
 */
export async function showEditor(entry: Entry, parts: string[]): Promise<void> {
  await show((close) => <Editor entry={entry} parts={parts} onClose={close} />);
}

function Editor({ entry, parts, onClose }: { entry: Entry; parts: string[]; onClose: () => void }) {
  const paused = entry instanceof PausedEntry ? entry : null;
  const isResponse = paused?.isResponse ?? false;
  const fields = useMemo(() => editorParts(entry, parts), [entry, parts]);
  const [texts, setTexts] = useState(() => fields.map((part) => part.before));
  const [errors, setErrors] = useState<(string | null)[]>([]);
  const [method, setMethod] = useState(entry.method);
  const [url, setUrl] = useState(entry.url);
  const [status, setStatus] = useState(`${entry.status ?? ''}`);
  const [error, setError] = useState<string | null>(null);
  const [isSending, setIsSending] = useState(false);
  const current = useModel((model) => paused && (model.paused.find((other) => other.key === paused.key) ?? null));
  const isGone = paused !== null && current === null && !isSending;
  const isOpen = useIsOpen();

  useEffect(() => { if (paused) model.hold(paused); }, []);

  const send = async () => {
    const result = editsOf(entry, fields, { texts, method, url, status });
    setErrors(result.errors);
    setError(result.error);
    const { edits } = result;
    if (!edits) return;
    let answer: Promise<string | null>;
    if (paused) {
      answer = model.resume(paused, edits);
    } else {
      const address = addressOf(url.trim(), edits.queryParameters ?? parts[1]!);
      if (!(await confirmSendAgain({ method, address, phone: model.sourceOf(entry)?.name ?? 'The phone' })) || !isOpen.current) return;
      answer = model.sendAgain(entry, edits);
    }
    setIsSending(true);
    const problem = await answer;
    if (!isOpen.current) return void (problem && showMessage(problem));
    if (problem === null) return onClose();
    setIsSending(false);
    setError(problem);
  };

  return (
    <Dialog
      title={!paused ? 'Edit and send again' : isResponse ? 'Edit the response' : 'Edit the request'}
      width={808} keepsOpen className="form-dialog" onClose={onClose}
      actions={<>
        <Button kind="text" onClick={onClose}>{!paused || isGone ? 'Close' : 'Back'}</Button>
        <Button kind="primary" disabled={isGone || isSending} onClick={() => void send()}>{!paused ? 'Send again…' : 'Continue with changes'}</Button>
      </>}
    >
      <div className="stack">
        {current && <Countdown until={current.expiresAt} />}
        {isGone && <p className="error">This one already continued, so it can not be changed any more.</p>}
        <p>A masked value such as *** that you leave alone keeps its real value on the phone.</p>
        {isResponse
          ? <TextField label="Status" value={status} onText={setStatus} />
          : (
            <div className="field-pair">
              <Select label="Method" value={method} options={[...new Set([...editableMethods, entry.method])].map((method) => [method, method] as const)} onText={setMethod} />
              <TextArea label="Address without query parameters" className="mono address-area" value={url} disabled={entry.isUrlCut}
                help={entry.isUrlCut ? 'Too long to edit here. It is sent unchanged.' : undefined} onText={(text) => setUrl(oneLine(text))} />
            </div>
          )}
        {fields.map((part, at) => part.note
          ? <p key={part.name}>{part.note}</p>
          : (
            <TextArea
              key={part.name} className="mono editor-part" label={`${part.label} (${part.isText ? 'text' : 'JSON'})`} error={errors[at]} value={texts[at]}
              onText={(text) => setTexts((texts) => texts.with(at, text))}
            />
          ))}
        {error && <p className="error">{error}</p>}
      </div>
    </Dialog>
  );
}

function Countdown({ until }: { until: number }) {
  useEverySecond();
  return <p>Continues unchanged in {timeUntil(until)}</p>;
}
