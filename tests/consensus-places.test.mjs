import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { decide, decideQuest, madeAt } from '../tools/consensus.mjs';
import { loadEvidence } from '../tools/forever/evidence.mjs';
import { pts, redrawn } from './redrawn-maps.mjs';

const at = (uiMapId, x, y) => ({ uiMapId, x, y });
const from = (source, value, extra = {}) => ({
  value,
  url: `https://src/${source}`,
  checkedAt: 't',
  ...extra,
});
const plant = (points, id = 174598) => ({ kind: 'object', id, points });
const OURS = [at(1448, 0.506, 0.139)];
const PAGE = [at(1448, 0.344, 0.522)];
const decideEnd = (candidates, seen = PAGE) =>
  decide('end', candidates, undefined, null, () => seen);

test('the winner keeps naming the end, and the page places it when players saw it there (quest 4118)', () => {
  const d = decideEnd({
    foreverdb: from('foreverdb', plant(OURS), { seen: true }),
    wowhead: from('wowhead', plant(PAGE)),
    questie: { value: plant([at(1448, 0.4, 0.8)]), file: 'q' },
  });
  assert.deepEqual(
    [d.winner, d.override.value.points, d.override.placedBy],
    ['foreverdb', PAGE, 'wowhead'],
  );
});

test("a page place no one saw moves nothing, nor does one when the winner's was seen too (quests 2878, 4446)", () => {
  const candidates = {
    foreverdb: from('foreverdb', plant(OURS), { seen: true }),
    wowhead: from('wowhead', plant(PAGE)),
  };
  for (const seen of [[], OURS, [...OURS, ...PAGE], [at(1448, 0.9, 0.9)]])
    assert.equal(decideEnd(candidates, seen).override?.placedBy, undefined);
  assert.equal(decide('end', candidates).override?.placedBy, undefined);
});

test("a page that lists the winner's place too moves nothing (quest 1265, NPC 4967 walks between three)", () => {
  const d = decideEnd({
    foreverdb: from('foreverdb', plant(OURS), { seen: true }),
    wowhead: from('wowhead', plant([...PAGE, ...OURS])),
  });
  assert.equal(d.override?.placedBy, undefined);
});

test('a source ranked below the winner places the end when it alone was seen right', () => {
  const d = decideEnd({
    wowhead: from('wowhead', plant(OURS)),
    foreverdb: from('foreverdb', plant(PAGE), { seen: false }),
  });
  assert.deepEqual(
    [d.winner, d.override.placedBy, d.override.value.points],
    ['wowhead', 'foreverdb', PAGE],
  );
});

test('the quest database and ForeverDB sharing the wrong place still give way to the page', () => {
  const d = decideEnd({
    foreverdb: from('foreverdb', plant(OURS), { seen: true }),
    wowhead: from('wowhead', plant(PAGE)),
    questie: { value: plant(OURS), file: 'q' },
  });
  assert.deepEqual(d.override.value.points, PAGE);
});

test('a page within the radius, with no place, or naming another object changes no place', () => {
  for (const page of [plant([at(1448, 0.51, 0.14)]), plant([]), plant(PAGE, 171942)]) {
    const d = decideEnd({
      foreverdb: from('foreverdb', plant(OURS), { seen: true }),
      wowhead: from('wowhead', page),
    });
    assert.deepEqual([d.value.id, d.value.points], [174598, OURS]);
  }
});

const creature = {
  id: 7,
  vendorItems: [],
  objectives: [{ kind: 'creature', id: 30, name: 'Boar', npcs: [], points: [] }],
};
const spots = { 'npc:30': [at(1411, 0.1, 0.2)], 'item:20': [at(1411, 0.1, 0.2)] };
const players = { checkedAt: 't', spots };
const item = (extra) => ({
  id: 7,
  vendorItems: [],
  objectives: [{ kind: 'item', id: 20, name: 'Hide', npcs: [], points: [], ...extra }],
});

test('an objective no source places takes the places players stood at', () => {
  const r = decideQuest({ questId: 7, questie: creature, players });
  assert.deepEqual(
    [r.overrides['location:npc:30'].value, r.overrides['location:npc:30'].source],
    [spots['npc:30'], 'players'],
  );
});

test('a place any other source gives stands', () => {
  const r = decideQuest({
    questId: 7,
    questie: {
      ...creature,
      objectives: [{ ...creature.objectives[0], points: [at(1411, 0.8, 0.8)] }],
    },
    players,
  });
  assert.equal(r.overrides['location:npc:30'], undefined);
});

test('an item some creature drops, or a vendor sells, takes no place from players', () => {
  assert.deepEqual(
    decideQuest({ questId: 7, questie: item(), players }).overrides['location:item:20'].value,
    spots['item:20'],
  );
  assert.equal(
    decideQuest({ questId: 7, questie: item({ npcs: [5] }), players }).overrides[
      'location:item:20'
    ],
    undefined,
  );
  assert.equal(
    decideQuest({ questId: 7, questie: { ...item(), vendorItems: [20] }, players }).overrides[
      'location:item:20'
    ],
    undefined,
  );
});

test('a quest whose own listed targets are all placed keeps them: a credit no source places takes no place from players (quest 96018)', () => {
  const pylon = { kind: 'object', id: 40, name: 'Pylon', npcs: [], points: [at(1411, 0.8, 0.8)] };
  const wowhead = {
    url: 'u',
    checkedAt: 'c',
    objectives: [{ kind: 'npc', id: 30, name: 'Pylon repaired', count: 1 }],
    items: {},
    spots: {},
    spawnless: [],
  };
  const overridesOf = (objectives) =>
    decideQuest({ questId: 7, wowhead, questie: { id: 7, vendorItems: [], objectives }, players })
      .overrides;
  assert.equal(overridesOf([pylon])['location:npc:30'], undefined);
  assert.deepEqual(
    overridesOf([{ ...pylon, points: [] }])['location:npc:30'].value,
    spots['npc:30'],
  );
});

test('a page that puts the object on several maps places nothing: one stands per city, and the page does not say whose (quest 8763)', () => {
  const d = decideEnd(
    {
      foreverdb: from('foreverdb', plant(OURS), { seen: true }),
      wowhead: from('wowhead', plant([at(1455, 0.346, 0.683), at(1454, 0.533, 0.672)])),
    },
    [at(1455, 0.346, 0.683)],
  );
  assert.deepEqual([d.value.points, d.override?.placedBy], [OURS, undefined]);
});

const EPL = new Map([[1423, [0.8998, -1.6465, 0.9004, -3.779]]]);
const collected = (rows) => ({
  redrawn: EPL,
  placesOf: () => [],
  sourcesOf: () => [],
  seenAt: () => [],
  guideAt: () => [],
  ...rows,
});
const dosantos = {
  kind: 'npc',
  id: 16116,
  points: [at(1423, 0.814, 0.582), at(1423, 0.816, 0.582)],
};
const lightsHope = (evidence) =>
  decideQuest({
    questId: 9121,
    evidence,
    questie: {
      id: 9121,
      vendorItems: [],
      objectives: [],
      starts: [at(1423, 0.717, 0.4869)],
      starters: [16116],
      ends: [],
      finishers: [],
    },
    foreverdb: {
      seen: true,
      start: { kind: 'npc', id: 16116, points: [at(1423, 0.717, 0.487)] },
      end: null,
      url: 'f',
      checkedAt: 't',
    },
    wowhead: {
      url: 'u',
      checkedAt: 't',
      objectives: [],
      start: dosantos,
      end: null,
      items: {},
      spots: {},
      spawnless: [],
    },
  });

test("a page still on the old Eastern Plaguelands map moves no giver at Light's Hope (quest 9121, NPC 16116)", () => {
  assert.deepEqual(
    lightsHope(collected({ placesOf: () => [{ uiMapId: 1423, x: 71.7, y: 48.69 }] })).overrides,
    {},
  );
  assert.deepEqual(
    lightsHope(collected({ guideAt: () => [{ uiMapId: 1423, x: 71.7, y: 48.7 }] })).overrides,
    {},
  );
});

test('a page objective place on the old map is written on the new one (item 4702, Mulgore)', () => {
  const spots = { 'item:4702': { points: [at(1412, 0.31, 0.492)], url: 'u', checkedAt: 't' } };
  const wowhead = {
    url: 'u',
    checkedAt: 't',
    objectives: [{ kind: 'item', id: 4702, name: 'Pick', count: 1 }],
    start: null,
    end: null,
    spots,
    items: {
      4702: { sources: [{ kind: 'npc', id: 2989, name: 'Digger' }], url: 'i', checkedAt: 't' },
    },
    spawnless: [],
  };
  const evidence = {
    ...collected({
      placesOf: (kind, id) =>
        kind === 'npc' && id === 2989 ? [{ uiMapId: 1412, x: 32.9, y: 54.2 }] : [],
    }),
    redrawn: new Map([[1412, [0.8348, 7.0075, 0.8349, 13.1539]]]),
  };
  assert.deepEqual(
    decideQuest({ questId: 746, wowhead, evidence }).overrides['location:item:4702'].value,
    [at(1412, 0.329, 0.542)],
  );
});

test("a mob's places do not go by the holders of the quest's item that shares its id", () => {
  const spot = { points: [at(1412, 0.31, 0.492)], url: 'u', checkedAt: 't' };
  const wowhead = {
    url: 'u',
    checkedAt: 't',
    objectives: [
      { kind: 'npc', id: 4702, name: 'Miner', count: 1 },
      { kind: 'item', id: 4702, name: 'Pick', count: 1 },
    ],
    start: null,
    end: null,
    spots: { 'npc:4702': spot },
    items: {
      4702: { sources: [{ kind: 'npc', id: 2989, name: 'Digger' }], url: 'i', checkedAt: 't' },
    },
    spawnless: [],
  };
  const evidence = {
    ...collected({
      placesOf: (kind, id) =>
        kind === 'npc' && id === 2989 ? [{ uiMapId: 1412, x: 60, y: 60 }] : [],
    }),
    redrawn: new Map([[1412, [0.8348, 7.0075, 0.8349, 13.1539]]]),
  };
  assert.deepEqual(
    decideQuest({ questId: 1, wowhead, evidence }).overrides['location:npc:4702'].value,
    spot.points,
  );
});

test('a page giver on the old map is written on the new one (quest 8836, NPC 15766, Stormwind)', () => {
  const officer = {
    kind: 'npc',
    id: 15766,
    name: 'Officer Maloof',
    points: [at(1453, 0.548, 0.656), at(1453, 0.55, 0.644), at(1453, 0.55, 0.646)],
  };
  const wowhead = {
    url: 'u',
    checkedAt: 't',
    objectives: [],
    start: officer,
    end: officer,
    items: {},
    spots: {},
    spawnless: [],
  };
  const evidence = {
    ...collected({ placesOf: () => [{ uiMapId: 1453, x: 62.43, y: 74.53 }] }),
    redrawn: redrawn(),
  };
  const { start, end } = decideQuest({ questId: 8836, wowhead, evidence }).overrides;
  for (const { value } of [start, end])
    assert.deepEqual(value, { ...officer, points: [at(1453, 0.6243, 0.7453)] });
});

test("a page's item places go by the holder's clean spawns, page points on the new map as the page gives them (quest 5206, item 13157, NPC 8529)", () => {
  const champion = pts(
    '34.77,40.18 29.03,55.33 30.91,48.09 66.62,43.08 67.2,41.96 67.22,39.7 72.82,30.34 74.54,33.03 28.52,51.26 76.68,35.95 70.4,35.87 71.04,35.34 71.86,32.91 31.61,47.86',
  );
  const points = pts(
    '33.4,64 36.4,54.8 39.4,49.6 66.2,42.9 67.9,39.9 71.8,34.3 77.4,53.8 79.4,44.4 84.4,40.4 87.8,43.8',
  ).map((p) => at(1423, p.x / 100, p.y / 100));
  const wowhead = {
    url: 'u',
    checkedAt: 't',
    objectives: [{ kind: 'item', id: 13157, name: 'Fetid Skull', count: 1 }],
    start: null,
    end: null,
    spots: { 'item:13157': { points, url: 'u', checkedAt: 't' } },
    items: {
      13157: {
        sources: [{ kind: 'npc', id: 8529, name: 'Scourge Champion' }],
        url: 'i',
        checkedAt: 't',
      },
    },
    spawnless: [],
  };
  const evidence = {
    ...collected({ placesOf: (_kind, id) => (id === 8529 ? champion : []) }),
    redrawn: redrawn(),
  };
  const { value } = decideQuest({ questId: 5206, wowhead, evidence }).overrides[
    'location:item:13157'
  ];
  const off = value.map((p) =>
    Math.min(...champion.map((c) => Math.hypot(c.x - p.x * 100, c.y - p.y * 100))),
  );
  assert.ok(Math.max(...off) < 4, JSON.stringify(value));
  assert.ok(value.includes(points[3]) && value.includes(points[5]), 'points on the new map stay');
});

test('an item place on the old map is found by who the item page says holds it (item 18792, Eastern Plaguelands)', () => {
  const spots = { 'item:18792': { points: [at(1423, 0.814, 0.582)], url: 'u', checkedAt: 't' } };
  const wowhead = {
    url: 'u',
    checkedAt: 't',
    objectives: [{ kind: 'item', id: 18792, name: 'Barding', count: 1 }],
    start: null,
    end: null,
    spots,
    items: {},
    spawnless: [],
  };
  const evidence = {
    ...collected({
      placesOf: (kind, id) =>
        kind === 'npc' && id === 16133 ? [{ uiMapId: 1423, x: 71.58, y: 48.65 }] : [],
    }),
    sourcesOf: () => [{ kind: 'drop', id: 16133 }],
  };
  const [p] = decideQuest({ questId: 7647, wowhead, evidence }).overrides['location:item:18792']
    .value;
  assert.ok(Math.hypot(p.x - 0.7158, p.y - 0.4865) < 0.01, JSON.stringify(p));
});

test('the evidence reads where each source places a giver, who was seen there and where the guide goes', (t) => {
  const root = mkdtempSync(join(tmpdir(), 'tauracle-evidence-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const spot = (x) => ({ uiMapId: 1423, x, y: 50 });
  for (const [source, type, fields] of [
    ['questie', 'npc', { spawns: [spot(1)] }],
    ['eglink', 'npc', { spawns: [spot(2)] }],
    ['saves', 'npc', { extra: { seen: { at: [spot(3)] } } }],
    ['wowhead-page', 'npc', { spawns: [spot(4)] }],
    ['rxp', 'quest', { extra: { endAt: [spot(5)] } }],
  ]) {
    mkdirSync(join(root, source), { recursive: true });
    writeFileSync(join(root, source, `${type}.jsonl`), `${JSON.stringify({ id: 7, fields })}\n`);
  }
  const e = loadEvidence(root);
  const xs = (points) => points.map((p) => p.x);
  assert.deepEqual(
    [
      xs(e.placesOf('npc', 7)),
      xs(e.seenAt('npc', 7)),
      xs(e.guideAt(7, 'end')),
      e.guideAt(7, 'start'),
      e.placesOf('object', 7),
    ],
    [[1, 2, 3], [2, 3], [5], [], []],
  );
  writeFileSync(join(root, 'questie', 'npc.jsonl'), '{"id":7,"uiMapId"\n');
  const said = [];
  const rest = loadEvidence(root, (line) => said.push(line));
  assert.deepEqual(
    xs(rest.placesOf('npc', 7)),
    [2, 3],
    'a damaged source leaves the others standing',
  );
  assert.match(said[0], /npc\.jsonl line 1$/);
});

const partsOf = (from, places) => ({
  ...collected({ placesOf: (kind, id) => places[`${kind}:${id}`] ?? [] }),
  sourcesOf: (id) => from[id] ?? [],
});
const spotAt = (uiMapId, x, y) => ({ uiMapId, x, y });
const made = [{ kind: 'craft', id: 1 }];

test('an item the player makes is placed where its parts come from (quests 97485, 95951)', () => {
  const sellers = partsOf(
    {
      278078: made,
      278079: [{ kind: 'vendor', id: 3014 }],
      278080: [{ kind: 'vendor', id: 3012 }],
    },
    { 'npc:3014': [spotAt(1456, 49.2, 39.4)], 'npc:3012': [spotAt(1456, 45, 39)] },
  );
  assert.deepEqual(madeAt(278078, { sourceItems: [278079, 278080], given: null }, sellers), [
    at(1456, 0.492, 0.394),
    at(1456, 0.45, 0.39),
  ]);
  const piles = partsOf(
    { 271630: made, 271629: [{ kind: 'object', id: 645516, chance: 56.77 }] },
    { 'object:645516': [spotAt(2548, 37.2, 63.5)] },
  );
  assert.deepEqual(madeAt(271630, { sourceItems: [271629], given: null }, piles), [
    at(2548, 0.372, 0.635),
  ]);
});

test('a place two parts of a made item share is named once', () => {
  const shared = partsOf(
    { 1: made, 2: [{ kind: 'vendor', id: 5 }], 3: [{ kind: 'vendor', id: 6 }] },
    {
      'npc:5': [spotAt(1440, 10, 20), spotAt(1440, 30, 40)],
      'npc:6': [spotAt(1440, 10, 20), spotAt(1441, 10, 20)],
    },
  );
  assert.deepEqual(madeAt(1, { sourceItems: [2, 3], given: null }, shared), [
    at(1440, 0.1, 0.2),
    at(1440, 0.3, 0.4),
    at(1441, 0.1, 0.2),
  ]);
});

test('an item with a part no place gives one time in twenty is placed nowhere (quest 6504)', () => {
  const pages = partsOf(
    { 16642: made, 16645: [{ kind: 'drop', id: 3711, chance: 0.32 }] },
    { 'npc:3711': [spotAt(1440, 10, 10)] },
  );
  assert.equal(madeAt(16642, { sourceItems: [16645], given: null }, pages), null);
  assert.equal(
    madeAt(
      16642,
      { sourceItems: [16645, 2], given: null },
      partsOf(
        { 16642: made, 16645: [{ kind: 'vendor', id: 5 }] },
        { 'npc:5': [spotAt(1440, 1, 1)] },
      ),
    ),
    null,
  );
});

test('an item the player makes that something also drops is not placed by its parts', () => {
  const sources = partsOf(
    { 1: [...made, { kind: 'drop', id: 3 }], 2: [{ kind: 'vendor', id: 5 }] },
    { 'npc:5': [spotAt(1440, 1, 1)] },
  );
  assert.equal(madeAt(1, { sourceItems: [2], given: null }, sources), null);
});

test("what the quest's own pack holds is had where the quest starts (quest 3845), anything else unplaced stays so", () => {
  const pack = partsOf(
    {
      11104: [
        { kind: 'drop', id: 10583 },
        { kind: 'item', id: 11107, chance: 89.2 },
      ],
    },
    {},
  );
  const q = { sourceItems: [11107], given: 11107, start: { points: [at(1449, 0.6311, 0.6906)] } };
  assert.deepEqual(madeAt(11104, q, pack), [at(1449, 0.6311, 0.6906)]);
  assert.equal(madeAt(11104, { ...q, given: null }, pack), null);
  assert.equal(madeAt(9, q, pack), null);
});

test("the made item's places are the quest's own override, unless the quest database places every target", () => {
  const evidence = partsOf(
    { 20: made, 21: [{ kind: 'vendor', id: 5 }] },
    { 'npc:5': [spotAt(1411, 10, 10)] },
  );
  const wowhead = {
    url: 'u',
    checkedAt: 't',
    objectives: [{ kind: 'item', id: 20, name: 'Incense', count: 1 }],
    start: null,
    end: null,
    spots: {},
    items: {},
    spawnless: [],
  };
  const of = (points) =>
    decideQuest({
      questId: 7,
      wowhead,
      evidence,
      questie: {
        id: 7,
        sourceItems: [21],
        vendorItems: [],
        objectives: [{ kind: 'item', id: 20, name: 'Incense', points }],
      },
    }).overrides['location:item:20'];
  assert.deepEqual(of([]).value, [at(1411, 0.1, 0.1)]);
  assert.equal(of([at(1411, 0.9, 0.9)]), undefined);
});
