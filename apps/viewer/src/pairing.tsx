import { Button, Dialog, show, useEverySecond } from './controls.tsx';
import { timeUntil } from './format.ts';
import { model, useModel } from './store.ts';
import './dialogs.css';

/** The address, code and QR code a phone needs. */
export function PairingPanel() {
  const pairing = useModel((model) => model.pairing);
  useEverySecond();
  if (!pairing) return null;
  const isOpen = pairing.isOpen && pairing.expiresAt > Date.now();
  return (
    <div className="pairing">
      <div className="pairing-text">
        <p>
          In the app on the phone, open the inspector, choose "Show on a computer" and type the address and the code. The phone must be in
          the same network as this computer.
        </p>
        <h2 className="pairing-label">Address</h2>
        {pairing.addresses.map((address) => <p key={address} className="pairing-value">{address}</p>)}
        {!pairing.addresses.length && <p>This computer is not in a network.</p>}
        <h2 className="pairing-label">Code</h2>
        {isOpen
          ? <><p className="pairing-value">{pairing.code}</p><p>Works for {timeUntil(pairing.expiresAt)}</p></>
          : <p className="error">{pairing.isLocked ? 'Too many wrong codes were tried.' : 'The code has expired.'}</p>}
        <Button className="pairing-new" onClick={() => model.newCode()}>New code</Button>
        {pairing.known.length > 0 && (
          <>
            <h2 className="pairing-label">Phones that need no code</h2>
            {pairing.known.map((phone) => (
              <div key={phone.id} className="pairing-phone">
                <span className="grow value">{phone.isConnected ? `${phone.name} (connected)` : phone.name}</span>
                <Button kind="text" aria-label={`Forget ${phone.name}`} onClick={() => model.forgetPhone(phone.id)}>Forget</Button>
              </div>
            ))}
            <p className="small">On the phone, "Reconnect" is enough. The address and the name can be changed there too.</p>
          </>
        )}
      </div>
      {isOpen && pairing.qr.length > 0 && (
        <div className="pairing-qr">
          <Qr rows={pairing.qr} />
          <p>Opens the app and fills this in, when the developer set up the link.</p>
        </div>
      )}
    </div>
  );
}

/** Dark on white with a border of four, also in the dark page: scanners need it. */
function Qr({ rows }: { rows: string[] }) {
  const size = rows.length + 8;
  // One square for each run of dark modules in a row.
  const path = rows.flatMap((row, y) => [...row.matchAll(/1+/g)].map((run) => `M${run.index + 4} ${y + 4}h${run[0].length}v1h-${run[0].length}z`)).join('');
  return (
    <svg className="qr" viewBox={`0 0 ${size} ${size}`} role="img" aria-label="QR code with the address and the code" shapeRendering="crispEdges">
      <rect width={size} height={size} fill="#fff" />
      <path d={path} fill="#000" />
    </svg>
  );
}

export async function showPairing(): Promise<void> {
  await show((close) => (
    <Dialog title="Connect a phone" onClose={close} actions={<Button kind="text" onClick={() => close()}>Close</Button>}>
      <PairingPanel />
    </Dialog>
  ));
}
