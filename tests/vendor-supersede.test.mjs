import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { readWhatsTraining } from '../tools/vendor.mjs';

const addonsDir = join(import.meta.dirname, 'fixtures', 'vendor', 'AddOns');

// The fixture Druid trains 1126, 774, 8921, 1822 (rank group 1822 -> 1823) and 3029, and quest 6002 teaches it 5487;
// the Hunter trains 1978 and 9999.
function scratch(t) {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-vendor-supersede-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  return out;
}

test('a supersede row joins the rank groups of each class that trains or is taught one of its spells', async (t) => {
  const supersedePath = join(scratch(t), 'spell-supersede.json');
  writeFileSync(supersedePath, JSON.stringify({ build: 'test', rows: [
    { spellId: 774, supersededBy: 7001, source: 'test' },
    { spellId: 5487, supersededBy: 7002, source: 'test' },
    { spellId: 1978, supersededBy: 7003, source: 'test' },
    { spellId: 6000, supersededBy: 7004, source: 'test' },
  ] }));
  const { data } = await readWhatsTraining(addonsDir, supersedePath);
  assert.deepEqual(data.overridden, { DRUID: [[1822, 1823], [774, 7001], [5487, 7002]], HUNTER: [[1978, 7003]] });
});

test('without a supersede file the rank groups are WhatsTraining\'s alone', async (t) => {
  const { data } = await readWhatsTraining(addonsDir, join(scratch(t), 'absent.json'));
  assert.deepEqual(data.overridden, { DRUID: [[1822, 1823]] });
});
