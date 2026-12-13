import { test } from 'node:test';
import assert from 'node:assert/strict';
import { decide, decideQuest } from '../tools/consensus.mjs';

const at = (uiMapId, x, y) => ({ uiMapId, x, y });
const from = (source, value, extra = {}) => ({ value, url: `https://src/${source}`, checkedAt: 't', ...extra });
const plant = (points, id = 174598) => ({ kind: 'object', id, points });
const OURS = [at(1448, 0.506, 0.139)];
const PAGE = [at(1448, 0.344, 0.522)];

test('the winner keeps naming the end, and Wowhead\'s page places it when the two stand apart (quest 4118)', () => {
  const d = decide('end', { foreverdb: from('foreverdb', plant(OURS), { seen: true }), wowhead: from('wowhead', plant(PAGE)), questie: { value: plant([at(1448, 0.4, 0.8)]), file: 'q' } });
  assert.deepEqual([d.winner, d.override.value.points, d.override.placedBy], ['foreverdb', PAGE, 'wowhead']);
});

test('the quest database and ForeverDB sharing the wrong place still give way to the page', () => {
  const d = decide('start', { foreverdb: from('foreverdb', plant(OURS), { seen: true }), wowhead: from('wowhead', plant(PAGE)), questie: { value: plant(OURS), file: 'q' } });
  assert.deepEqual(d.override.value.points, PAGE);
});

test('a page within the radius, with no place, or naming another object changes no place', () => {
  for (const page of [plant([at(1448, 0.51, 0.14)]), plant([]), plant(PAGE, 171942)]) {
    const d = decide('end', { foreverdb: from('foreverdb', plant(OURS), { seen: true }), wowhead: from('wowhead', page) });
    assert.deepEqual([d.value.id, d.value.points], [174598, OURS]);
  }
});

const creature = { id: 7, vendorItems: [], objectives: [{ kind: 'creature', id: 30, name: 'Boar', npcs: [], points: [] }] };
const spots = { 'npc:30': [at(1411, 0.1, 0.2)], 'item:20': [at(1411, 0.1, 0.2)] };
const players = { checkedAt: 't', spots };
const item = (extra) => ({ id: 7, vendorItems: [], objectives: [{ kind: 'item', id: 20, name: 'Hide', npcs: [], points: [], ...extra }] });

test('an objective no source places takes the places players stood at', () => {
  const r = decideQuest({ questId: 7, questie: creature, players });
  assert.deepEqual([r.overrides['location:npc:30'].value, r.overrides['location:npc:30'].source], [spots['npc:30'], 'players']);
});

test('a place any other source gives stands', () => {
  const r = decideQuest({ questId: 7, questie: { ...creature, objectives: [{ ...creature.objectives[0], points: [at(1411, 0.8, 0.8)] }] }, players });
  assert.equal(r.overrides['location:npc:30'], undefined);
});

test('an item some creature drops, or a vendor sells, takes no place from players', () => {
  assert.deepEqual(decideQuest({ questId: 7, questie: item(), players }).overrides['location:item:20'].value, spots['item:20']);
  assert.equal(decideQuest({ questId: 7, questie: item({ npcs: [5] }), players }).overrides['location:item:20'], undefined);
  assert.equal(decideQuest({ questId: 7, questie: { ...item(), vendorItems: [20] }, players }).overrides['location:item:20'], undefined);
});

test('a quest whose own listed targets are all placed keeps them: a credit no source places takes no place from players (quest 96018)', () => {
  const pylon = { kind: 'object', id: 40, name: 'Pylon', npcs: [], points: [at(1411, 0.8, 0.8)] };
  const wowhead = { url: 'u', checkedAt: 'c', objectives: [{ kind: 'npc', id: 30, name: 'Pylon repaired', count: 1 }], items: {}, spots: {}, spawnless: [] };
  const overridesOf = (objectives) => decideQuest({ questId: 7, wowhead, questie: { id: 7, vendorItems: [], objectives }, players }).overrides;
  assert.equal(overridesOf([pylon])['location:npc:30'], undefined);
  assert.deepEqual(overridesOf([{ ...pylon, points: [] }])['location:npc:30'].value, spots['npc:30']);
});

test('a page that puts the object on several maps places nothing: one stands per city, and the page does not say whose (quest 8763)', () => {
  const d = decide('end', { foreverdb: from('foreverdb', plant(OURS), { seen: true }), wowhead: from('wowhead', plant([at(1455, 0.346, 0.683), at(1454, 0.533, 0.672)])) });
  assert.deepEqual([d.value.points, d.override?.placedBy], [OURS, undefined]);
});
