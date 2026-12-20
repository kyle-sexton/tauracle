import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import {
  BASE,
  collect,
  objectivePlaces,
  recordsOf,
  wantedFiles,
} from '../tools/forever/eglink.mjs';

const OLD = '1.60.1.71309';
const NEW = '1.60.1.71346';
const stamp = (records, sources = 1, lastCollectedOn = '2026-12-12') => ({
  records,
  sources,
  lastCollectedOn,
});
const pos = (uiMap, mapX, mapY) => ({ uiMap, mapX, mapY });

function host() {
  const index = {
    products: {
      wowf: {
        [NEW]: { npcs: stamp(1), 'quests.enUS': stamp(1), quest_prerequisites: stamp(1) },
        [OLD]: { npcs: stamp(2), quest_prerequisites: stamp(1) },
      },
      wow: { '12.0.0.1': { npcs: stamp(9) } },
    },
  };
  const files = {
    [`${OLD}/npcs`]: {
      npcs: {
        10: { name: 'Old Giver', levels: [5], offers: { 1: 1 }, positions: [pos(1411, 0.5, 0.5)] },
      },
    },
    [`${NEW}/npcs`]: {
      npcs: {
        10: {
          name: 'Giver',
          levels: [7],
          takes: { 1: 1 },
          positions: [pos(1411, 0.501, 0.5), pos(1411, 0.6, 0.5)],
        },
      },
      objects: { 20: { name: 'Kiste für Mörtel', offers: { 2: 1 } } },
    },
    [`${NEW}/quests.enUS`]: {
      quests: {
        1: {
          title: 'First',
          level: 8,
          minLevel: 6,
          objectives: [{ type: 'monster', objectId: 30, amount: 4 }],
        },
      },
    },
    [`${NEW}/quest_prerequisites`]: { quests: { 1: { before: [9], characters: 3 } } },
  };
  const asked = [];
  const down = new Set();
  const plain = async (url) => {
    const path = url.slice(BASE.length + 1);
    asked.push(path);
    if (path === 'index.json') return { status: 200, text: JSON.stringify(index) };
    const key = path.replace(/^wowf\//, '').replace(/\.json$/, '');
    return down.has(key)
      ? { status: 503, text: 'busy' }
      : files[key]
        ? { status: 200, text: JSON.stringify(files[key]) }
        : { status: 404, text: '' };
  };
  return { index, files, asked, down, plain };
}

const sandbox = (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-eglink-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
};
const run = (root, h) =>
  collect({ plain: h.plain, root, now: () => new Date('2026-12-12T10:00:00Z'), log: () => {} });
const lines = (root, type) =>
  readFileSync(join(root, 'out', 'eglink', `${type}.jsonl`), 'utf8')
    .trim()
    .split('\n')
    .map((l) => JSON.parse(l));

test("every build's files are wanted, the prerequisites only from the newest build, other products never", () => {
  assert.deepEqual(
    wantedFiles(host().index).map((f) => `${f.build}/${f.dataset}`),
    [`${OLD}/npcs`, `${NEW}/npcs`, `${NEW}/quests.enUS`, `${NEW}/quest_prerequisites`],
  );
});

test('the first run reads every file; the next reads the index alone; a newer stamp reads that file alone', async (t) => {
  const root = sandbox(t);
  const h = host();
  const first = await run(root, h);
  assert.deepEqual([first.build, first.changed.length, first.failed], [NEW, 4, []]);

  h.asked.length = 0;
  const second = await run(root, h);
  assert.deepEqual([h.asked, second.changed, second.counts], [['index.json'], [], null]);

  h.asked.length = 0;
  h.index.products.wowf[NEW]['quests.enUS'] = stamp(1, 2);
  h.files[`${NEW}/quests.enUS`].quests[1].level = 9;
  const third = await run(root, h);
  assert.deepEqual(
    [h.asked, third.changed],
    [['index.json', `wowf/${NEW}/quests.enUS.json`], [`${NEW}/quests.enUS`]],
  );
  assert.equal(lines(root, 'quest')[0].fields.level, 9);
});

test('a file that cannot be read is named, keeps the last copy and is asked for again', async (t) => {
  const root = sandbox(t);
  const h = host();
  await run(root, h);
  h.index.products.wowf[NEW].npcs = stamp(5);
  h.down.add(`${NEW}/npcs`);
  const failed = await run(root, h);
  assert.deepEqual(failed.failed, [{ file: `${NEW}/npcs`, code: 'HTTP 503' }]);
  assert.equal(lines(root, 'npc')[0].fields.name, 'Giver');
  h.down.clear();
  assert.deepEqual((await run(root, h)).changed, [`${NEW}/npcs`]);
});

test('an index that cannot be read stops the run and writes nothing', async (t) => {
  const root = sandbox(t);
  await assert.rejects(
    collect({ plain: async () => ({ status: 500, text: '' }), root, log: () => {} }),
    { code: 'EGLINK_INDEX' },
  );
  assert.equal(existsSync(join(root, 'state', 'eglink.json')), false);
});

test('builds add up: givers and places of every build, the newest name; a name in another alphabet is left out', () => {
  const h = host();
  const { npc, object, quest } = recordsOf(
    wantedFiles(h.index).map((f) => ({ ...f, data: h.files[`${f.build}/${f.dataset}`] })),
  );
  assert.deepEqual(npc, [
    {
      id: 10,
      fields: {
        name: 'Giver',
        extra: { levels: [5, 7] },
        spawns: [
          { uiMapId: 1411, x: 50, y: 50 },
          { uiMapId: 1411, x: 60, y: 50 },
        ],
      },
    },
  ]);
  assert.deepEqual(object, []);
  assert.deepEqual(quest[0], {
    id: 1,
    fields: {
      starts: [{ kind: 'npc', id: 10 }],
      ends: [{ kind: 'npc', id: 10 }],
      name: 'First',
      level: 8,
      minLevel: 6,
      extra: {
        wants: [{ kind: 'npc', id: 30, count: 4 }],
        doneBefore: { quests: [9], characters: 3 },
      },
    },
  });
});

const wantsOf = (objectives, moved) =>
  recordsOf([
    {
      dataset: 'quests.enUS',
      data: { quests: { 1: { title: 'Q', level: 1, minLevel: 1, objectives } } },
    },
    ...moved.map((m) => ({ dataset: 'objectives', data: { quests: { 1: m } } })),
  ]).quest[0].fields.extra.wants;

test("a place an objective moved at joins the server's objective of its kind and count, with the players each build proves there", () => {
  const objectives = [
    { type: 'item', objectId: 5, amount: 1 },
    { type: 'monster', objectId: 30, amount: 4 },
  ];
  const wants = wantsOf(objectives, [
    { 1: { type: 'monster', required: 4, sources: 1, positions: [pos(1411, 0.1, 0.2)] } },
    {
      1: {
        type: 'monster',
        required: 4,
        sources: 2,
        positions: [pos(1411, 0.1, 0.201), pos(1414, 0.4, 0.4)],
      },
    },
  ]);
  assert.deepEqual(wants, [
    { kind: 'item', id: 5, count: 1 },
    { kind: 'npc', id: 30, count: 4, at: [{ uiMapId: 1411, x: 10, y: 20, players: 2 }] },
  ]);
});

test('players are counted per place: one place of three is three, two places of one build are one each (quest 6504)', () => {
  const item = [{ type: 'item', objectId: 16642, amount: 1 }];
  const row = (sources, ...positions) => ({ 1: { type: 'item', required: 1, sources, positions } });
  const at = (...builds) => wantsOf(item, builds)[0].at.map((p) => [p.x, p.players]);
  assert.deepEqual(at(row(3, pos(1440, 0.7769, 0.4643))), [[77.69, 3]]);
  assert.deepEqual(at(row(1, pos(1440, 0.7769, 0.4643)), row(1, pos(1440, 0.8458, 0.6739))), [
    [77.69, 1],
    [84.58, 1],
  ]);
  assert.deepEqual(at(row(2, pos(1456, 0.537, 0.767), pos(1456, 0.4356, 0.4385))), [
    [53.7, 1],
    [43.56, 1],
  ]);
});

test('a place that fits two objectives alike joins neither', () => {
  const objectives = [
    { type: 'item', objectId: 4, amount: 1 },
    { type: 'monster', objectId: 30, amount: 4 },
    { type: 'monster', objectId: 31, amount: 4 },
  ];
  assert.ok(
    wantsOf(objectives, [
      { 1: { type: 'monster', required: 4, sources: 2, positions: [pos(1411, 0.1, 0.2)] } },
    ]).every((w) => !w.at),
  );
});

const AT = (uiMapId, x, y, players = 2) => ({ uiMapId, x, y, players });
const placesWith = (t, want, { fields = {}, questItems = [], pages = [] } = {}) => {
  const root = sandbox(t);
  for (const [source, type, rows] of [
    [
      'eglink',
      'quest',
      [
        {
          id: 1,
          fields: { starts: [{ kind: 'npc', id: 10 }], extra: { wants: [want] }, ...fields },
        },
      ],
    ],
    ['eglink', 'npc', [{ id: 10, fields: { spawns: [AT(1411, 50, 50)] } }]],
    ['eglink', 'object', []],
    ['wowhead-list', 'item', questItems.map((id) => ({ id, fields: { class: 12 } }))],
    ['wowhead-page', 'item', pages],
  ]) {
    mkdirSync(join(root, source), { recursive: true });
    writeFileSync(
      join(root, source, `${type}.jsonl`),
      rows.map((r) => `${JSON.stringify(r)}\n`).join(''),
    );
  }
  writeFileSync(join(root, 'eglink', 'manifest.json'), JSON.stringify({ ranAt: '2026-12-12' }));
  const got = objectivePlaces(join(root, 'eglink')).get(1);
  assert.equal(got?.checkedAt ?? '2026-12-12', '2026-12-12');
  return Object.keys(got?.spots ?? {}).length ? got.spots : null;
};

test('a place two players stood at counts, in 0-1 map units; one at each of two places is no evidence yet', (t) => {
  assert.deepEqual(placesWith(t, { kind: 'npc', id: 30, at: [AT(1411, 12.34, 20)] }), {
    'npc:30': [{ uiMapId: 1411, x: 0.1234, y: 0.2 }],
  });
  assert.equal(
    placesWith(t, { kind: 'npc', id: 30, at: [AT(1411, 12.34, 20, 1), AT(1411, 40, 20, 1)] }),
    null,
  );
});

test('a place beside the giver, or in a city the quest is not given in, is left out', (t) => {
  assert.equal(
    placesWith(t, { kind: 'npc', id: 30, at: [AT(1411, 51, 51), AT(1454, 50, 50)] }),
    null,
  );
});

test('only a quest item seen on one map is placed: anything else can be bought or made', (t) => {
  const at = [AT(1411, 10, 20)];
  assert.equal(placesWith(t, { kind: 'item', id: 5, at }), null);
  assert.deepEqual(placesWith(t, { kind: 'item', id: 5, at }, { questItems: [5] }), {
    'item:5': [{ uiMapId: 1411, x: 0.1, y: 0.2 }],
  });
  assert.equal(
    placesWith(t, { kind: 'item', id: 5, at: [...at, AT(1413, 10, 20)] }, { questItems: [5] }),
    null,
  );
});

test('a quest item the player makes or unpacks is not placed where he did (items 16642, 11104)', (t) => {
  const at = [AT(1440, 77.69, 46.43)];
  const page = (id, fields) =>
    placesWith(t, { kind: 'item', id, at }, { questItems: [id], pages: [{ id, fields }] });
  assert.equal(page(16642, { sources: [{ kind: 'craft', id: 20529 }] }), null);
  assert.equal(
    page(11104, {
      sources: [{ kind: 'drop', id: 10583 }],
      extra: { otherSources: [{ view: 'contained-in-item', id: 11107, chance: 89.2 }] },
    }),
    null,
  );
  assert.ok(page(5, { sources: [{ kind: 'object', id: 9 }] }));
});

test("the items the players' clients say a quest wants are kept, placed or not, and with no giver seen", (t) => {
  const root = sandbox(t);
  mkdirSync(join(root, 'eglink'), { recursive: true });
  const rows = {
    quest: [
      {
        id: 94829,
        fields: {
          extra: {
            wants: [
              { kind: 'item', id: 266148, count: 5 },
              { kind: 'object', id: 621813, count: 5 },
            ],
          },
        },
      },
      { id: 2, fields: {} },
    ],
    npc: [],
    object: [],
  };
  for (const [type, list] of Object.entries(rows))
    writeFileSync(
      join(root, 'eglink', `${type}.jsonl`),
      list.map((r) => `${JSON.stringify(r)}\n`).join(''),
    );
  const got = objectivePlaces(join(root, 'eglink'));
  assert.deepEqual(
    [got.get(94829).wants, got.get(94829).order, got.get(94829).spots, got.has(2)],
    [[266148], ['item:266148', 'object:621813'], {}, false],
  );
});

test('no collected data, no places', (t) => {
  assert.equal(objectivePlaces(join(sandbox(t), 'eglink')), null);
});
