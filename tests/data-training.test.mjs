import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildData } from '../tools/data.mjs';
import { compileTraining } from '../tools/data/training.mjs';
import { createEngine, globalAsJson } from '../tools/lua.mjs';

const root = join(import.meta.dirname, '..');
const DRUID = 1024;
const spell = (id, name, level, extra = {}, more = {}) => ({
  id,
  type: 'spell',
  fields: { name, level, classMask: DRUID, extra, ...more },
});
const npc = (id, name, react, teaches, spawns) => ({
  id,
  type: 'npc',
  fields: { name, teaches, spawns, extra: { react } },
});
const wtSpell = (id, extra) => ({ id, type: 'spell', source: 'whatstraining', fields: { extra } });

const SPELLS = [
  spell(5176, 'Wrath', 1, {}, { rank: 1 }),
  spell(5177, 'Wrath', 6, { trainingcost: 100 }, { rank: 2 }),
  spell(768, 'Cat Form', 20, { trainingcost: 2000 }),
  spell(5570, 'Insect Swarm', 20, {}, { rank: 1 }),
  spell(24974, 'Insect Swarm', 30, { trainingcost: 4600 }, { rank: 2 }),
  spell(19236, 'Desperate Prayer', 10, { races: [3] }, { classMask: 16 }),
  spell(4195, 'Great Stamina', 10, { skill: [261], trainingcost: 10 }, { classMask: 4 }),
  spell(33391, 'Journeyman Riding', 20, { trainingcost: 50000 }, { classMask: 1535 }),
  spell(2580, 'Find Minerals', 1, {}, { classMask: 0 }),
];
const NPCS = [
  npc(
    3033,
    'Turak Runetotem',
    [null, 1],
    [
      { spellId: 5177, cost: 90 },
      { spellId: 768, cost: 2000 },
      { spellId: 24974, cost: 4600 },
    ],
  ),
  npc(3034, 'Sheal Runetotem', [null, 1], [{ spellId: 5177, cost: 90 }]),
  npc(4217, 'Mathrengyl Bearwalker', [1, null], [{ spellId: 5177, cost: 120 }]),
  npc(11401, 'Priestess Alathea', [1, 1], [{ spellId: 19236, cost: 1500 }]),
  npc(
    3039,
    'Holt Thunderhorn',
    [null, 1],
    [
      { spellId: 4195, cost: 10 },
      { spellId: 33391, cost: 50000 },
    ],
  ),
  npc(3555, 'Johan Focht', [1, 1], [{ spellId: 2580, cost: 10 }]),
  npc(3044, 'Miles Welsh', [null, 1], undefined, [{ uiMapId: 1456, x: 26.2, y: 76.8 }]),
];
const TALENTS = [
  {
    id: 827,
    type: 'talent',
    fields: { classes: DRUID, name: 'Insect Swarm', extra: { ranks: [5570] } },
  },
];
const WT_SPELLS = [
  wtSpell(5177, { trainer: { DRUID: { level: 6, cost: 100, requiredIds: [5176] } } }),
  wtSpell(768, {
    questTaught: { DRUID: [{ races: [6, 96], level: 20, areas: [1638], quests: [98362] }] },
  }),
  wtSpell(19236, { trainer: { PRIEST: { level: 10, cost: 1500, races: [3, 95] } } }),
  wtSpell(5487, { trainer: { DRUID: { level: 10, cost: 0 } } }),
  wtSpell(2580, { profession: { skillLine: 186, skill: 1, rank: 1, source: 'trainer', cost: 8 } }),
  wtSpell(227, {
    weaponSkill: {
      classes: ['DRUID'],
      cost: 1000,
      trainers: {
        Horde: [{ npc: 3044, name: 'Miles Welsh', area: 1638, uiMapId: 1456, x: 40.9, y: 62.7 }],
      },
    },
  }),
];
const WT_CLASSES = [
  {
    id: 11,
    type: 'class',
    fields: {
      name: 'DRUID',
      extra: { rankGroups: [[5487, 9634]], trainerFactions: { Horde: [{ id: 81, city: true }] } },
    },
  },
  {
    id: 9,
    type: 'class',
    fields: {
      name: 'WARLOCK',
      extra: { tomes: [{ itemId: 16302, level: 8, cost: 100, family: 'Imp', taughtSpell: 20270 }] },
    },
  },
];
const INPUTS = {
  spells: SPELLS,
  npcs: NPCS,
  talents: TALENTS,
  wtSpells: WT_SPELLS,
  wtClasses: WT_CLASSES,
};

const rowOf = (rows, token, id) => rows.find((r) => r[0] === token && r[1] === id);

test("a spell a store trainer teaches takes the store's level, cost and side, and WhatsTraining's other cost is a disagreement", () => {
  const { rows, disagreements } = compileTraining(INPUTS);
  assert.deepEqual(
    rowOf(rows, 'DRUID', 5177),
    ['DRUID', 5177, 6, 90, 0, undefined, [5176], undefined],
    'two Horde trainers ask 90 and an Alliance one 120: the common price, sold to both sides, the rank 1 WhatsTraining requires',
  );
  assert.deepEqual(
    disagreements.filter((d) => d.spellId === 5177),
    [
      { kind: 'trainer-costs', class: 'DRUID', spellId: 5177, store: [90, 120] },
      { kind: 'cost', class: 'DRUID', spellId: 5177, store: 90, whatstraining: 100 },
    ],
  );
  assert.equal(
    rowOf(rows, 'DRUID', 24974)[4],
    2,
    'taught only by a Horde trainer ([unknown, friendly])',
  );
});

test('a spell WhatsTraining has a quest teach stays a quest spell though a store trainer sells it', () => {
  const { rows, tables, disagreements } = compileTraining(INPUTS);
  assert.equal(rowOf(rows, 'DRUID', 768), undefined);
  assert.deepEqual(tables.quests.DRUID[768], [
    { races: [6, 96], level: 20, areas: [1638], quests: [98362] },
  ]);
  assert.deepEqual(
    disagreements.find((d) => d.spellId === 768),
    {
      kind: 'quest-taught',
      class: 'DRUID',
      spellId: 768,
      store: 'trainer',
      whatstraining: 'quest',
    },
  );
});

test('a rank only the store lists needs its previous rank and the class talent of its name', () => {
  const { rows, disagreements } = compileTraining(INPUTS);
  assert.deepEqual(rowOf(rows, 'DRUID', 24974), [
    'DRUID',
    24974,
    30,
    4600,
    2,
    undefined,
    [5570],
    5570,
  ]);
  assert.ok(disagreements.some((d) => d.kind === 'store-only' && d.spellId === 24974));
});

test('a rank table that starts with another spell gets its own first rank, and no talent of another name is needed', () => {
  const claw = (id, rank, level) => ({
    id,
    type: 'spell',
    fields: { name: 'Claw', rank, level, classMask: 1024 },
  });
  const spells = [
    claw(1082, 1, 20),
    claw(3029, 2, 28),
    claw(5201, 3, 38),
    {
      id: 16942,
      type: 'spell',
      fields: { name: 'Sharpened Claws', rank: '', level: 0, classMask: 1024 },
    },
  ];
  const trained = (id, level, needs) => ({
    id,
    type: 'spell',
    fields: {
      extra: {
        trainer: { DRUID: { cost: 4500, level, requiredIds: [needs], requiredTalentId: 16942 } },
      },
    },
  });
  const { rows, tables, disagreements } = compileTraining({
    ...INPUTS,
    spells: [...INPUTS.spells, ...spells],
    wtSpells: [...INPUTS.wtSpells, trained(3029, 28, 16942), trained(5201, 38, 3029)],
    wtClasses: INPUTS.wtClasses.map((c) =>
      c.fields.name === 'DRUID'
        ? {
            ...c,
            fields: {
              ...c.fields,
              extra: {
                ...c.fields.extra,
                rankGroups: [
                  [5487, 9634],
                  [16942, 3029, 5201],
                ],
              },
            },
          }
        : c,
    ),
  });
  assert.deepEqual(rowOf(rows, 'DRUID', 3029).slice(6), [[1082], undefined]);
  assert.deepEqual(rowOf(rows, 'DRUID', 5201).slice(6), [[3029], undefined]);
  assert.deepEqual(tables.groups.DRUID, [
    [5487, 9634],
    [1082, 3029, 5201],
  ]);
  assert.deepEqual(
    disagreements
      .filter((d) => d.kind === 'first-rank')
      .map((d) => [d.spellId, d.store, d.whatstraining]),
    [
      [3029, 1082, 16942],
      [5201, 1082, 16942],
    ],
  );
});

test("races stay WhatsTraining's where it lists the spell, as the store names no race above 8", () => {
  const { rows, disagreements } = compileTraining(INPUTS);
  assert.deepEqual(rowOf(rows, 'PRIEST', 19236), [
    'PRIEST',
    19236,
    10,
    1500,
    0,
    [3, 95],
    undefined,
    undefined,
  ]);
  assert.deepEqual(
    disagreements.find((d) => d.kind === 'races'),
    { kind: 'races', class: 'PRIEST', spellId: 19236, store: [3], whatstraining: [3, 95] },
  );
});

test("a spell no store trainer teaches keeps WhatsTraining's values; riding for every class is no class spell", () => {
  const { rows, disagreements } = compileTraining(INPUTS);
  assert.deepEqual(rowOf(rows, 'DRUID', 5487), [
    'DRUID',
    5487,
    10,
    0,
    0,
    undefined,
    undefined,
    undefined,
  ]);
  assert.deepEqual(
    disagreements.find((d) => d.spellId === 5487),
    { kind: 'whatstraining-only', class: 'DRUID', spellId: 5487, whatstraining: null },
  );
  assert.equal(rows.filter((r) => r[1] === 33391).length, 0);
});

test('a Beast Training spell a trainer sells the hunter is a pet ability', () => {
  const { rows, tables } = compileTraining(INPUTS);
  assert.deepEqual(rowOf(rows, 'HUNTER', 4195), [
    'HUNTER',
    4195,
    10,
    10,
    2,
    undefined,
    undefined,
    undefined,
  ]);
  assert.deepEqual(tables.pets, { 4195: true });
});

test("profession ranks take the store trainer's price and weapon masters the store's spawn", () => {
  const { tables, disagreements } = compileTraining(INPUTS);
  assert.deepEqual(tables.ranks, {
    186: [
      {
        spell: 2580,
        skill: 1,
        rank: 1,
        source: 'trainer',
        cost: 10,
        level: undefined,
        item: undefined,
        quests: undefined,
      },
    ],
  });
  assert.deepEqual(tables.weapons[227].masters, {
    Horde: [{ npc: 3044, name: 'Miles Welsh', uiMapId: 1456, x: 26.2, y: 76.8 }],
  });
  assert.deepEqual(
    disagreements
      .filter((d) => d.kind === 'rank-cost' || d.kind === 'weapon-master')
      .map((d) => d.kind)
      .sort(),
    ['rank-cost', 'weapon-master'],
  );
  assert.deepEqual(tables.groups, { DRUID: [[5487, 9634]] });
  assert.deepEqual(tables.factions, { DRUID: { Horde: [{ id: 81, city: true }] } });
  assert.equal(tables.tomes[0].itemId, 16302);
});

async function built(t) {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-training-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  const store = join(out, 'store');
  const wt = join(out, 'out', 'whatstraining');
  mkdirSync(store);
  mkdirSync(wt, { recursive: true });
  const jsonl = (records) => records.map((r) => JSON.stringify(r)).join('\n');
  writeFileSync(
    join(store, 'zone.jsonl'),
    JSON.stringify({
      id: 1638,
      type: 'zone',
      fields: { name: 'Thunder Bluff', extra: { uiMapId: 1456 } },
    }),
  );
  writeFileSync(join(store, 'spell.jsonl'), jsonl(SPELLS));
  writeFileSync(join(store, 'npc.jsonl'), jsonl(NPCS));
  writeFileSync(join(store, 'talent.jsonl'), jsonl(TALENTS));
  writeFileSync(join(wt, 'spell.jsonl'), jsonl(WT_SPELLS));
  writeFileSync(join(wt, 'class.jsonl'), jsonl(WT_CLASSES));
  const report = await buildData({ storeDir: store, outRoot: out, patrols: new Map() });
  const lua = await createEngine();
  t.after(() => lua.global.close());
  for (const f of ['Begin.lua', 'Zones.lua', 'Training.lua'])
    await lua.doString(readFileSync(join(out, 'Tauracle_Data', f), 'utf8'));
  await lua.doString('__addon_ns = {}');
  for (const f of [
    'Core/Boot.lua',
    'Core/ClientApi/Base.lua',
    'Core/ClientApi/Frames.lua',
    'Sources/TauracleData/Adapter.lua',
    'Sources/TauracleData/Trainer.lua',
  ]) {
    lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
    await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
  }
  return { lua, report };
}

const ask = async (lua, call) => {
  await lua.doString(
    `__answer = __addon_ns.SourceAdapters.TauracleDataTrainer.provides.TrainerSource:${call}`,
  );
  return globalAsJson(lua, '__answer');
};

test('the built TrainerSource answers each port method from Tauracle_Data', async (t) => {
  const { lua, report } = await built(t);
  assert.equal(report.domains.training.rows, 5, 'three druid spells, a priest and a hunter one');
  const spells = (await ask(lua, 'SpellsFor("DRUID", "Horde", 30, 6)')).sort(
    (a, b) => a.spellId - b.spellId,
  );
  assert.deepEqual(spells, [
    { spellId: 5177, level: 6, cost: 90, requiredIds: [5176] },
    { spellId: 5487, level: 10, cost: 0 },
    { spellId: 24974, level: 30, cost: 4600, requiredIds: [5570], requiredTalentId: 5570 },
  ]);
  assert.deepEqual(
    (await ask(lua, 'SpellsFor("DRUID", "Alliance", 30, 4)')).map((s) => s.spellId).sort(),
    [5177, 5487],
    'Insect Swarm 2 is sold only by a Horde trainer',
  );
  assert.deepEqual(
    await ask(lua, 'SpellsFor("PRIEST", "Alliance", 60, 1)'),
    [],
    'Desperate Prayer is for races 3 and 95',
  );
  assert.deepEqual(
    (await ask(lua, 'SpellsFor("PRIEST", "Alliance", 60, 95)')).map((s) => s.spellId),
    [19236],
  );
  assert.equal(
    await ask(lua, 'SpellsFor("SHAMAN", "Horde", 60, 2)'),
    null,
    'no shaman rows: no answer',
  );
  assert.deepEqual(await ask(lua, 'QuestSpells("DRUID", 6)'), [
    { spellId: 768, level: 20, quests: [98362], uiMapIds: [1456] },
  ]);
  assert.deepEqual(await ask(lua, 'QuestSpells("DRUID", 4)'), []);
  assert.deepEqual(await ask(lua, 'RankGroups("DRUID")'), [[5487, 9634]]);
  assert.deepEqual(await ask(lua, 'PetAbilities("HUNTER")'), { 4195: true });
  assert.deepEqual(await ask(lua, 'TrainerFactions("DRUID", "Horde")'), [{ id: 81, city: true }]);
  assert.deepEqual(await ask(lua, 'WeaponSkills("DRUID", "Horde")'), [
    {
      spellId: 227,
      cost: 1000,
      masters: [{ npc: 3044, name: 'Miles Welsh', uiMapId: 1456, x: 26.2, y: 76.8 }],
    },
  ]);
  assert.deepEqual(await ask(lua, 'Tomes("WARLOCK")'), [
    { itemId: 16302, level: 8, cost: 100, family: 'Imp', summonId: 688, taughtSpell: 20270 },
  ]);
  assert.deepEqual(await ask(lua, 'RankUps()'), {
    186: [{ spell: 2580, skill: 1, rank: 1, source: 'trainer', cost: 10 }],
  });
});

test('a store with spells but no WhatsTraining records fails the build, keeping the last good one', async (t) => {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-training-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  const store = join(out, 'store');
  mkdirSync(store);
  writeFileSync(join(store, 'zone.jsonl'), '');
  writeFileSync(join(store, 'spell.jsonl'), SPELLS.map((r) => JSON.stringify(r)).join('\n'));
  await assert.rejects(buildData({ storeDir: store, outRoot: out, patrols: new Map() }), {
    code: 'NO_WHATSTRAINING',
  });
});

test("given the installed addons, the build extracts WhatsTraining's records itself before compiling", async (t) => {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-training-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  const store = join(out, 'forever', 'store');
  mkdirSync(store, { recursive: true });
  writeFileSync(join(store, 'zone.jsonl'), '');
  writeFileSync(join(store, 'spell.jsonl'), '');
  const addonsDir = join(root, 'tests', 'fixtures', 'vendor', 'AddOns');
  await buildData({ storeDir: store, outRoot: out, patrols: new Map(), addonsDir });
  const lua = await createEngine();
  t.after(() => lua.global.close());
  for (const f of ['Begin.lua', 'Training.lua'])
    await lua.doString(readFileSync(join(out, 'Tauracle_Data', f), 'utf8'));
  await lua.doString(
    '__ids = {} for id in pairs(TauracleData.training.spells.DRUID) do __ids[#__ids + 1] = id end table.sort(__ids)',
  );
  assert.deepEqual(
    await globalAsJson(lua, '__ids'),
    [774, 1126, 1822, 3029, 8921],
    "the fixture Druid's trainer spells",
  );
});
