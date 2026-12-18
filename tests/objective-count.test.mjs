// QuestieDB stores no required amount for an objective: the number older quest data carried as `count` was its map
// icon (0, 3 EVENT, 5 TALK, 17 INTERACT) or, for a spell, the item it needs. No step text may show it, and no quest
// data may hold it.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { buildAggregate, FACTIONS, questDataDir } from '../tools/route.mjs';
import { stripObjectiveCounts, stripQuestDataCounts } from '../tools/snapshot.mjs';
import { tempDir } from './temp-dir.mjs';

const root = join(import.meta.dirname, '..');
const P = (x, y) => ({ uiMapId: 1413, x, y });

// Each objective kind as data/quests holds it, and the step text the route gives it.
const KINDS = [
  { objective: { kind: 'creature', id: 300, name: 'Sunscale Raptor' }, step: 'Kill Sunscale Raptor' },
  { objective: { kind: 'object', id: 200, name: 'Water Pool' }, step: 'Use Water Pool' },
  { objective: { kind: 'item', id: 400, name: 'Raptor Horn' }, step: 'Collect Raptor Horn' },
  { objective: { kind: 'killcredit', id: 301, name: 'Deviate Ravager' }, step: 'Kill Deviate Ravager' },
  { objective: { kind: 'spell', id: 133 }, step: 'Cast Quest' },
];
// undefined: no count at all, as data/quests holds once stripped.
const ICONS = [0, 3, 5, 17, undefined];

const cases = KINDS.flatMap((k, i) => ICONS.map((icon, j) => ({ ...k, icon, questId: 1000 + i * 10 + j })));

function questData() {
  const quests = cases.map((c) => ({
    id: c.questId, name: 'Quest', level: 12, starts: [P(0.5, 0.5)], ends: [P(0.5, 0.5)],
    objectives: [{ ...c.objective, ...(c.icon === undefined ? {} : { count: c.icon }), points: [P(0.6, 0.6)] }],
  }));
  return { uiMapId: 1413, quests, npcs: [] };
}

test('a route step names each objective kind with no amount, whatever number older quest data carried', () => {
  const { factions } = buildAggregate({
    maps: [questData()],
    leveling: { asOf: '2026-12-03', sources: [], factions: { Horde: [{ from: 1, to: 60, zones: ['The Barrens'] }] } },
    zones: new Map([['The Barrens', 1413]]),
    xp: new Map(),
  });
  const steps = factions.Horde.flatMap((g) => g.steps).filter((s) => s.elements[0].kind === 'complete');
  assert.equal(steps.length, cases.length);
  for (const c of cases) {
    const step = steps.find((s) => s.elements[0].questId === c.questId);
    assert.equal(step.text, c.step, `${c.objective.kind} with count ${c.icon}`);
  }
});

test('stripping removes count from every objective of every kind and leaves the rest as it was', () => {
  const map = questData();
  const { map: out, stripped } = stripObjectiveCounts(map);
  assert.equal(stripped, KINDS.length * 4, 'one per kind and icon value 0, 3, 5, 17');
  for (const [i, q] of out.quests.entries()) {
    const { count, ...rest } = map.quests[i].objectives[0];
    assert.deepEqual(q.objectives[0], rest);
    assert.equal(Object.hasOwn(q.objectives[0], 'count'), false);
  }
  assert.equal(stripObjectiveCounts(out).stripped, 0);
});

test('stripping a quest data folder rewrites only files holding a count, and a second run changes nothing', (t) => {
  const dir = tempDir(t, 'taur-strip-');
  const clean = { uiMapId: 1411, quests: [{ id: 1, objectives: [{ kind: 'creature', id: 3 }] }], npcs: [] };
  writeFileSync(join(dir, '1413.json'), `${JSON.stringify(questData())}\n`);
  writeFileSync(join(dir, '1411.json'), `${JSON.stringify(clean, null, 1)}\n`);
  const cleanBytes = readFileSync(join(dir, '1411.json'), 'utf8');
  assert.deepEqual(stripQuestDataCounts(dir), { files: 2, changed: ['1413.json'], stripped: KINDS.length * 4 });
  const first = readFileSync(join(dir, '1413.json'), 'utf8');
  assert.equal(first.includes('"count"'), false);
  assert.equal(readFileSync(join(dir, '1411.json'), 'utf8'), cleanBytes);
  assert.deepEqual(stripQuestDataCounts(dir), { files: 2, changed: [], stripped: 0 });
  assert.equal(readFileSync(join(dir, '1413.json'), 'utf8'), first);
});

function objectivesWithCount(dir) {
  const found = [];
  for (const f of readdirSync(dir).filter((x) => x.endsWith('.json'))) {
    for (const q of JSON.parse(readFileSync(join(dir, f), 'utf8')).quests ?? []) {
      for (const o of q.objectives ?? []) if (Object.hasOwn(o, 'count')) found.push(`${f} quest ${q.id} ${o.kind}`);
    }
  }
  return found;
}

test('the route test fixtures hold no objective count', () => {
  assert.deepEqual(objectivesWithCount(join(root, 'tests', 'fixtures', 'quests')), []);
});

const realQuestDirs = FACTIONS.map((f) => questDataDir(join(root, 'data', 'quests'), f)).filter((d) => existsSync(d));
const realQuestOpts = realQuestDirs.length ? {} : { skip: 'data/quests is git-ignored and absent here (node tools/questie.mjs)' };

test('data/quests holds no objective count', realQuestOpts, (t) => {
  t.diagnostic(`real data: ${realQuestDirs.join(', ')}`);
  assert.deepEqual(realQuestDirs.flatMap(objectivesWithCount), []);
});
