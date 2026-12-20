import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

const addonDir = join(import.meta.dirname, '..', 'addon', 'Tauracle');
const tocFiles = readFileSync(join(addonDir, 'Tauracle.toc'), 'utf8')
  .split(/\r?\n/)
  .map((l) => l.trim())
  .filter((l) => l && !l.startsWith('#'));
const ownFiles = tocFiles.filter((f) => !/^(Vendor|Generated)\\/.test(f));

test('the boot trace starts in the first file the TOC loads', () => {
  assert.equal(tocFiles[0], 'Core\\Boot.lua');
});

test('every Tauracle file the TOC loads adds its own path to the boot trace as its last statement', () => {
  const wrong = ownFiles.filter((file) => {
    const lines = readFileSync(join(addonDir, ...file.split('\\')), 'utf8')
      .trimEnd()
      .split('\n');
    return lines.at(-1) !== `ns.Boot:Step("${file.replaceAll('\\', '\\\\')}")`;
  });
  assert.deepEqual(wrong, []);
});
