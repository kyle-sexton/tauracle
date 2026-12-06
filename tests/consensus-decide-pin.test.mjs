import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { decide } from '../tools/consensus.mjs';
import { decideCases, decideLine } from './consensus-decide-cases.mjs';

const pin = JSON.parse(readFileSync(join(import.meta.dirname, 'fixtures', 'consensus', 'decide-pin.json'), 'utf8'));

test('pin: decide() reproduces every result fixtures/consensus/decide-pin.json recorded before its rules moved into data/authority.json', () => {
  const cases = decideCases();
  assert.equal(cases.length, Object.keys(pin).length - 1, 'one pinned line per case');
  const differ = cases.map((c) => [c.name, decideLine(decide(c.field, c.candidates)), pin[c.name]]).filter(([, got, want]) => got !== want);
  assert.deepEqual(differ, []);
});

test('the pin covers the ForeverDB tie-break and both override outcomes', () => {
  const lines = Object.values(pin);
  assert.ok(lines.some((l) => l.startsWith('questie|') && l.endsWith('|foreverdb seen-in-Forever agrees with questie')));
  assert.ok(lines.some((l) => l.split('|')[2] === '-'));
  assert.ok(lines.some((l) => l.split('|')[2] !== '-' && l !== 'none'));
});
