import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  appendFileSync,
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildData } from '../tools/data.mjs';
import { luaLiteral } from '../tools/data/literal.mjs';
import { compileSurvival } from '../tools/data/world.mjs';
import { createEngine, globalAsJson } from '../tools/lua.mjs';
import { at, redrawn } from './redrawn-maps.mjs';
import { skipIf } from './skip-if.mjs';

const root = join(import.meta.dirname, '..');
const addonsDir = join(import.meta.dirname, 'fixtures', 'vendor', 'AddOns');
const ICONS = 'Interface\\AddOns\\Tauracle\\Vendor\\GatherLite\\icons\\';
const DATA_FILES = ['Begin.lua', 'Gear.lua', 'Gather.lua', 'Travel.lua', 'Survival.lua', 'End.lua'];
const ADDON_FILES = [
  'Core/Boot.lua',
  'Core/ClientApi/Base.lua',
  'Core/ClientApi/Frames.lua',
  'Sources/TauracleData/Gear.lua',
  'Sources/TauracleData/World.lua',
  'Sources/GatherLite/Adapter.lua',
  'Sources/RestedXP/Survival.lua',
  'Sources/RestedXP/Travel.lua',
];

async function build(t, opts = { addonsDir }) {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-gearworld-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  const store = join(out, 'store');
  mkdirSync(store);
  writeFileSync(join(store, 'zone.jsonl'), '');
  const report = await buildData({ storeDir: store, outRoot: out, ...opts });
  return { dir: join(out, 'Tauracle_Data'), report };
}

async function load(t) {
  const { dir } = await build(t);
  const lua = await createEngine();
  t.after(() => lua.global.close());
  for (const f of DATA_FILES) await lua.doString(readFileSync(join(dir, f), 'utf8'));
  await lua.doString('__addon_ns = {}');
  for (const f of ADDON_FILES) {
    lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
    await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
  }
  return lua;
}

const get = async (lua, expr) => {
  await lua.doString(`__got = ${expr}`);
  return globalAsJson(lua, '__got');
};

test("each gear and world domain is compiled from the source addons, measured, and carries its source's licence", async (t) => {
  const { dir, report } = await build(t);
  assert.deepEqual(
    Object.fromEntries(
      ['gear', 'gather', 'travel', 'survival'].map((d) => [d, report.domains[d].rows]),
    ),
    { gear: 6, gather: 5, travel: 2, survival: 6 },
    'gear: 3 Pawn scales + 3 RestedXP sets; gather: 5 object ids; 2 Horde flight masters; 4 danger places and the wandering Greench on each faction list',
  );
  for (const d of ['gear', 'gather', 'travel', 'survival'])
    assert.ok(report.domains[d].bytes > 0, d);
  assert.equal(
    readFileSync(join(dir, 'LICENSE-RXPGuides.txt'), 'utf8'),
    readFileSync(join(addonsDir, 'RXPGuides', 'LICENSE'), 'utf8'),
  );
  assert.equal(
    readFileSync(join(dir, 'LICENSE-GatherLite.txt'), 'utf8'),
    readFileSync(join(addonsDir, 'GatherLite', 'LICENSE'), 'utf8'),
  );
  assert.match(
    readFileSync(join(dir, 'Tauracle_Data.toc'), 'utf8'),
    /Gear\.lua\nGather\.lua\nTravel\.lua\nSurvival\.lua\nPolicy\.lua\nEnd\.lua/,
  );
});

test('without the source addons the gear and world domains are left out, not written empty', async (t) => {
  const { dir, report } = await build(t, {});
  assert.deepEqual(Object.keys(report.domains), ['zones']);
  assert.doesNotMatch(
    readFileSync(join(dir, 'Tauracle_Data.toc'), 'utf8'),
    /Gear|Gather|Travel|Survival/,
  );
});

test("Pawn's scales and RestedXP's weight sets reach the gear adapters as the vendored tables were", async (t) => {
  const lua = await load(t);
  assert.equal(
    await get(lua, '__addon_ns.PawnScales[11][2].MeleeDps'),
    4,
    'ClassicHawsJon.lua gives the Forever feral scale MeleeDps = 4',
  );
  assert.equal(
    await get(lua, '__addon_ns.PawnScales[4][0].IsShield'),
    -1000000,
    'a scale registered with no spec is spec 0',
  );
  assert.deepEqual(await get(lua, '__addon_ns.RXPStatWeights[1]'), {
    class: 'DRUID',
    kind: 'Speedrun',
    min: 10,
    max: 19,
    title: 'Druid Speedrun 10-19',
    spec: 'Feral Combat',
    weights: { ITEM_MOD_STRENGTH_SHORT: 2, ITEM_MOD_DAMAGE_PER_SECOND_SHORT: 14 },
  });
  assert.equal(await get(lua, '#__addon_ns.RXPStatWeights'), 3);
});

test("GatherLite's objects and nodes are served by the node source, two ids of one object sharing it", async (t) => {
  const lua = await load(t);
  const copper = {
    kind: 'ore',
    name: 'copper_vein',
    label: 'Copper Vein',
    aliases: ['Weak Copper Vein'],
    minSkill: 1,
    levels: [1, 25, 50, 100],
    icon: `${ICONS}Ore\\copper`,
  };
  assert.deepEqual(await get(lua, '__addon_ns.GatherObjects[1731]'), copper);
  assert.equal(
    await get(lua, '__addon_ns.GatherObjects[2055] == __addon_ns.GatherObjects[1731]'),
    true,
  );
  assert.deepEqual(await get(lua, '__addon_ns.GatherObjects[2843]'), {
    kind: 'container',
    name: 'battered_chest',
    label: 'Battered Chest',
    icon: `${ICONS}Open\\Chest`,
  });
  assert.deepEqual(
    await get(lua, '__addon_ns.SourceAdapters.GatherLite.provides.NodeSource:NodesOn(1413)'),
    [
      {
        objectId: 1731,
        kind: 'ore',
        name: 'copper_vein',
        label: 'Copper Vein',
        minSkill: 1,
        levels: [1, 25, 50, 100],
        icon: `${ICONS}Ore\\copper`,
        point: { uiMapId: 1413, x: 0.5, y: 0.25 },
      },
      {
        objectId: 1731,
        kind: 'ore',
        name: 'copper_vein',
        label: 'Copper Vein',
        minSkill: 1,
        levels: [1, 25, 50, 100],
        icon: `${ICONS}Ore\\copper`,
        point: { uiMapId: 1413, x: 0.51, y: 0.26 },
      },
      {
        objectId: 180582,
        kind: 'fishing',
        name: 'oily_blackmouth_school',
        label: 'Oily Blackmouth School',
        icon: `${ICONS}Fish\\fish`,
        point: { uiMapId: 1413, x: 0.1, y: 0.1 },
      },
    ],
  );
});

test("RestedXP's flight times, zone flight masters and spirit healers are served by the travel source", async (t) => {
  const lua = await load(t);
  const travel = '__addon_ns.SourceAdapters.RestedXPTravel.provides.TravelSource';
  assert.deepEqual(
    await get(lua, `${travel}:FlightTimes("Horde")`),
    { 'Camp Alpha, Zone One': { "Bravo's Rest, Zone Two": 95 }, "Bravo's Rest, Zone Two": [] },
    'a node timed to nowhere keeps its empty row (the JSON encoder writes an empty table as [])',
  );
  assert.equal(await get(lua, `${travel}:FlightMasterIn("Horde", 1001)`), 'Camp Alpha, Zone One');
  assert.equal(
    await get(lua, `${travel}:FlightMasterIn("Horde", 1002)`),
    null,
    'FPbyZone names node 99, which FPDB lacks',
  );
  assert.deepEqual(await get(lua, `${travel}:SpiritHealers(1)`), [
    { x: -40, y: 300, name: 'Field Two' },
    { x: 11, y: 10, name: 'Field Three' },
  ]);
});

test("RestedXP's emergency list and dangerous mobs are served by the survival source, one row per place", async (t) => {
  const lua = await load(t);
  const survival = '__addon_ns.SourceAdapters.RestedXPSurvival.provides.SurvivalSource';
  assert.deepEqual(await get(lua, `${survival}:Emergency()`), {
    items: { 118: 'minor healing potion', 1251: 'linen bandage', 6898: "orb of soran'ruk" },
    spells: {
      Tauren: { 20549: 'Warstomp' },
      NightElf: { 20580: 'shadowmeld' },
      DRUID: { 22812: 'barkskin' },
    },
  });
  assert.deepEqual(
    await get(lua, `${survival}:DangersOn("Alliance", 1429)`),
    [
      {
        name: 'Fixture Murloc',
        min: 6,
        max: 6,
        class: 'Normal',
        move: 'Fast Patrol',
        x: 0.5545,
        y: 0.6811,
        patrol: true,
        path: [
          [0.5545, 0.6811],
          [0.5534, 0.6895],
        ],
      },
      {
        name: 'Fixture Ogre',
        min: 11,
        max: 12,
        class: 'Elite',
        move: 'Idle',
        notes: 'Charge / Stun',
        x: 0.254,
        y: 0.938,
      },
      {
        name: 'Fixture Ogre',
        min: 11,
        max: 12,
        class: 'Elite',
        move: 'Idle',
        notes: 'Charge / Stun',
        x: 0.286,
        y: 0.916,
      },
    ],
    'the repeated Ogre spot once; the Hellfire Peninsula Fel Orc has no Forever map',
  );
  assert.deepEqual(await get(lua, `${survival}:DangersOn("Horde", 1426)`), [
    { name: 'Fixture Yeti', min: 9, max: 10, class: 'Rare', x: 0.4, y: 0.5 },
  ]);
});

test('a mob seen at many places is written once and each place points at it', () => {
  const row = { name: 'Ogre', min: 11, max: 12, class: 'Elite', move: 'Idle' };
  const { mobs, places } = compileSurvival({
    dangers: {
      Alliance: {
        1429: [
          { ...row, x: 0.1, y: 0.2 },
          { ...row, x: 0.3, y: 0.4 },
        ],
      },
    },
  });
  assert.deepEqual(mobs, [['Ogre', 11, 12, 'Elite', 'Idle', false]]);
  assert.deepEqual(places, {
    Alliance: {
      1429: [
        [1, 0.1, 0.2],
        [1, 0.3, 0.4],
      ],
    },
  });
});

/** A store and source addons holding NPC 11896's patrol and a node of object 176584 on the old Eastern Plaguelands map, and their clean places. */
function oldMapInputs(t) {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-oldmap-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  const store = join(out, 'store');
  const addons = join(out, 'AddOns');
  cpSync(addonsDir, addons, { recursive: true });
  const zones = join(addons, 'QuestieDB', 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua');
  writeFileSync(
    zones,
    readFileSync(zones, 'utf8').replace(
      '[1] = 1426, -- Dun Morogh',
      '[1] = 1426, -- Dun Morogh\n    [139] = 1423, -- Eastern Plaguelands',
    ),
  );
  const guide = join(addons, 'RXPGuides', 'DB', 'forever', 'dangerousMobs.lua');
  writeFileSync(
    guide,
    readFileSync(guide, 'utf8').replace(
      '["Horde"] = {',
      '["Horde"] = { ["Eastern Plaguelands"] = { ["Borelgore"] = { { MinLevel = 61, MaxLevel = 61, Classification = "Elite", Movement = "Slow Patrol", Location = ".line Eastern Plaguelands,54.48,31.82,55.13,31.80;.mob Borelgore" } } },',
    ),
  );
  appendFileSync(
    join(addons, 'QuestieDB', 'src', 'config.lua'),
    '\n_G.LibQuestieDB = { Npc = { GetAllIds = function() return {} end } }\n',
  );
  appendFileSync(
    join(addons, 'GatherLite', 'plugins', 'database', 'data', 'forever.lua'),
    '\naddon.predefined[176584] = { [1423] = { 0.814, 0.594 } }\n',
  );
  mkdirSync(store);
  const row = (id, type, fields) =>
    `${JSON.stringify({ id, type, fields, sources: {}, conflicts: [] })}\n`;
  writeFileSync(join(store, 'zone.jsonl'), '');
  writeFileSync(
    join(store, 'npc.jsonl'),
    row(11896, 'npc', {
      name: 'Borelgore',
      level: 61,
      minLevel: 61,
      spawns: [at(47.69, 24.87)],
      extra: { react: [-1, -1] },
    }),
  );
  writeFileSync(
    join(store, 'object.jsonl'),
    row(176584, 'object', { name: 'Dreamfoil', spawns: [at(71.6, 49.8)] }),
  );
  return { storeDir: store, outRoot: out, addonsDir: addons };
}

test('the data build puts old-map dangers, patrols and gather nodes on the new map', async (t) => {
  const inputs = oldMapInputs(t);
  await buildData({ ...inputs, redrawn: redrawn() });
  const lua = await createEngine();
  t.after(() => lua.global.close());
  for (const f of ['Begin.lua', 'Mobs.lua', 'Gather.lua', 'Survival.lua'])
    await lua.doString(readFileSync(join(inputs.outRoot, 'Tauracle_Data', f), 'utf8'));
  assert.deepEqual((await get(lua, 'TauracleData.survival.dangers.Horde[1423][1]')).slice(1), [
    0.4737,
    0.2487,
    1,
    [
      [0.4737, 0.2487],
      [0.4796, 0.2485],
    ],
  ]);
  assert.deepEqual(await get(lua, 'TauracleData.gather.nodes[176584]'), { 1423: [0.716, 0.498] });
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
  const [patrol] = await get(lua, '__addon_ns.Mobs:Patrols(1423)');
  assert.deepEqual(
    patrol.points.map((p) => [Math.round(p.x * 1000), Math.round(p.y * 1000)]),
    [
      [474, 249],
      [480, 249],
    ],
  );
});

test(
  "the data build reads the installed client's maps by itself",
  skipIf(!existsSync(join(root, 'data', 'forever', 'out', 'db2', 'manifest.json'))),
  async (t) => {
    const inputs = oldMapInputs(t);
    await buildData(inputs);
    assert.match(
      readFileSync(join(inputs.outRoot, 'Tauracle_Data', 'Gather.lua'), 'utf8'),
      /^\[176584\]=\{\[1423\]=\{0\.716,0\.498\}\},$/m,
    );
  },
);

test('Lua literals key integers by number and quote words Lua reserves', () => {
  assert.equal(
    luaLiteral({ b: 1, 10: 'x', 2: [true, 'a"b'], end: 0, 'two words': 1 }),
    '{[2]={true,"a\\"b"},[10]="x",b=1,["end"]=0,["two words"]=1}',
  );
});

const VENDOR = join(root, 'addon', 'Tauracle', 'Vendor');
const DATA = join(root, 'addon', 'Tauracle_Data');
const PINS = [
  { old: ['Pawn/Scales.lua'], data: ['Gear.lua'], keys: ['PawnScales'] },
  { old: ['RestedXP/StatWeights.lua'], data: ['Gear.lua'], keys: ['RXPStatWeights'] },
  {
    old: ['GatherLite/Objects.lua', 'GatherLite/Nodes.lua'],
    data: ['Gather.lua'],
    keys: ['GatherObjects', 'GatherNodes'],
  },
  { old: ['RestedXP/Travel.lua'], data: ['Travel.lua'], keys: ['RXPTravel'] },
  { old: ['RestedXP/Survival.lua'], data: ['Survival.lua'], keys: ['RXPEmergency', 'RXPDangers'] },
];

for (const pin of PINS) {
  const missing = [
    ...pin.old.map((f) => join(VENDOR, f)),
    ...pin.data.map((f) => join(DATA, f)),
  ].filter((f) => !existsSync(f));
  const pinOpts = missing.length ? { skip: `no real data: ${missing.join(', ')}` } : {};
  test(
    `pin on real data: Tauracle_Data serves ${pin.keys.join(' and ')} as the vendored copy did`,
    pinOpts,
    async () => {
      const answers = async (files) => {
        const lua = await createEngine();
        try {
          await lua.doString('__addon_ns = {}');
          for (const [name, chunk] of files) {
            lua.global.set('__src', readFileSync(chunk, 'utf8'));
            await lua.doString(`assert(load(__src, "@${name}"))("Tauracle", __addon_ns)`);
          }
          await lua.doString(
            `__answers = { ${pin.keys.map((k) => `${k} = __addon_ns.${k}`).join(', ')} }`,
          );
          return await globalAsJson(lua, '__answers');
        } finally {
          lua.global.close();
        }
      };
      const before = await answers(pin.old.map((f) => [f, join(VENDOR, f)]));
      const after = await answers([
        ...['Begin.lua', ...pin.data].map((f) => [f, join(DATA, f)]),
        ...[
          'Core/Boot.lua',
          'Core/ClientApi/Base.lua',
          'Core/ClientApi/Frames.lua',
          'Sources/TauracleData/Gear.lua',
          'Sources/TauracleData/World.lua',
        ].map((f) => [f, join(root, 'addon', 'Tauracle', f)]),
      ]);
      for (const key of pin.keys)
        assert.ok(
          before[key] && Object.keys(before[key]).length > 0,
          `the vendored ${key} holds data`,
        );
      assert.deepEqual(after, before);
    },
  );
}
