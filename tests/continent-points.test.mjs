import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { decide, decideQuest } from '../tools/consensus.mjs';
import { compileQuestOverrides } from '../tools/plan.mjs';
import { mergeEntity, normalize } from '../tools/forever/normalize.mjs';
import { loadUiMapTypes, uiMapTypes, WIDE_ONLY, zonePositions } from '../tools/forever/maps.mjs';
import { slug } from '../tools/web.mjs';

const FOREVER_UI_MAP_ROWS = [
  'Name_lang,ID,ParentUiMapID,Flags,System,Type,BountySetID,BountyDisplayLocation,VisibilityPlayerConditionID,HelpTextPosition,BkgAtlasID,AlternateUiMapGroup,ContentTuningID,AdventureMapTextureKitID,MapArtZoneTextPosition',
  'Azeroth,947,0,2304,0,1,0,0,0,0,0,0,0,0,0',
  '"The Barrens",1413,1414,2,0,3,0,0,0,0,0,0,0,0,0',
  'Kalimdor,1414,947,0,0,2,0,0,0,0,0,0,0,0,0',
  '"Eastern Kingdoms",1415,947,0,0,2,0,0,0,0,0,0,0,0,0',
  'Ashenvale,1440,1414,2,0,3,0,0,0,0,0,0,0,0,0',
  'Darkshore,1439,1414,2,0,3,0,0,0,0,0,0,0,0,0',
  '"Warsong Gulch",1460,1413,2,0,6,0,0,0,0,0,0,0,0,0',
  'Duskwood,1431,1415,2,0,3,0,0,0,0,0,0,0,0,0',
  '',
].join('\n');
const MAPS = uiMapTypes(FOREVER_UI_MAP_ROWS);

const P = (uiMapId, x, y) => ({ uiMapId, x, y });
const KALIMDOR = P(1414, 0.519, 0.554);
const AZEROTH = P(947, 0.4, 0.6);
const EK = P(1415, 0.45, 0.3);
const BARRENS = P(1413, 0.46, 0.357);
const ASHENVALE = P(1440, 0.116, 0.342);
const DARKSHORE = P(1439, 0.302, 0.926);
const DUSKWOOD = P(1431, 0.2, 0.3);

test('the client UiMap table (rows of wago.tools db2/UiMap/csv?build=1.60.1.71139): World and Continent maps are wide; a zone, an orphan and a map the table lacks are not', () => {
  const wide = (id) => MAPS.wide(id);
  assert.deepEqual([947, 1414, 1415].map(wide), [true, true, true]);
  assert.deepEqual([1413, 1440, 1460, 226].map(wide), [false, false, false, false]);
});

test('loadUiMapTypes reads the UiMap CSV the db2 run fetched, by its manifest url, from the raw web cache', (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-maps-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const url = 'https://wago.tools/db2/UiMap/csv?build=1.60.1.71139';
  const db2Dir = join(dir, 'db2');
  const rawCacheRoot = join(dir, 'raw');
  assert.equal(loadUiMapTypes({ db2Dir, rawCacheRoot }), null, 'no db2 manifest: no map types');
  mkdirSync(db2Dir, { recursive: true });
  writeFileSync(join(db2Dir, 'manifest.json'), JSON.stringify({ tables: { UiMap: { url } } }));
  assert.equal(
    loadUiMapTypes({ db2Dir, rawCacheRoot }),
    null,
    'the CSV not in the cache: no map types',
  );
  const { host, name } = slug(url, 'html');
  mkdirSync(join(rawCacheRoot, host), { recursive: true });
  writeFileSync(
    join(rawCacheRoot, host, name),
    `url: ${url}\nfetchedAt: 2026-12-04T02:56:07.924Z\n\n${FOREVER_UI_MAP_ROWS}`,
  );
  const maps = loadUiMapTypes({ db2Dir, rawCacheRoot });
  assert.deepEqual(
    [1414, 1413].map((id) => maps.wide(id)),
    [true, false],
  );
});

const endpoint = {
  pointsOf: (v) => v.points,
  withPoints: (v, points) => ({ ...v, points }),
  identity: (v) => (v.id == null ? null : `${v.kind}:${v.id}`),
};
const npc = (id, points, name) => ({ kind: 'npc', id, ...(name && { name }), points });

const ZONE_CASES = [
  {
    name: 'a wide-only candidate takes the zone points of a candidate naming the same entity, keeping its own name',
    candidates: { a: npc(5767, [KALIMDOR], 'Nalpak'), b: npc(5767, [BARRENS]) },
    want: { a: npc(5767, [BARRENS], 'Nalpak'), b: npc(5767, [BARRENS]) },
    wideOnly: [],
    borrowed: ['a'],
  },
  {
    name: 'a candidate with zone and wide points keeps only its zone points',
    candidates: { a: npc(1, [DARKSHORE, KALIMDOR, ASHENVALE]) },
    want: { a: npc(1, [DARKSHORE, ASHENVALE]) },
    wideOnly: [],
  },
  {
    name: 'zone points of another entity are not taken',
    candidates: { a: npc(1, [KALIMDOR]), b: npc(2, [BARRENS]) },
    want: { a: npc(1, [KALIMDOR]), b: npc(2, [BARRENS]) },
    wideOnly: ['a'],
  },
  {
    name: 'a candidate naming no entity shares points with no other',
    candidates: { a: npc(1, [KALIMDOR]), b: { kind: null, id: null, points: [BARRENS] } },
    want: { a: npc(1, [KALIMDOR]), b: { kind: null, id: null, points: [BARRENS] } },
    wideOnly: ['a'],
  },
  {
    name: 'a world-map point is wide too',
    candidates: { a: npc(1, [AZEROTH]), b: npc(1, [DUSKWOOD]) },
    want: { a: npc(1, [DUSKWOOD]), b: npc(1, [DUSKWOOD]) },
    wideOnly: [],
    borrowed: ['a'],
  },
  {
    name: 'only wide points: kept as given',
    candidates: { a: npc(1, [EK]) },
    want: { a: npc(1, [EK]) },
    wideOnly: ['a'],
  },
];

for (const c of ZONE_CASES) {
  test(`zonePositions: ${c.name}`, () => {
    const got = zonePositions(c.candidates, MAPS, endpoint);
    assert.deepEqual(got.candidates, c.want);
    assert.deepEqual([...got.wideOnly].sort(), c.wideOnly);
    assert.deepEqual([...got.borrowed].sort(), c.borrowed ?? []);
  });
}

const at = (source, value, extra = {}) => ({
  value,
  url: `https://src/${source}`,
  checkedAt: 't',
  ...extra,
});
const questie = (points) => ({ value: { kind: null, id: null, points }, file: 'q' });
const KINDS = [
  ['npc', 5767, 'Nalpak'],
  ['object', 35, "Captain's Footlocker"],
  ['item', 16790, 'Damp Note'],
];

for (const field of ['start', 'end']) {
  for (const [kind, id, name] of KINDS) {
    const e = (points, n) => ({ kind, id, ...(n && { name: n }), points });
    test(`${field} ${kind}: a continent point gives way to the same ${kind}'s zone point; the winner keeps its identity`, () => {
      const d = decide(
        field,
        {
          foreverdb: at('foreverdb', e([KALIMDOR], name), { seen: true }),
          wowhead: at('wowhead', e([ASHENVALE], name)),
          questie: questie([BARRENS]),
        },
        undefined,
        MAPS,
      );
      assert.equal(d.winner, 'foreverdb');
      assert.deepEqual(d.override.value, e([ASHENVALE], name));
      assert.equal(d.override.lowConfidence, undefined);
    });
    test(`${field} ${kind}: with continent points only, the winner keeps them and its override is low-confidence`, () => {
      const d = decide(
        field,
        {
          foreverdb: at('foreverdb', e([KALIMDOR]), { seen: true }),
          wowhead: at('wowhead', e([], name)),
          questie: questie([BARRENS]),
        },
        undefined,
        MAPS,
      );
      assert.equal(d.winner, 'foreverdb');
      assert.deepEqual(d.override.value, e([KALIMDOR], name));
      assert.equal(d.override.lowConfidence, WIDE_ONLY);
    });
    test(`${field} ${kind}: a winner with zone and continent points keeps its zone points`, () => {
      const d = decide(
        field,
        {
          foreverdb: at('foreverdb', e([DARKSHORE, KALIMDOR], name), { seen: true }),
          questie: questie([BARRENS]),
        },
        undefined,
        MAPS,
      );
      assert.deepEqual(d.override.value, e([DARKSHORE], name));
      assert.equal(d.override.lowConfidence, undefined);
    });
  }
}

for (const key of ['item:9308', 'npc:261786', 'object:4']) {
  const field = `location:${key}`;
  test(`${field}: a Wowhead continent spot gives way to QuestieDB's zone spot, so nothing overrides QuestieDB`, () => {
    const d = decide(
      field,
      { wowhead: at('wowhead', [EK, EK]), questie: { value: [DUSKWOOD], file: 'q' } },
      undefined,
      MAPS,
    );
    assert.equal(d.override, null);
    assert.deepEqual(d.value, [DUSKWOOD]);
  });
  test(`${field}: continent spots alone are low-confidence`, () => {
    const d = decide(field, { wowhead: at('wowhead', [EK]) }, undefined, MAPS);
    assert.deepEqual(d.override.value, [EK]);
    assert.equal(d.override.lowConfidence, WIDE_ONLY);
  });
  test(`${field}: zone spots of the winner are kept, its continent spots dropped`, () => {
    const d = decide(field, { wowhead: at('wowhead', [EK, DUSKWOOD]) }, undefined, MAPS);
    assert.deepEqual(d.override.value, [DUSKWOOD]);
    assert.equal(d.override.lowConfidence, undefined);
  });
  test(`${field}: QuestieDB's continent spot yields to Wowhead's zone spots, written as an override`, () => {
    const d = decide(
      field,
      { wowhead: at('wowhead', [DUSKWOOD]), questie: { value: [EK], file: 'q' } },
      undefined,
      MAPS,
    );
    assert.equal(d.override.source, 'wowhead');
    assert.deepEqual(d.override.value, [DUSKWOOD]);
    assert.deepEqual(d.override.others, { questie: [EK] });
  });
  test(`${field}: QuestieDB's own zone spots beside a continent spot agree with the winner, so no override is written`, () => {
    const d = decide(
      field,
      {
        wowhead: at('wowhead', [DUSKWOOD]),
        questie: { value: [EK, DUSKWOOD, ASHENVALE], file: 'q' },
      },
      undefined,
      MAPS,
    );
    assert.equal(d.override, null);
  });
}

for (const field of ['start', 'end']) {
  test(`${field}: QuestieDB alone is the baseline and writes no override, whatever maps its points are on`, () => {
    assert.equal(
      decide(field, { questie: questie([EK, BARRENS]) }, undefined, MAPS).override,
      null,
    );
    assert.equal(decide(field, { questie: questie([EK]) }, undefined, MAPS).override, null);
  });
}

test('without map types the continent point stands as before', () => {
  const d = decide('end', {
    foreverdb: at('foreverdb', npc(5767, [KALIMDOR]), { seen: true }),
    questie: questie([BARRENS]),
  });
  assert.deepEqual(d.override.value, npc(5767, [KALIMDOR]));
  assert.equal(d.override.lowConfidence, undefined);
});

for (const field of ['start', 'end', 'location:item:9308']) {
  test(`compileQuestOverrides leaves a low-confidence ${field} out and compiles the same override without the mark`, () => {
    const value = field.startsWith('location') ? [EK] : npc(5767, [KALIMDOR]);
    const override = { value, source: 'foreverdb', url: 'u', checkedAt: 't', others: {} };
    const group = field.split(':')[0];
    assert.deepEqual(
      compileQuestOverrides({ 1486: { [field]: { ...override, lowConfidence: WIDE_ONLY } } }),
      { quests: {}, counts: { objectives: 0, location: 0, itemSource: 0, start: 0, end: 0 } },
    );
    assert.equal(compileQuestOverrides({ 1486: { [field]: override } }).counts[group], 1);
  });
}

for (const type of ['npc', 'object']) {
  const pct = (p) => ({ uiMapId: p.uiMapId, x: p.x * 100, y: p.y * 100 });
  test(`store ${type} spawns: a continent spawn gives way to another source's zone spawn`, () => {
    const { record } = mergeEntity(
      type,
      5767,
      {
        'wowhead-page': { spawns: [pct(KALIMDOR)] },
        foreverdb: { spawns: [pct(BARRENS)], seenInForever: true },
      },
      { uiMaps: MAPS },
    );
    assert.deepEqual(record.fields.spawns, [pct(BARRENS)]);
    assert.equal(record.sources.spawns, 'wowhead-page');
    assert.equal(record.lowConfidence, undefined);
  });
  test(`store ${type} spawns: continent spawns alone are kept and marked low-confidence`, () => {
    const { record } = mergeEntity(
      type,
      5767,
      { foreverdb: { spawns: [pct(KALIMDOR)], seenInForever: true } },
      { uiMaps: MAPS },
    );
    assert.deepEqual(record.fields.spawns, [pct(KALIMDOR)]);
    assert.deepEqual(record.lowConfidence, { spawns: WIDE_ONLY });
  });
  test(`store ${type} spawns: zone and continent spawns of one source keep the zone ones`, () => {
    const { record } = mergeEntity(
      type,
      1,
      { 'wowhead-page': { spawns: [pct(EK), pct(DUSKWOOD)] } },
      { uiMaps: MAPS },
    );
    assert.deepEqual(record.fields.spawns, [pct(DUSKWOOD)]);
    assert.equal(record.lowConfidence, undefined);
  });
}

test("decideQuest: quest 1486's ForeverDB start and end on Kalimdor are low-confidence, so the compiled quest keeps QuestieDB's Barrens start", () => {
  const nalpak = { kind: 'npc', id: 5767, name: 'Nalpak', points: [] };
  const { overrides, lines } = decideQuest({
    questId: 1486,
    wowhead: {
      objectives: [],
      start: nalpak,
      end: nalpak,
      sources: [],
      url: 'https://www.wowhead.com/forever/quest=1486',
      checkedAt: 't',
      items: {},
      spots: {},
      spawnless: [],
    },
    game: null,
    questie: { id: 1486, objectives: [], starts: [BARRENS], ends: [BARRENS] },
    foreverdb: {
      seen: true,
      start: npc(5767, [KALIMDOR]),
      end: npc(5767, [KALIMDOR]),
      url: 'https://api.foreverdb.net/api/v1/quests/1486',
      checkedAt: 't',
    },
    uiMaps: MAPS,
  });
  assert.deepEqual(
    [overrides.start.lowConfidence, overrides.end.lowConfidence],
    [WIDE_ONLY, WIDE_ONLY],
  );
  assert.deepEqual(overrides.start.value, npc(5767, [KALIMDOR], 'Nalpak'));
  assert.ok(
    lines.some((l) => /^quest=1486 field=start .*lowConfidence=yes/.test(l)),
    lines.join('\n'),
  );
  assert.deepEqual(compileQuestOverrides({ 1486: overrides }).quests, {});
});

test('normalize: a store npc whose only spawn is on a continent keeps it, marked low-confidence, and the manifest counts it', async (t) => {
  const root = mkdtempSync(join(tmpdir(), 'tauracle-maps-store-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const dir = join(root, 'out', 'foreverdb');
  mkdirSync(dir, { recursive: true });
  const line = (id, spawns) =>
    JSON.stringify({
      id,
      type: 'npc',
      source: 'foreverdb',
      fields: { name: `n${id}`, spawns, seenInForever: true },
      hash: `h${id}`,
    });
  writeFileSync(
    join(dir, 'npc.jsonl'),
    `${line(5767, [{ uiMapId: 1414, x: 51.9, y: 55.4 }])}\n${line(5768, [{ uiMapId: 1413, x: 46, y: 35.7 }])}\n`,
  );
  writeFileSync(
    join(dir, 'manifest.json'),
    JSON.stringify({ source: 'foreverdb', types: { npc: {} } }),
  );
  const result = await normalize({ inRoot: root, types: ['npc'], log: () => {}, uiMaps: MAPS });
  const store = readFileSync(join(root, 'store', 'npc.jsonl'), 'utf8')
    .trim()
    .split('\n')
    .map((l) => JSON.parse(l));
  assert.deepEqual(
    store.map((r) => [r.id, r.fields.spawns[0].uiMapId, r.lowConfidence ?? null]),
    [
      [5767, 1414, { spawns: WIDE_ONLY }],
      [5768, 1413, null],
    ],
  );
  assert.deepEqual(result.types.npc.lowConfidence, { spawns: 1 });
});

test('a spot whose map no source names never reaches the plan: the game looks every spot up by its map', () => {
  const value = [
    { x: 0.26, y: 0.24 },
    { uiMapId: 1434, x: 0.47, y: 0.38 },
  ];
  const { quests } = compileQuestOverrides({
    95818: {
      'location:item:3821': { source: 'wowhead', value },
      start: { source: 'wowhead', value: { kind: 'npc', id: 5, points: value } },
    },
  });
  assert.deepEqual(
    [quests[95818].location['item:3821'], quests[95818].start.points],
    [[value[1]], [value[1]]],
  );
});
