import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { createEngine, globalAsJson } from '../tools/lua.mjs';

const root = join(import.meta.dirname, '..');
const routeFile = (faction) => join(root, `addon/Tauracle_Route${faction}/Route.lua`);
const questDir = (faction) => join(root, 'data/quests', faction);
const missing = (faction) => [routeFile(faction), questDir(faction)].filter((f) => !existsSync(f));

const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(',')}}`;
  if (v && typeof v === 'object')
    return `{${Object.entries(v)
      .map(([k, x]) => `[${/^\d+$/.test(k) ? k : JSON.stringify(k)}]=${toLua(x)}`)
      .join(',')}}`;
  return v === null || v === undefined
    ? 'nil'
    : typeof v === 'string'
      ? JSON.stringify(v)
      : String(v);
};

function prerequisites(faction) {
  const out = {};
  for (const f of readdirSync(questDir(faction)).filter((x) => x.endsWith('.json'))) {
    for (const q of JSON.parse(readFileSync(join(questDir(faction), f), 'utf8')).quests ?? []) {
      out[q.id] ??= {
        single: q.preQuestSingle ?? [],
        group: q.preQuestGroup ?? [],
        exclusive: q.exclusiveTo ?? [],
      };
    }
  }
  return out;
}

const WALK = String.raw`
local Port, c = __addon_ns.RoutePort, __case
local set = function(list) local s = {} for _, q in ipairs(list or {}) do s[q] = true end return s end
local done, inLog, complete = set(c.done), set(c.inLog), set(c.complete)
local Q = __quests
local st = {
  Done = function(_, q) return done[q] == true end, InLog = function(_, q) return inLog[q] == true end,
  Complete = function(_, q) return complete[q] == true end, Objective = function() return false end,
  Level = function() return c.level end, Xp = function() return 0, 1 end, KnowsFlight = function() return nil end,
  Waits = function(self, q)
    local p = Q[q]
    if not p then return nil end
    for _, id in ipairs(p.exclusive) do if self:Done(id) or self:InLog(id) then return { took = id } end end
    for _, id in ipairs(p.group) do if not self:Done(id) then return { needs = id } end end
    if #p.single == 0 then return nil end
    for _, id in ipairs(p.single) do if self:Done(id) then return nil end end
    return { needs = p.single[1] }
  end,
}
if c.money then st.Money = function() return c.money end end
if c.skills then st.Skill = function(_, name) return c.skills[name] or -1 end end
if c.group then st.GroupQuests = function() return true end end
if c.map then st.MapId = function() return c.map end end
if c.area then st.InArea = function(_, a) return a == c.area end end
local ctx = { class = c.class, race = c.race, faction = c.faction, level = c.level, game = "FOREVER", gender = 2,
  variant = c.variant or "standard", mark = c.mark and { id = c.mark } or nil }
local steps = Port.Chain(__route.guides, ctx)
local out = { upcoming = {}, applies = {}, optional = {}, elements = {}, chain = #steps }
for i, item in ipairs(Port.Upcoming(steps, ctx, st, c.n or 3)) do out.upcoming[i] = item.step.id end
for _, id in ipairs(c.probe or {}) do
  local at = Port.Find(steps, id)
  local s = at and steps[at]
  out.applies[id] = s and Port.Applies(s, ctx, st) or false
  out.optional[id] = s and s.optional == true or false
  local live = {}
  for _, e in ipairs(s and s.elements or {}) do
    local status = Port.Element(e, ctx, st)
    if status and e.questId then live[#live + 1] = e.kind .. ":" .. e.questId .. "=" .. status end
  end
  out.elements[id] = live
end
out.named = {}
for _, s in ipairs(c.scan and steps or {}) do
  if s.guide == c.scan and not s.optional and Port.Applies(s, ctx, st) then
    for _, e in ipairs(s.elements) do
      if e.questId and __addon_ns.RouteFilter.Applies(e.filter, ctx) then out.named[#out.named + 1] = e.kind .. ":" .. e.questId end
    end
  end
end
__result = out
`;

const engines = {};
async function walk(c) {
  const faction = c.faction;
  if (!engines[faction]) {
    const lua = await createEngine();
    await lua.doString('__addon_ns = {}');
    for (const f of ['Core/Boot.lua', 'Features/Route/Filter.lua', 'Features/Route/Port.lua']) {
      lua.global.set('__src', readFileSync(join(root, 'addon/Tauracle', f), 'utf8'));
      await lua.doString(`assert(load(__src, "@${f}"))("Tauracle", __addon_ns)`);
    }
    lua.global.set('__src', readFileSync(routeFile(faction), 'utf8'));
    await lua.doString(
      'local s = {}; assert(load(__src, "@Route.lua"))("Tauracle_Route", s); __route = s.GeneratedRoute; __src = nil',
    );
    await lua.doString(`__quests = ${toLua(prerequisites(faction))}`);
    engines[faction] = lua;
  }
  const lua = engines[faction];
  await lua.doString(`__case = ${toLua(c)}`);
  await lua.doString(WALK);
  return globalAsJson(lua, '__result');
}

const horde = { skip: missing('Horde').length ? `missing ${missing('Horde').join(', ')}` : false };
const alliance = {
  skip: missing('Alliance').length ? `missing ${missing('Alliance').join(', ')}` : false,
};

test.after(() => {
  for (const lua of Object.values(engines)) lua.global.close();
});

test(
  'a guard line filtered to Tauren Shamans leaves Sergra (turn in 844, accept 845) to everyone else',
  horde,
  async () => {
    const orc = await walk({
      faction: 'Horde',
      class: 'WARRIOR',
      race: 'Orc',
      level: 14,
      mark: '12-17 The Barrens#39',
      done: [842],
      inLog: [844],
      complete: [844],
    });
    assert.equal(orc.upcoming[0], '12-17 The Barrens#39');
    const druid = await walk({
      faction: 'Horde',
      class: 'DRUID',
      race: 'Tauren',
      level: 14,
      mark: '12-17 The Barrens#39',
      inLog: [844],
      complete: [844],
    });
    assert.equal(druid.upcoming[0], '12-17 The Barrens#39');
    const shaman = await walk({
      faction: 'Horde',
      class: 'SHAMAN',
      race: 'Tauren',
      level: 14,
      mark: '12-17 The Barrens#39',
      inLog: [844],
      complete: [844],
      probe: ['12-17 The Barrens#39'],
    });
    assert.equal(
      shaman.applies['12-17 The Barrens#39'],
      false,
      'the guard still holds for a Tauren Shaman not on 842',
    );
  },
);

test(
  'isQuestAvailable keeps a step while its quest is not turned in, in the log or not',
  alliance,
  async () => {
    const human = await walk({
      faction: 'Alliance',
      class: 'WARRIOR',
      race: 'Human',
      level: 14,
      mark: '13-15 Westfall#48',
      inLog: [9, 38, 103],
    });
    assert.equal(human.upcoming[0], '13-15 Westfall#48');
  },
);

test(
  'isQuestAvailable keeps the Coarse Thread step while The Chill of Death is in the log',
  horde,
  async () => {
    const undead = await walk({
      faction: 'Horde',
      class: 'WARRIOR',
      race: 'Scourge',
      level: 8,
      mark: '6-12 Tirisfal Glades#117',
      inLog: [375],
    });
    assert.equal(undead.upcoming[0], '6-12 Tirisfal Glades#117');
  },
);

test(
  'a negative .complete id is the same quest: the Shimmering Flats objectives come before their turn-ins',
  horde,
  async () => {
    const druid = await walk({
      faction: 'Horde',
      class: 'DRUID',
      race: 'Tauren',
      level: 29,
      mark: '26-30 Ashenvale / Thousand Needles#187',
      inLog: [1110, 1104, 1105],
    });
    assert.equal(druid.upcoming[0], '26-30 Ashenvale / Thousand Needles#188');
  },
);

test('.dungeon steps stay hidden and their .dungeon !X alternatives show', horde, async () => {
  const orc = await walk({
    faction: 'Horde',
    class: 'WARRIOR',
    race: 'Orc',
    level: 12,
    mark: '10-12 Durotar#80',
    inLog: [5726, 832],
    complete: [832],
    probe: ['10-12 Durotar#81', '10-12 Durotar#82'],
  });
  assert.ok(
    !['10-12 Durotar#80', '10-12 Durotar#81', '10-12 Durotar#82'].includes(orc.upcoming[0]),
    `upcoming ${orc.upcoming[0]}`,
  );
  assert.equal(orc.applies['10-12 Durotar#82'], false);
  const shaman = await walk({
    faction: 'Horde',
    class: 'SHAMAN',
    race: 'Orc',
    level: 11,
    inLog: [5726],
    complete: [5726],
    probe: ['10-12 Durotar#60', '10-12 Durotar#61'],
  });
  assert.equal(shaman.applies['10-12 Durotar#60'], false);
  assert.equal(shaman.applies['10-12 Durotar#61'], true);
});

test(
  '.group steps (the Piznik escort) are left to group play, which is off unless the player turns it on',
  horde,
  async () => {
    const solo = await walk({
      faction: 'Horde',
      class: 'DRUID',
      race: 'Tauren',
      level: 20,
      probe: ['17-22 Stonetalon/Barrens/Ashenvale#252', '17-22 Stonetalon/Barrens/Ashenvale#70'],
    });
    assert.equal(solo.applies['17-22 Stonetalon/Barrens/Ashenvale#252'], false);
    assert.equal(
      solo.applies['17-22 Stonetalon/Barrens/Ashenvale#70'],
      true,
      'Bruuz is a group step for Rogues and Warriors only',
    );
    const warrior = await walk({
      faction: 'Horde',
      class: 'WARRIOR',
      race: 'Tauren',
      level: 20,
      probe: ['17-22 Stonetalon/Barrens/Ashenvale#70'],
    });
    assert.equal(warrior.applies['17-22 Stonetalon/Barrens/Ashenvale#70'], false);
    const grouped = await walk({
      faction: 'Horde',
      class: 'DRUID',
      race: 'Tauren',
      level: 20,
      group: true,
      probe: ['17-22 Stonetalon/Barrens/Ashenvale#252'],
    });
    assert.equal(grouped.applies['17-22 Stonetalon/Barrens/Ashenvale#252'], true);
  },
);

test(
  '.money and .skill skip a buy step the player cannot pay for and a profession quest he lacks the skill for',
  horde,
  async () => {
    const poor = await walk({
      faction: 'Horde',
      class: 'MAGE',
      race: 'Troll',
      level: 9,
      mark: '6-10 Durotar#130',
      inLog: [825],
      money: 500,
    });
    assert.notEqual(poor.upcoming[0], '6-10 Durotar#130');
    const rich = await walk({
      faction: 'Horde',
      class: 'MAGE',
      race: 'Troll',
      level: 9,
      mark: '6-10 Durotar#130',
      inLog: [825],
      money: 100000,
    });
    assert.equal(rich.upcoming[0], '6-10 Durotar#130');
    const druid = await walk({
      faction: 'Horde',
      class: 'DRUID',
      race: 'Tauren',
      level: 11,
      mark: '6-12 Mulgore#209',
      skills: {},
    });
    assert.notEqual(druid.upcoming[0], '6-12 Mulgore#209');
    const skinner = await walk({
      faction: 'Horde',
      class: 'DRUID',
      race: 'Tauren',
      level: 11,
      mark: '6-12 Mulgore#209',
      skills: { skinning: 1 },
    });
    assert.equal(skinner.upcoming[0], '6-12 Mulgore#209');
  },
);

test(
  'a tag line filtered to some characters holds for them only: #optional << Paladin',
  horde,
  async () => {
    const warrior = await walk({
      faction: 'Horde',
      class: 'WARRIOR',
      race: 'Scourge',
      level: 8,
      mark: '6-12 Tirisfal Glades#69',
      inLog: [99144],
      complete: [99144],
      probe: ['6-12 Tirisfal Glades#69'],
    });
    assert.equal(warrior.optional['6-12 Tirisfal Glades#69'], false);
    assert.equal(warrior.upcoming[0], '6-12 Tirisfal Glades#69');
    const paladin = await walk({
      faction: 'Horde',
      class: 'PALADIN',
      race: 'Scourge',
      level: 8,
      probe: ['6-12 Tirisfal Glades#69'],
    });
    assert.equal(paladin.optional['6-12 Tirisfal Glades#69'], true);
  },
);

test(
  'a #season 0,1 step is on the season-0 route: Northshire offers Brotherhood of Thieves, Milly Osworth and Garrick Padfoot',
  alliance,
  async () => {
    const human = await walk({
      faction: 'Alliance',
      class: 'WARRIOR',
      race: 'Human',
      level: 4,
      scan: '1-6 Northshire',
    });
    for (const q of ['accept:18', 'turnin:18', 'accept:3903', 'accept:6', 'complete:15'])
      assert.ok(human.named.includes(q), `${q} on the walk`);
  },
);

test(
  'reward splits name every class: a Skyborne Paladin turns in 92528 and an Alliance Skyborne Shaman 92880',
  alliance,
  async () => {
    const paladin = await walk({
      faction: 'Alliance',
      class: 'PALADIN',
      race: 'Skyborne',
      level: 8,
      inLog: [92528],
      complete: [92528],
      probe: ['1-9 Zephras Isle V2#229'],
    });
    assert.ok(
      paladin.elements['1-9 Zephras Isle V2#229'].includes('turnin:92528=open'),
      JSON.stringify(paladin.elements),
    );
    const shaman = await walk({
      faction: 'Alliance',
      class: 'SHAMAN',
      race: 'Skyborne',
      level: 12,
      inLog: [92880],
      complete: [92880],
      probe: ['9-13 Zephras Isle V2#225'],
    });
    assert.ok(
      shaman.elements['9-13 Zephras Isle V2#225'].includes('turnin:92880=open'),
      JSON.stringify(shaman.elements),
    );
  },
);

test(
  '.zoneskip passes a step while the player is in the zone it names, or with ,1 outside it',
  horde,
  async () => {
    const undead = {
      faction: 'Horde',
      class: 'WARRIOR',
      race: 'Scourge',
      level: 13,
      mark: '12-14 Silverpine Forest#73',
      inLog: [6321],
      complete: [6321],
    };
    assert.notEqual(
      (await walk({ ...undead, map: 1458 })).upcoming[0],
      '12-14 Silverpine Forest#73',
      'in Undercity',
    );
    assert.equal(
      (await walk({ ...undead, map: 1421 })).upcoming[0],
      '12-14 Silverpine Forest#73',
      'in Silverpine Forest',
    );
    const orc = {
      faction: 'Horde',
      class: 'WARRIOR',
      race: 'Orc',
      level: 11,
      mark: '10-12 Tirisfal (Orc/Troll)#40',
      inLog: [91920],
      probe: ['10-12 Tirisfal (Orc/Troll)#40'],
    };
    assert.equal(
      (await walk({ ...orc, map: 1458 })).applies['10-12 Tirisfal (Orc/Troll)#40'],
      true,
      'inside Undercity',
    );
    assert.equal(
      (await walk({ ...orc, map: 1420 })).applies['10-12 Tirisfal (Orc/Troll)#40'],
      false,
      'outside Undercity',
    );
  },
);

test(
  "a .subzoneskip 16624,1 turn-in is passed once the player is outside Shen'dar Village",
  horde,
  async () => {
    const at = '1-9 Zephras Isle V2#169';
    const base = {
      faction: 'Horde',
      class: 'WARRIOR',
      race: 'Skyborne',
      level: 6,
      mark: at,
      inLog: [92553, 92517],
      complete: [92553],
    };
    assert.equal((await walk({ ...base, area: 16624 })).upcoming[0], at, 'in the village');
    assert.notEqual(
      (await walk({ ...base, area: 16626 })).upcoming[0],
      at,
      'out in the Gustberry Lowlands',
    );
  },
);
