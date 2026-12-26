import { useEffect, useMemo, useRef, useState } from 'react';
import { confirmSave } from './ask.tsx';
import { Button, Check, Dialog, MenuButton, MenuItem, Select, show, showMessage, Switch, TextArea, TextField } from './controls.tsx';
import { formatBytes } from './format.ts';
import { fieldsOf, foundNamesOf, isBodyTooLarge, matchCountOf, oneLine, ruleOf, speeds, type RuleFields } from './forms.ts';
import { editableMethods, toggled, whyNotControl, type Entry, type Source } from './model.ts';
import { readRules, Rule, ruleTypes, wholeOf, writeRules, type RuleType } from './rules.ts';
import { model, useModel } from './store.ts';
import './dialogs.css';

/** Everything the person made to change the requests of one phone. */
export async function showRules(source: Source): Promise<void> {
  await show((close) => <RulesDialog source={source} onClose={close} />);
}

/** Turns the rules of `source` off, or `only` these, and says when that did not work. */
export async function turnOffRules(source: Source, only?: ReadonlySet<string>): Promise<void> {
  const current = model.sourceWithId(source.id) ?? source;
  const error = await model.setRules(current, current.rules, only ? new Set([...current.activeIds].filter((id) => !only.has(id))) : new Set());
  if (error) showMessage(error);
}

/** Opens the editor for requests like `entry`. An earlier rule for exactly the same requests is changed instead of making a second one. */
export async function showRuleFor(entry: Entry, parts: string[], type: RuleType): Promise<void> {
  const source = model.sourceOf(entry)!;
  const whole = wholeOf(entry, parts);
  if (!whole) return showMessage('The name of this GraphQL operation is too long to make a change from the request.');
  const rule = Rule.from(type, whole, parts);
  const earlier = source.rules.find((other) => other.type === type && other.hasSameMatch(rule));
  await showEditor(source, earlier ?? rule, true, whole);
}

/** `turnsOn`: saving also turns the rule on. Otherwise it stays as it is. `example` is the request it is made from. */
const showEditor = (source: Source, rule: Rule, turnsOn: boolean, example?: Entry) =>
  show((close) => <RuleEditor source={source} rule={rule} turnsOn={turnsOn} example={example} onClose={close} />);

/** The phone as it is now, also after it changed while a dialog is open. Null when it is gone. */
const useSource = (source: Source) => useModel((model) => model.sourceWithId(source.id));

/** Whether the dialog is still open after waiting. */
export function useIsOpen() {
  const isOpen = useRef(true);
  useEffect(() => {
    isOpen.current = true;
    return () => void (isOpen.current = false);
  }, []);
  return isOpen;
}

function RulesDialog({ source: first, onClose }: { source: Source; onClose: () => void }) {
  const live = useSource(first);
  const source = live ?? first;
  const [error, setError] = useState<string | null>(null);
  const [isBusy, setIsBusy] = useState(false);
  const isOpen = useIsOpen();
  const { rules, activeIds } = source;
  const whyNot = live ? whyNotControl(live) : `${first.name} is no longer connected.`;
  const canChange = whyNot === null && !isBusy;

  const set = async (rules: readonly Rule[], active?: ReadonlySet<string>) => {
    setIsBusy(true);
    setError(null);
    const current = model.sourceWithId(first.id) ?? source;
    const problem = await model.setRules(current, rules, active ?? current.activeIds);
    if (!isOpen.current) return void (problem && showMessage(problem));
    setIsBusy(false);
    setError(problem);
  };
  const move = (from: number, to: number) => {
    const moved = [...rules];
    moved.splice(to, 0, ...moved.splice(from, 1));
    void set(moved);
  };
  const save = async () => {
    if (await confirmSave(rules.length === 1 ? 'this change and its response' : `these ${rules.length} changes and their responses`)) model.saveFile('changes.json', writeRules(rules));
  };
  const load = async () => {
    try {
      const text = await model.openText();
      if (text === null || !isOpen.current) return;
      // What comes from a file starts switched off.
      await set([...(model.sourceWithId(first.id) ?? source).rules, ...readRules(text)]);
    } catch (problem) {
      if (isOpen.current) setError((problem as Error).message);
    }
  };

  return (
    <Dialog
      title={<>Changes on <span className="value">{source.name}</span></>} width={688} onClose={onClose}
      actions={<>
        <MenuButton label="Add" tip="Add" disabled={!canChange}>
          {(Object.keys(ruleTypes) as RuleType[]).map((type) => <MenuItem key={type} onClick={() => void showEditor(source, Rule.from(type), true)}>{ruleTypes[type].title}</MenuItem>)}
        </MenuButton>
        <MenuButton tip="Files">
          <MenuItem disabled={!rules.length} onClick={() => void save()}>Save to a file…</MenuItem>
          <MenuItem disabled={!canChange} onClick={() => void load()}>Load from a file…</MenuItem>
        </MenuButton>
        {activeIds.size > 0 && <Button kind="text" disabled={!canChange} onClick={() => void set(rules, new Set())}>Turn all off</Button>}
        <Button kind="primary" onClick={onClose}>Close</Button>
      </>}
    >
      <p className="quiet">
        {rules.length
          ? 'From top to bottom, the first fake or redirect that fits a request answers it, and the first slowdown that fits slows it down.'
          : 'Nothing is changed. Add something here, or choose “Change” on a request.'}
      </p>
      {rules.length > 0 && (
        <ul className="rule-list">
          {rules.map((rule, index) => {
            const isOn = activeIds.has(rule.id);
            return (
              <li key={rule.id}>
                <Switch aria-label={rule.summary} checked={isOn} disabled={!canChange} onCheck={() => void set(rules, toggled(activeIds, rule.id))} />
                <span className={`grow value rule-summary ${isOn ? '' : 'quiet'}`}>{rule.summary}</span>
                <MenuButton icon="moreVertical" tip={`More for “${rule.summary}”`} disabled={!canChange}>
                  <MenuItem onClick={() => void showEditor(source, rule, false)}>Edit…</MenuItem>
                  <MenuItem disabled={index === 0} onClick={() => move(index, index - 1)}>Move up</MenuItem>
                  <MenuItem disabled={index === rules.length - 1} onClick={() => move(index, index + 1)}>Move down</MenuItem>
                  <MenuItem onClick={() => void set(rules.filter((other) => other !== rule))}>Remove</MenuItem>
                </MenuButton>
              </li>
            );
          })}
        </ul>
      )}
      {(whyNot ?? error) && <p className="warning rules-problem">{whyNot ?? error}</p>}
    </Dialog>
  );
}

interface EditorProps { source: Source; rule: Rule; turnsOn: boolean; example?: Entry | undefined; onClose: () => void }

function RuleEditor({ source: first, rule, turnsOn, example, onClose }: EditorProps) {
  const source = useSource(first) ?? first;
  const [fields, setFields] = useState(() => fieldsOf(rule));
  const [error, setError] = useState<string | null>(null);
  const [isSaving, setIsSaving] = useState(false);
  const isOpen = useIsOpen();
  const change = (change: Partial<RuleFields>) => setFields((fields) => ({ ...fields, ...change }));

  const save = async () => {
    let saved: Rule;
    try {
      saved = ruleOf(rule, fields);
    } catch (problem) {
      return setError((problem as Error).message);
    }
    const current = model.sourceWithId(first.id) ?? source;
    const rules = [...current.rules];
    const index = rules.findIndex((other) => other.id === saved.id);
    // Before older ones, or it could seem not to work.
    if (index < 0) rules.unshift(saved);
    else rules[index] = saved;
    setIsSaving(true);
    setError(null);
    const problem = await model.setRules(current, rules, turnsOn ? new Set([...current.activeIds, saved.id]) : current.activeIds);
    if (!isOpen.current) return void (problem && showMessage(problem));
    if (problem === null) return onClose();
    setIsSaving(false);
    setError(problem);
  };

  const methods = [...new Set([...editableMethods, ...(rule.match.method ? [rule.match.method] : [])])];
  const Fields = { fake: FakeFields, redirect: RedirectFields, slow: SlowFields }[rule.type];
  return (
    <Dialog
      title={<><span className="value">{source.name}</span>: {ruleTypes[rule.type].title}</>} width={728} keepsOpen className="form-dialog" onClose={onClose}
      actions={<>
        <Button kind="text" onClick={onClose}>Cancel</Button>
        <Button kind="primary" disabled={isSaving} onClick={() => void save()}>{turnsOn ? 'Turn on' : 'Save'}</Button>
      </>}
    >
      <div className="dialog-form">
        <h2 className="strong">For these requests</h2>
        <div className="field-pair">
          <Select label="Method" value={fields.method} options={[['', 'All'], ...methods.map((method) => [method, method] as const)]} onText={(method) => change({ method })} />
          <TextArea
            label="Address" className="mono address-area" placeholder="https://example.com/orders/*" help="* stands for any text" value={fields.address}
            onText={(address) => change({ address: oneLine(address) })}
          />
        </div>
        <TextField label="Name of the GraphQL operation (optional)" value={fields.operation} onText={(operation) => change({ operation })} />
        {!fields.operation.trim() && <Check checked={fields.unnamedGraphQL} onCheck={(unnamedGraphQL) => change({ unnamedGraphQL })}>Only GraphQL requests without an operation name</Check>}
        {!fields.operation.trim() && fields.unnamedGraphQL && !source.unnamedGraphQL && (
          <p className="warning">The app on this phone has an older requests_inspector_plus, so there this fits all requests to the address.</p>
        )}
        <MatchCount type={rule.type} method={fields.method} address={fields.address} operation={fields.operation} unnamedGraphQL={fields.unnamedGraphQL} source={first.id} />
        <Fields {...{ rule, fields, change, example, source: first }} />
        {error && <p className="error">{error}</p>}
      </div>
    </Dialog>
  );
}

function MatchCount({ type, method, address, operation, unnamedGraphQL, source }: { type: RuleType; method: string; address: string; operation: string; unnamedGraphQL: boolean; source: string }) {
  const entries = useModel((model) => model.entries);
  const { count, unknown, all, isForAll } = useMemo(() => matchCountOf(type, { method, address, operation, unnamedGraphQL }, entries, source), [type, method, address, operation, unnamedGraphQL, entries, source]);
  return (
    <p className={isForAll || count + unknown === 0 ? 'warning' : 'quiet'}>
      {isForAll ? 'This is for every request of the app.' : `Fits ${count} of the ${all} requests from this phone so far.${unknown ? ` Of ${unknown}, the address is too long to tell.` : ''}`}
    </p>
  );
}

interface FieldsProps { rule: Rule; fields: RuleFields; change: (change: Partial<RuleFields>) => void; example?: Entry | undefined; source: Source }

const digits = (text: string) => text.replace(/\D/g, '').slice(0, 3);
const seconds = (text: string) => text.replace(/[^0-9.,]/g, '');

function FakeFields({ rule, fields, change, example }: FieldsProps) {
  const before = rule.json.body ?? '';
  const isTooLarge = isBodyTooLarge(rule);
  const isHidden = useMemo(() => [isTooLarge ? before : fields.body, fields.headers].some((text) => text.includes('***')), [isTooLarge, before, fields.body, fields.headers]);
  return (
    <>
      <h2 className="strong rule-part">The app gets</h2>
      <div className="field-pair">
        <TextField label="Status" inputMode="numeric" value={fields.status} onText={(text) => change({ status: digits(text) })} />
        <TextField label="After this many seconds (optional)" inputMode="decimal" value={fields.delay} onText={(text) => change({ delay: seconds(text) })} />
      </div>
      <TextArea className="mono rule-headers" label="Headers (JSON)" value={fields.headers} onText={(headers) => change({ headers })} />
      {isTooLarge
        ? <p>Body: {formatBytes(before.length)}, too large to edit here. The app gets it as it was.</p>
        : <TextArea className="mono rule-body" label="Body" value={fields.body} onText={(body) => change({ body })} />}
      {example?.cut.includes('responseBody') && <p className="warning">The real body was too large to be sent here, so write your own.</p>}
      {example?.binary.includes('responseBody') && <p className="warning">The real body is binary data, such as an image. The app would get text, so write your own.</p>}
      {isHidden && (
        <p className="warning">The phone hid some values as ***. The app will get *** for them, so write made-up values where it needs real ones.</p>
      )}
      <p className="quiet">The real server does not get these requests.</p>
    </>
  );
}

/** What another server would get, without values. */
interface Preview { address: string; headers: string[]; removed?: Record<string, string[]> }

function RedirectFields({ rule, fields, change, example, source }: FieldsProps) {
  const computer = useModel((model) => model.pairing?.addresses[0]?.split(':')[0] ?? null);
  const [preview, setPreview] = useState<{ error: string | null; data: Preview | null; fitsNone?: boolean }>({ error: null, data: null });
  const { method, address, operation, unnamedGraphQL, to, removePrefix, allowed, allowUnchecked } = fields;

  useEffect(() => {
    let isCurrent = true;
    const timer = setTimeout(async () => {
      const typed = ruleOf(rule, fields);
      // A request the phone still has, to show what would happen with it.
      const fits = (entry: Entry) => entry.source === source.id && typed.matches(entry) && model.whyNotSend(entry) === null;
      const shown = !to.trim() ? null : example && fits(example) ? example : model.entries.findLast(fits) ?? null;
      const answer = shown ? await model.previewRedirect(shown, typed) : { error: null };
      if (isCurrent) setPreview({ error: answer.error, data: (answer.data as Preview | undefined) ?? null, fitsNone: to.trim() !== '' && !shown });
    }, 300);
    return () => {
      isCurrent = false;
      clearTimeout(timer);
    };
    // Again only when the rule changed, not for each new request.
  }, [method, address, operation, unnamedGraphQL, to, removePrefix, allowed, allowUnchecked]);

  const found = foundNamesOf(allowed, preview.data?.removed ?? {});
  const allow = (name: string, isAllowed: boolean) => change({ allowed: isAllowed ? [...allowed, name] : allowed.filter((other) => other !== name) });
  const { data } = preview;
  return (
    <>
      <h2 className="strong rule-part">They go to</h2>
      <div className="field-pair wide-first">
        <TextField
          label="Server, with or without a path" mono placeholder={`http://${computer ?? '192.168.1.5'}:8080`} value={to}
          help={computer === null ? 'localhost would be the phone itself' : `This computer is ${computer}. localhost would be the phone itself`}
          onText={(to) => change({ to })}
        />
        <TextField label="Leave out this start of the path" mono placeholder="/api/v1" help="Optional" value={removePrefix} onText={(removePrefix) => change({ removePrefix })} />
      </div>
      {preview.error && <p className="warning">{preview.error}</p>}
      {data && (
        <p className="quiet">
          For example <span className="mono value redirect-address">{data.address}</span>
          <span className="value">{data.headers.length ? ` with the headers ${data.headers.join(', ')}.` : ' without any header.'}</span>
        </p>
      )}
      <div>
        <p className="quiet">
          {found.size
            ? 'These can be secrets, so they are left out. Choose what the other server may get:'
            : `Authorization, cookies and everything else that can be a secret are left out. ${data
              ? 'There is nothing like that in the example.'
              : !to.trim() ? 'Type the server to see what that is in a request the app made already.'
                : preview.fitsNone ? 'No request so far can show an example.' : ''}`}
        </p>
        {[...found].map(([name, places]) => (
          <Check key={name} checked={allowed.includes(name)} onCheck={(isAllowed) => allow(name, isAllowed)}>
            <span className="value">{places.length ? `${name} (${places.join(', ')})` : name}</span>
          </Check>
        ))}
        <Check checked={allowUnchecked} onCheck={(allowUnchecked) => change({ allowUnchecked })}>Also send files and bodies that can not be checked for secrets</Check>
      </div>
    </>
  );
}

function SlowFields({ fields, change }: FieldsProps) {
  const { kilobits, offline } = fields;
  const options = [...speeds, ...(speeds.some(([value]) => value === kilobits) ? [] : [[kilobits, `${kilobits} kbit/s`] as const])];
  return (
    <>
      <h2 className="strong rule-part">They get slower</h2>
      <div className="field-pair middle-first">
        <TextField label="Extra seconds" disabled={offline} inputMode="decimal" value={fields.delay} onText={(text) => change({ delay: seconds(text) })} />
        <Select
          label="Speed" disabled={offline} value={`${kilobits ?? ''}`} options={options.map(([value, text]) => [`${value ?? ''}`, text] as const)}
          onText={(value) => change({ kilobits: value ? Number(value) : null })}
        />
      </div>
      <TextField
        label="How many of 100 requests fail, by chance (optional)" disabled={offline} inputMode="numeric" value={fields.failures}
        onText={(text) => change({ failures: digits(text) })}
      />
      <Check checked={offline} onCheck={(offline) => change({ offline })}>Offline: every one of them fails at once</Check>
      <p className="quiet">This is only close to a real slow network: the app itself waits before and after each request.</p>
    </>
  );
}
