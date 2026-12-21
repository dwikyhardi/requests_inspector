import { Button, Dialog, show } from './controls.tsx';
import './dialogs.css';

const shortcuts = [
  ['↑  ↓', 'Move through the list, or to another row of the timeline'],
  ['←  →', 'Move in time on the timeline'],
  ['Page up, Page down', 'Move by ten'],
  ['Home, End', 'Go to the first or the last'],
  ['/  or  Ctrl/⌘ F', 'Search'],
  ['T', 'Change between list and timeline'],
  ['C', 'Copy as cURL'],
  ['P', 'Pause or continue'],
  ['Ctrl/⌘ K', 'Clear'],
  ['Esc', 'Leave the search, close the details'],
  ['?', 'Show these shortcuts'],
];

export async function showShortcuts(): Promise<void> {
  await show((close) => (
    <Dialog
      title="Keyboard shortcuts" onClose={close}
      actions={<>
        {/* The build of the page writes this file next to it. */}
        <a className="button text" href="/licenses.txt" target="_blank" rel="noopener noreferrer">Licenses</a>
        <Button kind="text" autoFocus onClick={() => close()}>Close</Button>
      </>}
    >
      <table className="shortcuts">
        <tbody>
          {shortcuts.map(([keys, action]) => <tr key={keys}><th scope="row">{keys}</th><td>{action}</td></tr>)}
        </tbody>
      </table>
    </Dialog>
  ));
}
