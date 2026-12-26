// The same code as on the phone, compiled from Dart (core/web/core.dart). Nothing here may get a
// second version in TypeScript: cURL, HAR, GraphQL, rule matching and the wire format.
import './generated/core.js';

/** Which requests a rule is for. The values are cleaned: a condition that is missing matches all. */
export interface Matcher {
  readonly method: string | null | undefined;
  readonly address: string | null | undefined;
  readonly operation: string | null | undefined;
  readonly unnamedGraphQL: boolean;
  readonly isForAll: boolean;
  /** `operation` is empty for a GraphQL operation without a name, and null without GraphQL. */
  matches(method: string, url: string, query: string, operation: string | null): boolean;
}

/** `[name, value]` and `[name, file name, bytes]`. */
export interface Form { fields: [string, string][]; files: [string, string | null, number][] }

interface Core {
  curl(summary: string, parts: string): string;
  har(summaries: string[], parts: string[]): string;
  address(url: string, query: string): string;
  copyable(text: string): string;
  decode(json: string): string;
  document(body: string): string | null | undefined;
  operation(body: string): string | null | undefined;
  form(part: string): string | null | undefined;
  matcher(match: string): Matcher;
}

const core = (globalThis as unknown as { viewerCore: Core }).viewerCore;

/** A command for the terminal. `summary` is what the list got, `parts` what `/api/requests/` gave. Throws for a kind cURL does not know. */
export const curlOf = (summary: object, parts: string) => core.curl(JSON.stringify(summary), parts);
export const harOf = (summaries: object[], parts: string[]) => core.har(summaries.map((s) => JSON.stringify(s)), parts);
/** The address with its query, as the phone builds it. */
export const addressOf = (url: string, query: string) => core.address(url, query);
/** The text without control characters, for the clipboard. */
export const copyableOf = (text: string) => core.copyable(text);
/** `decodeExactly` of the Dart code, written back as JSON. Only for tests. */
export const decodeOf = (json: string) => core.decode(json);
/** The GraphQL document in a request body with one field on each line, or null. */
export const documentOf = (body: string) => core.document(body) ?? null;
/** The name of the GraphQL operation in a request body, or null. */
export const operationOf = (body: string) => core.operation(body) ?? null;
/** The form data in a part, or null when it is something else. */
export function formOf(part: string): Form | null {
  const form = core.form(part);
  return form == null ? null : JSON.parse(form);
}
export const matcherOf = (match: object) => core.matcher(JSON.stringify(match));
