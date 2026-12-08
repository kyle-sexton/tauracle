import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { aggregateGuides } from '../tools/route-audit.mjs';
import { addonRoot, repoRoot } from '../tools/config.mjs';
import { readJsonl } from '../tools/forever/lib/jsonl.mjs';
import { globalAsJson } from '../tools/lua.mjs';
import { loadAdapter, run, stubEngine } from '../tools/questie.mjs';

const STORE = join(repoRoot, 'data', 'forever', 'store');
const DATA = join(addonRoot, 'Tauracle_Data');
const aggregate = (faction) => join(addonRoot, `Tauracle_Route${faction}`, 'Aggregate.lua');
const noAggregate = ['Horde', 'Alliance'].every((f) => existsSync(aggregate(f))) && existsSync(join(STORE, 'npc.jsonl')) ? false : 'missing Aggregate.lua or the store';
const noData = existsSync(join(DATA, 'Quests.lua')) && existsSync(join(STORE, 'npc.jsonl')) ? false : 'missing Tauracle_Data/Quests.lua or the store';

const COARSE_THREAD = 2320;
const TAZANS_SATCHEL = 7209;

async function storeNpcs(keep) {
  const out = [];
  for await (const r of readJsonl(join(STORE, 'npc.jsonl'))) if (keep(r)) out.push(r);
  return out;
}
const sellers = (itemId) => storeNpcs((r) => (r.fields?.sells ?? []).includes(itemId) || (r.fields?.extra?.sells ?? []).some((s) => s.itemId === itemId));
const droppers = (itemId) => storeNpcs((r) => (r.fields?.loot ?? []).some((s) => s.itemId === itemId));
const spawnNear = (npcs, p, within = 0.006) => npcs.some((n) => (n.fields.spawns ?? []).some((s) => s.uiMapId === p.uiMapId && Math.hypot(s.x / 100 - p.x, s.y / 100 - p.y) <= within));

const completes = (guides, questId) => guides.flatMap((g) => g.steps.filter((s) => s.elements[0].kind === 'complete' && s.elements[0].questId === questId));
const pointOf = (s) => ({ uiMapId: s.point.uiMapId, x: s.point.zx, y: s.point.zy });

for (const faction of ['Horde', 'Alliance']) {
  test(`on real data, every ${faction} aggregate objective step has a place to walk to`, { skip: noAggregate }, async () => {
    const guides = await aggregateGuides(faction);
    const blind = guides.flatMap((g) => g.steps.filter((s) => s.elements[0].kind === 'complete' && !s.point).map((s) => `${g.name}: ${s.elements[0].questId} ${s.text}`));
    assert.deepEqual(blind, []);
  });
}

test('on real data, an aggregate item a vendor sells is bought where a seller the store witnessed stands', { skip: noAggregate }, async () => {
  const [step] = completes(await aggregateGuides('Horde'), 375).filter((s) => s.text === 'Buy Coarse Thread');
  assert.ok(step?.point, 'The Chill of Death (375) has a step that buys its Coarse Thread');
  assert.ok(spawnNear(await sellers(COARSE_THREAD), pointOf(step)), `${JSON.stringify(step.point)} is where an NPC whose store stock lists Coarse Thread stands`);
});

test('on real data, an aggregate item held in a container is collected where the container\'s dropper stands', { skip: noAggregate }, async () => {
  const [step] = completes(await aggregateGuides('Horde'), 1858);
  assert.equal(step?.text, 'Collect Tazan\'s Logbook');
  assert.ok(spawnNear(await droppers(TAZANS_SATCHEL), pointOf(step)), `${JSON.stringify(step.point)} is where an NPC whose store loot lists Tazan's Satchel stands`);
});

test('on real data, a quest whose objective is only inside a dungeon is not on the aggregate route', { skip: noAggregate }, async () => {
  for (const faction of ['Horde', 'Alliance']) {
    assert.ok(!(await aggregateGuides(faction)).some((g) => g.steps.some((s) => s.elements[0].questId === 6921)), `${faction}: Amongst the Ruins (6921), its Fathom Stone in Blackfathom Deeps (store zone 719, Dungeon)`);
  }
});

const ASK = String.raw`
local s = __tauracle.SourceAdapters.TauracleData.provides.QuestSource
local function objective(questId, itemId)
  for _, o in ipairs(s:Quest(questId).objectives) do if o.id == itemId then return o end end
end
local thread, logbook = objective(375, ${COARSE_THREAD}), objective(1858, 7295)
__out = { thread = { points = thread.points, npcs = thread.npcs, mobs = thread.mobs }, logbook = { npcs = logbook.npcs, points = logbook.points } }
`;

async function askData(faction) {
  const lua = await stubEngine({ faction });
  try {
    await loadAdapter(lua, { dataAddon: DATA, plan: join(addonRoot, 'Tauracle', 'Generated', 'Plan.lua') });
    await run(lua, join(DATA, 'Quests.lua'), 'Tauracle_Data/Quests.lua', '"Tauracle_Data"', '{}');
    await run(lua, join(addonRoot, 'Tauracle', 'Sources', 'TauracleData', 'Quests.lua'), 'Tauracle/Sources/TauracleData/Quests.lua', '"Tauracle"', '__tauracle');
    await lua.doString(ASK);
    return await globalAsJson(lua, '__out');
  } finally {
    lua.global.close();
  }
}

test('on real data, the quest port places a sold item at the player\'s own faction\'s sellers and a contained item at its container\'s dropper', { skip: noData }, async () => {
  const thread = await sellers(COARSE_THREAD);
  const side = (letter) => thread.filter((n) => n.fields?.extra?.friendlyTo === letter);
  for (const faction of ['Horde', 'Alliance']) {
    const out = await askData(faction);
    assert.ok(out.thread.points?.length > 0, `${faction}: Coarse Thread has a place`);
    assert.deepEqual(out.thread.npcs ?? [], [], `${faction}: a vendor is no mob to kill`);
    assert.equal(out.thread.mobs, undefined);
    assert.ok(out.thread.points.some((p) => spawnNear(thread, p)), `${faction}: the places are where Coarse Thread sellers stand`);
    const other = side(faction === 'Horde' ? 'A' : 'H');
    assert.ok(other.length > 0, 'the store knows sellers of the other faction');
    assert.ok(!out.thread.points.some((p) => spawnNear(other, p, 0.0001) && !spawnNear(side(faction === 'Horde' ? 'H' : 'A'), p, 0.0001)), `${faction}: no point is only another faction's seller`);
    const tazan = await droppers(TAZANS_SATCHEL);
    assert.ok(out.logbook.npcs.some((id) => tazan.some((n) => n.id === id)), `${faction}: Tazan's Logbook comes from a dropper of Tazan's Satchel`);
  }
});
