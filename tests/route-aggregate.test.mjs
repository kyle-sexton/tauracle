import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import {
  buildAggregate,
  levelGaps,
  onGivers,
  readForeverFacts,
  readQuestData,
  readQuestXp,
  renderAggregateLua,
} from '../tools/route.mjs';
import { readGlobals } from '../tools/lua.mjs';
import { tempDir } from './temp-dir.mjs';

const fixtures = join(import.meta.dirname, 'fixtures');
const zones = new Map([
  ['The Barrens', 1413],
  ['Stonetalon Mountains', 1442],
  ['Darkshore', 1439],
]);
const leveling = {
  asOf: '2026-11-19',
  sources: [{ id: 'S1', url: 'https://example.test/zones' }],
  factions: {
    Horde: [
      { from: 10, to: 17, zones: ['The Barrens'], source: 'S1' },
      { from: 18, to: 21, zones: ['Stonetalon Mountains', 'Nowhere'], source: 'S1' },
    ],
    Alliance: [{ from: 10, to: 16, zones: ['Darkshore'], source: 'S1' }],
  },
};

const build = async () =>
  buildAggregate({
    maps: readQuestData(join(fixtures, 'quests')),
    leveling,
    zones,
    xp: await readQuestXp(join(fixtures, 'questxp')),
  });

const steps = (guide) => guide.steps.map((s) => `${s.elements[0].kind}:${s.elements[0].questId}`);
const at = (list, key) => list.indexOf(key);

test('QuestXP reads the classic table, then the trace overlay on top of it', async () => {
  const xp = await readQuestXp(join(fixtures, 'questxp'));
  assert.deepEqual(xp.get(101), [12, 875]);
  assert.deepEqual(xp.get(105), [12, 650]);
  assert.deepEqual(xp.get(103), [14, 1100]);
  assert.equal(xp.get(999), undefined);
});

test('each faction gets one guide per band and zone, named by its levels, with every level band reported', async () => {
  const { factions, report } = await build();
  assert.deepEqual(
    factions.Horde.map((g) => g.name),
    ['10-17 The Barrens', '18-21 Stonetalon Mountains'],
  );
  assert.deepEqual(
    factions.Alliance.map((g) => g.name),
    ['10-16 Darkshore', '10-16 The Barrens'],
    'a zone the band does not name follows the named ones',
  );
  const barrens = factions.Horde[0];
  assert.deepEqual(
    { from: barrens.from, to: barrens.to, uiMapId: barrens.uiMapId, faction: barrens.faction },
    { from: 10, to: 17, uiMapId: 1413, faction: 'Horde' },
  );
  assert.equal(report.Horde.bands, 2);
  assert.equal(report.Horde.maxLevel, 21);
  assert.deepEqual(report.unresolvedZones, ['Nowhere']);
});

test('other faction, profession, repeatable, no-xp, unroutable and off-band quests are left out; elite and raid quests are routed behind the group guard, after the solo work', async () => {
  const { factions, report } = await build();
  const barrens = factions.Horde[0].steps;
  const horde = factions.Horde.flatMap((g) => g.steps.map((s) => s.elements[0].questId));
  for (const q of [106, 109, 111, 112, 113, 115, 118, 201])
    assert.ok(!horde.includes(q), `quest ${q} left out`);
  for (const q of [101, 102, 103, 105, 107, 110, 114, 116])
    assert.ok(horde.includes(q), `quest ${q} kept`);
  const guarded = (s) => s.guards.some((g) => g.kind === 'group');
  for (const q of [104, 108]) {
    const own = barrens.filter((s) => s.elements[0].questId === q);
    const kinds = own.map((s) => s.elements[0].kind);
    assert.ok(
      kinds.includes('accept') && kinds.includes('turnin'),
      `quest ${q} is accepted and turned in on the route (${kinds})`,
    );
    assert.ok(
      own.every(guarded),
      `every step of quest ${q} (Ogre Chief elite, Raid Call raid) carries the group guard`,
    );
  }
  assert.ok(
    barrens.filter((s) => ![104, 108].includes(s.elements[0].questId)).every((s) => !guarded(s)),
    'no solo step carries it',
  );
  const firstGroup = barrens.findIndex(guarded);
  assert.ok(
    barrens.slice(firstGroup).every(guarded),
    'the group steps come after every solo step of the guide',
  );
  assert.deepEqual(
    factions.Alliance[0].steps.map((s) => s.elements[0].questId),
    [201, 201, 201],
  );
  assert.deepEqual(report.excluded, { profession: 1, repeatable: 1, noxp: 1, unroutable: 2 });
  assert.deepEqual(report.grouped, { elite: 1, raid: 1 });
  assert.equal(report.Horde.offband, 1);
});

test('an unroutable quest names the end that is off the route, or the kind of the objective no source places on it', async () => {
  const { factions, report } = await build();
  assert.deepEqual(report.unroutable, { end: 1, 'objective:creature': 1 });
  assert.deepEqual(report.unroutableQuests, [
    { id: 113, name: 'Into the Caverns', reason: 'objective:creature' },
    { id: 118, name: 'Letter to the City', reason: 'end' },
  ]);
  assert.ok(
    factions.Horde.every((g) => g.steps.every((s) => s.elements[0].kind !== 'complete' || s.point)),
    'every objective step has a point',
  );
});

test('a band no quest fills widens the band before it, so the levels stay contiguous and gaps are none', async () => {
  const contiguous = {
    ...leveling,
    factions: {
      Horde: [
        { from: 1, to: 9, zones: ['Darkshore'] },
        ...leveling.factions.Horde,
        { from: 22, to: 23, zones: ['Darkshore'] },
      ],
      Alliance: leveling.factions.Alliance,
    },
  };
  const { factions, report } = buildAggregate({
    maps: readQuestData(join(fixtures, 'quests')),
    leveling: contiguous,
    zones,
    xp: await readQuestXp(join(fixtures, 'questxp')),
  });
  assert.deepEqual(
    factions.Horde.map((g) => g.name),
    ['1-17 The Barrens', '18-23 Stonetalon Mountains'],
  );
  assert.equal(report.Horde.gaps, 'none');
  assert.equal(report.Alliance.gaps, 'none');
});

test('gaps list the levels no guide covers as single levels and ranges', () => {
  assert.equal(
    levelGaps(
      [
        { from: 1, to: 9 },
        { from: 12, to: 12 },
      ],
      1,
      14,
    ),
    '10-11,13-14',
  );
  assert.equal(
    levelGaps(
      [
        { from: 1, to: 5 },
        { from: 6, to: 6 },
      ],
      1,
      6,
    ),
    'none',
  );
  assert.equal(levelGaps([{ from: 2, to: 5 }], 1, 6), '1,6');
});

test('class and race quests carry a route filter; a full faction mask, Skyborne included, carries none', async () => {
  const { factions } = await build();
  const byAccept = Object.fromEntries(
    factions.Horde[0].steps
      .filter((s) => s.elements[0].kind === 'accept')
      .map((s) => [s.elements[0].questId, s.filter ?? null]),
  );
  assert.equal(byAccept[105], 'Warrior');
  assert.equal(byAccept[107], 'Tauren');
  assert.equal(byAccept[101], null);
  assert.equal(byAccept[110], null);
});

test('inside a zone each quest goes accept, objectives, turn-in, prerequisites first, nearest point next', async () => {
  const { factions } = await build();
  const order = steps(factions.Horde[0]);
  for (const q of [101, 102, 103, 105, 107, 116]) {
    assert.ok(
      at(order, `accept:${q}`) < at(order, `complete:${q}`) &&
        at(order, `complete:${q}`) < at(order, `turnin:${q}`),
      `quest ${q} in order`,
    );
  }
  assert.ok(at(order, 'turnin:101') < at(order, 'accept:102'), 'prerequisite turned in first');
  assert.equal(order[0], 'accept:110', 'starts at the lowest-level quest');
  for (const q of [101, 105, 107])
    assert.ok(at(order, `accept:${q}`) < at(order, 'accept:103'), 'hub quests before the far one');
  assert.equal(
    order[at(order, 'accept:103') + 1],
    'complete:103',
    'the nearest open point comes next',
  );
  const kill = factions.Horde[0].steps[at(order, 'complete:103')];
  assert.deepEqual(kill.point, { uiMapId: 1413, zx: 0.22, zy: 0.82, space: 'map' });
});

test('steps say what to do, with quest xp; accept steps carry level and prerequisite guards', async () => {
  const { factions } = await build();
  const guide = factions.Horde[0];
  const accept101 = guide.steps.find(
    (s) => s.elements[0].kind === 'accept' && s.elements[0].questId === 101,
  );
  assert.equal(accept101.text, 'Accept');
  assert.equal(accept101.elements[0].text, 'Raptor Hunt (875 xp)');
  const kill101 = guide.steps.find(
    (s) => s.elements[0].kind === 'complete' && s.elements[0].questId === 101,
  );
  assert.equal(kill101.text, 'Kill Sunscale Raptor');
  assert.deepEqual(kill101.elements[0], {
    kind: 'complete',
    questId: 101,
    objective: 1,
    text: 'Raptor Hunt',
  });
  const accept102 = guide.steps.find(
    (s) => s.elements[0].kind === 'accept' && s.elements[0].questId === 102,
  );
  assert.deepEqual(accept102.guards, [
    { kind: 'minlevel', level: 10 },
    { kind: 'anyTurnedIn', questIds: [101] },
  ]);
  const accept116 = guide.steps.find(
    (s) => s.elements[0].kind === 'accept' && s.elements[0].questId === 116,
  );
  assert.deepEqual(accept116.guards, [
    { kind: 'minlevel', level: 10 },
    { kind: 'noneTaken', questIds: [117] },
  ]);
  const turnin110 = guide.steps.find(
    (s) => s.elements[0].kind === 'turnin' && s.elements[0].questId === 110,
  );
  assert.equal(turnin110.text, 'Turn in');
  assert.deepEqual(turnin110.point, { uiMapId: 1413, zx: 0.3, zy: 0.3, space: 'map' });
});

test('the rendered aggregate loads in Lua and matches the fixture the Lua specs replay', async () => {
  const lua = renderAggregateLua(await build());
  assert.match(lua, /^-- Generated by tools\/route\.mjs --aggregate/);
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${lua}]==]))("Tauracle", ns)`, ['ns']);
  assert.equal(ns.GeneratedAggregate.factions.Horde[0].steps[0].elements[0].questId, 110);
  const fixture = join(fixtures, 'route', 'Aggregate.lua');
  if (process.env.TAURACLE_WRITE_FIXTURES === '1') writeFileSync(fixture, `-- synthetic\n${lua}`);
  assert.equal(`-- synthetic\n${lua}`, readFileSync(fixture, 'utf8'));
});

test('--aggregate with no Tauracle_Data names the tools/data.mjs step, writes nothing and exits 1', (t) => {
  const dir = tempDir(t, 'taur-agg-');
  const out = join(dir, 'Aggregate.lua');
  const tool = join(import.meta.dirname, '..', 'tools', 'route.mjs');
  const run = spawnSync(
    process.execPath,
    [tool, '--aggregate', '--data-addon', join(dir, 'Tauracle_Data'), '--out', out],
    { encoding: 'utf8' },
  );
  assert.equal(run.status, 1);
  assert.match(run.stderr, /no Zones\.lua at .*Tauracle_Data/);
  assert.match(run.stderr, /node tools\/data\.mjs/);
  assert.equal(run.stdout, '');
  assert.equal(existsSync(out), false);
});

test("a collect objective with one dropper moves to its spawns only where they share a zone with the objective's own points", () => {
  const objective = (npcs) => ({
    objectives: [{ kind: 'item', id: 5026, npcs, points: [{ uiMapId: 1413, x: 0.5, y: 0.25 }] }],
  });
  const npcs = new Map([
    [1174, { id: 1174, points: [{ uiMapId: 1432, x: 0.35, y: 0.2 }] }],
    [3269, { id: 3269, points: [{ uiMapId: 1413, x: 0.54, y: 0.25 }] }],
  ]);
  const near = { uiMapId: 1434, x: 0.39, y: 0.52 };
  const far = { uiMapId: 1434, x: 0.28, y: 0.18 };
  const shards = (friendly) =>
    onGivers(
      {
        id: 605,
        level: 35,
        objectives: [{ kind: 'item', id: 3918, npcs: [689, 1550], points: [near, far] }],
      },
      new Map([
        [689, { id: 689, minLevel: 34, points: [far] }],
        [1550, { id: 1550, minLevel: 41, friendly, points: [near] }],
      ]),
    ).objectives[0].points;
  assert.deepEqual(shards(), [far], 'not at a mob more than three levels above the quest (605)');
  assert.deepEqual(shards('AH'), [near, far], "a vendor's level says nothing (555)");
  assert.deepEqual(
    onGivers(objective([1174]), npcs).objectives[0].points,
    [{ uiMapId: 1413, x: 0.5, y: 0.25 }],
    'a Loch Modan dropper leaves the Barrens points',
  );
  assert.deepEqual(
    onGivers(objective([3269]), npcs).objectives[0].points,
    [{ uiMapId: 1413, x: 0.54, y: 0.25 }],
    'a Barrens dropper takes its own spawns',
  );
});

test('a scripted quest of a giver that walks far is taken where it stops; any other giver on its walk', () => {
  const stop = { uiMapId: 1443, x: 0.665, y: 0.375 };
  const giver = (points) =>
    new Map([[11625, { id: 11625, points: [stop], paths: [{ uiMapId: 1443, points }] }]]);
  const starts = (special, points) =>
    onGivers({ id: 5821, special, starts: [stop], starters: [11625] }, giver(points)).starts;
  const far = [
      [0.665, 0.375],
      [0.581, 0.636],
    ],
    loop = [
      [0.665, 0.375],
      [0.68, 0.38],
    ];
  assert.deepEqual(starts(2, far), [stop]);
  assert.deepEqual(
    starts(0, far).map((p) => p.y),
    [0.375, 0.636],
  );
  assert.deepEqual(
    starts(2, loop).map((p) => p.y),
    [0.375, 0.38],
  );
});

test('the store facts name the droppers of each item, from its npcDrops and drop sources, and where those droppers spawn', async (t) => {
  const store = tempDir(t, 'taur-drops-');
  const rows = (list) => `${list.map((r) => JSON.stringify(r)).join('\n')}\n`;
  writeFileSync(
    join(store, 'item.jsonl'),
    rows([
      {
        id: 6655,
        type: 'item',
        fields: {
          name: 'Glowing Ember',
          extra: { npcDrops: [5893, 268763] },
          sources: [{ chance: 100, id: 5893, kind: 'drop' }],
        },
      },
      {
        id: 9061,
        type: 'item',
        fields: {
          name: 'Goblin Rocket Fuel',
          sources: [
            { id: 14224, kind: 'drop' },
            { id: 11456, kind: 'craft' },
          ],
        },
      },
    ]),
  );
  writeFileSync(
    join(store, 'npc.jsonl'),
    rows([
      {
        id: 5893,
        type: 'npc',
        fields: {
          name: 'Minor Manifestation of Fire',
          spawns: [
            { uiMapId: 1411, x: 38.4, y: 58.4 },
            { uiMapId: 1432, x: 31.8, y: 64.4 },
          ],
        },
      },
      {
        id: 14224,
        type: 'npc',
        fields: { name: '7:XT', spawns: [{ uiMapId: 1418, x: 2.8, y: 79.8 }] },
      },
      {
        id: 268763,
        type: 'npc',
        fields: { name: 'Manifestation of Flames', spawns: [{ uiMapId: 2521, x: 40, y: 60 }] },
      },
      {
        id: 3,
        type: 'npc',
        fields: { name: 'Flesh Eater', spawns: [{ uiMapId: 1431, x: 1, y: 1 }] },
      },
    ]),
  );
  const facts = await readForeverFacts(store);
  assert.deepEqual(
    [...facts.droppers.get(6655)].sort((a, b) => a - b),
    [5893, 268763],
  );
  assert.deepEqual([...facts.droppers.get(9061)], [14224], 'a craft source drops nothing');
  assert.deepEqual([...facts.spawnZones.get(268763)], [2521]);
  assert.deepEqual(
    [...facts.spawnZones.get(5893)].sort((a, b) => a - b),
    [1411, 1432],
  );
  assert.equal(facts.spawnZones.has(3), false, 'an NPC that drops none of the items is not read');
});

test('a collect objective keeps its own points when another dropper the store names spawns where the QuestieDB dropper leaves out', () => {
  const own = [
    { uiMapId: 1411, x: 0.38, y: 0.58 },
    { uiMapId: 2521, x: 0.4, y: 0.6 },
  ];
  const quest = { objectives: [{ kind: 'item', id: 6655, npcs: [5893], points: own }] };
  const npcs = new Map([[5893, { id: 5893, points: [{ uiMapId: 1411, x: 0.384, y: 0.584 }] }]]);
  const store = (zone) => ({
    droppers: new Map([[6655, new Set([5893, 268763])]]),
    spawnZones: new Map([
      [5893, new Set([1411])],
      [268763, new Set([zone])],
    ]),
  });
  assert.deepEqual(
    onGivers(quest, npcs, new Map(), undefined, store(2521)).objectives[0].points,
    own,
    'Glowing Ember: the store has the Manifestation of Flames on Verdantis River drop it too',
  );
  assert.deepEqual(
    onGivers(quest, npcs, new Map(), undefined, store(1411)).objectives[0].points,
    [{ uiMapId: 1411, x: 0.384, y: 0.584 }],
    'another dropper in the zone of the QuestieDB dropper leaves the swap to his spawns',
  );
});
