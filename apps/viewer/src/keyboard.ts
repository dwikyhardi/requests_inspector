const textTypes = new Set(['text', 'search', 'number', 'url', 'password', 'email', 'tel']);
/** The keys write text now. */
export const isTyping = (target: EventTarget | null) =>
  target instanceof HTMLTextAreaElement || target instanceof HTMLSelectElement || (target instanceof HTMLInputElement && textTypes.has(target.type));

/** A dialog or a menu has the keys now, or something else used this one already. */
export const isTaken = (event: KeyboardEvent) =>
  event.defaultPrevented || event.isComposing || document.querySelector('dialog[open], .menu') !== null;

/** A key without Ctrl, ⌘ or Alt that is not for a text box. */
export const isPlain = (event: KeyboardEvent) => !event.metaKey && !event.ctrlKey && !event.altKey && !isTyping(event.target);
