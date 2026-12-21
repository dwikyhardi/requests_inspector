import type { ReactNode } from 'react';
import { Button, Dialog, show } from './controls.tsx';
import { urlOf } from './format.ts';

/** Asks before something that can not be taken back. */
const ask = async (title: string, action: string, content: ReactNode) =>
  (await show<boolean>((close) => (
    <Dialog
      title={title} className="question" onClose={close}
      actions={<>
        {/* Enter must never confirm by accident. */}
        <Button kind="text" autoFocus onClick={() => close(false)}>Cancel</Button>
        <Button kind="primary" onClick={() => close(true)}>{action}</Button>
      </>}
    >{content}</Dialog>
  ))) ?? false;

/** Sending again can repeat a real action, so it always asks first. */
export const confirmSendAgain = ({ method, address, phone }: { method: string; address: string; phone: string }) =>
  ask('Send this request again?', 'Send again', (
    <div className="stack">
      {/* The browser writes characters that change the direction of text as %E2%80%AE. */}
      <p className="mono value">{method} {urlOf(address)?.href ?? address}</p>
      <p><span className="value">{phone}</span> sends it to the real server. That can repeat a real action, such as a payment or a message.</p>
    </div>
  ));

/** `what` is in the middle of a sentence, such as "this request". */
export const confirmSave = (what: string) =>
  ask('This file may contain secrets', 'Save file', (
    <p>
      It will hold {what} as readable text, with everything the app sent and received: passwords, tokens and personal data
      that the app did not mask. Keep the file private and delete it when you no longer need it.
    </p>
  ));
