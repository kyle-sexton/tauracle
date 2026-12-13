import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { compileMobs, readMobs, renderMobsLua } from '../tools/data.mjs';
import { buildAggregate, levelGaps, onGivers, readForeverFacts, readQuestData, readQuestXp, renderAggregateLua } from '../tools/route.mjs';
import { readGlobals } from '../tools/lua.mjs';
import { tempDir } from './temp-dir.mjs';

const fixtures = join(import.meta.dirname, 'fixtures');
const zones = new Map([['The Barrens', 1413], ['Stonetalon Mountains', 1442], ['Darkshore', 1439]]);
const leveling = {
  asOf: '2026-11-19',
  sources: [{ id: 'S1', url: 'https://example.test/zones' }],
  factions: {
    Horde: [{ from: 10, to: 17, zones: ['The Barrens'], source: 'S1' }, { from: 18, to: 21, zones: ['Stonetalon Mountains', 'Nowhere'], source: 'S1' }],
    Alliance: [{ from: 10, to: 16, zones: ['Darkshore'], source: 'S1' }],
  },
};

const BOTH = ['Alliance', 'Horde'];
const MOBS = [
  [900, { level: 15, elite: true, hostile: BOTH }],
  [901, { level: 12, elite: false, hostile: BOTH }],
  [902, { level: 16, elite: false, hostile: BOTH }],
  [903, { level: 55, elite: true, hostile: ['Alliance'] }],
];

const build = async ({ npcs = [], mobs = [] } = {}) => buildAggregate({
  maps: [...readQuestData(join(fixtures, 'quests')), { uiMapId: 1413, quests: [], npcs }],
  leveling,
  zones,
  xp: await readQuestXp(join(fixtures, 'questxp')),
  mobs: new Map([...MOBS, ...mobs]),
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
  assert.deepEqual(factions.Horde.map((g) => g.name), ['10-17 The Barrens', '18-21 Stonetalon Mountains']);
  assert.deepEqual(factions.Alliance.map((g) => g.name), ['10-16 Darkshore', '10-16 The Barrens'], 'a zone the band does not name follows the named ones');
  const barrens = factions.Horde[0];
  assert.deepEqual({ from: barrens.from, to: barrens.to, uiMapId: barrens.uiMapId, faction: barrens.faction }, { from: 10, to: 17, uiMapId: 1413, faction: 'Horde' });
  assert.equal(report.Horde.bands, 2);
  assert.equal(report.Horde.maxLevel, 21);
  assert.deepEqual(report.unresolvedZones, ['Nowhere']);
});

test('other faction, profession, repeatable, no-xp, unroutable and off-band quests are left out; elite and raid quests are routed behind the group guard, after the solo work', async () => {
  const { factions, report } = await build();
  const barrens = factions.Horde[0].steps;
  const horde = factions.Horde.flatMap((g) => g.steps.map((s) => s.elements[0].questId));
  for (const q of [106, 109, 111, 112, 113, 115, 118, 201]) assert.ok(!horde.includes(q), `quest ${q} left out`);
  for (const q of [101, 102, 103, 105, 107, 110, 114, 116]) assert.ok(horde.includes(q), `quest ${q} kept`);
  const guarded = (s) => s.guards.some((g) => g.kind === 'group');
  for (const q of [104, 108]) {
    const own = barrens.filter((s) => s.elements[0].questId === q);
    const kinds = own.map((s) => s.elements[0].kind);
    assert.ok(kinds.includes('accept') && kinds.includes('turnin'), `quest ${q} is accepted and turned in on the route (${kinds})`);
    assert.ok(own.every(guarded), `every step of quest ${q} (Ogre Chief elite, Raid Call raid) carries the group guard`);
  }
  assert.ok(barrens.filter((s) => ![104, 108].includes(s.elements[0].questId)).every((s) => !guarded(s)), 'no solo step carries it');
  const firstGroup = barrens.findIndex(guarded);
  assert.ok(barrens.slice(firstGroup).every(guarded), 'the group steps come after every solo step of the guide');
  assert.deepEqual(factions.Alliance[0].steps.map((s) => s.elements[0].questId), [201, 201, 201]);
  assert.deepEqual(report.excluded, { profession: 1, repeatable: 1, noxp: 1, unroutable: 2 });
  assert.deepEqual(report.grouped, { elite: 1, raid: 1 });
  assert.equal(report.Horde.offband, 1);
});

test('an unroutable quest names the end that is off the route, or the kind of the objective no source places on it', async () => {
  const { factions, report } = await build();
  assert.deepEqual(report.unroutable, { end: 1, 'objective:creature': 1 });
  assert.deepEqual(report.unroutableQuests, [{ id: 113, name: 'Into the Caverns', reason: 'objective:creature' }, { id: 118, name: 'Letter to the City', reason: 'end' }]);
  assert.ok(factions.Horde.every((g) => g.steps.every((s) => s.elements[0].kind !== 'complete' || s.point)), 'every objective step has a point');
});

test('a band no quest fills widens the band before it, so the levels stay contiguous and gaps are none', async () => {
  const contiguous = {
    ...leveling,
    factions: {
      Horde: [{ from: 1, to: 9, zones: ['Darkshore'] }, ...leveling.factions.Horde, { from: 22, to: 23, zones: ['Darkshore'] }],
      Alliance: leveling.factions.Alliance,
    },
  };
  const { factions, report } = buildAggregate({ maps: readQuestData(join(fixtures, 'quests')), leveling: contiguous, zones, xp: await readQuestXp(join(fixtures, 'questxp')) });
  assert.deepEqual(factions.Horde.map((g) => g.name), ['1-17 The Barrens', '18-23 Stonetalon Mountains']);
  assert.equal(report.Horde.gaps, 'none');
  assert.equal(report.Alliance.gaps, 'none');
});

test('gaps list the levels no guide covers as single levels and ranges', () => {
  assert.equal(levelGaps([{ from: 1, to: 9 }, { from: 12, to: 12 }], 1, 14), '10-11,13-14');
  assert.equal(levelGaps([{ from: 1, to: 5 }, { from: 6, to: 6 }], 1, 6), 'none');
  assert.equal(levelGaps([{ from: 2, to: 5 }], 1, 6), '1,6');
});

test('class and race quests carry a route filter; a full faction mask, Skyborne included, carries none', async () => {
  const { factions } = await build();
  const byAccept = Object.fromEntries(factions.Horde[0].steps.filter((s) => s.elements[0].kind === 'accept').map((s) => [s.elements[0].questId, s.filter ?? null]));
  assert.equal(byAccept[105], 'Warrior');
  assert.equal(byAccept[107], 'Tauren');
  assert.equal(byAccept[101], null);
  assert.equal(byAccept[110], null);
});

test('inside a zone each quest goes accept, objectives, turn-in, prerequisites first, nearest point next', async () => {
  const { factions } = await build();
  const order = steps(factions.Horde[0]);
  for (const q of [101, 102, 103, 105, 107, 116]) {
    assert.ok(at(order, `accept:${q}`) < at(order, `complete:${q}`) && at(order, `complete:${q}`) < at(order, `turnin:${q}`), `quest ${q} in order`);
  }
  assert.ok(at(order, 'turnin:101') < at(order, 'accept:102'), 'prerequisite turned in first');
  assert.equal(order[0], 'accept:110', 'starts at the lowest-level quest');
  for (const q of [101, 105, 107]) assert.ok(at(order, `accept:${q}`) < at(order, 'accept:103'), 'hub quests before the far one');
  assert.equal(order[at(order, 'accept:103') + 1], 'complete:103', 'the nearest open point comes next');
  const kill = factions.Horde[0].steps[at(order, 'complete:103')];
  assert.deepEqual(kill.point, { uiMapId: 1413, zx: 0.22, zy: 0.82, space: 'map' });
});

test('steps say what to do, with quest xp; accept steps carry level and prerequisite guards', async () => {
  const { factions } = await build();
  const guide = factions.Horde[0];
  const accept101 = guide.steps.find((s) => s.elements[0].kind === 'accept' && s.elements[0].questId === 101);
  assert.equal(accept101.text, 'Accept');
  assert.equal(accept101.elements[0].text, 'Raptor Hunt (875 xp)');
  const kill101 = guide.steps.find((s) => s.elements[0].kind === 'complete' && s.elements[0].questId === 101);
  assert.equal(kill101.text, 'Kill Sunscale Raptor');
  assert.deepEqual(kill101.elements[0], { kind: 'complete', questId: 101, objective: 1, text: 'Raptor Hunt' });
  const accept102 = guide.steps.find((s) => s.elements[0].kind === 'accept' && s.elements[0].questId === 102);
  assert.deepEqual(accept102.guards, [{ kind: 'minlevel', level: 10 }, { kind: 'anyTurnedIn', questIds: [101] }]);
  const accept116 = guide.steps.find((s) => s.elements[0].kind === 'accept' && s.elements[0].questId === 116);
  assert.deepEqual(accept116.guards, [{ kind: 'minlevel', level: 10 }, { kind: 'noneTaken', questIds: [117] }]);
  const turnin110 = guide.steps.find((s) => s.elements[0].kind === 'turnin' && s.elements[0].questId === 110);
  assert.equal(turnin110.text, 'Turn in');
  assert.deepEqual(turnin110.point, { uiMapId: 1413, zx: 0.3, zy: 0.3, space: 'map' });
});

test('dangers: hostile elites and NPCs 3+ levels above the band near a step; friendly guards and weak mobs are not', async () => {
  const { factions } = await build();
  const order = steps(factions.Horde[0]);
  const near = (key) => factions.Horde[0].steps[at(order, key)].dangers;
  assert.deepEqual(near('complete:101'), [{ name: 'Kolkar Bloodcharger', level: 15, elite: true }]);
  assert.deepEqual(near('complete:103'), [{ name: 'Razormane Mystic', level: 16, elite: false }]);
  assert.deepEqual(near('accept:110'), []);
  assert.deepEqual(factions.Alliance[0].steps[1].dangers, [{ name: 'Crossroads Guard', level: 55, elite: true }]);
});

test('dangers: an NPC the threat check has no hostile mob for (a pet, a neutral mob) is none, and the level shown is the mob\'s, not a placeholder', async () => {
  const points = [{ uiMapId: 1413, x: 0.56, y: 0.56 }];
  const { factions } = await build({
    npcs: [
      { id: 904, name: 'Imp', minLevel: 60, maxLevel: 60, rank: 0, points },
      { id: 905, name: 'Plains Wanderer', minLevel: 40, maxLevel: 40, rank: 1, points },
      { id: 906, name: 'Emberstrife', minLevel: 0, maxLevel: 9999, rank: 1, points },
      { id: 907, name: 'Nameless Horror', minLevel: 9999, maxLevel: 9999, rank: 0, points },
    ],
    mobs: [[905, { level: 40, elite: true, hostile: [] }], [906, { level: 61, elite: true, hostile: BOTH }], [907, { elite: false, hostile: BOTH }]],
  });
  const order = steps(factions.Horde[0]);
  assert.deepEqual(factions.Horde[0].steps[at(order, 'complete:101')].dangers, [{ name: 'Emberstrife', level: 61, elite: true }, { name: 'Kolkar Bloodcharger', level: 15, elite: true }]);
});

test('the mobs read back from a compiled Mobs.lua: level, elite and the factions each is hostile to, with no level where the store has only a placeholder', async (t) => {
  const npc = (id, level, classification, react) => ({ id, type: 'npc', fields: { name: `Mob ${id}`, level, extra: { classification, react }, spawns: [{ uiMapId: 1413, x: 50, y: 50 }] } });
  const { rows, ...rest } = compileMobs([npc(1, 20, 1, [-1, -1]), npc(2, 55, 1, [-1, 1]), npc(3, 12, 0, [0, 0]), npc(4, 30, 4, [1, -1]), npc(5, 60, 0, [1, 1]), npc(6, 9999, 3, [-1, -1])]);
  const dir = tempDir(t, 'taur-mobs-');
  const body = renderMobsLua(rows, rest);
  writeFileSync(join(dir, 'Mobs.lua'), ['TauracleData = {}', body].join('\n'));
  assert.deepEqual(await readMobs(dir), new Map([
    [1, { level: 20, elite: true, hostile: BOTH }],
    [2, { level: 55, elite: true, hostile: ['Alliance'] }],
    [3, { level: 12, elite: false, hostile: [] }],
    [4, { level: 30, elite: false, hostile: ['Horde'] }],
    [6, { level: undefined, elite: true, hostile: BOTH }],
  ]));
});

test('the rendered aggregate loads in Lua and matches the fixture the Lua specs replay', async () => {
  const lua = renderAggregateLua(await build());
  assert.match(lua, /^-- Generated by tools\/route\.mjs --aggregate/);
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${lua}]==]))("Tauracle", ns)`, ['ns']);
  assert.equal(ns.GeneratedAggregate.factions.Horde[0].steps[0].elements[0].questId, 110);
  const fixture = join(fixtures, 'route', 'Aggregate.lua');
  // The fixture's first line is its licence notice (tests/fixture-licence.test.mjs); the rest is the tool's output.
  if (process.env.TAURACLE_WRITE_FIXTURES === '1') writeFileSync(fixture, `-- synthetic\n${lua}`);
  assert.equal(`-- synthetic\n${lua}`, readFileSync(fixture, 'utf8'));
});

test('--aggregate with no Tauracle_Data names the tools/data.mjs step, writes nothing and exits 1', (t) => {
  const dir = tempDir(t, 'taur-agg-');
  const out = join(dir, 'Aggregate.lua');
  const tool = join(import.meta.dirname, '..', 'tools', 'route.mjs');
  const run = spawnSync(process.execPath, [tool, '--aggregate', '--data-addon', join(dir, 'Tauracle_Data'), '--out', out], { encoding: 'utf8' });
  assert.equal(run.status, 1);
  assert.match(run.stderr, /no Zones\.lua at .*Tauracle_Data/);
  assert.match(run.stderr, /node tools\/data\.mjs/);
  assert.equal(run.stdout, '');
  assert.equal(existsSync(out), false);
});

test('a collect objective with one dropper moves to its spawns only where they share a zone with the objective\'s own points', () => {
  const objective = (npcs) => ({ objectives: [{ kind: 'item', id: 5026, npcs, points: [{ uiMapId: 1413, x: 0.5, y: 0.25 }] }] });
  const npcs = new Map([[1174, { id: 1174, points: [{ uiMapId: 1432, x: 0.35, y: 0.2 }] }], [3269, { id: 3269, points: [{ uiMapId: 1413, x: 0.54, y: 0.25 }] }]]);
  assert.deepEqual(onGivers(objective([1174]), npcs).objectives[0].points, [{ uiMapId: 1413, x: 0.5, y: 0.25 }], 'a Loch Modan dropper leaves the Barrens points');
  assert.deepEqual(onGivers(objective([3269]), npcs).objectives[0].points, [{ uiMapId: 1413, x: 0.54, y: 0.25 }], 'a Barrens dropper takes its own spawns');
});

test('the store facts name the droppers of each item, from its npcDrops and drop sources, and where those droppers spawn', async (t) => {
  const store = tempDir(t, 'taur-drops-');
  const rows = (list) => `${list.map((r) => JSON.stringify(r)).join('\n')}\n`;
  writeFileSync(join(store, 'item.jsonl'), rows([
    { id: 6655, type: 'item', fields: { name: 'Glowing Ember', extra: { npcDrops: [5893, 268763] }, sources: [{ chance: 100, id: 5893, kind: 'drop' }] } },
    { id: 9061, type: 'item', fields: { name: 'Goblin Rocket Fuel', sources: [{ id: 14224, kind: 'drop' }, { id: 11456, kind: 'craft' }] } },
  ]));
  writeFileSync(join(store, 'npc.jsonl'), rows([
    { id: 5893, type: 'npc', fields: { name: 'Minor Manifestation of Fire', spawns: [{ uiMapId: 1411, x: 38.4, y: 58.4 }, { uiMapId: 1432, x: 31.8, y: 64.4 }] } },
    { id: 14224, type: 'npc', fields: { name: '7:XT', spawns: [{ uiMapId: 1418, x: 2.8, y: 79.8 }] } },
    { id: 268763, type: 'npc', fields: { name: 'Manifestation of Flames', spawns: [{ uiMapId: 2521, x: 40, y: 60 }] } },
    { id: 3, type: 'npc', fields: { name: 'Flesh Eater', spawns: [{ uiMapId: 1431, x: 1, y: 1 }] } },
  ]));
  const facts = await readForeverFacts(store);
  assert.deepEqual([...facts.droppers.get(6655)].sort((a, b) => a - b), [5893, 268763]);
  assert.deepEqual([...facts.droppers.get(9061)], [14224], 'a craft source drops nothing');
  assert.deepEqual([...facts.spawnZones.get(268763)], [2521]);
  assert.deepEqual([...facts.spawnZones.get(5893)].sort((a, b) => a - b), [1411, 1432]);
  assert.equal(facts.spawnZones.has(3), false, 'an NPC that drops none of the items is not read');
});

test('a collect objective keeps its own points when another dropper the store names spawns where the QuestieDB dropper leaves out', () => {
  const own = [{ uiMapId: 1411, x: 0.38, y: 0.58 }, { uiMapId: 2521, x: 0.4, y: 0.6 }];
  const quest = { objectives: [{ kind: 'item', id: 6655, npcs: [5893], points: own }] };
  const npcs = new Map([[5893, { id: 5893, points: [{ uiMapId: 1411, x: 0.384, y: 0.584 }] }]]);
  const store = (zone) => ({ droppers: new Map([[6655, new Set([5893, 268763])]]), spawnZones: new Map([[5893, new Set([1411])], [268763, new Set([zone])]]) });
  assert.deepEqual(onGivers(quest, npcs, new Map(), undefined, store(2521)).objectives[0].points, own,
    'Glowing Ember: the store has the Manifestation of Flames on Verdantis River drop it too');
  assert.deepEqual(onGivers(quest, npcs, new Map(), undefined, store(1411)).objectives[0].points, [{ uiMapId: 1411, x: 0.384, y: 0.584 }],
    'another dropper in the zone of the QuestieDB dropper leaves the swap to his spawns');
});
