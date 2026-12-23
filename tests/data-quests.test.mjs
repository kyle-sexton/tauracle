/**
 * The quests domain of Tauracle_Data (tools/data/quests.mjs) end to end: QuestieDB rows for two factions and store
 * records, compiled and rendered, then loaded with Sources/Quests/Port.lua and Sources/TauracleData/Quests.lua and
 * asked through the QuestSource port. Expected values are worked by hand from the fixture below.
 */
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import {
  compileQuests,
  foreverMaps,
  objectiveCounts,
  packPoints,
  questMaps,
  raceSide,
  renderQuestsLua,
  shownName,
  storeRecords,
  storeSideRaces,
  storeWinner,
} from '../tools/data/quests.mjs';
import { overrideObjectIds } from '../tools/data.mjs';
import { addonRoot, repoRoot } from '../tools/config.mjs';
import { globalAsJson } from '../tools/lua.mjs';
import { loadAdapter, run, stubEngine, tauracleDataRows } from '../tools/questie.mjs';
import { skipIf } from './skip-if.mjs';

const questie = (faction) => ({
  quest: {
    10: {
      name: 'Q Ten',
      questLevel: 5,
      requiredLevel: 3,
      startedBy: [[100]],
      finishedBy: [[101]],
      objectives: [[[200, 'Kill boars']], null, [[300]]],
      exclusiveTo: faction === 'Horde' ? [11] : [12],
    },
    ...(faction === 'Horde'
      ? { 11: { name: 'Horde Only', questLevel: 7, startedBy: [[100]] } }
      : {}),
  },
  npc: {
    100: {
      name: 'Giver',
      spawns: { 12: [[45.67, 30]] },
      friendlyToFaction: faction === 'Horde' ? 'H' : 'A',
      npcFlags: 2,
    },
    101: { name: 'Ender', spawns: { 9999: [[1, 1]], 12: [[-1, -1]] } },
    200: { name: 'Boar', minLevel: 2, maxLevel: 3, rank: 0, spawns: { 12: [[10, 10]] } },
    201: { name: '[DNT] Kill Credit: Dropper', rank: 1, spawns: { 12: [[20, 20]] } },
  },
  object: {
    500: { name: 'Mailbox', spawns: { 12: [[50, 50]] } },
    501: { name: 'Rock', spawns: { 12: [[1, 1]] } },
  },
  item: {
    300: { name: 'Tusk', npcDrops: [201] },
    301: { name: 'Junk' },
    302: { name: 'Arrow', vendors: [101], requiredLevel: 1 },
    303: { name: 'Note', startQuest: 10 },
  },
  xp: { 10: [5, 100] },
  drops: { 300: {}, 302: {} },
  first: { itemObjectiveFirst: { 10: true } },
  npcFlags: { VENDOR: 128 },
});

const record = (id, fields, sources, unresolved) => ({
  id,
  fields,
  sources,
  ...(unresolved ? { unresolved } : {}),
});
const STORE = {
  quest: new Map([
    [
      10,
      record(
        10,
        { name: 'Q Ten (Forever)', level: 6, extra: { xp: 150 } },
        { name: 'wowhead-page', level: 'questie', 'extra.xp': 'wowhead-list' },
      ),
    ],
  ]),
  npc: new Map([
    [
      100,
      record(
        100,
        { name: 'Wrong' },
        { name: 'foreverdb' },
        { name: { foreverdb: 'Wrong', questie: 'Giver' } },
      ),
    ],
    [
      200,
      record(
        200,
        { level: 4, spawns: [{ uiMapId: 1412, x: 5, y: 6 }] },
        { level: 'foreverdb', spawns: 'wowhead-page' },
      ),
    ],
    [
      201,
      record(
        201,
        {
          loot: [
            { itemId: 300, chance: 12.5 },
            { itemId: 301, chance: 50 },
          ],
        },
        { loot: 'foreverdb' },
      ),
    ],
  ]),
};

const compiled = () =>
  compileQuests({
    factions: { Horde: questie('Horde'), Alliance: questie('Alliance') },
    store: STORE,
    areaToMap: new Map([[12, 1411]]),
  });

const ASK = String.raw`
local s = __tauracle.SourceAdapters.TauracleData.provides.QuestSource
local q = s:Quest(10)
local kinds = {}
for i, o in ipairs(q.objectives) do kinds[i] = o.kind end
__out = {
  name = q.name, level = q.level, requiredLevel = q.requiredLevel, exclusiveTo = q.exclusiveTo, kinds = kinds,
  starts = q.starts, ends = q.ends, horde = s:QuestName(11), boar = s:Npc(200), xp = s:Xp(10), drop = s:DropRate(300, 201), noDrop = s:DropRate(302, 201),
  arrow = s:ItemVendors(302), junk = s:ItemVendors(301), note = s:ItemStartsQuest(303), flags = s:NpcFlags(),
  mail = s:ObjectsNamed({ Mailbox = true, Rock = true }), npcQuests = s:NpcQuests(100), giver = s:Npc(100),
}
`;

async function ask(t, faction, body, script = ASK) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-data-quests-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  writeFileSync(join(dir, 'Begin.lua'), 'TauracleData = {}\n');
  writeFileSync(
    join(dir, 'Zones.lua'),
    'TauracleData.zones = { [12] = { 1411, 0, 0, 0, "Zone" } }\n',
  );
  writeFileSync(join(dir, 'End.lua'), '\n');
  writeFileSync(join(dir, 'Quests.lua'), body);
  const lua = await stubEngine({ faction });
  try {
    await loadAdapter(lua, { dataAddon: dir });
    await run(lua, join(dir, 'Quests.lua'), 'Tauracle_Data/Quests.lua', '"Tauracle_Data"', '{}');
    await run(
      lua,
      join(addonRoot, 'Tauracle', 'Sources', 'TauracleData', 'Quests.lua'),
      'Tauracle/Sources/TauracleData/Quests.lua',
      '"Tauracle"',
      '__tauracle',
    );
    await lua.doString(script);
    return await globalAsJson(lua, '__out');
  } finally {
    lua.global.close();
  }
}

test('tauracleDataRows reads the quest rows of a data addon for the faction asked, with their givers and objects', async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-data-rows-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const plan = join(dir, 'Plan.lua');
  writeFileSync(plan, '\n');
  writeFileSync(join(dir, 'Begin.lua'), 'TauracleData = {}\n');
  writeFileSync(
    join(dir, 'Zones.lua'),
    'TauracleData.zones = { [12] = { 1411, 0, 0, 0, "Zone" } }\n',
  );
  writeFileSync(join(dir, 'End.lua'), '\n');
  const c = compiled();
  writeFileSync(join(dir, 'Quests.lua'), renderQuestsLua(c.rows, c));
  const summary = async (faction) =>
    (await tauracleDataRows({ dataAddon: dir, faction, plan })).map((m) => ({
      map: m.uiMapId,
      quests: (m.quests ?? []).map((q) => q.id),
      npcs: (m.npcs ?? []).map((n) => n.id),
      objects: (m.objects ?? []).map((o) => o.id),
    }));
  const boar = { map: 1412, quests: [], npcs: [200], objects: [] };
  const zone = { map: 1411, npcs: [100, 101, 201], objects: [500] };
  assert.deepEqual(await summary('Horde'), [{ ...zone, quests: [10, 11] }, boar]);
  assert.deepEqual(await summary('Alliance'), [{ ...zone, quests: [10] }, boar]);
});

test('points pack as four base-90 digits in tenths of a percent plus 10, halves rounding up and -1 kept', () => {
  assert.equal(packPoints([[45.67, -1]]), '(4##');
  assert.equal(packPoints([[73.95, 0]]), '+A#-');
});

test('a store value wins only when a source above QuestieDB won it and the field is resolved', () => {
  assert.equal(storeWinner(STORE.quest.get(10), 'name'), 'Q Ten (Forever)');
  assert.equal(storeWinner(STORE.quest.get(10), 'level'), undefined);
  assert.equal(storeWinner(STORE.npc.get(100), 'name'), undefined);
});

test('rows both factions agree on are shared; a differing field or a one-faction quest goes to that faction only', () => {
  const c = compiled();
  assert.deepEqual(c.base.quest.get(10).exclusiveTo, undefined);
  assert.deepEqual(c.factions.Horde.quest.get(10), { exclusiveTo: [11] });
  assert.deepEqual(c.factions.Alliance.quest.get(10), { exclusiveTo: [12] });
  assert.equal(c.base.quest.has(11), false);
  assert.equal(c.factions.Horde.quest.get(11).name, 'Horde Only');
  assert.equal(c.factions.Alliance.quest.has(11), false);
  assert.deepEqual(c.rows.sort(), [10, 11]);
});

test('only the objects and items a QuestSource method reads are kept', () => {
  const c = compiled();
  assert.deepEqual([...c.base.object.keys()], [500]);
  assert.deepEqual([...c.base.item.keys()], [300, 302, 303]);
});

test('the Horde answers: store winners laid over QuestieDB, spawns on their maps, the item objective first', async (t) => {
  const c = compiled();
  const out = await ask(t, 'Horde', renderQuestsLua(c.rows, c));
  assert.equal(out.name, 'Q Ten (Forever)');
  assert.equal(out.level, 5);
  assert.equal(out.requiredLevel, 3);
  assert.deepEqual(out.exclusiveTo, [11]);
  assert.deepEqual(out.kinds, ['item', 'creature']);
  assert.deepEqual(out.starts, [{ uiMapId: 1411, x: 0.457, y: 0.3 }]);
  assert.deepEqual(out.ends, [{ uiMapId: 1411, x: -0.01, y: -0.01 }]);
  assert.equal(out.horde, 'Horde Only');
  assert.deepEqual(out.boar, {
    id: 200,
    name: 'Boar',
    minLevel: 2,
    maxLevel: 4,
    rank: 0,
    points: [{ uiMapId: 1412, x: 0.05, y: 0.06 }],
  });
  assert.deepEqual(out.xp, { level: 5, xp: 150 });
  assert.equal(out.drop, 12.5);
  assert.equal(out.noDrop, undefined, 'no Forever loot chance: no rate');
  assert.deepEqual(out.arrow, { name: 'Arrow', vendors: [101], requiredLevel: 1 });
  assert.deepEqual(out.junk, { vendors: [] });
  assert.equal(out.note, 10);
  assert.deepEqual(out.flags, { VENDOR: 128 });
  assert.deepEqual(out.mail, {
    Mailbox: [{ id: 500, name: 'Mailbox', points: [{ uiMapId: 1411, x: 0.5, y: 0.5 }] }],
    Rock: [],
  });
  assert.deepEqual(out.npcQuests, { starts: [], ends: [] });
  assert.equal(out.giver.friendly, 'H');
});

test('the Alliance answers take the Alliance values and know no Horde-only quest', async (t) => {
  const c = compiled();
  const out = await ask(t, 'Alliance', renderQuestsLua(c.rows, c));
  assert.deepEqual(out.exclusiveTo, [12]);
  assert.equal(out.horde, undefined);
  assert.equal(out.giver.friendly, 'A');
  assert.equal(out.name, 'Q Ten (Forever)');
});

const tomeQuestie = () => ({
  quest: {
    20: { name: 'Fetch the Tome', questLevel: 12, startedBy: [[100]], finishedBy: [[100]] },
    21: { name: 'Read the Tome', questLevel: 12, startedBy: { 3: [304] }, finishedBy: [[101]] },
    22: { name: 'Lost Necklace', questLevel: 12, startedBy: {}, finishedBy: [[101]] },
    23: { name: 'Dropped Letter', questLevel: 12, startedBy: { 3: [306] }, finishedBy: [[101]] },
    24: { name: 'Loop Head', questLevel: 12, startedBy: { 3: [307] }, finishedBy: [[101]] },
    25: {
      name: 'Loop Tail',
      questLevel: 12,
      startedBy: [[100]],
      finishedBy: [[100]],
      preQuestSingle: [24],
    },
  },
  npc: {
    100: { name: 'Trainer', spawns: { 12: [[45.67, 30]] } },
    101: { name: 'Ender', spawns: { 12: [[60, 70]] } },
    102: { name: 'Owner', spawns: { 12: [[20, 20]] } },
  },
  object: {},
  item: {
    304: { name: 'Tome', startQuest: 21 },
    305: { name: 'Necklace', startQuest: 0 },
    306: { name: 'Letter', startQuest: 23, npcDrops: [102] },
    307: { name: 'Ring', startQuest: 24 },
  },
});
const TOME_STORE = {
  item: new Map([
    [
      304,
      record(
        304,
        { extra: { startQuestId: 21 }, sources: [{ id: 20, kind: 'quest' }] },
        { 'extra.startQuestId': 'db2', sources: 'wowhead-page' },
      ),
    ],
    [
      305,
      record(
        305,
        {
          extra: { startQuestId: 22 },
          sources: [
            { id: 20, kind: 'quest' },
            { id: 9, kind: 'craft' },
          ],
        },
        { 'extra.startQuestId': 'db2', sources: 'wowhead-page' },
      ),
    ],
    [
      306,
      record(
        306,
        { extra: { startQuestId: 23 }, sources: [{ id: 20, kind: 'quest' }] },
        { 'extra.startQuestId': 'db2', sources: 'wowhead-page' },
      ),
    ],
    [
      307,
      record(
        307,
        { extra: { startQuestId: 24 }, sources: [{ id: 25, kind: 'quest' }] },
        { 'extra.startQuestId': 'db2', sources: 'wowhead-page' },
      ),
    ],
  ]),
};
const ASK_TOMES = String.raw`
local s = __tauracle.SourceAdapters.TauracleData.provides.QuestSource
local mapped = {}
for _, q in ipairs(s:QuestsOn(1411) or {}) do mapped[#mapped + 1] = q.id end
table.sort(mapped)
local tome, necklace, letter = s:Quest(21), s:Quest(22), s:Quest(23)
__out = { mapped = mapped, tomeStarts = tome.starts, tomeItem = tome.startItem, necklaceStarts = necklace.starts, necklaceItem = necklace.startItem,
  letterStarts = letter.starts, necklaceStartsQuest = s:ItemStartsQuest(305) }
`;

test("a start item no QuestieDB source holds is taken where the store's reward quests end, and a quest QuestieDB gives no starter takes the store's start item", async (t) => {
  const c = compileQuests({
    factions: { Horde: tomeQuestie(), Alliance: tomeQuestie() },
    store: TOME_STORE,
    areaToMap: new Map([[12, 1411]]),
  });
  assert.deepEqual(
    c.base.item.get(304).rewardOf,
    [20],
    'the Tome comes only as the reward of Fetch the Tome',
  );
  assert.equal(
    c.base.quest.get(21).preQuestSingle,
    undefined,
    'no prerequisite: the Tome in hand is what opens Read the Tome, and a repeatable reward quest may never read as done',
  );
  assert.deepEqual(
    c.base.quest.get(22).startedBy,
    { 3: [305] },
    "the store's start item becomes the starter QuestieDB lacks",
  );
  assert.equal(c.base.item.get(305).startQuest, 22);
  assert.deepEqual(c.base.item.get(305).rewardOf, [20]);
  assert.equal(
    c.base.item.get(306).rewardOf,
    undefined,
    'QuestieDB already has the Letter drop from the Owner',
  );
  assert.equal(
    c.base.item.get(307).rewardOf,
    undefined,
    'Loop Tail waits on Loop Head, so it cannot be where the Ring is had',
  );
  assert.deepEqual(c.cycles, [{ item: 307, quest: 24, reward: 25 }]);
  const out = await ask(t, 'Horde', renderQuestsLua(c.rows, c), ASK_TOMES);
  const trainer = [{ uiMapId: 1411, x: 0.457, y: 0.3 }];
  assert.deepEqual(
    out.mapped,
    [20, 21, 22, 23, 25],
    'every quest but the loop head now has a start on the map',
  );
  assert.deepEqual(out.tomeStarts, trainer, 'the Tome is read where Fetch the Tome is turned in');
  assert.deepEqual(out.tomeItem, {
    id: 304,
    name: 'Tome',
    from: [{ kind: 'quest', name: 'Fetch the Tome' }],
    rewardOf: [20],
  });
  assert.deepEqual(out.necklaceStarts, trainer);
  assert.deepEqual(out.necklaceItem, {
    id: 305,
    name: 'Necklace',
    from: [{ kind: 'quest', name: 'Fetch the Tome' }],
    rewardOf: [20],
  });
  assert.deepEqual(out.letterStarts, [{ uiMapId: 1411, x: 0.2, y: 0.2 }], "the Owner's spawn");
  assert.equal(out.necklaceStartsQuest, 22);
});

const HORDE_RACES = 2 | 16 | 32 | 128;
const cauldronQuestie = () => ({
  quest: {
    585: {
      name: 'Speaking with Nezzliok',
      questLevel: 40,
      requiredRaces: HORDE_RACES,
      startedBy: [null, [2076]],
      finishedBy: [null, [2076]],
    },
  },
  npc: {},
  object: {
    2076: {
      name: 'Bubbling Cauldron',
      spawns: { 33: [[32.2, 27.7]], 14: [[51.1, 42.4]], 38: [[25.8, 43.2]] },
    },
  },
  item: {},
});
const CAULDRON_STORE = {
  quest: new Map([
    [
      585,
      record(
        585,
        { extra: { zone: { m: 1434, n: 'Stranglethorn Vale' } } },
        { 'extra.zone': 'foreverdb' },
      ),
    ],
  ]),
  object: new Map([
    [
      2076,
      {
        ...record(
          2076,
          {
            spawns: [
              { uiMapId: 1434, x: 32.2, y: 27.7 },
              { uiMapId: 1411, x: 51.1, y: 42.4 },
              { uiMapId: 1432, x: 25.8, y: 43.2 },
            ],
          },
          { spawns: 'wowhead-page' },
        ),
        conflicts: [
          {
            field: 'spawns',
            values: {
              foreverdb: [{ uiMapId: 1434, x: 32.2, y: 27.6 }],
              questie: [{ uiMapId: 1434, x: 32.22, y: 27.6 }],
            },
          },
        ],
      },
    ],
  ]),
};
const ASK_CAULDRON = String.raw`
local q = __tauracle.SourceAdapters.TauracleData.provides.QuestSource:Quest(585)
__out = { starts = q.starts, ends = q.ends }
`;

test('a quest given at one object spawned on several maps starts and ends only on the map the store puts the quest in', async (t) => {
  const c = compileQuests({
    factions: { Horde: cauldronQuestie(), Alliance: cauldronQuestie() },
    store: CAULDRON_STORE,
    areaToMap: new Map([
      [33, 1434],
      [14, 1411],
      [38, 1432],
    ]),
  });
  assert.deepEqual(c.base.quest.get(585).startMaps, [1434]);
  assert.deepEqual(c.base.quest.get(585).endMaps, [1434]);
  const out = await ask(t, 'Horde', renderQuestsLua(c.rows, c), ASK_CAULDRON);
  const grom = [{ uiMapId: 1434, x: 0.322, y: 0.277 }];
  const rounded = (points) =>
    points.map((p) => ({
      ...p,
      x: Math.round(p.x * 1000) / 1000,
      y: Math.round(p.y * 1000) / 1000,
    }));
  assert.deepEqual(
    rounded(out.starts),
    grom,
    "the Grom'gol cauldron, not those in Durotar and Loch Modan",
  );
  assert.deepEqual(rounded(out.ends), grom);
});

test("a giver spawned on several maps keeps those of the quest's other givers, and a quest for one side's races loses the other side's starting zones and capitals", () => {
  const rows = (npcs, objects = {}) => ({
    npc: new Map(
      Object.entries(npcs).map(([id, maps]) => [
        Number(id),
        { spawns: Object.fromEntries(maps.map((m) => [m, 'x'])) },
      ]),
    ),
    object: new Map(
      Object.entries(objects).map(([id, maps]) => [
        Number(id),
        { spawns: Object.fromEntries(maps.map((m) => [m, 'x'])) },
      ]),
    ),
  });
  const earth = rows({ 5887: [1411], 5891: [1411, 1412, 1426] });
  assert.deepEqual(
    questMaps({ requiredRaces: 2 | 128, startedBy: [[5887]], finishedBy: [[5891]] }, earth),
    { startMaps: undefined, endMaps: [1411, 1412] },
    "Call of Earth (1517) ends at its spirits off the Alliance's Dun Morogh: the start giver in Durotar does not narrow the end",
  );
  const shell = rows({}, { 415106: [1413, 1436], 415107: [1436] });
  const forever = (_kind, id) => new Set(id === 415106 ? [1413] : [1436]);
  assert.deepEqual(
    questMaps(
      {
        requiredRaces: 2 | 16 | 32 | 128,
        startedBy: [null, [415106]],
        finishedBy: [null, [415107]],
      },
      shell,
      undefined,
      forever,
    ),
    { startMaps: [1413], endMaps: undefined },
    'quest 79007 starts at the object ForeverDB and QuestieDB put in The Barrens only, not where its Westfall end stands',
  );
  assert.deepEqual(
    questMaps(
      { requiredRaces: 4, startedBy: [null, [61934]], finishedBy: [[257597]] },
      rows({ 257597: [1426] }, { 61934: [1411, 1432] }),
    ),
    { startMaps: [1432], endMaps: undefined },
    'a Dwarf quest starting at a brazier in Durotar and Loch Modan starts in Loch Modan',
  );
  assert.deepEqual(
    questMaps(
      { requiredRaces: 1 | 4 | 8 | 64, startedBy: [[620]], finishedBy: [[620]] },
      rows({ 620: [1420, 1429, 1436] }),
    ),
    { startMaps: [1429, 1436], endMaps: [1429, 1436] },
    'an Alliance quest loses Tirisfal Glades and keeps its other maps',
  );
  assert.deepEqual(
    questMaps(
      { requiredRaces: 0, startedBy: [[620]], finishedBy: [[620]] },
      rows({ 620: [1420, 1429, 1436] }),
    ),
    { startMaps: undefined, endMaps: undefined },
    'a quest for every race keeps every map',
  );
  assert.equal(raceSide(HORDE_RACES), 'H');
  assert.equal(raceSide(1 | 2), null);
  assert.equal(raceSide(2 ** 32), 'A', 'the Alliance Skyborne');
});

test("Forever's own sources' maps of a giver are those of ForeverDB and QuestieDB in its store record, or every shipped map when the store has none of its own", () => {
  const row = { spawns: { 1413: 'x', 1436: 'x' } };
  const page = {
    sources: { spawns: 'wowhead-page' },
    fields: { spawns: [{ uiMapId: 1413 }, { uiMapId: 1436 }] },
    conflicts: [
      {
        field: 'spawns',
        values: {
          foreverdb: [{ uiMapId: 1413, x: 46.3, y: 73.9 }],
          questie: [{ uiMapId: 1413, x: 46.3, y: 73.9 }],
        },
      },
    ],
  };
  assert.deepEqual([...foreverMaps(page, row)], [1413]);
  assert.deepEqual(
    [...foreverMaps(undefined, row)].sort(),
    [1413, 1436],
    'QuestieDB spawns are shipped',
  );
  assert.deepEqual(
    [...foreverMaps({ sources: { spawns: 'wowhead-page' }, fields: {} }, row)],
    [],
    'Wowhead alone holds no Forever map',
  );
});

test("a quest whose store side and starters' friendliness both contradict QuestieDB's races takes the store side's races", () => {
  const rows = {
    npc: new Map([
      [276171, { friendlyToFaction: 'H' }],
      [5398, { friendlyToFaction: 'AH' }],
    ]),
  };
  const donation = { requiredRaces: 4294967373, startedBy: [[276171]] };
  const store = { sources: { faction: 'wowhead-list' }, fields: { faction: 'H' } };
  assert.equal(
    storeSideRaces(store, donation, rows),
    2 + 16 + 32 + 128 + 2 ** 33,
    "A Donation of Runecloth (99199): Horde, given by the Horde's Oura Stormspinner",
  );
  assert.equal(
    storeSideRaces(store, { ...donation, startedBy: [[5398]] }, rows),
    undefined,
    'a neutral starter settles nothing',
  );
  assert.equal(
    storeSideRaces({ ...store, fields: { faction: 'A' } }, donation, rows),
    undefined,
    'the store agrees with the races',
  );
});

test("a quest the store gives both sides, started and ended by givers friendly to both, loses QuestieDB's one-side races", () => {
  const rows = {
    npc: new Map([
      [252172, { friendlyToFaction: 'AH' }],
      [16013, { friendlyToFaction: 'A' }],
    ]),
  };
  const supplies = { requiredRaces: 2 ** 32, startedBy: [[252172]], finishedBy: [[252172]] };
  const store = { sources: { faction: 'wowhead-list' }, fields: { faction: 'AH' } };
  assert.equal(
    storeSideRaces(store, supplies, rows),
    0,
    'Stolen Supplies (92551), of Danarii Bellowveil on Zephras Isle',
  );
  assert.equal(
    storeSideRaces(store, { ...supplies, finishedBy: [[16013]] }, rows),
    undefined,
    "Anthion's Parting Words (8953) ends at the Alliance's Deliana",
  );
  assert.equal(
    storeSideRaces(store, { ...supplies, finishedBy: [null, [1]] }, rows),
    undefined,
    'an object settles nothing',
  );
  assert.equal(
    storeSideRaces({ ...store, sources: { faction: 'foreverdb' } }, supplies, rows),
    undefined,
    'ForeverDB gives both sides to quests it has no side for',
  );
});

test('the object ids the quest overrides name are found wherever they sit', () => {
  const overrides = {
    10: {
      'itemSource:8593': {
        value: [
          { id: 144053, kind: 'object', name: 'Gear' },
          { id: 6, kind: 'npc' },
        ],
      },
    },
    16: { end: { value: { kind: 'object', id: 7 } } },
  };
  assert.deepEqual(overrideObjectIds(overrides), [7, 144053]);
});

test('a build without QuestieDB keeps the last Quests.lua in the TOC, and one with no last build leaves quests out', async (t) => {
  const { buildData } = await import('../tools/data.mjs');
  const { mkdirSync, readFileSync } = await import('node:fs');
  const out = mkdtempSync(join(tmpdir(), 'tauracle-data-kept-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  const store = join(out, 'store');
  mkdirSync(store);
  writeFileSync(
    join(store, 'zone.jsonl'),
    JSON.stringify({
      id: 1,
      type: 'zone',
      fields: { extra: { uiMapId: 1426 }, name: 'Dun Morogh' },
      sources: {},
      conflicts: [],
    }),
  );
  const first = await buildData({ storeDir: store, outRoot: out });
  assert.equal(first.domains.quests, undefined);
  assert.doesNotMatch(
    readFileSync(join(out, 'Tauracle_Data', 'Tauracle_Data.toc'), 'utf8'),
    /Quests\.lua/,
  );
  writeFileSync(join(out, 'Tauracle_Data', 'Quests.lua'), 'TauracleData.quests = {}\n');
  const second = await buildData({ storeDir: store, outRoot: out });
  assert.deepEqual(second.domains.quests, { kept: true, bytes: 25 });
  const cli = spawnSync(
    process.execPath,
    [join(repoRoot, 'tools', 'data.mjs'), '--store', store, '--out', out, '--addons', out],
    { encoding: 'utf8', timeout: 120000 },
  );
  assert.match(cli.stderr, /^\[data\] domain quests kept bytes=25$/m);
  assert.match(
    readFileSync(join(out, 'Tauracle_Data', 'Tauracle_Data.toc'), 'utf8'),
    /^Quests\.lua$/m,
  );
});

const storeQuests = join(repoRoot, 'data', 'forever', 'store', 'quest.jsonl');

test(
  "each objective carries the amount the store records for it: the game's own count, else Wowhead's tooltip, where no number means one",
  skipIf(existsSync(storeQuests) ? false : 'no vetted store'),
  () => {
    const lines = readFileSync(storeQuests, 'utf8').split('\n');
    const real = (id) => JSON.parse(lines.find((l) => l.startsWith(`{"id":${id},`)));
    const herak = real(99080),
      rib = real(1131);
    assert.match(
      herak.fields.objectives[0].text,
      /^Kill 6 Galak Centaurs, 4 Galak Outrunners, and bring the head of Herak/,
    );
    const rows = {
      npc: new Map([
        [2967, { name: 'Galak Centaur' }],
        [2968, { name: 'Galak Outrunner' }],
      ]),
      object: new Map(),
      item: new Map([
        [286075, { name: "Herak's Head" }],
        [5837, { name: "Steelsnap's Rib" }],
      ]),
    };
    assert.deepEqual(
      objectiveCounts(herak, { objectives: [[[2967], [2968]], null, [[286075]]] }, rows),
      { 'creature:2967': 6, 'creature:2968': 4, 'item:286075': 1 },
    );
    assert.deepEqual(objectiveCounts(rib, { objectives: [null, null, [[5837]]] }, rows), {
      'item:5837': 1,
    });
    const wants = {
      fields: {
        extra: {
          wants: [
            { kind: 'npc', id: 221928, count: 1 },
            { kind: 'item', id: 5837, count: 9 },
            { kind: 'areaTrigger', id: 7, count: 0 },
          ],
        },
      },
    };
    assert.deepEqual(
      objectiveCounts(wants, { objectives: [[[221928]]] }, rows),
      { 'creature:221928': 1 },
      'an amount only the clients recorded (81924)',
    );
    assert.deepEqual(
      objectiveCounts(
        { ...rib, fields: { ...rib.fields, ...wants.fields } },
        { objectives: [null, null, [[5837]]] },
        rows,
      ),
      { 'item:5837': 1 },
      'the store names it first',
    );
  },
);

test("a creature is named without the developers' marks, and not at all when nothing else names it", () => {
  const names = [
    '[DNT] Kill Credit: Place Explosives',
    'DNT KILL CREDIT',
    '[DNT] Kill Credit',
    '[DNT] Kill Credit - Priest - Sharing',
    'SoD Test Dummy 40 DNT',
    'Theldren Kill Credit',
    '(DNT) Medivh',
    '[DNT] Quest Kill Credit - Cured Stag',
    'Sergra Darkthorn',
    'Skill Creditor',
    null,
  ];
  assert.deepEqual(names.map(shownName), [
    'Place Explosives',
    undefined,
    undefined,
    'Priest - Sharing',
    'SoD Test Dummy 40',
    'Theldren',
    'Medivh',
    'Cured Stag',
    'Sergra Darkthorn',
    'Skill Creditor',
    null,
  ]);
});

test('the compiled creature carries the cleaned name', () => {
  const { base } = compiled();
  assert.deepEqual([base.npc.get(201).name, base.npc.get(200).name], ['Dropper', 'Boar']);
});

test("the store is read with the amounts the players' clients recorded", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-store-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const wants = [{ kind: 'npc', id: 221928, count: 1 }];
  writeFileSync(
    join(dir, 'quest.jsonl'),
    `${JSON.stringify({ id: 81924, fields: { name: 'Wisdom', extra: { wants, flags: 0 } }, sources: { name: 'questie' } })}\n`,
  );
  const r = (await storeRecords(dir, 'quest')).get(81924);
  assert.deepEqual(
    [
      r.fields.extra,
      objectiveCounts(
        r,
        { objectives: [[[221928]]] },
        { npc: new Map(), object: new Map(), item: new Map() },
      ),
    ],
    [{ wants }, { 'creature:221928': 1 }],
  );
});
