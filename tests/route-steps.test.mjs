import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { createEngine, globalAsJson } from "../tools/lua.mjs";
import { toLua } from "../tools/route-audit.mjs";
import { loadAddon, loadRoute, PORT_FILES, questsById } from "./route-lua.mjs";
import { missingFiles, skipIf } from "./skip-if.mjs";

const root = join(import.meta.dirname, "..");
const routeFile = (faction) => join(root, `addon/Tauracle_Route${faction}/Route.lua`);
const skip = (faction) =>
  existsSync(routeFile(faction)) ? false : `missing ${routeFile(faction)}`;

const prerequisites = (faction) =>
  Object.fromEntries(
    Object.entries(questsById(faction)).map(([id, q]) => [
      id,
      {
        single: q.preQuestSingle ?? [],
        group: q.preQuestGroup ?? [],
        exclusive: q.exclusiveTo ?? [],
      },
    ]),
  );

const WALK = `
local Port, c = __addon_ns.RoutePort, __case
local set = function(list) local t = {} for _, q in ipairs(list or {}) do t[q] = true end return t end
local inLog, done, complete = set(c.inLog), set(c.done), set(c.complete)
local st = {
  Done = function(_, q) return done[q] == true end, InLog = function(_, q) return inLog[q] == true end,
  Complete = function(_, q) return complete[q] == true end,
  Objective = function(_, q, i) for _, o in ipairs((c.objectives or {})[tonumber(q)] or {}) do if o == i then return true end end return false end,
  Fulfilled = function(_, q, i) return ((c.fulfilled or {})[tonumber(q)] or {})[i] end,
  Level = function() return c.level end, Xp = function() return 0, c.maxXp or 1000 end,
  KnowsFlight = function() return c.knowsFlight end,
}
if c.items then
  st.Items = function(_, item) return c.items[tonumber(item)] or 0 end
end
if c.prerequisites then
  function st:Waits(q)
    local p = __quests[q]
    if not p then return nil end
    for _, id in ipairs(p.exclusive) do if self:Done(id) or self:InLog(id) then return { took = id } end end
    for _, id in ipairs(p.group) do if not self:Done(id) then return { needs = id } end end
    for _, id in ipairs(p.single) do if self:Done(id) then return nil end end
    if p.single[1] then return { needs = p.single[1] } end
  end
end
if c.money then st.Money = function() return c.money end end
if c.skills then st.Skill = function(_, name) return c.skills[name] or -1 end end
if c.group then st.GroupQuests = function() return true end end
if c.map then st.MapId = function() return c.map end end
if c.area then st.InArea = function(_, a) return a == c.area end end
local ctx = { class = c.class, race = c.race, faction = c.faction, level = c.level, game = "FOREVER", gender = 2, variant = "standard" }
local steps = Port.Chain(__route.guides, ctx)
local function view(s, position)
  local open = {}
  for _, e in ipairs(s.elements) do
    local status = Port.Element(e, ctx, st)
    if status then open[#open + 1] = e.kind .. ":" .. tostring(e.questId) .. "=" .. status end
  end
  return { id = s.id, text = s.text, point = s.point, key = Port.Key(s), open = open, position = position,
    applies = Port.Applies(s, ctx, st), optional = s.optional == true }
end
__result = { upcoming = {}, steps = {} }
if c.mark then
  ctx.mark = { id = c.mark }
  for i, item in ipairs(Port.Upcoming(steps, ctx, st, c.n or 3)) do __result.upcoming[i] = view(item.step, item.position) end
end
for _, id in ipairs(c.show or {}) do
  local at = Port.Find(steps, id)
  if at then __result.steps[id] = view(steps[at]) end
end
if c.guide then
  __result.onChain = false
  __result.named = {}
  for _, s in ipairs(steps) do
    if s.guide == c.guide then
      __result.onChain = true
      if not s.optional and Port.Applies(s, ctx, st) then
        for _, e in ipairs(s.elements) do
          if e.questId and __addon_ns.RouteFilter.Applies(e.filter, ctx) then
            table.insert(__result.named, e.kind .. ":" .. e.questId)
          end
        end
      end
    end
  end
end
`;

const engines = new Map();
test.after(() => {
  for (const lua of engines.values()) lua.global.close();
});

async function walk({ items = {}, ...c }) {
  const { faction } = c;
  if (!engines.has(faction)) {
    const lua = await createEngine();
    engines.set(faction, lua);
    await loadAddon(lua, PORT_FILES);
    await loadRoute(lua, readFileSync(routeFile(faction), "utf8"));
  }
  const lua = engines.get(faction);
  if (c.prerequisites && !lua.doStringSync("return __quests ~= nil"))
    await lua.doString(`__quests = ${toLua(prerequisites(faction))}`);
  await lua.doString(`__case = ${toLua({ ...c, items })}`);
  await lua.doString(WALK);
  return globalAsJson(lua, "__result");
}

const ids = (r) => r.upcoming.map((s) => s.id);
const TAUREN = { faction: "Horde", race: "Tauren", class: "DRUID" };
const BARRENS = "12-17 The Barrens";
const NEEDLES = "26-30 Ashenvale / Thousand Needles";
const HILLSBRAD = "22-25 Hillsbrad / South Barrens";

test(
  "a textOnly .collect (flags 1) does not hold the step: the Blue nest clicked with 2 feathers left moves on",
  skipIf(skip("Horde")),
  async () => {
    const r = await walk({
      ...TAUREN,
      level: 16,
      mark: `${BARRENS}#287`,
      inLog: [905],
      objectives: { 905: [1] },
      items: { 5165: 2 },
    });
    assert.equal(ids(r)[0], `${BARRENS}#288`);
  },
);

test(
  "a .collect ignores its objFlags as an objective: Bear Meat stays open after Boar Intestines are done",
  skipIf(skip("Alliance")),
  async () => {
    const r = await walk({
      faction: "Alliance",
      race: "Dwarf",
      class: "WARRIOR",
      level: 12,
      inLog: [418],
      objectives: { 418: [1] },
      show: ["12-14 Loch Modan (Dwarf/Gnome)#47"],
    });
    const step = r.steps["12-14 Loch Modan (Dwarf/Gnome)#47"];
    assert.ok(step, "the Bear Meat step is in the chain");
    assert.ok(step.open.includes("complete:418=open"), `Bear Meat still to collect: ${step.open}`);
  },
);

test(
  "a vendor .collect tied to a quest is no objective: the Firebolt grimoire stays to buy, and its key is its own",
  skipIf(skip("Horde")),
  async () => {
    const r = await walk({
      faction: "Horde",
      race: "Orc",
      class: "WARLOCK",
      level: 9,
      inLog: [837, 786],
      objectives: { 837: [1, 2], 786: [1] },
      show: ["6-10 Durotar#194", "6-10 Durotar#18", "6-10 Durotar#37"],
    });
    assert.ok(
      r.steps["6-10 Durotar#194"].open.includes("complete:837=open"),
      `grimoire: ${r.steps["6-10 Durotar#194"].open}`,
    );
    const warrior = await walk({
      faction: "Horde",
      race: "Orc",
      class: "WARRIOR",
      level: 9,
      show: ["6-10 Durotar#18", "6-10 Durotar#37"],
    });
    assert.notEqual(
      warrior.steps["6-10 Durotar#18"].key,
      warrior.steps["6-10 Durotar#37"].key,
      "a skip of the axe purchase leaves the attack plan step",
    );
  },
);

test(
  "a .collect with objFlags 0 is done once its quest is in the log (Fizsprocket's documents)",
  skipIf(skip("Horde")),
  async () => {
    const r = await walk({
      ...TAUREN,
      level: 10,
      mark: "6-12 Mulgore#172",
      inLog: [98424],
      objectives: { 765: [1] },
    });
    assert.equal(ids(r)[0], "6-12 Mulgore#173");
  },
);

test(
  ".complete quest,objective,objMax is done at the guide's partial count",
  skipIf(skip("Horde")),
  async () => {
    const r = await walk({
      ...TAUREN,
      level: 23,
      mark: `${HILLSBRAD}#45`,
      inLog: [549],
      fulfilled: { 549: [7, 7] },
    });
    assert.ok(ids(r).length > 0 && ids(r)[0] !== `${HILLSBRAD}#45`, ids(r).join(" | "));
    const before = await walk({
      ...TAUREN,
      level: 23,
      mark: `${HILLSBRAD}#45`,
      inLog: [549],
      fulfilled: { 549: [6, 7] },
    });
    assert.equal(ids(before)[0], `${HILLSBRAD}#45`);
  },
);

test(
  ".disablecheckbox makes the element before it not count: Barrens#169 ends with the hides",
  skipIf(skip("Horde")),
  async () => {
    const r = await walk({
      ...TAUREN,
      level: 16,
      mark: `${BARRENS}#169`,
      done: [819],
      inLog: [95494, 821],
      objectives: { 95494: [1] },
    });
    assert.ok(ids(r).length > 0);
    assert.notEqual(ids(r)[0], `${BARRENS}#169`);
  },
);

test(
  "a #sticky step runs after the steps before its #requires partner, keeping its id",
  skipIf(skip("Horde")),
  async () => {
    const r = await walk({
      ...TAUREN,
      level: 23,
      mark: `${HILLSBRAD}#118`,
      inLog: [893, 879],
      n: 8,
    });
    const order = ids(r);
    const sticky = order.indexOf(`${HILLSBRAD}#119`);
    assert.ok(
      sticky > order.indexOf(`${HILLSBRAD}#120`) && order.indexOf(`${HILLSBRAD}#120`) >= 0,
      order.join(" | "),
    );
    assert.ok(
      sticky < order.indexOf(`${HILLSBRAD}#124`) || order.indexOf(`${HILLSBRAD}#124`) < 0,
      order.join(" | "),
    );
  },
);

test(
  "an #optional grind step holds as RestedXP holds it: level 16 before the hard Sludge Fen quests",
  skipIf(skip("Horde")),
  async () => {
    const r = await walk({ ...TAUREN, level: 15, mark: `${BARRENS}#192`, done: [819] });
    assert.equal(ids(r)[0], `${BARRENS}#193`);
  },
);

test(
  "#optional << filter is optional only where its filter applies: Seeking Refuge's turn-in for an Undead",
  skipIf(skip("Horde")),
  async () => {
    const r = await walk({
      faction: "Horde",
      race: "Scourge",
      class: "WARRIOR",
      level: 9,
      show: ["6-12 Tirisfal Glades#69"],
      mark: "6-12 Tirisfal Glades#69",
      inLog: [99144],
      complete: [99144],
    });
    const id = "6-12 Tirisfal Glades#69";
    assert.equal(ids(r)[0], id);
    assert.equal(r.steps[id].optional, false);
  },
);

test(
  "filtered and later instruction lines are kept in the step text",
  skipIf(skip("Horde")),
  async () => {
    const r = await walk({ ...TAUREN, level: 28, show: [`${HILLSBRAD}#17`, `${NEEDLES}#104`] });
    assert.match(r.steps[`${HILLSBRAD}#17`].text ?? "", /Lydon/);
    assert.match(r.steps[`${NEEDLES}#104`].text ?? "", /Hagar Lightninghoof/);
  },
);

test(
  "a .goto << filter leaves the point to the characters it applies to",
  skipIf(skip("Horde")),
  async () => {
    const r = await walk({
      faction: "Horde",
      race: "Skyborne",
      class: "WARRIOR",
      level: 10,
      show: ["9-13 Zephras Isle V2#187"],
    });
    const p = r.steps["9-13 Zephras Isle V2#187"].point;
    assert.deepEqual([p.uiMapId, p.zx, p.zy], [2521, 0.5681, 0.6111]);
  },
);

test(
  "Test of Faith: the jump off the platform is a step before the turn-in",
  skipIf(skip("Horde")),
  async () => {
    const r = await walk({ ...TAUREN, level: 26, mark: `${NEEDLES}#112`, inLog: [1149] });
    assert.equal(ids(r)[0], `${NEEDLES}#113`);
    assert.deepEqual(
      [r.upcoming[0].point.uiMapId, r.upcoming[0].point.zx, r.upcoming[0].point.zy],
      [1441, 0.264, 0.326],
    );
  },
);

test(
  "Horde guide choices keep the next three Hillsbrad steps in route order",
  skipIf(skip("Horde")),
  async () => {
    for (const [race, cls, silverpine] of [
      ["Tauren", "DRUID", false],
      ["Troll", "HUNTER", false],
      ["Orc", "SHAMAN", false],
      ["Orc", "WARRIOR", true],
      ["Scourge", "ROGUE", true],
      ["Scourge", "PRIEST", true],
    ]) {
      const r = await walk({
        faction: "Horde",
        race,
        class: cls,
        level: 28,
        done: [493],
        knowsFlight: false,
        items: null,
        mark: `${HILLSBRAD}#1`,
        guide: "12-14 Silverpine Forest",
      });
      const who = `${race} ${cls}`;
      assert.equal(r.onChain, silverpine, who);
      assert.deepEqual(
        ids(r),
        [12, 14, 15].map((n) => `${HILLSBRAD}#${n}`),
        who,
      );
      const [a, b, c] = r.upcoming.map((s) => s.position);
      assert.ok(a < b && b < c, who);
    }
  },
);

const guards = (faction) =>
  skipIf(missingFiles([routeFile(faction), join(root, "data/quests", faction)]));
const horde = guards("Horde");
const alliance = guards("Alliance");
const guarded = (c) =>
  walk({
    faction: "Horde",
    class: "WARRIOR",
    prerequisites: true,
    maxXp: 1,
    items: null,
    ...c,
  });
const next = async (c) => (await guarded(c)).upcoming[0]?.id;
const applies = async (c, id) => (await guarded({ ...c, show: [id] })).steps[id].applies;

test("only a Tauren Shaman needs quest 842 at Sergra", horde, async () => {
  const mark = `${BARRENS}#39`;
  const turnIn = { level: 14, mark, inLog: [844], complete: [844] };
  assert.equal(await next({ ...turnIn, race: "Orc", done: [842] }), mark);
  assert.equal(await next({ ...turnIn, ...TAUREN }), mark);
  assert.equal(await applies({ ...turnIn, race: "Tauren", class: "SHAMAN" }, mark), false);
});

test("available quests stay on the Westfall walk", alliance, async () => {
  const mark = "13-15 Westfall#48";
  assert.equal(
    await next({
      faction: "Alliance",
      race: "Human",
      level: 14,
      mark,
      inLog: [9, 38, 103],
    }),
    mark,
  );
});

test("Coarse Thread stays on the walk with The Chill of Death in the log", horde, async () => {
  const mark = "6-12 Tirisfal Glades#117";
  assert.equal(await next({ race: "Scourge", level: 8, mark, inLog: [375] }), mark);
});

test(
  "negative complete IDs keep the Shimmering Flats objectives ahead of their turn-ins",
  horde,
  async () => {
    assert.equal(
      await next({
        ...TAUREN,
        level: 29,
        mark: `${NEEDLES}#187`,
        inLog: [1110, 1104, 1105],
      }),
      `${NEEDLES}#188`,
    );
  },
);

test("solo Durotar skips dungeon steps and offers the alternative", horde, async () => {
  const step = (n) => `10-12 Durotar#${n}`;
  const orc = {
    race: "Orc",
    level: 12,
    mark: step(80),
    inLog: [5726, 832],
    complete: [832],
  };
  const r = await guarded({ ...orc, show: [step(82)] });
  assert.ok(![80, 81, 82].map(step).includes(ids(r)[0]));
  assert.equal(r.steps[step(82)].applies, false);
  const shaman = {
    race: "Orc",
    class: "SHAMAN",
    level: 11,
    inLog: [5726],
    complete: [5726],
  };
  assert.equal(await applies(shaman, step(60)), false);
  assert.equal(await applies(shaman, step(61)), true);
});

test(
  "the escort requires a group while the Bruuz guard applies only to certain classes",
  horde,
  async () => {
    const escort = "17-22 Stonetalon/Barrens/Ashenvale#252";
    const bruuz = "17-22 Stonetalon/Barrens/Ashenvale#70";
    const druid = { ...TAUREN, level: 20 };
    assert.equal(await applies(druid, escort), false);
    assert.equal(await applies({ ...druid, group: true }, escort), true);
    assert.equal(await applies(druid, bruuz), true);
    assert.equal(await applies({ ...druid, class: "WARRIOR" }, bruuz), false);
  },
);

test("purchases and profession quests require enough money and skill", horde, async () => {
  const buy = {
    race: "Troll",
    class: "MAGE",
    level: 9,
    mark: "6-10 Durotar#130",
    inLog: [825],
  };
  assert.notEqual(await next({ ...buy, money: 500 }), buy.mark);
  assert.equal(await next({ ...buy, money: 100000 }), buy.mark);
  const skin = { ...TAUREN, level: 11, mark: "6-12 Mulgore#209" };
  assert.notEqual(await next({ ...skin, skills: {} }), skin.mark);
  assert.equal(await next({ ...skin, skills: { skinning: 1 } }), skin.mark);
});

test(
  "Seeking Refuge stays on the level 8 Warrior walk and is optional for a Paladin",
  horde,
  async () => {
    const mark = "6-12 Tirisfal Glades#69";
    const scourge = { race: "Scourge", level: 8, show: [mark] };
    const warrior = await guarded({
      ...scourge,
      mark,
      inLog: [99144],
      complete: [99144],
    });
    assert.equal(warrior.steps[mark].optional, false);
    assert.equal(ids(warrior)[0], mark);
    const paladin = await guarded({ ...scourge, class: "PALADIN" });
    assert.equal(paladin.steps[mark].optional, true);
  },
);

test("the season-zero Northshire walk includes the shared quests", alliance, async () => {
  const r = await guarded({
    faction: "Alliance",
    race: "Human",
    level: 4,
    guide: "1-6 Northshire",
  });
  for (const q of ["accept:18", "turnin:18", "accept:3903", "accept:6", "complete:15"])
    assert.ok(r.named.includes(q), q);
});

test("Skyborne reward options leave an open turn-in for each class", alliance, async () => {
  for (const [cls, level, quest, id] of [
    ["PALADIN", 8, 92528, "1-9 Zephras Isle V2#229"],
    ["SHAMAN", 12, 92880, "9-13 Zephras Isle V2#225"],
  ]) {
    const r = await guarded({
      faction: "Alliance",
      race: "Skyborne",
      class: cls,
      level,
      inLog: [quest],
      complete: [quest],
      show: [id],
    });
    assert.ok(r.steps[id].open.includes(`turnin:${quest}=open`), cls);
  }
});

test("the Undercity zone guard and its reverse skip opposite maps", horde, async () => {
  const trip = {
    race: "Scourge",
    level: 13,
    mark: "12-14 Silverpine Forest#73",
    inLog: [6321],
    complete: [6321],
  };
  assert.notEqual(await next({ ...trip, map: 1458 }), trip.mark);
  assert.equal(await next({ ...trip, map: 1421 }), trip.mark);
  const orc = {
    race: "Orc",
    level: 11,
    inLog: [91920],
    mark: "10-12 Tirisfal (Orc/Troll)#40",
  };
  assert.equal(await applies({ ...orc, map: 1458 }, orc.mark), true);
  assert.equal(await applies({ ...orc, map: 1420 }, orc.mark), false);
});

test("leaving Shen'dar Village skips the subzone turn-in", horde, async () => {
  const trip = {
    race: "Skyborne",
    level: 6,
    mark: "1-9 Zephras Isle V2#169",
    inLog: [92553, 92517],
    complete: [92553],
  };
  assert.equal(await next({ ...trip, area: 16624 }), trip.mark);
  assert.notEqual(await next({ ...trip, area: 16626 }), trip.mark);
});
