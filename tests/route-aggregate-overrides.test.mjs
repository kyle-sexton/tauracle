// The aggregate route (tools/route.mjs --aggregate) built with the aggregated quest data laid over QuestieDB's rows,
// so its step text and spots match what the QuestieDB port shows in the game.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { join } from 'node:path';
import { buildAggregate, readQuestData, readQuestXp } from '../tools/route.mjs';

const fixtures = join(import.meta.dirname, 'fixtures');
const zones = new Map([['Darkshore', 1439]]);
const leveling = { asOf: '2026-11-19', sources: [], factions: { Alliance: [{ from: 10, to: 16, zones: ['Darkshore'] }] } };

// Quest 201 in tests/fixtures/quests/1439.json: kill Moonstalker (NPC 510) at Darkshore 40,50; given and ended at 37,44.
const darkshore = async (overrides, { npcs = [], items = new Map() } = {}) => {
  const maps = [...readQuestData(join(fixtures, 'quests')), { uiMapId: 0, quests: [], npcs }];
  const { factions } = buildAggregate({ maps, leveling, zones, xp: await readQuestXp(join(fixtures, 'questxp')), overrides, forever: { items } });
  return (factions.Alliance[0]?.steps ?? []).map((s) => ({ kind: s.elements[0].kind, text: s.text, at: s.point ? `${s.point.zx},${s.point.zy}` : null }));
};
const SHARD = { kind: 'item', id: 600, name: 'Moon Shard', count: 1 };
const npc = (id, friendly, x, y) => ({ id, name: `NPC ${id}`, friendly, points: [{ uiMapId: 1439, x, y }] });
const SELLERS = [npc(906, 'H', 0.38, 0.44), npc(904, 'A', 0.36, 0.45), npc(905, undefined, 0.45, 0.55)];

const KINDS = [
  { kind: 'objectives', case: 'absent: QuestieDB\'s one kill', overrides: undefined,
    want: [{ kind: 'accept', text: 'Accept', at: '0.37,0.44' }, { kind: 'complete', text: 'Kill Moonstalker', at: '0.4,0.5' }, { kind: 'turnin', text: 'Turn in', at: '0.37,0.44' }] },
  { kind: 'objectives', case: 'present: a new item no source places leaves the quest off the route', overrides: { 201: { objectives: [{ kind: 'npc', id: 510, name: 'Moonstalker', count: 5 }, SHARD] } },
    want: [] },
  { kind: 'objectives', case: 'present: a new item a vendor sells is bought at the faction\'s vendor, never the other faction\'s nearer one',
    overrides: { 201: { objectives: [SHARD] } }, sources: { npcs: SELLERS, items: new Map([[600, { vendors: [906, 904] }]]) },
    want: [{ kind: 'accept', text: 'Accept', at: '0.37,0.44' }, { kind: 'complete', text: 'Buy Moon Shard', at: '0.36,0.45' }, { kind: 'turnin', text: 'Turn in', at: '0.37,0.44' }] },
  { kind: 'objectives', case: 'present: a new item no vendor sells is collected where the NPC that drops its container stands',
    overrides: { 201: { objectives: [SHARD] } }, sources: { npcs: SELLERS, items: new Map([[600, { itemDrops: [601] }], [601, { npcDrops: [905] }]]) },
    want: [{ kind: 'accept', text: 'Accept', at: '0.37,0.44' }, { kind: 'complete', text: 'Collect Moon Shard', at: '0.45,0.55' }, { kind: 'turnin', text: 'Turn in', at: '0.37,0.44' }] },
  { kind: 'itemSource', case: 'present: the new item where its named source stands, not at a vendor',
    overrides: { 201: { objectives: [SHARD], itemSource: { 600: [{ kind: 'npc', id: 905, name: 'NPC 905' }] } } }, sources: { npcs: SELLERS, items: new Map([[600, { vendors: [904] }]]) },
    want: [{ kind: 'accept', text: 'Accept', at: '0.37,0.44' }, { kind: 'complete', text: 'Collect Moon Shard', at: '0.45,0.55' }, { kind: 'turnin', text: 'Turn in', at: '0.37,0.44' }] },
  { kind: 'location', case: 'present: the new item at its override spot', overrides: { 201: { objectives: [SHARD], location: { 'item:600': [{ uiMapId: 1439, x: 0.45, y: 0.55 }] } } },
    want: [{ kind: 'accept', text: 'Accept', at: '0.37,0.44' }, { kind: 'complete', text: 'Collect Moon Shard', at: '0.45,0.55' }, { kind: 'turnin', text: 'Turn in', at: '0.37,0.44' }] },
  { kind: 'end', case: 'present: the turn-in at the override\'s finisher', overrides: { 201: { end: { kind: 'npc', id: 9, name: 'Taker', points: [{ uiMapId: 1439, x: 0.3, y: 0.3 }] } } },
    want: [{ kind: 'accept', text: 'Accept', at: '0.37,0.44' }, { kind: 'complete', text: 'Kill Moonstalker', at: '0.4,0.5' }, { kind: 'turnin', text: 'Turn in', at: '0.3,0.3' }] },
  { kind: 'start', case: 'present: the accept at the override\'s giver', overrides: { 201: { start: { kind: 'npc', id: 8, name: 'Giver', points: [{ uiMapId: 1439, x: 0.38, y: 0.45 }] } } },
    want: [{ kind: 'accept', text: 'Accept', at: '0.38,0.45' }, { kind: 'complete', text: 'Kill Moonstalker', at: '0.4,0.5' }, { kind: 'turnin', text: 'Turn in', at: '0.37,0.44' }] },
  { kind: 'start', case: 'an item: the accept where the item drops, naming the item and what drops it',
    overrides: { 201: { start: { kind: 'item', id: 1307, name: 'Gold Pickup Schedule', from: [{ kind: 'npc', id: 97, name: 'Riverpaw Runt' }, { kind: 'npc', id: 478, name: 'Riverpaw Outrunner' }], points: [{ uiMapId: 1439, x: 0.38, y: 0.45 }] } } },
    want: [{ kind: 'accept', text: 'Starts from Gold Pickup Schedule (drops from Riverpaw Runt)', at: '0.38,0.45' }, { kind: 'complete', text: 'Kill Moonstalker', at: '0.4,0.5' }, { kind: 'turnin', text: 'Turn in', at: '0.37,0.44' }] },
  { kind: 'start', case: 'an item in an object: the accept says where it lies',
    overrides: { 201: { start: { kind: 'item', id: 1357, name: 'Captain Sander\'s Treasure Map', from: [{ kind: 'object', id: 2, name: 'Old Chest' }], points: [{ uiMapId: 1439, x: 0.38, y: 0.45 }] } } },
    want: [{ kind: 'accept', text: 'Starts from Captain Sander\'s Treasure Map (in Old Chest)', at: '0.38,0.45' }, { kind: 'complete', text: 'Kill Moonstalker', at: '0.4,0.5' }, { kind: 'turnin', text: 'Turn in', at: '0.37,0.44' }] },
  { kind: 'start', case: 'an item no source places: QuestieDB\'s spot stays, never an NPC of the item\'s id',
    overrides: { 201: { start: { kind: 'item', id: 1307, name: 'Gold Pickup Schedule', points: [] } } },
    want: [{ kind: 'accept', text: 'Starts from Gold Pickup Schedule', at: '0.37,0.44' }, { kind: 'complete', text: 'Kill Moonstalker', at: '0.4,0.5' }, { kind: 'turnin', text: 'Turn in', at: '0.37,0.44' }] },
];

for (const row of KINDS) {
  test(`aggregate route, ${row.kind} ${row.case}`, async () => {
    assert.deepEqual(await darkshore(row.overrides, row.sources), row.want);
  });
}

test('aggregate route, an objective whose only spots are inside an instance leaves its quest out as a dungeon quest', async () => {
  const overrides = { 201: { objectives: [SHARD], location: { 'item:600': [{ uiMapId: 221, x: -0.01, y: -0.01 }] } } };
  const { factions, report } = buildAggregate({ maps: readQuestData(join(fixtures, 'quests')), leveling, zones, xp: await readQuestXp(join(fixtures, 'questxp')), overrides });
  assert.deepEqual(factions.Alliance, []);
  assert.equal(report.excluded.dungeon, 1);
  assert.ok(!report.unroutableQuests.some((q) => q.id === 201));
});
