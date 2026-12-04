import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { vendorAll } from '../tools/vendor.mjs';
import { readGlobals } from '../tools/lua.mjs';

const addonsDir = join(import.meta.dirname, 'fixtures', 'vendor', 'AddOns');

// The fixture Druid trains 1126, 774, 8921, 1822 (rank group 1822 -> 1823) and 3029, and quest 6002 teaches it 5487;
// the Hunter trains 1978 and 9999.
async function vendorWith(t, rows) {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-vendor-supersede-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  const supersedePath = join(out, 'spell-supersede.json');
  writeFileSync(supersedePath, JSON.stringify({ build: 'test', rows }));
  await vendorAll(addonsDir, out, { supersedePath });
  const source = readFileSync(join(out, 'Tauracle', 'Vendor', 'WhatsTraining', 'Spells.lua'), 'utf8');
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${source}]==]))("Tauracle", ns)`, ['ns']);
  return ns.TrainerData.overridden;
}

test('a supersede row joins the rank groups of each class that trains or is taught one of its spells', async (t) => {
  const overridden = await vendorWith(t, [
    { spellId: 774, supersededBy: 7001, source: 'test' },
    { spellId: 5487, supersededBy: 7002, source: 'test' },
    { spellId: 1978, supersededBy: 7003, source: 'test' },
    { spellId: 6000, supersededBy: 7004, source: 'test' },
  ]);
  assert.deepEqual(overridden, { DRUID: [[1822, 1823], [774, 7001], [5487, 7002]], HUNTER: [[1978, 7003]] });
});

test('without a supersede file the rank groups are WhatsTraining\'s alone', async (t) => {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-vendor-supersede-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  await vendorAll(addonsDir, out, { supersedePath: join(out, 'absent.json') });
  const source = readFileSync(join(out, 'Tauracle', 'Vendor', 'WhatsTraining', 'Spells.lua'), 'utf8');
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${source}]==]))("Tauracle", ns)`, ['ns']);
  assert.deepEqual(ns.TrainerData.overridden, { DRUID: [[1822, 1823]] });
});
