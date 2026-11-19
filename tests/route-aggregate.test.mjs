import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildAggregate, levelGaps, readQuestData, readQuestXp, renderAggregateLua } from '../tools/route.mjs';
import { readGlobals } from '../tools/lua.mjs';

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

const build = async () => buildAggregate({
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
  assert.deepEqual(factions.Horde.map((g) => g.name), ['10-17 The Barrens', '18-21 Stonetalon Mountains']);
  assert.deepEqual(factions.Alliance.map((g) => g.name), ['10-16 Darkshore']);
  const barrens = factions.Horde[0];
  assert.deepEqual({ from: barrens.from, to: barrens.to, uiMapId: barrens.uiMapId, faction: barrens.faction }, { from: 10, to: 17, uiMapId: 1413, faction: 'Horde' });
  assert.equal(report.Horde.bands, 2);
  assert.equal(report.Horde.maxLevel, 21);
  assert.deepEqual(report.unresolvedZones, ['Nowhere']);
});

test('other faction, elite, raid, profession, repeatable, no-xp, unroutable and off-band quests are left out', async () => {
  const { factions, report } = await build();
  const horde = factions.Horde.flatMap((g) => g.steps.map((s) => s.elements[0].questId));
  for (const q of [104, 106, 108, 109, 111, 112, 115, 118, 201]) assert.ok(!horde.includes(q), `quest ${q} left out`);
  for (const q of [101, 102, 103, 105, 107, 110, 113, 114, 116]) assert.ok(horde.includes(q), `quest ${q} kept`);
  assert.deepEqual(factions.Alliance[0].steps.map((s) => s.elements[0].questId), [201, 201, 201]);
  assert.deepEqual(report.excluded, { elite: 1, raid: 1, profession: 1, repeatable: 1, noxp: 1, unroutable: 1 });
  assert.equal(report.Horde.offband, 1);
});

test('an unroutable quest names the end that is off the route; one whose only objective is off it stays, that objective as text', async () => {
  const { factions, report } = await build();
  assert.deepEqual(report.unroutable, { end: 1 });
  assert.deepEqual(report.unroutableQuests, [{ id: 118, name: 'Letter to the City', reason: 'end' }]);
  assert.equal(report.textObjectives, 1);
  const order = steps(factions.Horde[0]);
  const kill = factions.Horde[0].steps[at(order, 'complete:113')];
  assert.equal(kill.text, 'Kill Deviate Ravager x3');
  assert.equal(kill.point, undefined, 'no point to walk to');
  assert.ok(at(order, 'accept:113') < at(order, 'complete:113') && at(order, 'complete:113') < at(order, 'turnin:113'));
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
  assert.equal(kill101.text, 'Kill Sunscale Raptor x6');
  assert.deepEqual(kill101.elements[0], { kind: 'complete', questId: 101, objective: 1, text: 'Raptor Hunt' });
  const accept102 = guide.steps.find((s) => s.elements[0].kind === 'accept' && s.elements[0].questId === 102);
  assert.deepEqual(accept102.guards, [{ kind: 'minlevel', level: 10 }, { kind: 'anyTurnedIn', questIds: [101] }]);
  const accept116 = guide.steps.find((s) => s.elements[0].kind === 'accept' && s.elements[0].questId === 116);
  assert.deepEqual(accept116.guards, [{ kind: 'minlevel', level: 10 }, { kind: 'noneTurnedIn', questIds: [117] }]);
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

test('the rendered aggregate loads in Lua and matches the fixture the Lua specs replay', async () => {
  const lua = renderAggregateLua(await build());
  assert.match(lua, /^-- Generated by tools\/route\.mjs --aggregate/);
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${lua}]==]))("Tauracle", ns)`, ['ns']);
  assert.equal(ns.GeneratedAggregate.factions.Horde[0].steps[0].elements[0].questId, 110);
  const fixture = join(fixtures, 'route', 'Aggregate.lua');
  // TAURACLE_WRITE_FIXTURES=1 rewrites the fixture after a deliberate change to the builder.
  // The fixture's first line is its licence notice (tests/fixture-licence.test.mjs); the rest is the tool's output.
  if (process.env.TAURACLE_WRITE_FIXTURES === '1') writeFileSync(fixture, `-- synthetic\n${lua}`);
  assert.equal(`-- synthetic\n${lua}`, readFileSync(fixture, 'utf8'));
});

test('--aggregate with no quest data names the in-game step, writes nothing and exits 1', () => {
  const dir = mkdtempSync(join(tmpdir(), 'taur-agg-'));
  const out = join(dir, 'Aggregate.lua');
  const tool = join(import.meta.dirname, '..', 'tools', 'route.mjs');
  const run = spawnSync(process.execPath, [tool, '--aggregate', '--data', join(dir, 'quests'), '--out', out], { encoding: 'utf8' });
  assert.equal(run.status, 1);
  assert.match(run.stderr, /no quest data in .*quests/);
  assert.match(run.stderr, /\/taur dump quests all/);
  assert.match(run.stderr, /node tools\/snapshot\.mjs --all/);
  assert.equal(run.stdout, '');
  assert.equal(existsSync(out), false);
});
