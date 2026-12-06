import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { repoRoot } from '../tools/config.mjs';
import { compileZones, defaultStoreDir } from '../tools/data.mjs';
import { readJsonl } from '../tools/forever/lib/jsonl.mjs';
import { readGlobals } from '../tools/lua.mjs';

const STORE = join(defaultStoreDir, 'zone.jsonl');
const VENDORED = join(repoRoot, 'addon', 'Tauracle', 'Vendor', 'Zones', 'AreaToUiMap.lua');

function missing() {
  if (!existsSync(STORE)) return 'no data/forever/store/zone.jsonl (node tools/forever.mjs --daily)';
  if (!existsSync(VENDORED)) return 'no vendored AreaToUiMap.lua (node tools/vendor.mjs)';
  return false;
}
const skip = missing();

async function both() {
  const records = [];
  for await (const r of readJsonl(STORE)) records.push(r);
  const inStore = new Set(records.map((r) => r.id));
  const compiled = new Map(compileZones(records).rows.filter((row) => row[1] !== 0).map((row) => [row[0], row[1]]));
  const source = readFileSync(VENDORED, 'utf8');
  const { ns } = await readGlobals(`ns = {}\nlocal chunk = assert(load([==[${source}]==]))\nchunk("Tauracle", ns)`, ['ns']);
  const vendored = new Map(Object.entries(ns.AreaToUiMap).map(([k, v]) => [Number(k), v]));
  return { inStore, compiled, vendored };
}

/** Every key whose map differs, by why: vendoredZero (Questie's no-map 0) and onlyCompiled (store gains) are explained. */
function differences({ inStore, compiled, vendored }) {
  const out = { conflict: [], vendoredZero: [], notInStore: [], storeHasNoMap: [], onlyCompiled: [] };
  const keys = [...new Set([...compiled.keys(), ...vendored.keys()])].sort((a, b) => a - b);
  for (const id of keys) {
    const c = compiled.get(id), v = vendored.get(id);
    if (c === v) continue;
    const kind = v === undefined ? 'onlyCompiled' : v === 0 ? 'vendoredZero' : !inStore.has(id) ? 'notInStore'
      : c === undefined ? 'storeHasNoMap' : 'conflict';
    out[kind].push(`${id}: vendored=${v ?? '-'} compiled=${c ?? '-'}`);
  }
  return out;
}

test('zones characterization: the store maps every area the vendored table maps, to the same uiMap', { skip }, async (t) => {
  const diff = differences(await both());
  for (const [kind, rows] of Object.entries(diff)) t.diagnostic(`${kind} ${rows.length}: ${rows.join('; ')}`);
  t.diagnostic(`vendored areas the store cannot map: ${diff.notInStore.length + diff.storeHasNoMap.length}`);
  assert.deepEqual([...diff.conflict, ...diff.notInStore, ...diff.storeHasNoMap], []);
});
