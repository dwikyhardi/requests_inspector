export const formatBytes = (bytes: number) =>
  bytes < 1024 ? `${bytes} B` : bytes < 1024 * 1024 ? `${(bytes / 1024).toFixed(1)} KB` : `${(bytes / 1024 / 1024).toFixed(1)} MB`;

/** "0.6 s", or with `digits` more exact. */
export const formatTook = (ms: number | null, digits = 1) =>
  ms === null ? '' : ms < 50 && digits === 1 ? '<0.1 s' : `${(ms / 1000).toFixed(digits)} s`;

/** The address in `text`, or null. Not `URL.parse`, which Safari has only since version 18. */
export function urlOf(text: string) {
  try {
    return new URL(text);
  } catch {
    return null;
  }
}

const two = (n: number) => `${n}`.padStart(2, '0');
export function formatTime(ms: number) {
  const time = new Date(ms);
  return `${two(time.getHours())}:${two(time.getMinutes())}:${two(time.getSeconds())}`;
}

/** "4:05" until `ms`. */
export function timeUntil(ms: number) {
  const left = Math.max(0, Math.floor((ms - Date.now()) / 1000));
  return `${Math.floor(left / 60)}:${two(left % 60)}`;
}
