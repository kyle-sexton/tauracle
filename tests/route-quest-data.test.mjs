import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { addonRoot, repoRoot } from '../tools/config.mjs';
import { globalAsJson } from '../tools/lua.mjs';
import { loadAdapter, run, stubEngine } from '../tools/questie.mjs';
import { readJsonl } from '../tools/forever/lib/jsonl.mjs';
import { skipIf } from './skip-if.mjs';

const dataAddon = join(addonRoot, 'Tauracle_Data');
const plan = join(addonRoot, 'Tauracle', 'Generated', 'Plan.lua');
const missing = [join(dataAddon, 'Quests.lua'), plan].filter((f) => !existsSync(f));
const skip = missing.length
  ? `missing ${missing.join(', ')} (node tools/data.mjs, tools/plan.mjs)`
  : false;

const READ = String.raw`
local s = __tauracle.SourceAdapters.TauracleData.provides.QuestSource
local function brief(list)
  local out = {}
  for i, o in ipairs(list or {}) do out[i] = { kind = o.kind, id = o.id, name = o.name, points = o.points, objects = o.objects and #o.objects or 0 } end
  return out
end
__out = { quests = {}, npcs = {}, leaks = {} }
for _, id in ipairs(__questIds) do
  local q = s:Quest(id)
  if q then
    __out.quests[tostring(id)] = { starters = q.starters, finishers = q.finishers, starts = q.starts, ends = q.ends,
      objectives = brief(q.objectives), level = q.level, requiredLevel = q.requiredLevel }
  end
end
for _, id in ipairs(__npcIds) do
  local n = s:Npc(id)
  if n then __out.npcs[tostring(id)] = n.points end
end
local function friendly(ids)
  local out = {}
  for i, npcId in ipairs(ids or {}) do out[i] = s:Npc(npcId) and s:Npc(npcId).friendly or "" end
  return out
end
for id, o in pairs(__endpoints) do
  local q = s:Quest(id)
  if q then __out.leaks[tostring(id)] = { starters = q.starters, finishers = q.finishers, startF = friendly(q.starters), endF = friendly(q.finishers) } end
end
`;

const ENDPOINTS = `__endpoints = {}
for id, o in pairs(__tauracle.GeneratedQuests or {}) do if o.start or o["end"] then __endpoints[id] = o end end`;
const WITHOUT_ENDPOINTS = `${ENDPOINTS}
for id, o in pairs(__endpoints) do __tauracle.GeneratedQuests[id] = { objectives = o.objectives, itemSource = o.itemSource, location = o.location } end`;

async function read(faction, { questIds = [], npcIds = [], before = ENDPOINTS } = {}) {
  const lua = await stubEngine({ faction });
  try {
    await loadAdapter(lua, { plan, dataAddon });
    await run(
      lua,
      join(dataAddon, 'Quests.lua'),
      'Tauracle_Data/Quests.lua',
      '"Tauracle_Data"',
      '{}',
    );
    await lua.doString(before);
    await run(
      lua,
      join(addonRoot, 'Tauracle', 'Sources', 'TauracleData', 'Quests.lua'),
      'Tauracle/Sources/TauracleData/Quests.lua',
      '"Tauracle"',
      '__tauracle',
    );
    lua.global.set('__questIds', questIds);
    lua.global.set('__npcIds', npcIds);
    lua.global.set('__faction', faction);
    await lua.doString(READ);
    return await globalAsJson(lua, '__out');
  } finally {
    lua.global.close();
  }
}

const list = (v) => (Array.isArray(v) ? v : v && typeof v === 'object' ? Object.values(v) : []);
const near = (points, uiMapId, x, y, within) =>
  list(points).some((p) => p.uiMapId === uiMapId && Math.hypot(p.x - x, p.y - y) <= within);

test(
  'a start or end override brings in no giver of the other faction, and The Islander starts at the Horde trainers',
  skipIf(skip),
  async () => {
    for (const faction of ['Horde', 'Alliance']) {
      const other = faction === 'Horde' ? 'A' : 'H';
      const out = await read(faction, { questIds: [1718] });
      const plain = await read(faction, { before: WITHOUT_ENDPOINTS });
      const leaks = [];
      for (const [id, q] of Object.entries(out.leaks)) {
        for (const [ids, factions, field] of [
          [q.starters, q.startF, 'starters'],
          [q.finishers, q.endF, 'finishers'],
        ]) {
          const was = list(plain.leaks[id]?.[field]);
          list(ids).forEach((npcId, i) => {
            if (list(factions)[i] === other && !was.includes(npcId) && was.length)
              leaks.push(`${id}.${field}:${npcId}`);
          });
        }
      }
      assert.deepEqual(leaks, [], `${faction} givers of the other faction`);
      if (faction === 'Horde')
        assert.ok(
          list(out.quests['1718'].starters).includes(3041),
          `Horde 1718 starters ${JSON.stringify(out.quests['1718'].starters)}`,
        );
    }
  },
);

test(
  'a start override naming an Alliance npc leaves the Horde givers in place',
  skipIf(skip),
  async () => {
    const before = `local ns = __tauracle; ns.GeneratedQuests = ns.GeneratedQuests or {}; ns.GeneratedQuests[1718] = { start = { kind = "npc", id = 5479 } }
${ENDPOINTS}`;
    const horde = await read('Horde', { questIds: [1718], before });
    assert.ok(list(horde.quests['1718'].starters).includes(3041));
    assert.ok(!list(horde.quests['1718'].starters).includes(5479));
    const alliance = await read('Alliance', { questIds: [1718], before });
    assert.deepEqual(list(alliance.quests['1718'].starters), [5479]);
  },
);

test(
  'no objective list is emptied where QuestieDB places one; Wowhead list rows and groups keep their targets',
  skipIf(skip),
  async () => {
    const out = await read('Horde', { questIds: [4966, 94414, 4285, 2843, 94489, 93927, 28] });
    const q = (id) => out.quests[String(id)];
    const first = list(q(4966).objectives)[0];
    assert.equal(first.id, 10720);
    assert.ok(
      near(first.points, 1441, 0.214, 0.318, 0.03),
      'Protector of the People near 21.4,31.8 in Thousand Needles',
    );
    for (const id of [94414, 4285, 2843])
      assert.ok(list(q(id)?.objectives).length > 0, `quest ${id} keeps its objectives`);
    const wounds = list(q(94489).objectives);
    assert.equal(wounds.length, 2);
    assert.equal(wounds[1].id, 258130, 'objective 2 is Jorel Windsinger');
    const bauble = list(q(28).objectives);
    assert.ok(
      !bauble.some((o) => o.kind === 'item' && o.id === 15877),
      'the Shrine Bauble QuestieDB provides is no objective',
    );
  },
);

test(
  'the objective order is the quest log order: A Last Request lists the Bloody Note before Skypriest Aanders',
  skipIf(skip),
  async () => {
    const out = await read('Alliance', { questIds: [93927] });
    const names = list(out.quests['93927']?.objectives).map((o) => o.name);
    assert.deepEqual(names.slice(0, 2), ['Bloody Note', 'Skypriest Aanders']);
  },
);

test(
  'a page objective and its QuestieDB event twin are one objective: the list is as long as the quest log',
  skipIf(skip),
  async () => {
    const rows = {
      86813: 1,
      92528: 1,
      93835: 1,
      98252: 1,
      81885: 1,
      92819: 1,
      92872: 1,
      98059: 1,
      98071: 2,
    };
    let seen = 0;
    for (const faction of ['Horde', 'Alliance']) {
      const out = await read(faction, { questIds: Object.keys(rows).map(Number) });
      for (const [id, q] of Object.entries(out.quests)) {
        seen += 1;
        assert.equal(
          list(q.objectives).length,
          rows[id],
          `${faction} ${id} ${list(q.objectives)
            .map((o) => `${o.kind}:${o.id ?? o.name}`)
            .join(' | ')}`,
        );
      }
    }
    assert.ok(seen >= Object.keys(rows).length);
  },
);

test('the Deeprun Tram givers have no (0,0) placeholder point', skipIf(skip), async () => {
  const out = await read('Alliance', { questIds: [6661, 6662] });
  for (const id of ['6661', '6662']) {
    for (const p of [...list(out.quests[id].starts), ...list(out.quests[id].ends)]) {
      assert.ok(p.x > 0 && p.y > 0, `${id} ${JSON.stringify(p)}`);
    }
  }
});

test(
  'Mulgore, Redridge and Eastern Plaguelands npcs keep no Classic-frame copy of their spawn',
  skipIf(skip),
  async () => {
    const out = await read('Horde', { npcIds: [3690, 3685, 3064] });
    for (const [id, points] of Object.entries(out.npcs)) {
      const mulgore = list(points).filter((p) => p.uiMapId === 1412);
      assert.ok(mulgore.length > 0, `${id} has Mulgore spawns`);
      const spread = Math.max(
        ...mulgore.flatMap((a) => mulgore.map((b) => Math.hypot(a.x - b.x, a.y - b.y))),
      );
      assert.ok(
        spread < 0.03,
        `${id} Mulgore spawns spread ${spread.toFixed(3)}: ${JSON.stringify(mulgore)}`,
      );
    }
  },
);

test(
  'Redridge npcs whose own Forever spawn sits beside a converted copy keep only the Forever spawn',
  skipIf(skip),
  async () => {
    const out = await read('Alliance', { npcIds: [379, 903] });
    for (const [id, copy] of [
      ['379', [27, 45.6]],
      ['903', [31.6, 57.2]],
    ]) {
      const redridge = list(out.npcs[id]).filter((p) => p.uiMapId === 1433);
      assert.ok(redridge.length > 0, `${id} has Redridge spawns`);
      assert.ok(
        !near(redridge, 1433, copy[0] / 100, copy[1] / 100, 0.01),
        `${id} keeps its Classic-frame copy: ${JSON.stringify(redridge)}`,
      );
    }
  },
);

test(
  'a Wowhead objective location keeps the QuestieDB maps it leaves out',
  skipIf(skip),
  async () => {
    const horde = await read('Horde', { questIds: [97558] });
    const hide = horde.quests['97558'].objectives.find((o) => o.kind === 'item' && o.id === 278243);
    assert.ok(
      list(hide.points).some((p) => p.uiMapId === 1420),
      `97558 Darkhound Hide keeps its Tirisfal points: ${JSON.stringify(list(hide.points).slice(0, 4))}`,
    );
    const alliance = await read('Alliance', { questIds: [1644, 1648] });
    for (const id of ['1644', '1648']) {
      const linen = alliance.quests[id].objectives.find((o) => o.kind === 'item' && o.id === 2589);
      const maps = new Set(list(linen.points).map((p) => p.uiMapId));
      assert.ok(
        maps.has(1426) && maps.has(1432),
        `${id} Linen Cloth keeps Dun Morogh and Loch Modan: ${[...maps]}`,
      );
    }
  },
);

test(
  'an objective item vendors sell is placed at its vendors only, never at Wowhead drop or container places',
  skipIf(skip),
  async () => {
    const vendors = [];
    for await (const r of readJsonl(join(repoRoot, 'data', 'forever', 'store', 'item.jsonl'))) {
      if (r.id === 6529 || r.id === 6530) vendors.push(...(r.fields?.extra?.vendors ?? []));
    }
    const out = await read('Alliance', { questIds: [95065], npcIds: vendors });
    const items = out.quests['95065'].objectives.filter((o) => o.kind === 'item');
    assert.deepEqual(items.map((o) => o.id).sort(), [6529, 6530]);
    const spawns = vendors.flatMap((id) => list(out.npcs[String(id)]));
    for (const o of items) {
      assert.equal(o.objects, 0, `${o.id} ${o.name}`);
      assert.ok(list(o.points).length > 0, `${o.id} ${o.name} has its vendors' places`);
      for (const p of list(o.points))
        assert.ok(
          near(spawns, p.uiMapId, p.x, p.y, 0.0001),
          `${o.id} ${o.name}: ${JSON.stringify(p)} is a vendor's spawn`,
        );
    }
  },
);

test(
  'quest levels follow the Forever change Wowhead logs, else the majority of the sources',
  skipIf(skip),
  async () => {
    const out = await read('Alliance', { questIds: [631, 299] });
    assert.equal(out.quests['631'].requiredLevel, 26);
    assert.equal(out.quests['299'].requiredLevel, 22);
  },
);
