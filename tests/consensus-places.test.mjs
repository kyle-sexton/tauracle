import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { decide, decideQuest, madeAt } from '../tools/consensus.mjs';
import { loadEvidence } from '../tools/forever/evidence.mjs';

const at = (uiMapId, x, y) => ({ uiMapId, x, y });
const from = (source, value, extra = {}) => ({ value, url: `https://src/${source}`, checkedAt: 't', ...extra });
const plant = (points, id = 174598) => ({ kind: 'object', id, points });
const OURS = [at(1448, 0.506, 0.139)];
const PAGE = [at(1448, 0.344, 0.522)];
const decideEnd = (candidates, seen = PAGE) => decide('end', candidates, undefined, null, () => seen);

test('the winner keeps naming the end, and the page places it when players saw it there (quest 4118)', () => {
  const d = decideEnd({ foreverdb: from('foreverdb', plant(OURS), { seen: true }), wowhead: from('wowhead', plant(PAGE)), questie: { value: plant([at(1448, 0.4, 0.8)]), file: 'q' } });
  assert.deepEqual([d.winner, d.override.value.points, d.override.placedBy], ['foreverdb', PAGE, 'wowhead']);
});

test('a page place no one saw moves nothing, nor does one when the winner\'s was seen too (quests 2878, 4446)', () => {
  const candidates = { foreverdb: from('foreverdb', plant(OURS), { seen: true }), wowhead: from('wowhead', plant(PAGE)) };
  for (const seen of [[], OURS, [...OURS, ...PAGE], [at(1448, 0.9, 0.9)]]) assert.equal(decideEnd(candidates, seen).override?.placedBy, undefined);
  assert.equal(decide('end', candidates).override?.placedBy, undefined);
});

test('a page that lists the winner\'s place too moves nothing (quest 1265, NPC 4967 walks between three)', () => {
  const d = decideEnd({ foreverdb: from('foreverdb', plant(OURS), { seen: true }), wowhead: from('wowhead', plant([...PAGE, ...OURS])) });
  assert.equal(d.override?.placedBy, undefined);
});

test('a source ranked below the winner places the end when it alone was seen right', () => {
  const d = decideEnd({ wowhead: from('wowhead', plant(OURS)), foreverdb: from('foreverdb', plant(PAGE), { seen: false }) });
  assert.deepEqual([d.winner, d.override.placedBy, d.override.value.points], ['wowhead', 'foreverdb', PAGE]);
});

test('the quest database and ForeverDB sharing the wrong place still give way to the page', () => {
  const d = decideEnd({ foreverdb: from('foreverdb', plant(OURS), { seen: true }), wowhead: from('wowhead', plant(PAGE)), questie: { value: plant(OURS), file: 'q' } });
  assert.deepEqual(d.override.value.points, PAGE);
});

test('a page within the radius, with no place, or naming another object changes no place', () => {
  for (const page of [plant([at(1448, 0.51, 0.14)]), plant([]), plant(PAGE, 171942)]) {
    const d = decideEnd({ foreverdb: from('foreverdb', plant(OURS), { seen: true }), wowhead: from('wowhead', page) });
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
  const d = decideEnd({ foreverdb: from('foreverdb', plant(OURS), { seen: true }), wowhead: from('wowhead', plant([at(1455, 0.346, 0.683), at(1454, 0.533, 0.672)])) }, [at(1455, 0.346, 0.683)]);
  assert.deepEqual([d.value.points, d.override?.placedBy], [OURS, undefined]);
});

const EPL = new Map([[1423, [0.8998, -1.6465, 0.9004, -3.779]]]);
const collected = (rows) => ({ redrawn: EPL, placesOf: () => [], sourcesOf: () => [], seenAt: () => [], guideAt: () => [], ...rows });
const dosantos = { kind: 'npc', id: 16116, points: [at(1423, 0.814, 0.582), at(1423, 0.816, 0.582)] };
const lightsHope = (evidence) => decideQuest({ questId: 9121, evidence,
  questie: { id: 9121, vendorItems: [], objectives: [], starts: [at(1423, 0.717, 0.4869)], starters: [16116], ends: [], finishers: [] },
  foreverdb: { seen: true, start: { kind: 'npc', id: 16116, points: [at(1423, 0.717, 0.487)] }, end: null, url: 'f', checkedAt: 't' },
  wowhead: { url: 'u', checkedAt: 't', objectives: [], start: dosantos, end: null, items: {}, spots: {}, spawnless: [] } });

test('a page still on the old Eastern Plaguelands map moves no giver at Light\'s Hope (quest 9121, NPC 16116)', () => {
  assert.deepEqual(lightsHope(collected({ placesOf: () => [{ uiMapId: 1423, x: 71.7, y: 48.69 }] })).overrides, {});
  assert.deepEqual(lightsHope(collected({ guideAt: () => [{ uiMapId: 1423, x: 71.7, y: 48.7 }] })).overrides, {});
});

test('a page objective place on the old map is written on the new one (item 4702, Mulgore)', () => {
  const spots = { 'item:4702': { points: [at(1412, 0.31, 0.492)], url: 'u', checkedAt: 't' } };
  const wowhead = { url: 'u', checkedAt: 't', objectives: [{ kind: 'item', id: 4702, name: 'Pick', count: 1 }], start: null, end: null, spots, items: { 4702: { sources: [{ kind: 'npc', id: 2989, name: 'Digger' }], url: 'i', checkedAt: 't' } }, spawnless: [] };
  const evidence = { ...collected({ placesOf: (kind, id) => (kind === 'npc' && id === 2989 ? [{ uiMapId: 1412, x: 32.9, y: 54.2 }] : []) }), redrawn: new Map([[1412, [0.8348, 7.0075, 0.8349, 13.1539]]]) };
  assert.deepEqual(decideQuest({ questId: 746, wowhead, evidence }).overrides['location:item:4702'].value, [at(1412, 0.3289, 0.5423)]);
});

test('an item place on the old map is found by who the item page says holds it (item 18792, Eastern Plaguelands)', () => {
  const spots = { 'item:18792': { points: [at(1423, 0.814, 0.582)], url: 'u', checkedAt: 't' } };
  const wowhead = { url: 'u', checkedAt: 't', objectives: [{ kind: 'item', id: 18792, name: 'Barding', count: 1 }], start: null, end: null, spots, items: {}, spawnless: [] };
  const evidence = { ...collected({ placesOf: (kind, id) => (kind === 'npc' && id === 16133 ? [{ uiMapId: 1423, x: 71.58, y: 48.65 }] : []) }), sourcesOf: () => [{ kind: 'drop', id: 16133 }] };
  const [p] = decideQuest({ questId: 7647, wowhead, evidence }).overrides['location:item:18792'].value;
  assert.ok(Math.hypot(p.x - 0.7158, p.y - 0.4865) < 0.01, JSON.stringify(p));
});

test('the evidence reads where each source places a giver, who was seen there and where the guide goes', (t) => {
  const root = mkdtempSync(join(tmpdir(), 'tauracle-evidence-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const spot = (x) => ({ uiMapId: 1423, x, y: 50 });
  for (const [source, type, fields] of [['questie', 'npc', { spawns: [spot(1)] }], ['eglink', 'npc', { spawns: [spot(2)] }], ['saves', 'npc', { extra: { seen: { at: [spot(3)] } } }], ['wowhead-page', 'npc', { spawns: [spot(4)] }], ['rxp', 'quest', { extra: { endAt: [spot(5)] } }]]) {
    mkdirSync(join(root, source), { recursive: true });
    writeFileSync(join(root, source, `${type}.jsonl`), `${JSON.stringify({ id: 7, fields })}\n`);
  }
  const e = loadEvidence(root);
  const xs = (points) => points.map((p) => p.x);
  assert.deepEqual([xs(e.placesOf('npc', 7)), xs(e.seenAt('npc', 7)), xs(e.guideAt(7, 'end')), e.guideAt(7, 'start'), e.placesOf('object', 7)], [[1, 2, 3], [2, 3], [5], [], []]);
  writeFileSync(join(root, 'questie', 'npc.jsonl'), '{"id":7,"uiMapId"\n');
  const said = [];
  const rest = loadEvidence(root, (line) => said.push(line));
  assert.deepEqual(xs(rest.placesOf('npc', 7)), [2, 3], 'a damaged source leaves the others standing');
  assert.match(said[0], /npc\.jsonl line 1$/);
});

const partsOf = (from, places) => ({ ...collected({ placesOf: (kind, id) => places[`${kind}:${id}`] ?? [] }), sourcesOf: (id) => from[id] ?? [] });
const spotAt = (uiMapId, x, y) => ({ uiMapId, x, y });
const made = [{ kind: 'craft', id: 1 }];

test('an item the player makes is placed where its parts come from (quests 97485, 95951)', () => {
  const sellers = partsOf({ 278078: made, 278079: [{ kind: 'vendor', id: 3014 }], 278080: [{ kind: 'vendor', id: 3012 }] }, { 'npc:3014': [spotAt(1456, 49.2, 39.4)], 'npc:3012': [spotAt(1456, 45, 39)] });
  assert.deepEqual(madeAt(278078, { sourceItems: [278079, 278080], given: null }, sellers), [at(1456, 0.492, 0.394), at(1456, 0.45, 0.39)]);
  const piles = partsOf({ 271630: made, 271629: [{ kind: 'object', id: 645516, chance: 56.77 }] }, { 'object:645516': [spotAt(2548, 37.2, 63.5)] });
  assert.deepEqual(madeAt(271630, { sourceItems: [271629], given: null }, piles), [at(2548, 0.372, 0.635)]);
});

test('an item with a part no place gives one time in twenty is placed nowhere (quest 6504)', () => {
  const pages = partsOf({ 16642: made, 16645: [{ kind: 'drop', id: 3711, chance: 0.32 }] }, { 'npc:3711': [spotAt(1440, 10, 10)] });
  assert.equal(madeAt(16642, { sourceItems: [16645], given: null }, pages), null);
  assert.equal(madeAt(16642, { sourceItems: [16645, 2], given: null }, partsOf({ 16642: made, 16645: [{ kind: 'vendor', id: 5 }] }, { 'npc:5': [spotAt(1440, 1, 1)] })), null);
});

test('what the quest\'s own pack holds is had where the quest starts (quest 3845), anything else unplaced stays so', () => {
  const pack = partsOf({ 11104: [{ kind: 'drop', id: 10583 }, { kind: 'item', id: 11107, chance: 89.2 }] }, {});
  const q = { sourceItems: [11107], given: 11107, start: { points: [at(1449, 0.6311, 0.6906)] } };
  assert.deepEqual(madeAt(11104, q, pack), [at(1449, 0.6311, 0.6906)]);
  assert.equal(madeAt(11104, { ...q, given: null }, pack), null);
  assert.equal(madeAt(9, q, pack), null);
});

test('the made item\'s places are the quest\'s own override, unless the quest database places every target', () => {
  const evidence = partsOf({ 20: made, 21: [{ kind: 'vendor', id: 5 }] }, { 'npc:5': [spotAt(1411, 10, 10)] });
  const wowhead = { url: 'u', checkedAt: 't', objectives: [{ kind: 'item', id: 20, name: 'Incense', count: 1 }], start: null, end: null, spots: {}, items: {}, spawnless: [] };
  const of = (points) => decideQuest({ questId: 7, wowhead, evidence, questie: { id: 7, sourceItems: [21], vendorItems: [], objectives: [{ kind: 'item', id: 20, name: 'Incense', points }] } }).overrides['location:item:20'];
  assert.deepEqual(of([]).value, [at(1411, 0.1, 0.1)]);
  assert.equal(of([at(1411, 0.9, 0.9)]), undefined);
});
