// Precedence, disagreement rules and the run of tools/consensus.mjs. The precedence and the rules are the table and
// bullets of .work/tauracle/research-forever-sources.md section 5; page values come from tests/fixtures/consensus.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import {
  areaMap,
  compareEndpoint,
  compareObjectives,
  comparePoints,
  compareSources,
  decide,
  decideQuest,
  runConsensus,
  spotsOnce,
  stableJson,
} from '../tools/consensus.mjs';

const dir = join(import.meta.dirname, 'fixtures', 'consensus');
const fixture = (name) => readFileSync(join(dir, name), 'utf8').replace(/^--[^\n]*\n/, '');
const questieRows = JSON.parse(readFileSync(join(dir, 'questie-quests.json'), 'utf8')).quests;
const areas = areaMap(fixture('questie-zones.lua'));
const WH = 'https://www.wowhead.com/forever';

const ROWS = [
  [
    'objectives',
    ['game', 'wowhead', 'questie'],
    (i) => [{ kind: 'item', id: 100 + i, name: `x${i}` }],
  ],
  [
    'location:item:1',
    ['learned', 'game', 'wowhead', 'questie'],
    (i) => [{ uiMapId: 1, x: 0.1 + i * 0.2, y: 0.5 }],
  ],
  ['itemSource:1', ['learned', 'wowhead', 'questie'], (i) => [{ kind: 'npc', id: 100 + i }]],
  [
    'start',
    ['game', 'foreverdb', 'wowhead', 'questie'],
    (i) => ({ kind: 'npc', id: 100 + i, points: [] }),
  ],
  [
    'end',
    ['game', 'foreverdb', 'wowhead', 'questie'],
    (i) => ({ kind: 'npc', id: 100 + i, points: [] }),
  ],
];

for (const [field, rank, value] of ROWS) {
  test(`precedence ${field}: ${rank.join(' > ')}; each source wins once every better one is missing`, () => {
    for (let top = 0; top < rank.length; top += 1) {
      const candidates = Object.fromEntries(
        rank.slice(top).map((s, i) => [
          s,
          {
            value: value(top + i),
            url: `https://src/${s}`,
            checkedAt: 't',
            ...(s === 'foreverdb' ? { seen: true } : {}),
          },
        ]),
      );
      const d = decide(field, candidates);
      assert.equal(d.winner, rank[top], `${field} with ${rank.slice(top).join(',')}`);
      assert.equal(
        d.override === null,
        rank[top] === 'questie',
        'an override exactly when the winner is not QuestieDB',
      );
    }
  });
}

test('a source the table does not list for a field never wins it (route order belongs to RXPGuides alone)', () => {
  const d = decide('itemSource:1', {
    game: { value: [{ kind: 'npc', id: 1 }], file: 'g' },
    questie: { value: [{ kind: 'npc', id: 2 }], file: 'q' },
  });
  assert.equal(d.winner, 'questie');
});

test('an override carries the winner value, its source, its citation, its date and every other source value', () => {
  const d = decide('objectives', {
    wowhead: {
      value: [{ kind: 'item', id: 1, name: 'a', count: 1 }],
      url: `${WH}/quest=1`,
      checkedAt: '2026-12-04T00:00:00.000Z',
    },
    questie: {
      value: [{ kind: 'item', id: 2, name: 'b' }],
      file: 'data/quests (QuestieDB)',
      checkedAt: null,
    },
  });
  assert.deepEqual(d.override, {
    value: [{ kind: 'item', id: 1, name: 'a', count: 1 }],
    source: 'wowhead',
    page: 'quest=1',
    checkedAt: '2026-12-04T00:00:00.000Z',
    others: { questie: [{ kind: 'item', id: 2, name: 'b' }] },
  });
});

test('a winner that agrees with QuestieDB writes no override; the disagreement with a lower source is still reported', () => {
  const d = decide('objectives', {
    game: { value: [{ kind: 'item', id: 1, name: 'a', count: 1 }], file: 'o' },
    wowhead: { value: [{ kind: 'item', id: 1, name: 'a', count: 2 }], url: 'u' },
    questie: { value: [{ kind: 'item', id: 1, name: 'a' }], file: 'q' },
  });
  assert.equal(d.override, null);
  assert.deepEqual(d.disagree, ['wowhead']);
});

const near = (id, x) => ({ kind: 'npc', id, points: [{ uiMapId: 1450, x, y: 0.4 }] });
const SEEN = [
  [
    'seen and agreeing with QuestieDB: ForeverDB wins and the QuestieDB value stands',
    { seen: true, value: { kind: 'npc', id: null, points: [{ uiMapId: 1450, x: 0.36, y: 0.4 }] } },
    'foreverdb',
    false,
  ],
  [
    'not seen in Forever: Wowhead wins',
    { seen: false, value: { kind: 'npc', id: null, points: [{ uiMapId: 1450, x: 0.36, y: 0.4 }] } },
    'wowhead',
    true,
  ],
  [
    'seen and agreeing with Wowhead: ForeverDB wins with an override',
    { seen: true, value: near(7, 0.8) },
    'foreverdb',
    true,
  ],
];
for (const [name, fdb, winner, overrides] of SEEN) {
  test(`ForeverDB, ${name}`, () => {
    const d = decide('start', {
      wowhead: { value: near(7, 0.8), url: 'u' },
      questie: {
        value: { kind: null, id: null, points: [{ uiMapId: 1450, x: 0.36, y: 0.4 }] },
        file: 'q',
      },
      foreverdb: { ...fdb, url: 'f' },
    });
    assert.equal(d.winner, winner);
    assert.equal(d.override !== null, overrides);
  });
}

const OBJECTIVES = [
  [
    'same (kind, id) lists in the same order agree',
    [
      { kind: 'item', id: 1 },
      { kind: 'npc', id: 2 },
    ],
    [
      { kind: 'item', id: 1 },
      { kind: 'npc', id: 2 },
    ],
    false,
  ],
  [
    'the same (kind, id) set in another order disagrees: list position is the quest log index',
    [
      { kind: 'item', id: 1 },
      { kind: 'npc', id: 2 },
    ],
    [
      { kind: 'npc', id: 2 },
      { kind: 'item', id: 1 },
    ],
    true,
  ],
  [
    'a missing entry disagrees',
    [
      { kind: 'item', id: 1 },
      { kind: 'item', id: 3 },
    ],
    [{ kind: 'item', id: 1 }],
    true,
  ],
  [
    'an extra entry disagrees',
    [{ kind: 'item', id: 1 }],
    [
      { kind: 'item', id: 1 },
      { kind: 'item', id: 3 },
    ],
    true,
  ],
  ['same id, other kind disagrees', [{ kind: 'item', id: 1 }], [{ kind: 'object', id: 1 }], true],
  [
    'both counts given and different disagree',
    [{ kind: 'item', id: 1, count: 1 }],
    [{ kind: 'item', id: 1, count: 3 }],
    true,
  ],
  [
    'a count on one side only agrees',
    [{ kind: 'item', id: 1, count: 8 }],
    [{ kind: 'item', id: 1 }],
    false,
  ],
  [
    'id-less entries are left out between web sources',
    [{ kind: 'item', id: 1 }],
    [
      { kind: 'item', id: 1 },
      { kind: 'event', id: null, name: 'Find it' },
    ],
    false,
  ],
];
for (const [name, a, b, expected] of OBJECTIVES) {
  test(`objectives: ${name}`, () => assert.equal(compareObjectives(a, b), expected));
}

test('objectives against the game match by name and count the id-less entries', () => {
  const game = [{ kind: 'event', id: null, name: 'Find the Spider God s Name' }];
  assert.equal(
    compareObjectives(game, [{ kind: 'event', id: null, name: "Find the Spider God's Name" }], {
      byName: true,
    }),
    false,
  );
  assert.equal(compareObjectives(game, [], { byName: true }), true);
});

const P = (uiMapId, x, y) => ({ uiMapId, x, y });
const POINTS = [
  ['exactly 3 map percent apart agrees', [P(1, 0.1, 0.1)], [P(1, 0.13, 0.1)], false],
  ['just past 3 map percent disagrees', [P(1, 0.1, 0.1)], [P(1, 0.1301, 0.1)], true],
  [
    '3 percent on the diagonal (2.12, 2.12) agrees',
    [P(1, 0.1, 0.1)],
    [P(1, 0.1212, 0.1212)],
    false,
  ],
  ['the same spot on another map disagrees', [P(1, 0.1, 0.1)], [P(2, 0.1, 0.1)], true],
  [
    'several spawns agree when any one is within the radius',
    [P(1, 0.9, 0.9), P(2, 0.5, 0.5)],
    [P(1, 0.1, 0.1), P(2, 0.52, 0.5)],
    false,
  ],
  [
    'several spawns all far apart disagree',
    [P(1, 0.9, 0.9), P(1, 0.5, 0.5)],
    [P(1, 0.1, 0.1)],
    true,
  ],
];
for (const [name, a, b, expected] of POINTS) {
  test(`coordinates: ${name}`, () => assert.equal(comparePoints(a, b), expected));
}
test('coordinates: no spot on one side is not comparable', () =>
  assert.equal(comparePoints([], [P(1, 0.1, 0.1)]), undefined));

const ENDPOINTS = [
  [
    'a different NPC id disagrees',
    { kind: 'npc', id: 1, points: [P(1, 0.5, 0.5)] },
    { kind: 'npc', id: 2, points: [P(1, 0.5, 0.5)] },
    true,
  ],
  [
    'the same NPC beyond the radius disagrees',
    { kind: 'npc', id: 1, points: [P(1, 0.5, 0.5)] },
    { kind: 'npc', id: 1, points: [P(1, 0.6, 0.5)] },
    true,
  ],
  [
    'the same NPC within the radius agrees',
    { kind: 'npc', id: 1, points: [P(1, 0.5, 0.5)] },
    { kind: 'npc', id: 1, points: [P(1, 0.52, 0.5)] },
    false,
  ],
  [
    'no id on one side: the spots decide (near)',
    { kind: 'npc', id: 1, points: [P(1, 0.5, 0.5)] },
    { kind: null, id: null, points: [P(1, 0.51, 0.5)] },
    false,
  ],
  [
    'no id on one side: the spots decide (far)',
    { kind: 'npc', id: 1, points: [P(1, 0.5, 0.5)] },
    { kind: null, id: null, points: [P(1, 0.9, 0.5)] },
    true,
  ],
  [
    'no id and no spot on one side is not comparable',
    { kind: 'npc', id: 1, points: [P(1, 0.5, 0.5)] },
    { kind: null, id: null, points: [] },
    undefined,
  ],
];
for (const [name, a, b, expected] of ENDPOINTS) {
  test(`start/end: ${name}`, () => assert.equal(compareEndpoint(a, b), expected));
}

test('item sources: equal (kind, id) sets agree, any difference disagrees', () => {
  assert.equal(
    compareSources(
      [
        { kind: 'npc', id: 1 },
        { kind: 'npc', id: 2 },
      ],
      [
        { kind: 'npc', id: 2 },
        { kind: 'npc', id: 1 },
      ],
    ),
    false,
  );
  assert.equal(
    compareSources(
      [{ kind: 'npc', id: 1 }],
      [
        { kind: 'npc', id: 1 },
        { kind: 'npc', id: 3 },
      ],
    ),
    true,
  );
});

const PAGES = {
  'https://nether.wowhead.com/forever/tooltip/quest/30': 'wowhead-tooltip-30.txt',
  'https://nether.wowhead.com/forever/tooltip/quest/33': 'wowhead-tooltip-33.txt',
  [`${WH}/quest=30`]: 'wowhead-quest-30.html',
  [`${WH}/quest=33`]: 'wowhead-quest-33.html',
  [`${WH}/item=15882`]: 'wowhead-item-15882.html',
  [`${WH}/item=750`]: 'wowhead-item-750.html',
  [`${WH}/object=177844`]: 'wowhead-object-177844.html',
};

/** runConsensus deps over the fixtures; `reads` records each read as `<url> <maxAgeDays>`. */
function harness({
  pages = PAGES,
  cachedUrls = Object.keys(PAGES),
  rows = questieRows,
  ...rest
} = {}) {
  const reads = [];
  const deps = {
    questIds: [30, 33],
    questie: new Map(rows.map((q) => [q.id, q])),
    questieVersion: '1.1.10',
    areas,
    cached: (url) => cachedUrls.includes(url),
    read: async (url, { maxAgeDays }) => {
      reads.push(`${url} ${maxAgeDays}`);
      if (!pages[url]) throw new Error('no fixture');
      return {
        via: maxAgeDays === 0 ? 'firecrawl' : 'cache',
        text: `url: ${url}\nfetchedAt: 2026-12-04T01:50:46.575Z\nvia: x\n\n${/^[\w-]+\.(html|txt)$/.test(pages[url]) ? fixture(pages[url]) : pages[url]}`,
      };
    },
    ...rest,
  };
  return { deps, reads };
}

test('quest 30: Wowhead objectives (pendant + both halves) win over QuestieDB (pendant only), logged as a disagreement', async () => {
  const { deps } = harness();
  const r = await runConsensus(deps);
  assert.equal(r.code, 0);
  const o = r.overrides[30].objectives;
  assert.equal(o.source, 'wowhead');
  assert.deepEqual([o.page, o.url], ['quest=30', undefined]);
  assert.deepEqual(
    o.value.map((x) => `${x.kind}:${x.id}x${x.count}`),
    ['item:15885x1', 'item:15883x1', 'item:15882x1'],
  );
  assert.deepEqual(o.others, {
    questie: [{ kind: 'item', id: 15885, name: 'Pendant of the Sea Lion' }],
  });
  assert.ok(
    r.lines.includes(
      'quest=30 field=objectives disagree winner=wowhead override=yes wowhead=item:15885x1,item:15883x1,item:15882x1 questie=item:15885',
    ),
  );
});

test('quest 30: the Endurance half is in the Strange Lockboxes, and 177844 puts it in Silverpine 29.6,29.4', async () => {
  const { deps } = harness();
  const r = await runConsensus(deps);
  assert.deepEqual(
    r.overrides[30]['itemSource:15882'].value.map((s) => `${s.kind}:${s.id}`),
    ['object:177790', 'object:177844'],
  );
  assert.equal(r.overrides[30]['itemSource:15882'].page, 'item=15882');
  const spot = r.overrides[30]['location:item:15882'];
  assert.deepEqual(spot.value[0], { uiMapId: 1421, x: 0.296, y: 0.294 });
  assert.equal(spot.page, 'object=177844');
  assert.ok(
    r.lines.some((l) => l.startsWith(`quest=30 skipped source=wowhead page=${WH}/object=177790 `)),
    'a page it could not read is logged',
  );
});

test('quest 33 (Alliance, any class): counts never disagree with QuestieDB, the wolf spots agree, the TEST WOLF sources do not', async () => {
  const { deps } = harness();
  const r = await runConsensus(deps);
  const q = r.overrides[33];
  assert.deepEqual(Object.keys(q), ['itemSource:750']);
  assert.deepEqual(
    q['itemSource:750'].value.map((s) => s.id),
    [69, 299, 704, 705],
  );
  assert.deepEqual(
    q['itemSource:750'].others.questie.map((s) => s.id),
    [69, 299, 704, 705, 1979, 1980],
  );
});

test('a QuestieDB objective count is never used: changing it changes nothing', async () => {
  const changed = questieRows.map((q) => ({
    ...q,
    objectives: q.objectives.map((o) => ({ ...o, count: 99 })),
  }));
  const a = await runConsensus(harness().deps);
  const b = await runConsensus(harness({ rows: changed }).deps);
  assert.equal(stableJson(b.overrides), stableJson(a.overrides));
  assert.ok(
    !JSON.stringify(a.overrides).includes('"count":3'),
    "QuestieDB's stored 3 for quest 30 appears nowhere",
  );
});

test('the output is deterministic: the same bytes whatever the input order, run after run', async () => {
  const a = await runConsensus(harness().deps);
  const b = await runConsensus(harness({ questIds: [33, 30, 33] }).deps);
  assert.equal(stableJson(b.overrides), stableJson(a.overrides));
  const text = stableJson(a.overrides);
  assert.ok(text.indexOf('"30"') < text.indexOf('"33"'));
  assert.ok(
    text.indexOf('"itemSource:15882"') < text.indexOf('"location:item:15882"') &&
      text.indexOf('"location:item:15882"') < text.indexOf('"objectives"'),
  );
});

test("without the collector's ForeverDB quests ForeverDB is skipped with one log line for the whole run", async () => {
  const r = await runConsensus(harness().deps);
  assert.deepEqual(
    r.lines.filter((l) => /foreverdb/.test(l)),
    ['skipped source=foreverdb reason="no ForeverDB quests from tools/forever/foreverdb.mjs"'],
  );
});

test("with the collector's quests, a seen-in-Forever ForeverDB record that agrees with QuestieDB keeps QuestieDB's start", async () => {
  const fdb = JSON.stringify({
    seenInForever: true,
    starts: [{ type: 'npc', id: 11799, uiMapId: 1450, x: 36.52, y: 40.1 }],
  });
  const r = await runConsensus(harness({ foreverdb: async () => fdb }).deps);
  assert.ok(!r.lines.some((l) => /skipped source=foreverdb/.test(l)));
  assert.ok(r.lines.some((l) => /^quest=30 page=\S+ sources=wowhead,questie,foreverdb /.test(l)));
  assert.equal(r.overrides[30].start, undefined);
});

const seen = (texts) => ({
  30: {
    questId: 30,
    objectives: texts.map((text) => ({ type: 'item', text, numRequired: 1 })),
    poi: null,
    seenAt: '2026-12-05T02:00:00Z',
  },
});

test('the game outranks Wowhead: an observed objective list wins, takes ids by name and cites data/observed/quests.json', async () => {
  const observed = seen([
    'Half Pendant of Aquatic Agility: 0/1',
    'Half Pendant of Aquatic Endurance: 1/1',
    'Pendant of the Sea Lion: 0/1',
  ]);
  const r = await runConsensus(harness({ observed }).deps);
  const o = r.overrides[30].objectives;
  assert.equal(o.source, 'game');
  assert.equal(o.file, 'data/observed/quests.json');
  assert.equal(o.checkedAt, '2026-12-05T02:00:00Z');
  assert.deepEqual(
    o.value.map((x) => `${x.kind}:${x.id}x${x.count}`),
    ['item:15883x1', 'item:15882x1', 'item:15885x1'],
  );
  assert.deepEqual(Object.keys(o.others), ['wowhead', 'questie']);
});

test("a game override's checkedAt is an ISO date: seenAt is the game's time(), epoch seconds (ClientApi/Base.lua Now)", async () => {
  const observed = seen([
    'Half Pendant of Aquatic Agility: 0/1',
    'Half Pendant of Aquatic Endurance: 1/1',
    'Pendant of the Sea Lion: 0/1',
  ]);
  observed[30].seenAt = 1796349601;
  const r = await runConsensus(harness({ observed }).deps);
  assert.equal(r.overrides[30].objectives.checkedAt, '2026-12-04T02:00:01.000Z');
});

test("a game list that matches QuestieDB writes no objectives override;Wowhead's disagreement is still logged", async () => {
  const r = await runConsensus(harness({ observed: seen(['Pendant of the Sea Lion: 0/1']) }).deps);
  assert.equal(r.overrides[30].objectives, undefined);
  assert.ok(
    r.lines.some((l) =>
      l.startsWith('quest=30 field=objectives disagree winner=game game=item:15885x1 wowhead='),
    ),
  );
});

test('page reads: a quest new to the cache is read, a cached one with the same tooltip hash and QuestieDB version is not', async () => {
  const fresh = harness({ cachedUrls: [] });
  await runConsensus({ ...fresh.deps, questIds: [33] });
  assert.ok(fresh.reads.includes(`${WH}/quest=33 0`));
  const first = await runConsensus(harness().deps);
  const again = harness();
  await runConsensus({ ...again.deps, questIds: [33], state: first.state });
  assert.ok(again.reads.includes(`${WH}/quest=33 Infinity`));
  assert.ok(!again.reads.includes(`${WH}/quest=33 0`));
});

const STALE = [
  [
    'the tooltip hash changed',
    (s) => ({ ...s, tooltipHash: '0000000000000000' }),
    '1.1.10',
    'tooltip-changed',
  ],
];
for (const [name, edit, version, why] of STALE) {
  test(`page reads: the cached quest page is read again when ${name}`, async () => {
    const first = await runConsensus(harness().deps);
    const h = harness({ questieVersion: version });
    const r = await runConsensus({
      ...h.deps,
      questIds: [33],
      state: { 33: edit(first.state[33]) },
    });
    assert.ok(h.reads.includes(`${WH}/quest=33 0`));
    assert.ok(r.lines.some((l) => l.startsWith(`quest=33 page=${why} `)));
  });
}

test('page reads: a new QuestieDB version decides the quest again from the cached page', async () => {
  const first = await runConsensus(harness().deps);
  const h = harness({ questieVersion: '1.1.11' });
  const r = await runConsensus({ ...h.deps, questIds: [33], state: { 33: first.state[33] } });
  assert.ok(!h.reads.includes(`${WH}/quest=33 0`));
  assert.ok(r.lines.some((l) => l.startsWith('quest=33 page=questie-changed ')));
  assert.equal(r.state[33].questieVersion, '1.1.11');
});

test('the page budget stops page reads with a logged reason, never silently', async () => {
  const h = harness({ cachedUrls: [], maxPages: 1 });
  const r = await runConsensus({ ...h.deps, questIds: [30] });
  assert.ok(
    r.lines.some(
      (l) =>
        l.startsWith(`quest=30 skipped source=wowhead page=${WH}/item=`) &&
        l.includes('page budget of 1 spent'),
    ),
  );
});

test('a fetched page that does not parse fails the run (non-zero code) and names the quest', async () => {
  const r = await runConsensus(
    harness({
      pages: { ...PAGES, [`${WH}/quest=33`]: '<html><title>Just a moment</title></html>' },
    }).deps,
  );
  assert.equal(r.code, 1);
  assert.ok(r.lines.some((l) => l.startsWith('quest=33 failed reason="not a Wowhead quest page')));
  assert.ok(r.overrides[30], 'the other quest still decides');
});

test("a quest whose tooltip is Wowhead's Entity not found is no failure: no Wowhead page is read for it, and the run exits 0", async () => {
  const h = harness({
    pages: {
      ...PAGES,
      'https://nether.wowhead.com/forever/tooltip/quest/33': '{"error":"Entity not found"}',
    },
  });
  const r = await runConsensus(h.deps);
  assert.equal(r.code, 0);
  assert.ok(
    r.lines.includes(
      'quest=33 skipped source=wowhead reason="Wowhead has no quest 33 (tooltip: Entity not found)"',
    ),
  );
  assert.ok(!h.reads.some((l) => l.startsWith(`${WH}/quest=33 `)));
  assert.ok(r.lines.some((l) => /^quest=33 page=none sources=questie overrides=0$/.test(l)));
});

for (const [name, error] of [
  ['a 404', Object.assign(new Error('HTTP 404'), { code: 'HTTP_404' })],
  [
    'an Entity not found body',
    Object.assign(new Error('Entity not found (HTTP 200)'), { code: 'NOT_FOUND' }),
  ],
  [
    'a recorded 404 inside its retry window',
    Object.assign(new Error('failed'), { code: 'RECENTLY_FAILED', failure: { code: 'HTTP_404' } }),
  ],
]) {
  test(`a quest whose tooltip read fails with ${name} (tools/web.mjs) has no Wowhead entry: no page is read`, async () => {
    const h = harness();
    const read = h.deps.read;
    h.deps.read = async (url, o) =>
      url.endsWith('/tooltip/quest/33') ? Promise.reject(error) : read(url, o);
    const r = await runConsensus(h.deps);
    assert.equal(r.code, 0);
    assert.ok(
      r.lines.some((l) =>
        l.startsWith('quest=33 skipped source=wowhead reason="Wowhead has no quest 33 ('),
      ),
    );
    assert.ok(!h.reads.some((l) => l.startsWith(`${WH}/quest=33 `)));
  });
}

test('a quest whose tooltip read fails with a 503 still reads its page', async () => {
  const h = harness();
  const read = h.deps.read;
  h.deps.read = async (url, o) =>
    url.endsWith('/tooltip/quest/33')
      ? Promise.reject(Object.assign(new Error('HTTP 503'), { code: 'HTTP_503' }))
      : read(url, o);
  await runConsensus(h.deps);
  assert.ok(h.reads.some((l) => l.startsWith(`${WH}/quest=33 `)));
});

test('a quest whose objective NPC page has no g_mapperData decides without that spot, and the run exits 0', async () => {
  const npcPage =
    '<script>$.extend(g_npcs[10541], {"displayName":"Krakle\'s Thermometer","id":10541});</script>';
  const r = await runConsensus(
    harness({ pages: { ...PAGES, [`${WH}/object=177844`]: npcPage } }).deps,
  );
  assert.equal(r.code, 0);
  assert.ok(!r.lines.some((l) => / failed reason=/.test(l)));
  assert.equal(r.overrides[30]['location:item:15882'], undefined);
});

/** A run of quest 123 alone: Wowhead and QuestieDB have no quest 123, ForeverDB says item `itemId` starts it. */
function itemStart(itemId, name) {
  const fdb = JSON.stringify({ seenInForever: true, starts: [{ type: 'item', id: itemId, name }] });
  const pages = {
    ...PAGES,
    'https://nether.wowhead.com/forever/tooltip/quest/123': '{"error":"Entity not found"}',
    [`${WH}/npc=299`]: 'wowhead-npc-299.html',
  };
  const h = harness({
    pages,
    cachedUrls: Object.keys(pages),
    foreverdb: async (id) => (id === 123 ? fdb : null),
  });
  return { ...h, deps: { ...h.deps, questIds: [123] } };
}

test('a quest an item starts takes its start spots from where the item comes from (its Wowhead item page sources)', async () => {
  const h = itemStart(15882, 'Half Pendant of Aquatic Endurance');
  const r = await runConsensus(h.deps);
  assert.deepEqual(
    h.reads.filter((l) => l.startsWith(`${WH}/item=15882 `)),
    [`${WH}/item=15882 Infinity`],
    'a cached item page is not read again for a quest Wowhead lacks',
  );
  const start = r.overrides[123].start;
  assert.equal(start.source, 'foreverdb');
  assert.deepEqual(
    [start.value.kind, start.value.id, start.value.name],
    ['item', 15882, 'Half Pendant of Aquatic Endurance'],
  );
  assert.deepEqual(
    start.value.from.map((s) => `${s.kind}:${s.id}`),
    ['object:177790', 'object:177844'],
    'the Strange Lockboxes on its item page',
  );
  assert.deepEqual(
    start.value.points[0],
    { uiMapId: 1421, x: 0.296, y: 0.294 },
    'where object 177844 stands',
  );
});

test('an item start reads at most MAX_SOURCE_PAGES source pages and says how many it left', async () => {
  const h = itemStart(750, 'Tough Wolf Meat');
  const r = await runConsensus(h.deps);
  const start = r.overrides[123].start.value;
  assert.deepEqual(
    start.from.map((s) => s.id),
    [69, 299, 704],
  );
  assert.ok(
    start.points.length > 0 && start.points.every((p) => p.uiMapId === 1429),
    'Young Wolf (npc 299) spawns in Elwynn Forest',
  );
  assert.ok(
    r.lines.includes(
      'quest=123 skipped source=wowhead start=item:750 pages=1 reason="only the first 3 source pages are read"',
    ),
  );
  assert.ok(!h.reads.some((l) => l.startsWith(`${WH}/npc=705 `)));
});

test('a quest an item starts keeps kind item and no spots when the item page cannot be read', async () => {
  const r = await runConsensus(itemStart(1307, 'Gold Pickup Schedule').deps);
  assert.deepEqual(r.overrides[123].start.value, {
    kind: 'item',
    id: 1307,
    name: 'Gold Pickup Schedule',
    points: [],
  });
});

test('an unread item page does not keep the old override of the quest the item starts', async () => {
  const { deps } = itemStart(1307, 'Gold Pickup Schedule');
  const existing = {
    123: { end: { value: null, source: 'wowhead', url: 'u', checkedAt: 't', others: {} } },
  };
  const r = await runConsensus({ ...deps, existing, merge: true });
  assert.ok(
    r.lines.some((l) => l.startsWith(`quest=123 skipped source=wowhead page=${WH}/item=1307 `)),
  );
  assert.deepEqual(Object.keys(r.overrides[123]), ['start']);
  assert.ok(r.state[123].failed, 'the failure is still recorded on the quest');
});

test("a --quest run keeps the other quests' overrides; a full run replaces them", async () => {
  const existing = {
    7: { objectives: { value: [], source: 'wowhead', url: 'u', checkedAt: 't', others: {} } },
  };
  const one = await runConsensus({ ...harness().deps, questIds: [30], existing, merge: true });
  assert.deepEqual(Object.keys(one.overrides), ['7', '30']);
  const all = await runConsensus({ ...harness().deps, existing });
  assert.deepEqual(Object.keys(all.overrides), ['30', '33']);
});

const spot = [{ uiMapId: 1449, x: 0.5, y: 0.5 }];
const whObjective = (kind, id, name, count) => ({ kind, id, name, count });
const qsObjective = (kind, id, name, points) => ({ kind, id, name, points });
const TARGETS = [
  [
    "a kill-credit dummy NPC against a QuestieDB object with spawns (quest 974): the object, Wowhead's name and count",
    [whObjective('npc', 10541, 'Find the hottest area of Fire Plume Ridge', 1)],
    ['npc:10541'],
    [qsObjective('object', 148503, 'Fire Plume Ridge Hot Spot', spot)],
    ['object:148503 Find the hottest area of Fire Plume Ridge x1'],
  ],
  [
    'a dummy NPC against a QuestieDB NPC with spawns (quest 2118)',
    [whObjective('npc', 11836, 'Rabid Thistle Bear captured', 1)],
    ['npc:11836'],
    [qsObjective('creature', 2164, 'Rabid Thistle Bear', spot)],
    ['npc:2164 Rabid Thistle Bear captured x1'],
  ],
  [
    'two dummies paired by a shared name word (quest 8304)',
    [
      whObjective('npc', 15221, 'Frankal Questioned', 1),
      whObjective('npc', 15222, 'Rutgar Questioned', 1),
    ],
    ['npc:15221', 'npc:15222'],
    [
      qsObjective('creature', 15170, 'Rutgar Glyphshaper', spot),
      qsObjective('creature', 15171, 'Frankal Stonebridge', spot),
    ],
    ['npc:15171 Frankal Questioned x1', 'npc:15170 Rutgar Questioned x1'],
  ],
  [
    "both targets real: Wowhead's NPC has spawns, so it stays",
    [whObjective('npc', 11836, 'Rabid Thistle Bear captured', 1)],
    [],
    [qsObjective('creature', 2164, 'Rabid Thistle Bear', spot)],
    ['npc:11836 Rabid Thistle Bear captured x1'],
  ],
  [
    "both targets spawnless: QuestieDB's has no spot either, so Wowhead's stays",
    [whObjective('npc', 10541, 'Find the hottest area of Fire Plume Ridge', 1)],
    ['npc:10541'],
    [qsObjective('object', 148503, 'Fire Plume Ridge Hot Spot', [])],
    ['npc:10541 Find the hottest area of Fire Plume Ridge x1'],
  ],
  [
    'a dummy sharing no name word with the one open target stays (quest 96015: Ogre Miners and Twilight Subjugators are both killed)',
    [
      whObjective('npc', 260417, '[DNT] Kill Credit: Ogre Miner', 1),
      whObjective('npc', 260995, 'Ogre Miner', 1),
    ],
    ['npc:260417'],
    [
      qsObjective('creature', 260995, 'Ogre Miner', spot),
      qsObjective('creature', 260996, 'Twilight Subjugator', spot),
    ],
    ['npc:260417 [DNT] Kill Credit: Ogre Miner x1', 'npc:260995 Ogre Miner x1'],
  ],
  [
    'a shared word that another objective also shares is ambiguous, so the dummy stays (quest 98386)',
    [
      whObjective('npc', 271898, 'Greater Tarantula', 1),
      whObjective('npc', 271988, 'Greater Tarantula', 1),
    ],
    ['npc:271988'],
    [qsObjective('object', 673101, 'Tarantula Egg', spot)],
    ['npc:271898 Greater Tarantula x1', 'npc:271988 Greater Tarantula x1'],
  ],
  [
    'an item objective sharing the word competes for no target (quest 97485)',
    [
      whObjective('item', 278078, 'Prepared Incense', 1),
      whObjective('npc', 269255, 'Spread incense', 1),
    ],
    ['npc:269255'],
    [
      qsObjective('item', 278078, 'Prepared Incense', spot),
      qsObjective('object', 665373, 'Incense Burner', spot),
    ],
    ['item:278078 Prepared Incense x1', 'object:665373 Spread incense x1'],
  ],
  [
    'a possessive name matches its owner (quest 9015)',
    [whObjective('npc', 16166, "Theldren's Team Defeated", 1)],
    ['npc:16166'],
    [qsObjective('creature', 16059, 'Theldren', spot)],
    ["npc:16059 Theldren's Team Defeated x1"],
  ],
  [
    'a dummy with no QuestieDB target sharing a name word, among two open targets, stays',
    [whObjective('npc', 10541, 'Find the hottest area', 1), whObjective('npc', 9, 'Other', 1)],
    ['npc:10541'],
    [qsObjective('object', 148503, 'Hot Spot', spot), qsObjective('object', 7, 'Lever', spot)],
    ['npc:10541 Find the hottest area x1', 'npc:9 Other x1'],
  ],
];
for (const [name, objectives, spawnless, questieObjectives, expected] of TARGETS) {
  test(`objective target: ${name}`, () => {
    const wowhead = {
      objectives,
      start: null,
      end: null,
      url: `${WH}/quest=974`,
      checkedAt: '2026-12-05T00:00:00.000Z',
      items: {},
      spots: {},
      spawnless,
    };
    const { overrides } = decideQuest({
      questId: 974,
      wowhead,
      game: null,
      questie: { id: 974, objectives: questieObjectives },
    });
    assert.equal(overrides.objectives.source, 'wowhead');
    assert.deepEqual(
      overrides.objectives.value.map((o) => `${o.kind}:${o.id} ${o.name} x${o.count}`),
      expected,
    );
  });
}

test('a quest page objective whose NPC page has no g_mapperData is spawnless: the QuestieDB object takes its place', async () => {
  const quest =
    '<script>$.extend(g_quests[974], {"name":"Finding the Source"});</script><h1>Finding the Source</h1><table class="icon-list"><tr><td><a href="/forever/npc=10541">Find the hottest area of Fire Plume Ridge</a></td></tr></table>';
  const pages = {
    'https://nether.wowhead.com/forever/tooltip/quest/974': JSON.stringify({
      name: 'Finding the Source',
      tooltip: 'Find the hottest area',
    }),
    [`${WH}/quest=974`]: quest,
    [`${WH}/npc=10541`]: '<script>$.extend(g_npcs[10541], {"id":10541});</script>',
  };
  const rows = [
    { id: 974, objectives: [qsObjective('object', 148503, 'Fire Plume Ridge Hot Spot', spot)] },
  ];
  const r = await runConsensus({
    ...harness({ pages, cachedUrls: Object.keys(pages), rows }).deps,
    questIds: [974],
  });
  assert.deepEqual(
    r.overrides[974].objectives.value.map((o) => `${o.kind}:${o.id}`),
    ['object:148503'],
  );
  assert.ok(
    r.lines.includes(
      'quest=974 field=objectives target npc:10541->object:148503 reason="no Wowhead spawns; QuestieDB\'s target has 1"',
    ),
  );
});

test('a spot several sources give is written once, with every other field and spot kept', () => {
  const herb = [
    P(1, 0.1, 0.1),
    P(1, 0.2, 0.1),
    P(1, 0.1, 0.1),
    P(2, 0.1, 0.1),
    P(1, -0.01, -0.01),
    P(1, -0.01, -0.01),
  ];
  const once = [P(1, 0.1, 0.1), P(1, 0.2, 0.1), P(2, 0.1, 0.1), P(1, -0.01, -0.01)];
  assert.deepEqual(
    spotsOnce({
      'location:item:5': { source: 'wowhead', value: herb, others: { questie: herb } },
      start: { value: { id: 7, points: herb } },
      objectives: {
        value: [
          { id: 1, count: 2 },
          { id: 1, count: 2 },
        ],
      },
    }),
    {
      'location:item:5': { source: 'wowhead', value: once, others: { questie: once } },
      start: { value: { id: 7, points: once } },
      objectives: {
        value: [
          { id: 1, count: 2 },
          { id: 1, count: 2 },
        ],
      },
    },
  );
});
