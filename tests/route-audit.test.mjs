import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import {
  aggregateGuides,
  auditFaction,
  defaultFrames,
  questChoice,
  questOrder,
  findingKey,
  isHeldAccept,
  majority,
  mergeHolds,
  misdirecting,
  questieIndex,
  settle,
  staleness,
  toLua,
} from '../tools/route-audit.mjs';
import { uiMapFrames } from '../tools/forever/maps.mjs';
import { readGlobals } from '../tools/lua.mjs';
import { readForeverFacts } from '../tools/route.mjs';
import { addonRoot, repoRoot } from '../tools/config.mjs';
import { skipIf } from './skip-if.mjs';

test('a table written as a Lua literal reads back the same, control characters and negative keys included', async () => {
  const value = { text: 'a"\\\n\r\t\u0001\u001f\u00e9', '-3': [1, true], 7: { 'x\u0002': 'y' } };
  const { back } = await readGlobals(`back = ${toLua(value)}`, ['back']);
  assert.deepEqual(back, value);
});

const UI_MAP = [
  'Name_lang,ID,ParentUiMapID,Flags,System,Type,BountySetID,BountyDisplayLocation,VisibilityPlayerConditionID,HelpTextPosition,BkgAtlasID,AlternateUiMapGroup,ContentTuningID,AdventureMapTextureKitID,MapArtZoneTextPosition',
  'Durotar,1411,1414,2,0,3,0,0,0,0,0,0,0,0,0',
  'Mulgore,1412,1414,2,0,3,0,0,0,0,0,0,0,0,0',
  'Kalimdor,1414,947,0,0,2,0,0,0,0,0,0,0,0,0',
  'Orgrimmar,1454,1411,4,0,3,0,0,0,0,0,0,0,0,0',
].join('\n');
const ASSIGNMENTS = [
  'UiMin_0,UiMin_1,UiMax_0,UiMax_1,Region_0,Region_1,Region_2,Region_3,Region_4,Region_5,ID,UiMapID,OrderIndex,MapID,AreaID,WMODoodadPlacementID,WMOGroupID,Field_11_2_5_62687_010',
  '0,0,1,1,-1716.6666259766,-7249.9995117188,-1000000,1808.3332519531,-1962.4998779297,1000000,46721,1411,0,1,14,0,0,0',
  '0,0,1,1,-3835.416015625,-3675,-1000000,266.666015625,2479.1669921875,1000000,46722,1412,0,1,215,0,0,0',
].join('\n');
const FRAMES = uiMapFrames(UI_MAP, ASSIGNMENTS);

test("the client map frames convert as HereBeDragons does: world x runs west, y north, on the map's instance", () => {
  const muln = FRAMES.toMap(1412, { x: 423.4, y: -659, inst: 1 });
  assert.ok(
    Math.abs(muln.x - 0.334) < 0.001 && Math.abs(muln.y - 0.2256) < 0.001,
    `RestedXP's world point for Muln Earthfury is his spawn at 33.4,22.6 in Mulgore, got ${JSON.stringify(muln)}`,
  );
  const w = FRAMES.toWorld(1412, 0.3, 0.7);
  assert.equal(w.inst, 1);
  assert.deepEqual(
    Object.values(FRAMES.toMap(1412, w)).map((v) => v.toFixed(6)),
    ['0.300000', '0.700000'],
  );
  assert.equal(FRAMES.toMap(1412, { ...w, inst: 0 }), null, 'another instance is not on the map');
  assert.deepEqual(
    [FRAMES.zone(1454), FRAMES.continent(1412), FRAMES.zone(1414)],
    [1454, 1414, null],
  );
  assert.deepEqual(FRAMES.size(1412), {
    width: 2479.1669921875 + 3675,
    height: 266.666015625 + 3835.416015625,
  });
  assert.equal(FRAMES.toWorld(1454, 0.5, 0.5), null, 'a map with no assignment has no frame');
});

test('a spot disagreement goes to the side QuestieDB stands with, in world yards, else it is split', () => {
  const at = (x, y) => FRAMES.toWorld(1411, x, y);
  const finding = {
    kind: 'giver-off',
    npcIds: [7],
    nearWorld: at(0.5, 0.5),
    dataWorld: at(0.6, 0.5),
  };
  const questie = (x, map = 1411) => ({
    npcs: new Map([[7, [{ uiMapId: map, x, y: 0.5 }]]]),
    quests: new Map(),
  });
  assert.equal(
    majority(finding, questie(0.501), FRAMES, 40),
    'data',
    'QuestieDB with the guide: the arrow on Tauracle_Data is wrong',
  );
  assert.equal(
    majority(finding, questie(0.599), FRAMES, 40),
    'guide',
    'QuestieDB with Tauracle_Data: the guide alone is off',
  );
  assert.equal(majority(finding, questie(0.8), FRAMES, 40), 'split');
  assert.equal(
    majority(finding, questie(0.501, 1412), FRAMES, 40),
    'split',
    'the same map units on another map are another place',
  );
  assert.equal(majority({ ...finding, npcIds: [8] }, questie(0.501), FRAMES, 40), 'split');
  const objective = {
    kind: 'objective-off',
    questId: 5,
    onlyObjective: 2,
    nearWorld: at(0.5, 0.5),
    dataWorld: at(0.6, 0.5),
  };
  const quests = new Map([
    [
      5,
      {
        objectives: [
          { points: [{ uiMapId: 1411, x: 0.6, y: 0.5 }] },
          { points: [{ uiMapId: 1411, x: 0.5, y: 0.5 }] },
        ],
      },
    ],
  ]);
  assert.equal(
    majority(objective, { npcs: new Map(), quests }, FRAMES, 250),
    'data',
    'the objective the finding is about, not another',
  );
  const event = new Map([
    [5, { objectives: [{ kind: 'event', points: [{ uiMapId: 1411, x: 0.6, y: 0.5 }] }] }],
  ]);
  assert.equal(
    majority(
      { ...objective, objectiveKind: 'event' },
      { npcs: new Map(), quests: event },
      FRAMES,
      250,
    ),
    'guide',
    "QuestieDB's objective of the same kind, wherever its list puts it",
  );
});

const frames = defaultFrames();
const need = ['Tauracle_Data/Quests.lua', 'Tauracle/Generated/Plan.lua']
  .map((f) => join(addonRoot, f))
  .filter((f) => !existsSync(f));
const noData = frames
  ? need.length
    ? `missing ${need.join(', ')}`
    : false
  : 'missing the db2 UiMap tables (node tools/forever/db2.mjs)';

const G = { uiMapId: 1411, zx: 0.5, zy: 0.5, space: 'map' };
const at = (uiMapId, x, y) => ({ uiMapId, x, y });
const FAR = at(1411, 0.62, 0.62);
const step = (elements, point = G, more = {}) => ({
  elements,
  guards: [],
  warnings: [],
  point,
  ...more,
});
const accept = (questId, target) => [
  ...(target ? [{ kind: 'target', name: target }] : []),
  { kind: 'accept', questId },
];
const complete = (questId, more = {}) => ({ kind: 'complete', questId, ...more });

function fixtureRoutes() {
  const tn = { uiMapId: 1441, zx: 0.386, zy: 0.274, space: 'map' };
  const w = frames.toWorld(1441, tn.zx, tn.zy);
  const barrens = frames.toMap(1413, w);
  const quests = {
    990001: {
      id: 990001,
      name: 'Giver far',
      level: 10,
      starters: [990101],
      finishers: [990101],
      objectives: [],
    },
    990002: {
      id: 990002,
      name: 'Objective far on a target step',
      level: 10,
      objectives: [{ kind: 'monster', id: 990150, name: 'Boar', points: [FAR] }],
    },
    990003: {
      id: 990003,
      name: 'Objective on another continent',
      level: 10,
      objectives: [
        { kind: 'monster', id: 990102, name: 'Tunnel Rat', points: [at(1426, 0.3, 0.3)] },
      ],
    },
    990004: { id: 990004, name: 'Patrol far', level: 10, starters: [990103], objectives: [] },
    990005: {
      id: 990005,
      name: 'Optional giver far',
      level: 10,
      starters: [990101],
      objectives: [],
    },
    990006: {
      id: 990006,
      name: 'Collect index',
      level: 10,
      objectives: [
        { kind: 'item', id: 990301, name: 'Hide', points: [at(1411, 0.5, 0.5)] },
        { kind: 'item', id: 990302, name: 'Tusk', points: [at(1411, 0.5, 0.5)] },
      ],
    },
    990007: {
      id: 990007,
      name: 'Second objective far',
      level: 10,
      objectives: [
        { kind: 'monster', id: 990151, name: 'Near', points: [at(1411, 0.5, 0.5)] },
        { kind: 'monster', id: 990152, name: 'Far', points: [FAR] },
      ],
    },
    990008: {
      id: 990008,
      name: 'Placed, yet the addon finds no arrow',
      level: 10,
      objectives: [{ kind: 'monster', id: 990153, name: 'Ghost', points: [at(1411, 0.5, 0.5)] }],
    },
    990015: {
      id: 990015,
      name: 'Nowhere',
      level: 10,
      objectives: [{ kind: 'monster', id: 990155, name: 'Ghost', points: [] }],
    },
    990009: {
      id: 990009,
      name: 'Started by an item',
      level: 10,
      startItem: { id: 990401, name: 'Letter' },
      objectives: [],
    },
    990010: {
      id: 990010,
      name: 'Giver labeled on the next map',
      level: 26,
      starters: [990104],
      objectives: [],
    },
    990011: {
      id: 990011,
      name: 'Seed spot far',
      level: 10,
      objectives: [{ kind: 'monster', id: 990154, name: 'Here', points: [at(1411, 0.5, 0.5)] }],
    },
    990012: {
      id: 990012,
      name: 'Giver on a map the client lacks',
      level: 10,
      starters: [990105],
      objectives: [],
    },
    990014: {
      id: 990014,
      name: 'Dropper on another continent',
      level: 10,
      objectives: [
        { kind: 'item', id: 990201, name: 'Tar', points: [at(1411, 0.501, 0.501)], npcs: [990102] },
      ],
    },
    990013: {
      id: 990013,
      name: 'Kill an elite',
      level: 10,
      starters: [990106],
      objectives: [
        {
          kind: 'creature',
          id: 12262,
          name: 'Ziggurat Protector',
          npcs: [12262],
          count: 1,
          points: [at(1411, 0.5, 0.5)],
        },
      ],
    },
  };
  const npcs = {
    990101: { id: 990101, name: 'Far Giver', points: [FAR] },
    990102: { id: 990102, name: 'Tunnel Rat', points: [at(1426, 0.3, 0.3)] },
    990103: {
      id: 990103,
      name: 'Walker',
      points: [at(1411, 0.5, 0.5)],
      paths: [
        {
          uiMapId: 1411,
          points: [
            [0.7, 0.7],
            [0.72, 0.7],
            [0.74, 0.7],
          ],
        },
      ],
    },
    990104: { id: 990104, name: 'Border Giver', points: [at(1413, barrens.x, barrens.y)] },
    990105: { id: 990105, name: 'Lost Giver', points: [at(235, 0.5, 0.5)] },
    990106: { id: 990106, name: 'Near Giver', points: [at(1411, 0.5, 0.5)] },
  };
  const guide = {
    name: '10-11 Audit Fixture',
    faction: 'Horde',
    steps: [
      step(accept(990001, 'Far Giver')),
      step([{ kind: 'target', name: 'Somebody' }, complete(990002, { objective: 1 })]),
      step([complete(990003, { objective: 1 })]),
      step(accept(990004)),
      step(accept(990005), G, { optional: true }),
      step([complete(990006, { objective: 1, item: 990302, count: 1 })]),
      step([complete(990007)]),
      step([complete(990008, { objective: 1 })], null),
      step([complete(990015, { objective: 1 })], null),
      step(accept(990009), null),
      step(accept(990010, 'Border Giver'), tn),
      step([complete(990011, { objective: 1 })]),
      step(accept(990012)),
      step(accept(990013)),
      step([complete(990014, { objective: 1 })]),
    ],
  };
  const lua = (v) =>
    Array.isArray(v)
      ? `{${v.map(lua).join(',')}}`
      : v && typeof v === 'object'
        ? `{${Object.entries(v)
            .map(([k, x]) => `[${/^\d+$/.test(k) ? k : JSON.stringify(k)}]=${lua(x)}`)
            .join(',')}}`
        : v === undefined || v === null
          ? 'nil'
          : JSON.stringify(v);
  return {
    routes: `{ { source = "route", guides = { ${lua(guide)} } } }`,
    fixture: `
      local Q, N = ${lua(quests)}, ${lua(npcs)}
      local qs = ns.SourceAdapters.TauracleData.provides.QuestSource
      local quest, npc = qs.Quest, qs.Npc
      qs.Quest = function(self, id) return Q[id] or quest(self, id) end
      qs.Npc = function(self, id) return N[id] or npc(self, id) end
      local aim = ns.Facade.Route.Aim
      ns.Facade.Route.Aim = function(self, s, ctx)
        if s.elements[1] and s.elements[1].questId == 990008 then return nil end
        return aim(self, s, ctx)
      end
      ns.QuestSpots.SEED_YARDS = math.huge
      local spots = ns.SourceAdapters.NextStep.provides.SpotSource
      local spot = spots.Spot
      spots.Spot = function(self, q, i)
        if q == 990011 and i == 1 then return { x = ${frames.toWorld(1411, 0.62, 0.62).x}, y = ${frames.toWorld(1411, 0.62, 0.62).y}, inst = 1 } end
        return spot(self, q, i)
      end`,
  };
}

test(
  "the audit runs the addon's own aim and travel plan and flags each way a step misdirects",
  skipIf(noData),
  async () => {
    const { findings } = await auditFaction('Horde', { frames, ...fixtureRoutes() });
    const got = findings
      .map(
        (r) =>
          `${r.questId}:${r.kind}${r.onlyObjective ? `:o${r.onlyObjective}` : ''}${r.patrol ? ':patrol' : ''}${r.unplaced ? ':unplaced' : ''}`,
      )
      .sort();
    assert.deepEqual(got, [
      '990001:giver-off',
      '990002:objective-off',
      '990003:objective-off-elsewhere',
      '990004:giver-off:patrol',
      '990006:objective-index',
      '990007:objective-off:o2',
      '990008:no-arrow',
      '990010:false-crossing',
      '990011:seed-spot-off:o1',
      '990012:unmeasured',
      '990013:accept-held',
      '990015:no-arrow:unplaced',
    ]);
    const unaimed = (questie) =>
      settle(findings, questie, frames)
        .filter((r) => r.kind === 'no-arrow')
        .map((r) => `${r.questId}:${r.wrong ?? ''}`);
    assert.deepEqual(
      unaimed({ npcs: new Map(), quests: new Map() }),
      ['990008:', '990015:nowhere'],
      'a step no source places has no arrow to miss',
    );
    const placedByQuestie = {
      npcs: new Map(),
      quests: new Map([
        [990015, { objectives: [{ points: [{ uiMapId: 1411, x: 0.5, y: 0.5 }] }] }],
      ]),
    };
    assert.deepEqual(
      unaimed(placedByQuestie),
      ['990008:', '990015:'],
      'QuestieDB placing it keeps the missing arrow a misdirection',
    );
    const crossing = findings.find((r) => r.kind === 'false-crossing');
    assert.match(crossing.plan, /^Walk into The Barrens/);
  },
);

test(
  "a route step of a quest only the other faction's races take is flagged, whole-side masks with the Skyborne bit included",
  skipIf(noData),
  async () => {
    const HORDE = 2 + 16 + 32 + 128 + 2 ** 33,
      ALLIANCE = 1 + 4 + 8 + 64 + 2 ** 32;
    const races = {
      990021: HORDE,
      990022: 2 ** 33,
      990023: 32,
      990024: ALLIANCE,
      990025: 2 ** 32,
      990026: HORDE + ALLIANCE,
      990027: 0,
    };
    const steps = Object.keys(races).map(
      (id) =>
        `{ elements = { { kind = "accept", questId = ${id} } }, guards = {}, warnings = {}, point = { uiMapId = 1411, zx = 0.5, zy = 0.5, space = "map" } }`,
    );
    const flagged = async (faction) =>
      (
        await auditFaction(faction, {
          frames,
          routes: `{ { source = "route", guides = { { name = "10-11 Races", faction = "${faction}", steps = { ${steps} } } } } }`,
          fixture: `
      local races = { ${Object.entries(races).map(([id, mask]) => `[${id}] = ${mask}`)} }
      local qs = ns.SourceAdapters.TauracleData.provides.QuestSource
      local quest = qs.Quest
      qs.Quest = function(self, id) return races[id] and { id = id, name = "Q" .. id, level = 10, races = races[id], objectives = {} } or quest(self, id) end`,
        })
      ).findings
        .filter((r) => r.kind === 'quest-other-faction')
        .map((r) => r.questId);
    assert.deepEqual(await flagged('Alliance'), [990021, 990022, 990023]);
    assert.deepEqual(await flagged('Horde'), [990024, 990025]);
  },
);

test(
  'an Aggregate.lua the compiler would no longer write is stale',
  skipIf(
    noData ||
      (existsSync(join(addonRoot, 'Tauracle_RouteHorde', 'Aggregate.lua'))
        ? false
        : 'no Aggregate.lua'),
  ),
  async () => {
    const real = (f) => readFileSync(f, 'utf8');
    assert.deepEqual(
      (
        await staleness('Horde', {
          wowAddons: null,
          shipped: (f) => real(f).replace('questId=788', 'questId=789'),
        })
      ).map((r) => `${r.source}:${r.kind}`),
      ['aggregate:stale'],
    );
  },
);

const GENERATED = ['Route.lua', 'Aggregate.lua'].flatMap((f) =>
  ['Horde', 'Alliance'].map((faction) => join(addonRoot, `Tauracle_Route${faction}`, f)),
);
const noRoutes =
  noData ||
  (GENERATED.some((f) => !existsSync(f))
    ? `missing ${GENERATED.filter((f) => !existsSync(f)).join(', ')} (node tools/route.mjs [--aggregate])`
    : false);

test(
  "RestedXP's own world and map pairs sit on the client frames once the compiler moves the Classic-frame map points (Mulgore, Redridge, Stormwind) onto them",
  skipIf(noRoutes),
  async () => {
    const off = {};
    for (const faction of ['Horde', 'Alliance']) {
      const { route } = await readGlobals(
        `local ns = {}; assert(load(${JSON.stringify(readFileSync(join(addonRoot, `Tauracle_Route${faction}`, 'Route.lua'), 'utf8'))}))("x", ns); route = ns.GeneratedRoute`,
        ['route'],
      );
      for (const g of route.guides)
        for (const s of g.steps)
          for (const p of [s.point, ...(s.points ?? [])]) {
            if (p?.space !== 'world' || p.zx == null) continue;
            const w = frames.toWorld(p.uiMapId, p.zx, p.zy);
            if (!(w && w.inst === p.instance && Math.hypot(w.x - p.x, w.y - p.y) <= 1))
              off[p.uiMapId] = (off[p.uiMapId] ?? 0) + 1;
          }
    }
    assert.deepEqual(Object.keys(off).map(Number).sort(), []);
  },
);

const KNOWN_CEILING = { Horde: 0, Alliance: 0 };
const knownKeys = (faction) =>
  JSON.parse(
    readFileSync(
      join(repoRoot, 'tests', 'fixtures', 'route-audit', `${faction}.known.json`),
      'utf8',
    ),
  ).known;

for (const faction of ['Horde', 'Alliance']) {
  test(`the ${faction} known misdirections other than held accepts only shrink: at most ${KNOWN_CEILING[faction]}`, () => {
    const known = knownKeys(faction);
    assert.equal(new Set(known).size, known.length, 'each known misdirection is listed once');
    const misdirections = known.filter((k) => !isHeldAccept(k));
    assert.ok(
      misdirections.length <= KNOWN_CEILING[faction],
      `${misdirections.length} known misdirections, ceiling ${KNOWN_CEILING[faction]}: fix the new ones instead of listing them`,
    );
  });
}

test('merging held accepts adds the new ones, drops the gone ones, and leaves every other kind as listed', () => {
  const held = (q) => `route|accept-held||5-11 Dun Morogh|${q}|accept|`;
  const arrow = 'route|npc-far|data|5-11 Dun Morogh|7|turnin|';
  const merged = mergeHolds(
    [held(1), held(2), arrow],
    new Set([held(2), held(3), 'route|npc-far|data|5-11 Dun Morogh|8|turnin|']),
  );
  assert.deepEqual(merged, {
    known: [held(2), held(3), arrow].sort(),
    added: [held(3)],
    removed: [held(1)],
  });
});

for (const faction of ['Horde', 'Alliance']) {
  test(
    `on real data, the ${faction} audit covers both RestedXP variants and the aggregate, and its misdirections, held accepts included, are the known list`,
    skipIf(noRoutes),
    async () => {
      const { findings, stats } = await auditFaction(faction, { frames });
      assert.equal(stats.errors, 0);
      for (const k of ['route:standard', 'route:survival', 'aggregate:any'])
        assert.ok(stats.covered[k] > 100, `${k} steps audited: ${stats.covered[k]}`);
      assert.deepEqual(
        await staleness(faction),
        [],
        'the compiled routes are what their compiler writes now (node tools/route.mjs [--aggregate])',
      );
      const known = new Set(knownKeys(faction));
      const found = misdirecting(
        settle(findings, questieIndex(join(repoRoot, 'data', 'quests', faction)), frames),
      );
      assert.equal(found.filter((r) => r.kind === 'quest-missing').length, 0);
      const keys = new Set(found.map(findingKey));
      assert.deepEqual(
        [...keys].filter((k) => !known.has(k)).sort(),
        [],
        'a new misdirection (node tools/route-audit.mjs lists them all)',
      );
      assert.deepEqual(
        [...known].filter((k) => k.includes('|accept-held|') && !keys.has(k)).sort(),
        [],
        'a held accept the threat check no longer holds: shrink the list (node tools/route-audit.mjs --known)',
      );
    },
  );
}

test('an aggregate accept of a world-event, unwitnessed or other-faction quest in the store is flagged', () => {
  const step = (questId) => ({ elements: [{ kind: 'accept', questId }] });
  const guides = [{ name: '30-32 X', steps: [step(1), step(2), step(3), step(4), step(5)] }];
  const facts = {
    quests: new Map([
      [1, { seasonal: true }],
      [2, { absent: true }],
      [3, { faction: 'A' }],
      [4, { faction: 'AH' }],
    ]),
  };
  assert.deepEqual(
    questChoice(guides, 'Horde', facts).map((r) => `${r.kind}:${r.questId}`),
    ['quest-event:1', 'quest-unwitnessed:2', 'quest-faction-store:3'],
  );
});

test('an aggregate step of a quest in an earlier band than its accept, or before it in one guide, is flagged', () => {
  const step = (kind, questId) => ({ elements: [{ kind, questId }] });
  const guides = [
    {
      name: '1-9 A',
      from: 1,
      steps: [
        step('turnin', 1),
        step('turnin', 2),
        step('accept', 2),
        step('accept', 3),
        step('complete', 3),
        step('turnin', 3),
      ],
    },
    { name: '10-17 B', from: 10, steps: [step('accept', 1), step('complete', 2)] },
  ];
  assert.deepEqual(
    questOrder(guides).map(
      (r) => `${r.kind}:${r.questId}:${r.element}@${r.guide}#${r.step}<${r.after.element}`,
    ),
    [
      'quest-order:1:turnin@1-9 A#1<accept',
      'quest-order:2:turnin@1-9 A#2<accept',
      'quest-order:2:turnin@1-9 A#2<complete',
    ],
  );
});

const STORE = join(repoRoot, 'data', 'forever', 'store');
for (const faction of ['Horde', 'Alliance'])
  test(`on real data, no ${faction} aggregate accept is a quest the store keeps off the route`, {
    skip:
      existsSync(join(addonRoot, `Tauracle_Route${faction}`, 'Aggregate.lua')) &&
      existsSync(join(STORE, 'quest.jsonl'))
        ? false
        : 'missing Aggregate.lua or the store',
  }, async () => {
    const guides = await aggregateGuides(faction);
    assert.deepEqual(
      questChoice(guides, faction, await readForeverFacts(STORE)).map(
        (r) => `${r.guide}:${r.questId}`,
      ),
      [],
    );
  });
