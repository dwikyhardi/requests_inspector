import { useState } from 'react';
import { Button, Dialog, Select, show, showMessage, Switch, TextField } from './controls.tsx';
import { integerOf } from './forms.ts';
import { editableMethods, type Source } from './model.ts';
import { useIsOpen } from './rules-dialog.tsx';
import { model } from './store.ts';
import './dialogs.css';

/** Chooses what one phone pauses, like the Stopper on the phone itself. */
export async function showStopper(source: Source): Promise<void> {
  await show((close) => <Stopper source={source} onClose={close} />);
}

function Stopper({ source, onClose }: { source: Source; onClose: () => void }) {
  const { pause } = source;
  const [requests, setRequests] = useState(pause.requests === true);
  const [responses, setResponses] = useState(pause.responses === true);
  const [method, setMethod] = useState(pause.method ?? '');
  const [url, setUrl] = useState(pause.url ?? '');
  const [status, setStatus] = useState(`${pause.status ?? ''}`);

  const [error, setError] = useState<string | null>(null);
  const isOpen = useIsOpen();

  const apply = async () => {
    const problem = await model.setPause(source, { requests, responses, method: method || null, url: url.trim(), status: integerOf(status) });
    if (problem === null) onClose();
    else if (isOpen.current) setError(problem);
    else showMessage(problem);
  };
  return (
    <Dialog
      title={<>Pause and edit on <span className="value">{source.name}</span></>} width={488} className="form-dialog" onClose={onClose}
      actions={<>
        <Button kind="text" onClick={onClose}>Cancel</Button>
        <Button kind="primary" onClick={() => void apply()}>Apply</Button>
      </>}
    >
      <div className="dialog-form">
        <p>A paused request waits for you. After one minute without an answer it continues unchanged. Nothing is paused while no page of the viewer is open.</p>
        <div className="switch-list">
          <Switch checked={requests} onCheck={setRequests}>Pause requests before they are sent</Switch>
          <Switch checked={responses} onCheck={setResponses}>Pause responses before the app gets them</Switch>
        </div>
        <TextField label="Only when the address contains (optional)" value={url} onText={setUrl} />
        <div className="field-pair halves">
          <Select label="Method of requests" value={method} options={[['', 'All'], ...editableMethods.map((method) => [method, method] as const)]} onText={setMethod} />
          <TextField
            label="Status of responses" placeholder="All" inputMode="numeric" value={status}
            onText={(text) => setStatus(text.replace(/\D/g, '').slice(0, 3))}
          />
        </div>
        {error && <p className="error">{error}</p>}
      </div>
    </Dialog>
  );
}
