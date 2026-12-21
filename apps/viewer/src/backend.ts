/** The viewer command, as the page sees it. Tests use their own. */
export interface Backend {
  /** Connects, and keeps trying when the connection ends. */
  listen(onMessage: (text: string) => void, onConnection: (isConnected: boolean) => void): void;
  send(message: string): void;
  /** The address of `/api/[path]`. */
  url(path: string): string;
  /** The body of `/api/[path]`. Throws when it does not exist. */
  get(path: string): Promise<string>;
  /** Saves everything the viewer holds as a file. */
  saveSession(): void;
  /** Lets the person choose a session file and opens it. Returns an error. */
  openSession(): Promise<string | null>;
  saveFile(name: string, content: string | Blob): void;
  /** Lets the person choose a text file. Returns what is in it, or null. */
  openText(): Promise<string | null>;
  /** Which domains the person pinned or hid, kept by the browser. */
  loadSettings(): string | null;
  saveSettings(settings: string): void;
}

const settingsKey = 'requests_inspector_viewer';

export class WebBackend implements Backend {
  #key = new URLSearchParams(location.search).get('key') ?? '';
  #socket: WebSocket | null = null;

  url(path: string) { return `${location.origin}/api/${path}?key=${encodeURIComponent(this.#key)}`; }

  listen(onMessage: (text: string) => void, onConnection: (isConnected: boolean) => void) {
    const socket = new WebSocket(this.url('live').replace(/^http/, 'ws'));
    socket.onopen = () => {
      this.#socket = socket;
      onConnection(true);
    };
    socket.onmessage = (event) => onMessage(event.data);
    socket.onclose = () => {
      this.#socket = null;
      onConnection(false);
      setTimeout(() => this.listen(onMessage, onConnection), 2000);
    };
  }

  send(message: string) { this.#socket?.send(message); }

  async get(path: string) {
    const response = await fetch(this.url(path));
    if (!response.ok) throw new Error(`Status ${response.status}`);
    return response.text();
  }

  saveSession() { download(this.url('session'), ''); }

  async openSession() {
    const file = await choose('.session');
    if (!file) return null;
    try {
      const response = await fetch(this.url('session'), { method: 'POST', body: file });
      return response.ok ? null : (await response.json()).message as string;
    } catch {
      return 'The viewer could not open this file.';
    }
  }

  saveFile(name: string, content: string | Blob) {
    const url = URL.createObjectURL(content instanceof Blob ? content : new Blob([content]));
    download(url, name);
    setTimeout(() => URL.revokeObjectURL(url), 60_000);
  }

  async openText() { return (await choose('.json'))?.text() ?? null; }

  loadSettings() { return localStorage.getItem(settingsKey); }
  saveSettings(settings: string) { localStorage.setItem(settingsKey, settings); }
}

/** Only for addresses made by this page, never for captured ones. */
function download(url: string, name: string) {
  const link = document.createElement('a');
  link.href = url;
  link.download = name;
  link.click();
}

function choose(accept: string): Promise<File | null> {
  const input = document.createElement('input');
  input.type = 'file';
  input.accept = accept;
  return new Promise((resolve) => {
    input.onchange = () => resolve(input.files?.[0] ?? null);
    input.oncancel = () => resolve(null);
    input.click();
  });
}
