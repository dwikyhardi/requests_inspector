// Captured data is untrusted, so the page never turns text into HTML or code.
import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

const src = join(import.meta.dirname, '../../src');
const generated = join(src, 'generated');

test('the page never makes HTML or code from text', () => {
  const files = readdirSync(src, { recursive: true, withFileTypes: true })
    .filter((file) => file.isFile() && !file.parentPath.startsWith(generated))
    .map((file) => join(file.parentPath, file.name));
  assert.ok(files.length > 10, 'Found the files of the page');
  const forbidden = /dangerouslySetInnerHTML|innerHTML|outerHTML|insertAdjacentHTML|document\.write|\beval\(|new Function|javascript:/;
  for (const file of files) {
    readFileSync(file, 'utf8').split('\n').forEach((line, i) => assert.doesNotMatch(line, forbidden, `${file}:${i + 1}`));
  }
});

test('the compiled Dart runs no text as code', () => {
  const core = join(generated, 'core.js');
  assert.ok(existsSync(core), 'src/generated/core.js is missing: run `npm run core`');
  assert.doesNotMatch(readFileSync(core, 'utf8'), /\beval\(|new Function/);
});
