import { Component, useEffect, useId, useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react';
import type { ComponentProps, KeyboardEvent, PointerEvent, ReactNode } from 'react';

// Icons ---------------------------------------------------------------------------------------------

// Material icons, Apache License 2.0.
const icons = {
  dropDown: 'M7 10l5 5 5-5z',
  more: 'M6 10c-1.1 0-2 .9-2 2s.9 2 2 2 2-.9 2-2-.9-2-2-2zm12 0c-1.1 0-2 .9-2 2s.9 2 2 2 2-.9 2-2-.9-2-2-2zm-6 0c-1.1 0-2 .9-2 2s.9 2 2 2 2-.9 2-2-.9-2-2-2z',
  moreVertical: 'M12 8c1.1 0 2-.9 2-2s-.9-2-2-2-2 .9-2 2 .9 2 2 2zm0 2c-1.1 0-2 .9-2 2s.9 2 2 2 2-.9 2-2-.9-2-2-2zm0 6c-1.1 0-2 .9-2 2s.9 2 2 2 2-.9 2-2-.9-2-2-2z',
  search: 'M15.5 14h-.79l-.28-.27A6.47 6.47 0 0 0 16 9.5 6.5 6.5 0 1 0 9.5 16c1.61 0 3.09-.59 4.23-1.57l.27.28v.79l5 4.99L20.49 19l-4.99-5zm-6 0C7.01 14 5 11.99 5 9.5S7.01 5 9.5 5 14 7.01 14 9.5 11.99 14 9.5 14z',
  close: 'M19 6.41L17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z',
  up: 'M7.41 15.41L12 10.83l4.59 4.58L18 14l-6-6-6 6z',
  down: 'M7.41 8.59L12 13.17l4.59-4.58L18 10l-6 6-6-6z',
  right: 'M10 6L8.59 7.41 13.17 12l-4.58 4.59L10 18l6-6z',
  unfoldMore: 'M12 5.83L15.17 9l1.41-1.41L12 3 7.41 7.59 8.83 9zM12 18.17L8.83 15l-1.41 1.41L12 21l4.59-4.59L15.17 15z',
  unfoldLess: 'M7.41 18.59L8.83 20 12 16.83 15.17 20l1.41-1.41L12 14zM16.59 5.41L15.17 4 12 7.17 8.83 4 7.41 5.41 12 10z',
  check: 'M9 16.17L4.83 12l-1.42 1.41L9 19 21 7l-1.41-1.41z',
};
export type IconName = keyof typeof icons;
export const Icon = ({ name }: { name: IconName }) => <svg className="icon-image" viewBox="0 0 24 24" aria-hidden="true"><path d={icons[name]} /></svg>;

// Buttons -------------------------------------------------------------------------------------------

type ButtonProps = ComponentProps<'button'> & { kind?: 'primary' | 'text' };
export const Button = ({ kind, className = '', ...props }: ButtonProps) => <button type="button" className={`button ${kind ?? ''} ${className}`} {...props} />;

/** A button with only a picture. `tip` is also its name for a screen reader. */
export const IconButton = ({ icon, tip, className = '', ...props }: Omit<ButtonProps, 'kind'> & { icon: IconName; tip: string }) => (
  <button type="button" className={`button icon ${className}`} aria-label={tip} data-tip={tip} {...props}><Icon name={icon} /></button>
);

// Fields --------------------------------------------------------------------------------------------

interface FieldProps { label?: string; error?: string | null; help?: string; mono?: boolean }
function Field({ label, error, help, id, children }: FieldProps & { id: string; children: ReactNode }) {
  return (
    <label className={`field ${label ? 'labelled' : ''} ${error ? 'invalid' : ''}`}>
      {children}
      {label && <span className="label one-line">{label}</span>}
      {(error || help) && <span className="below" id={`${id}-below`} role={error ? 'alert' : undefined}>{error || help}</span>}
    </label>
  );
}
const fieldProps = ({ error, help, mono }: FieldProps, id: string) => ({
  className: mono ? 'mono' : undefined,
  'aria-invalid': error ? true : undefined,
  'aria-describedby': error || help ? `${id}-below` : undefined,
});

/** A text box. What is in `value` comes from the caller, as in every field here. */
export function TextField({ label, error, help, mono, placeholder = ' ', onText, ...props }: ComponentProps<'input'> & FieldProps & { onText: (text: string) => void }) {
  const id = useId();
  return (
    <Field {...{ label, error, help, id }}>
      <input type="text" autoComplete="off" spellCheck={false} placeholder={placeholder} onChange={(event) => onText(event.target.value)} {...fieldProps({ error, help, mono }, id)} {...props} />
    </Field>
  );
}

/** Grows with its text up to a limit. The person can make it larger. */
export function TextArea({ label, error, help, mono = true, onText, ...props }: ComponentProps<'textarea'> & FieldProps & { onText: (text: string) => void }) {
  const id = useId();
  return (
    <Field {...{ label, error, help, id }}>
      <textarea autoComplete="off" spellCheck={false} placeholder=" " onChange={(event) => onText(event.target.value)} {...fieldProps({ error, help, mono }, id)} {...props} />
    </Field>
  );
}

/** `options` is the value and the text of each choice. */
export function Select({ label, error, help, options, onText, ...props }: ComponentProps<'select'> & FieldProps & { options: readonly (readonly [value: string, text: string])[]; onText: (value: string) => void }) {
  const id = useId();
  return (
    <Field {...{ label, error, help, id }}>
      <select onChange={(event) => onText(event.target.value)} {...fieldProps({ error, help }, id)} {...props}>
        {options.map(([value, text]) => <option key={value} value={value}>{text}</option>)}
      </select>
      <Icon name="dropDown" />
    </Field>
  );
}

type CheckProps = Omit<ComponentProps<'input'>, 'onChange'> & { onCheck: (isChecked: boolean) => void };
export const Check = ({ onCheck, children, ...props }: CheckProps) => (
  <label className="check"><input type="checkbox" onChange={(event) => onCheck(event.target.checked)} {...props} />{children && <span>{children}</span>}</label>
);
/** Without `children` it needs an `aria-label`. */
export const Switch = (props: CheckProps) => <Check role="switch" className="switch" {...props} />;

// Menus ---------------------------------------------------------------------------------------------

const itemsOf = (menu: HTMLElement) => [...menu.querySelectorAll<HTMLElement>('.menu-item:enabled')];

/** A button that opens a menu. Without a `label` it shows only `icon`. `children` are drawn only while it is open. */
export function MenuButton({ label, icon = 'more', tip, children, onOpen, ...props }: Omit<ButtonProps, 'kind'> & { label?: string; icon?: IconName; tip: string; onOpen?: (isOpen: boolean) => void }) {
  const button = useRef<HTMLButtonElement>(null);
  const menu = useRef<HTMLDivElement>(null);
  const [isOpen, setIsOpen] = useState(false);

  useLayoutEffect(() => {
    if (!isOpen) return;
    const place = () => {
      const at = button.current!.getBoundingClientRect();
      const below = innerHeight - at.bottom - 14, above = at.top - 14;
      const isBelow = below >= above || menu.current!.scrollHeight <= below;
      const style = menu.current!.style;
      style.maxHeight = `${isBelow ? below : above}px`;
      style.left = `${Math.max(8, Math.min(at.left, innerWidth - menu.current!.offsetWidth - 8))}px`;
      style.top = isBelow ? `${at.bottom + 6}px` : `${at.top - 6 - menu.current!.offsetHeight}px`;
    };
    const close = () => setIsOpen(false);
    // It would stay behind when the button moves away.
    const onScroll = (event: Event) => (event.target as Node).contains(button.current) && close();
    menu.current!.showPopover();
    place();
    menu.current!.focus();
    addEventListener('resize', close);
    addEventListener('scroll', onScroll, true);
    return () => {
      removeEventListener('resize', close);
      removeEventListener('scroll', onScroll, true);
    };
  }, [isOpen]);

  const close = () => {
    setIsOpen(false);
    button.current?.focus();
  };
  const onKeyDown = (event: KeyboardEvent) => {
    const items = itemsOf(menu.current!);
    const at = items.indexOf(document.activeElement as HTMLElement);
    const to = { ArrowDown: at + 1, ArrowUp: at < 0 ? -1 : at - 1, Home: 0, End: -1 }[event.key];
    if (to !== undefined) items.at(to % items.length)?.focus();
    else if (event.key === 'Escape' || event.key === 'Tab') close();
    else return;
    event.preventDefault();
    event.stopPropagation();
  };

  const shared = {
    ref: button, 'aria-haspopup': 'menu' as const, 'aria-expanded': isOpen,
    // The menu closes itself when the pointer goes down outside. Then the click must not open it again.
    onPointerDown: (event: PointerEvent) => { event.currentTarget.setAttribute('data-was-open', `${isOpen}`); },
    onClick: () => {
      const wasOpen = button.current!.getAttribute('data-was-open') === 'true';
      button.current!.removeAttribute('data-was-open');
      setIsOpen(!wasOpen && !isOpen);
    },
    ...props,
  };
  return (
    <>
      {label === undefined ? <IconButton icon={icon} tip={tip} {...shared} /> : <Button {...shared}>{label}<Icon name="dropDown" /></Button>}
      {isOpen && (
        <div
          ref={menu} popover="auto" role="menu" aria-label={tip} tabIndex={-1} className="menu" onKeyDown={onKeyDown}
          onToggle={(event) => { onOpen?.(event.newState === 'open'); if (event.newState === 'closed') setIsOpen(false); }}
          onClick={(event) => { if ((event.target as Element).closest('.menu-item:enabled:not([data-stays-open])')) close(); }}
        >{children}</div>
      )}
    </>
  );
}
/** A click closes the menu, unless `staysOpen`. */
export const MenuItem = ({ staysOpen, ...props }: ComponentProps<'button'> & { staysOpen?: boolean }) => (
  <button type="button" role="menuitem" tabIndex={-1} className="menu-item" data-stays-open={staysOpen || undefined} {...props} />
);
export const MenuCheck = ({ isChecked, children, ...props }: ComponentProps<'button'> & { isChecked: boolean }) => (
  <MenuItem role="menuitemcheckbox" aria-checked={isChecked} staysOpen {...props}><span className="box">{isChecked && <Icon name="check" />}</span>{children}</MenuItem>
);
export const MenuTitle = ({ children }: { children: ReactNode }) => <div className="menu-title">{children}</div>;
export const MenuNote = ({ children }: { children: ReactNode }) => <div className="menu-note">{children}</div>;
export const MenuLine = () => <hr className="menu-line" />;

// Two panes -----------------------------------------------------------------------------------------

const handleStep = 16;

/** Two panes with a line between them that can be dragged, or moved with the arrow keys. `first` has all the room without `second`. */
export function SplitView({ isColumn = false, initialSize, minimum = 120, label, first, second }: {
  isColumn?: boolean; initialSize: number; minimum?: number; label: string; first: ReactNode; second: ReactNode;
}) {
  const split = useRef<HTMLDivElement>(null);
  const drag = useRef<{ at: number; size: number } | null>(null);
  const [size, setSize] = useState(initialSize);
  const [room, setRoom] = useState(Infinity);

  useLayoutEffect(() => {
    const measure = () => setRoom(isColumn ? split.current!.clientHeight : split.current!.clientWidth);
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(split.current!);
    return () => observer.disconnect();
  }, [isColumn]);

  const least = Math.min(minimum, room / 2);
  const fit = (wanted: number) => Math.min(room - least, Math.max(least, wanted));
  const shown = fit(size);
  const place = (event: PointerEvent) => (isColumn ? event.clientY : event.clientX);
  const steps: Record<string, number> = isColumn ? { ArrowUp: -handleStep, ArrowDown: handleStep } : { ArrowLeft: -handleStep, ArrowRight: handleStep };
  const end = () => { drag.current = null; };

  return (
    <div ref={split} className={isColumn ? 'split column' : 'split'}>
      <div className={second ? 'pane' : 'pane grow'} style={second ? (isColumn ? { height: shown } : { width: shown }) : undefined}>{first}</div>
      {second && <div
        className="handle" role="separator" tabIndex={0} aria-label={label} aria-orientation={isColumn ? 'horizontal' : 'vertical'}
        aria-valuenow={Math.round(shown)} aria-valuemin={Math.round(least)} aria-valuemax={Number.isFinite(room) ? Math.round(room - least) : undefined}
        onPointerDown={(event) => {
          event.currentTarget.setPointerCapture(event.pointerId);
          event.preventDefault();
          drag.current = { at: place(event), size: shown };
        }}
        onPointerMove={(event) => { if (drag.current) setSize(fit(drag.current.size + place(event) - drag.current.at)); }}
        onPointerUp={end} onPointerCancel={end}
        onKeyDown={(event) => {
          const step = steps[event.key];
          if (!step) return;
          event.preventDefault();
          setSize(fit(shown + step));
        }}
      />}
      {second && <div className="pane grow">{second}</div>}
    </div>
  );
}

// Dialogs -------------------------------------------------------------------------------------------

interface Open { id: number; content: ReactNode; close: () => void }
let open: readonly Open[] = [];
let lastId = 0;
const listeners = new Set<() => void>();
const subscribe = (listener: () => void) => {
  listeners.add(listener);
  return () => void listeners.delete(listener);
};
function setOpen(next: readonly Open[]) {
  open = next;
  for (const listener of listeners) listener();
}

/** Shows what `render` makes, which must be a `Dialog`, until it calls `close`. */
export function show<T = void>(render: (close: (value?: T) => void) => ReactNode): Promise<T | undefined> {
  const id = ++lastId;
  return new Promise((resolve) => {
    const close = (value?: T) => {
      setOpen(open.filter((other) => other.id !== id));
      resolve(value);
    };
    setOpen([...open, { id, content: render(close), close }]);
  });
}

/** Where `show` puts the dialogs. */
export function Dialogs() {
  return useSyncExternalStore(subscribe, () => open).map(({ id, content, close }) => (
    <Unbroken key={id} of={id} note="" onBreak={() => { close(); showMessage('This can not be shown.'); }}>{content}</Unbroken>
  ));
}

/**
 * A dialog over the page. Escape closes it, and a click next to it too unless `keepsOpen`, for one
 * where the person typed something. Put `autoFocus` on what gets the focus first.
 */
export function Dialog({ title, width, keepsOpen = false, className, actions, children, onClose }: {
  title: ReactNode; width?: number; keepsOpen?: boolean; className?: string; actions: ReactNode; children: ReactNode; onClose: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const id = useId();
  const [isOpen, setIsOpen] = useState(false);
  useLayoutEffect(() => {
    const shown = dialog.current!, before = document.activeElement;
    shown.showModal();
    // What is in it is drawn only now: React focuses what has `autoFocus` when it is drawn, which needs an open dialog.
    setIsOpen(true);
    return () => {
      shown.close();
      if (before instanceof HTMLElement && before.isConnected) before.focus();
    };
  }, []);
  return (
    <dialog
      ref={dialog} className={className} aria-labelledby={id} style={width ? { width: `${width / 16}rem` } : undefined}
      // Only of the dialog itself, not of a file chooser in it.
      onCancel={(event) => { if (event.target === dialog.current) { event.preventDefault(); onClose(); } }}
      onPointerDown={(event) => { if (!keepsOpen && event.target === dialog.current && isOutside(event, dialog.current)) onClose(); }}
    >
      <h1 id={id} className="dialog-title">{title}</h1>
      {isOpen && <><div className="dialog-body">{children}</div><div className="dialog-actions">{actions}</div></>}
    </dialog>
  );
}
function isOutside({ clientX: x, clientY: y }: PointerEvent, element: Element) {
  const { left, top, right, bottom } = element.getBoundingClientRect();
  return x < left || x > right || y < top || y > bottom;
}

// Messages and tooltips -----------------------------------------------------------------------------

let display: (message: string) => void = () => {};
/** A short message at the bottom for a few seconds. */
export const showMessage = (message: string) => display(message);

export function Messages() {
  const element = useRef<HTMLDivElement>(null);
  const [message, setMessage] = useState({ text: '' });
  useEffect(() => { display = (text) => setMessage({ text }); }, []);
  useLayoutEffect(() => {
    if (!message.text) return;
    const shown = element.current!;
    // Again for each message, to be above a dialog that was opened in the meantime.
    shown.hidePopover();
    shown.showPopover();
    const timer = setTimeout(() => shown.hidePopover(), 4000);
    return () => clearTimeout(timer);
  }, [message]);
  return <div ref={element} popover="manual" role="status" className="message">{message.text}</div>;
}

/** Shows the `data-tip` of what the pointer or the focus is on. One for the whole page. */
export function Tooltips() {
  const element = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const tip = element.current!;
    let timer = 0, owner: Element | null = null;
    const hide = () => {
      clearTimeout(timer);
      owner = null;
      if (tip.matches(':popover-open')) tip.hidePopover();
    };
    const onEnter = (event: Event) => {
      const next = (event.target as Element).closest?.('[data-tip]') ?? null;
      if (next === owner) return;
      hide();
      if (!next || (event.type === 'focusin' && !next.matches(':focus-visible'))) return;
      owner = next;
      timer = window.setTimeout(() => {
        if (!next.isConnected) return;
        tip.textContent = next.getAttribute('data-tip');
        tip.showPopover();
        const at = next.getBoundingClientRect();
        const top = at.bottom + 6 + tip.offsetHeight > innerHeight ? at.top - 6 - tip.offsetHeight : at.bottom + 6;
        tip.style.top = `${top}px`;
        tip.style.left = `${Math.max(8, Math.min(at.left + at.width / 2 - tip.offsetWidth / 2, innerWidth - tip.offsetWidth - 8))}px`;
      }, 400);
    };
    const shows = ['pointerover', 'focusin'], hides = ['pointerdown', 'keydown', 'focusout', 'wheel'];
    for (const type of shows) document.addEventListener(type, onEnter);
    for (const type of hides) document.addEventListener(type, hide, { passive: true });
    document.documentElement.addEventListener('pointerleave', hide);
    return () => {
      hide();
      for (const type of shows) document.removeEventListener(type, onEnter);
      for (const type of hides) document.removeEventListener(type, hide);
      document.documentElement.removeEventListener('pointerleave', hide);
    };
  }, []);
  return <div ref={element} popover="manual" role="tooltip" className="tip" />;
}

/**
 * Shows `note` instead of `children` when they fail to draw, for example with a broken request from a phone,
 * until `of` changes.
 */
export class Unbroken extends Component<{ note: string; of: unknown; onBreak?: () => void; children: ReactNode }, { isBroken: boolean; of: unknown }> {
  state = { isBroken: false, of: this.props.of };
  static getDerivedStateFromError = () => ({ isBroken: true });
  static getDerivedStateFromProps = ({ of }: { of: unknown }, state: { of: unknown }) => (of === state.of ? null : { isBroken: false, of });
  componentDidCatch() { this.props.onBreak?.(); }
  render() { return this.state.isBroken ? <div className="note">{this.props.note}</div> : this.props.children; }
}

// Hooks ---------------------------------------------------------------------------------------------

/** Draws the component again every second, for a countdown. */
export function useEverySecond() {
  const [, setTick] = useState(0);
  useEffect(() => {
    const timer = setInterval(() => setTick((tick) => tick + 1), 1000);
    return () => clearInterval(timer);
  }, []);
}

const narrow = matchMedia('(width < 40rem)');
/** The window has no room for the sidebar. */
export const useIsNarrow = () => useSyncExternalStore((listener) => {
  narrow.addEventListener('change', listener);
  return () => narrow.removeEventListener('change', listener);
}, () => narrow.matches);

/** How much larger than usual the person wants text. For sizes that are calculated in pixels. */
export const textScale = () => parseFloat(getComputedStyle(document.documentElement).fontSize) / 16;
