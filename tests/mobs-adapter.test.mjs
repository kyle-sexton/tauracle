import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildData } from '../tools/data.mjs';
import { createEngine, globalAsJson } from '../tools/lua.mjs';

const root = join(import.meta.dirname, '..');
const npc = (id, name, level, extra, spawns) => ({
  id,
  type: 'npc',
  fields: { name, level, extra, spawns },
  sources: {},
  conflicts: [],
});
const NPCS = [
  npc(
    4548,
    'Steelsnap',
    30,
    { classification: 0, creatureType: 'Beast', lines: ['Hyena'], react: [-1, -1] },
    [{ uiMapId: 1441, x: 14.6, y: 20 }],
  ),
  npc(
    4249,
    'Pesterhide Snarler',
    29,
    { classification: 4, creatureType: 'Beast', lines: ['Hyena'], react: [-1, 0] },
    [
      { uiMapId: 1441, x: 14.5, y: 19.9 },
      { uiMapId: 1441, x: 15.2, y: 20 },
    ],
  ),
  npc(3000, 'Galak Mauler', 28, { classification: 1, creatureType: 'Humanoid', react: [1, -1] }, [
    { uiMapId: 1441, x: 14.9, y: 20.1 },
  ]),
];

async function load(t) {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-mobsrc-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  const store = join(out, 'store');
  mkdirSync(store);
  writeFileSync(join(store, 'zone.jsonl'), '');
  writeFileSync(join(store, 'npc.jsonl'), NPCS.map((r) => JSON.stringify(r)).join('\n'));
  await buildData({ storeDir: store, outRoot: out });
  const lua = await createEngine();
  t.after(() => lua.global.close());
  for (const f of ['Begin.lua', 'Mobs.lua'])
    await lua.doString(readFileSync(join(out, 'Tauracle_Data', f), 'utf8'));
  await lua.doString('__addon_ns = {}');
  for (const f of [
    'Core/Boot.lua',
    'Core/ClientApi/Base.lua',
    'Core/ClientApi/Frames.lua',
    'Sources/TauracleData/Adapter.lua',
  ]) {
    lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
    await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
  }
  return lua;
}

const round = (spawns) =>
  spawns.map((s) => ({
    npcId: s.npcId,
    x: Math.round(s.x * 1000) / 1000,
    y: Math.round(s.y * 1000) / 1000,
  }));

test('MobSource reads back each compiled spawn inside the box asked, and nothing outside it', async (t) => {
  const lua = await load(t);
  await lua.doString('__near = __addon_ns.Mobs:Near(1441, 0.146, 0.20, 0.004, 0.004)');
  assert.deepEqual(
    round(await globalAsJson(lua, '__near')),
    [
      { npcId: 4249, x: 0.145, y: 0.199 },
      { npcId: 3000, x: 0.149, y: 0.201 },
      { npcId: 4548, x: 0.146, y: 0.2 },
    ],
    'the Snarler at 15.2, 20 is outside the box; the rest come back cell by cell',
  );
  await lua.doString('__far = __addon_ns.Mobs:Near(1441, 0.5, 0.5, 0.01, 0.01)');
  assert.deepEqual(await globalAsJson(lua, '__far'), []);
  await lua.doString('__other = __addon_ns.Mobs:Near(1413, 0.146, 0.20, 0.01, 0.01)');
  assert.equal(await globalAsJson(lua, '__other'), null, 'a map with no spawns answers nil');
});

test('MobSource lists every compiled spawn of one mob across its maps, and nil for a mob it does not hold', async (t) => {
  const lua = await load(t);
  await lua.doString('__s, __none = __addon_ns.Mobs:Spawns(4249), __addon_ns.Mobs:Spawns(1)');
  const spawns = (await globalAsJson(lua, '__s')).map((p) => ({
    uiMapId: p.uiMapId,
    x: Math.round(p.x * 1000) / 1000,
    y: Math.round(p.y * 1000) / 1000,
  }));
  assert.deepEqual(spawns, [
    { uiMapId: 1441, x: 0.145, y: 0.199 },
    { uiMapId: 1441, x: 0.152, y: 0.2 },
  ]);
  assert.equal(await globalAsJson(lua, '__none'), null);
});

test('MobSource gives the same spawns when asked again, and reads the new data once it is replaced', async (t) => {
  const lua = await load(t);
  await lua.doString(`
    local mobs = __addon_ns.Mobs
    __first, __again = #mobs:Spawns(4249), #mobs:Spawns(4249)
    local data, copy = TauracleData.mobs, {}
    for k, v in pairs(data) do copy[k] = v end
    copy.maps = {}
    TauracleData.mobs = copy
    __replaced = #mobs:Spawns(4249)`);
  assert.deepEqual(
    [lua.global.get('__first'), lua.global.get('__again'), lua.global.get('__replaced')],
    [2, 2, 0],
  );
});

test("MobSource unpacks a mob row: levels, rank, family and each faction's reaction", async (t) => {
  const lua = await load(t);
  await lua.doString(
    '__a, __b, __c = __addon_ns.Mobs:Mob(4249), __addon_ns.Mobs:Mob(3000), __addon_ns.Mobs:Mob(1)',
  );
  assert.deepEqual(await globalAsJson(lua, '__a'), {
    id: 4249,
    name: 'Pesterhide Snarler',
    minLevel: 29,
    maxLevel: 29,
    rank: 'rare',
    family: 'Hyena',
    react: { Alliance: 'hostile', Horde: 'neutral' },
  });
  assert.deepEqual(await globalAsJson(lua, '__b'), {
    id: 3000,
    name: 'Galak Mauler',
    minLevel: 28,
    maxLevel: 28,
    rank: 'elite',
    family: 'Humanoid',
    react: { Alliance: 'friendly', Horde: 'hostile' },
  });
  assert.equal(await globalAsJson(lua, '__c'), null);
});
