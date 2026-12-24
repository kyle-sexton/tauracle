import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { addonRoot, defaultStoreDir } from "../tools/config.mjs";
import { readAbsentMobs, readGroupedMobs } from "../tools/data.mjs";
import { globalAsJson } from "../tools/lua.mjs";
import { auditFaction, defaultFrames, toLua } from "../tools/route-audit.mjs";
import { skipIf } from "./skip-if.mjs";

const frames = defaultFrames();
const storeNpcs = join(defaultStoreDir, "npc.jsonl");
const missing = (faction) =>
  (frames
    ? existsSync(storeNpcs)
      ? [
          join(`Tauracle_Route${faction}`, "Route.lua"),
          join(`Tauracle_Route${faction}`, "Aggregate.lua"),
          join("Tauracle_Data", "Mobs.lua"),
        ].find((f) => !existsSync(join(addonRoot, f)))
      : "no vetted store"
    : "no client map frames") ?? false;

const INNKEEPER = 128;

/** The store's innkeepers: { name, map, x, y, react: [alliance, horde] }. */
const innkeepers = () =>
  readFileSync(storeNpcs, "utf8")
    .split("\n")
    .filter((l) => l.includes('"npcFlags"'))
    .map((l) => JSON.parse(l).fields)
    .filter((f) => f.extra.npcFlags & INNKEEPER && f.spawns?.length && f.extra.react)
    .map((f) => ({
      name: f.name,
      map: f.spawns[0].uiMapId,
      x: f.spawns[0].x / 100,
      y: f.spawns[0].y / 100,
      react: f.extra.react,
    }));

/** { [map]: { [npcId]: true } } for each mob of Classic the quest database spawns once: one creature, unless listed as coming in groups. */
function spawnedOnce() {
  const out = {};
  const grouped = readGroupedMobs();
  for (const line of readFileSync(storeNpcs, "utf8")
    .split("\n")
    .filter((l) => l.includes('"questie"'))) {
    const { id, fields, conflicts = [] } = JSON.parse(line);
    if (grouped.has(id) || !(fields.extra?.firstseenpatch < 12000)) continue;
    const spawns = conflicts.find((c) => c.field === "spawns")?.values.questie ?? [];
    if (spawns.length === 1 && fields.spawns?.some((s) => s.uiMapId === spawns[0].uiMapId)) {
      out[spawns[0].uiMapId] ??= {};
      out[spawns[0].uiMapId][id] = true;
    }
  }
  return out;
}

/** Each step some character of the faction walks, with the line its point gives a warrior of the level the step opens at. */
const LINES = `
local ns, api, log = __addon_ns, __addon_ns.ClientApi, __env.log
local Applies = ns.RouteFilter.Applies
__env.setClass("WARRIOR")
local contexts = {}
for _, variant in ipairs({ "standard", "survival" }) do
  for _, race in ipairs(__races) do
    for _, class in ipairs({ "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }) do
      contexts[#contexts + 1] = { class = class, race = race, faction = __faction, game = "FOREVER", gender = "MALE", locale = "enUS", variant = variant, mode = "fast", skipped = {} }
    end
  end
end
local starting = {}
for _, z in pairs(TauracleData.zones) do if z[2] == 0 and z[4] > 0 then starting[z[1]] = z[3] < 10 or z[4] <= 25 end end
local function roaming(mob)
  return (mob.rank == "rare" or mob.rank == "rareelite" or mob.rank == "boss" or mob.maxLevel == 9999) and #(ns.Mobs:Spawns(mob.id) or {}) > 1
end
__rows, __towns = {}, {}
for _, r in ipairs(__routes) do
  for _, g in ipairs(r.guides) do
    for i, s in ipairs(g.steps) do
      local ctx
      for _, c in ipairs(contexts) do
        if not ctx and (g.variant == nil or g.variant == c.variant) and (g.faction == nil or g.faction == c.faction) and Applies(g.filter, c) and Applies(s.filter, c) then ctx = c end
      end
      local p = ctx and ns.RoutePort.MapPoint(s.point, api.MapPosFromWorld)
      if ctx then
        local e = s.elements[1] or {}
        local info = e.questId and __env.info(e.questId)
        local level = math.max(g.from or tonumber(string.match(g.name or "", "^(%d+)")) or 1, tonumber(info and info.requiredLevel) or 0)
        log.level, ctx.level, log.inLog = level, level, {}
        for _, x in ipairs(s.elements) do if x.questId and x.kind == "complete" then log.inLog[x.questId] = true end end
        local line, name, crowd
        if p then line, name = __env.holds:Nearby(p, level, __faction, ns.Facade.Route:Targets(s, ctx)) end
        if line then
          local w, h = api.MapSize(p.uiMapId)
          local pull = ns.Threat.Standing({ spot = p, width = w, height = h, level = level, faction = __faction, source = ns.Mobs, targets = ns.Facade.Route:Targets(s, ctx) })
          local once, counted = __once[p.uiMapId] or {}, { [pull.target.id] = 1 }
          for _, add in ipairs(pull.adds) do
            counted[add.mob.id] = (counted[add.mob.id] or 0) + 1
            if roaming(add.mob) or (once[add.mob.id] and counted[add.mob.id] > 1) then crowd = add.mob.name end
          end
        end
        __rows[#__rows + 1] = { source = r.source, guide = g.name, step = i, questId = e.questId, kind = e.kind, level = level, line = line, name = name, crowd = crowd,
          map = p and p.uiMapId, x = p and p.x, y = p and p.y, starting = p and starting[p.uiMapId] or nil }
        log.inLog = {}
      end
    end
  end
end
for _, t in ipairs(__inns) do
  local w, h = api.MapSize(t.map)
  if w and starting[t.map] then
    local a = ns.Threat.Around({ spot = { uiMapId = t.map, x = t.x, y = t.y }, width = w, height = h, level = 1, faction = __faction, source = ns.Mobs })
    __towns[#__towns + 1] = { name = t.name, text = a.text }
  end
end
__absent = {}
for _, id in ipairs(__ids) do __absent[tostring(id)] = ns.Mobs:Spawns(id) and #ns.Mobs:Spawns(id) or 0 end
__sethir = __env.holds:Assess(2242, 11) or {}`;

const read = {};
const linesOf = (faction) => {
  read[faction] ??= auditFaction(faction, {
    frames,
    afterLoad: async (lua) => {
      const side = faction === "Horde" ? 1 : 0;
      await lua.doString(`__ids = {${[89, 217049, ...readAbsentMobs()].join(",")}}`);
      await lua.doString(`__inns = ${toLua(innkeepers().filter((i) => i.react[side] === 1))}`);
      await lua.doString(`__once = ${toLua(spawnedOnce())}`);
      await lua.doString(LINES);
      return {
        rows: await globalAsJson(lua, "__rows"),
        standing: await globalAsJson(lua, "__absent"),
        towns: await globalAsJson(lua, "__towns"),
        sethir: await globalAsJson(lua, "{ held = __sethir.held, text = __sethir.text }"),
      };
    },
  });
  return read[faction];
};

for (const faction of ["Horde", "Alliance"]) {
  test(
    `${faction}: under a third of the route's steps name a danger, and none a roaming, summoned or event mob`,
    skipIf(missing(faction)),
    async (t) => {
      const { rows, standing } = await linesOf(faction);
      for (const source of ["aggregate", "route"]) {
        const steps = rows.filter((r) => r.source === source);
        const named = steps.filter((r) => r.line);
        const counts = Object.entries(Object.groupBy(named, (r) => r.line.replace(/\).*/, ")")))
          .map(([name, list]) => [name, list.length])
          .sort((a, b) => b[1] - a[1]);
        t.diagnostic(
          `${source}: ${named.length} of ${steps.length} steps name a danger; most: ${counts
            .slice(0, 10)
            .map(([name, n]) => `${name} ${n}`)
            .join(", ")}`,
        );
        assert.ok(
          named.length > 0 && named.length < steps.length / 3,
          `${source}: ${named.length} of ${steps.length}`,
        );
        assert.deepEqual(
          named.filter((r) =>
            /^(Infernal|Mirror Image|Minion of Omen|Omen|Anachronos)$/.test(r.name),
          ),
          [],
        );
        assert.ok(
          named.filter((r) => r.name === "The Windreaver").length <= 5,
          "one roaming rare elite is named only at its spawn",
        );
        assert.deepEqual(
          named.filter((r) => /level (9999|-|0)/.test(r.line)),
          [],
        );
        assert.deepEqual(
          named.filter((r) => r.crowd),
          [],
          "one creature, spawned once or listed at several points, is counted once",
        );
      }
      assert.deepEqual(
        Object.entries(standing).filter(([, n]) => n),
        [],
        "Infernal, Mirror Image and the absent list stand nowhere",
      );
    },
  );

  test(
    `${faction}: no elite far above the zone stands in a friendly starting town`,
    skipIf(missing(faction)),
    async (t) => {
      const { rows, towns } = await linesOf(faction);
      t.diagnostic(`${towns.length} inns: ${towns.map((x) => x.name).join(", ")}`);
      assert.ok(towns.length >= 6, `${towns.length} inns`);
      assert.deepEqual(
        towns.filter((x) => /\((\w*elite|boss), /.test(x.text)),
        [],
        "at an inn the faction may use, in a zone that begins under 10 or ends by 25",
      );
      const ends = rows.filter(
        (r) => (r.kind === "accept" || r.kind === "turnin") && r.starting && r.level <= 25,
      );
      const far = ends.filter(
        (r) =>
          Number(/level (\d+) (?:rare )?(?:elite|boss)/.exec(r.line ?? "")?.[1] ?? 0) >
          r.level + 20,
      );
      assert.ok(ends.length > 300, `${ends.length} steps`);
      assert.deepEqual(
        Object.entries(
          Object.groupBy(
            far,
            (r) => `${r.name} at ${r.map} ${(r.x * 100).toFixed(1)},${(r.y * 100).toFixed(1)}`,
          ),
        ).map(([k, v]) => `${k}: ${v.length}`),
        [],
        "where a quest is taken or handed in there",
      );
    },
  );
}

test(
  "Horde: a lone elite standing on a step is named until the player outlevels it",
  skipIf(missing("Horde")),
  async () => {
    const { rows } = await linesOf("Horde");
    const bulwark = rows.filter((r) => r.line?.startsWith("Fallen Hero (level 60 elite)"));
    assert.ok(bulwark.length > 0 && bulwark.every((r) => r.level <= 60));
  },
);

test(
  "Alliance: the step that sends the player to kill Hogger names him",
  skipIf(missing("Alliance")),
  async () => {
    const { rows } = await linesOf("Alliance");
    const hunt = rows.filter((r) => r.questId === 176 && r.kind === "complete");
    assert.ok(hunt.length > 1);
    assert.deepEqual(
      hunt.filter((r) => r.name !== "Hogger"),
      [],
    );
  },
);

test(
  "Alliance: a mob that comes in groups keeps its warnings, though the quest database lists one spawn",
  skipIf(missing("Alliance")),
  async () => {
    const { rows, sethir } = await linesOf("Alliance");
    assert.ok(
      sethir.held && /with \d+ Minion of Sethir/.test(sethir.text),
      `quest 2242 at 11: ${sethir.text}`,
    );
    const water = rows.filter((r) => r.questId === 6122 && r.kind === "complete");
    assert.ok(water.length > 1);
    assert.deepEqual(
      water.filter((r) => !/^Stormscale .* and \d+ more nearby$/.test(r.line ?? "")),
      [],
    );
  },
);

/** The step frame's danger line for a step on a quest whose arrow stands at __case, the player 200 yards west of it. */
const FRAME = `
local ns, api, log = __addon_ns, __addon_ns.ClientApi, __env.log
log.level = __case.level
local at = { uiMapId = __case.map, x = __case.x, y = __case.y }
local width = api.MapSize(at.uiMapId)
api.PlayerMapPosition = function() return at.uiMapId, at.x - 200 / width, at.y end
api.YardsBetween = function(a, b)
  local w, h = api.MapSize(a.uiMapId)
  return a.uiMapId == b.uiMapId and math.sqrt(((a.x - b.x) * w) ^ 2 + ((a.y - b.y) * h) ^ 2) or nil
end
api.PlayerFaction = function() return "Horde" end
api.IsQuestInLog = function(q) return q == __case.quest end
api.AlertSound = function() end
ns.Alert, ns.ThreatHolds = nil, __env.holds
ns.Arrow = { target = at }
ns.RouteLine = { step = { elements = { { kind = "complete", questId = __case.quest } } }, SetDanger = function() end }
ns.Facade.Route = { Kills = function() return {} end }
ns.DangerPins:Check()
__line = ns.DangerPins.shown`;

const lineAt = (c) =>
  auditFaction("Horde", {
    frames,
    afterLoad: async (lua, load) => {
      lua.global.set(
        "__src",
        readFileSync(join(addonRoot, "Tauracle_Data", "Survival.lua"), "utf8"),
      );
      await lua.doString("assert(load(__src))()");
      for (const f of [
        "Sources/TauracleData/World.lua",
        "Sources/RestedXP/Survival.lua",
        "Features/Survival/Dangers.lua",
      ])
        await load(join(addonRoot, "Tauracle", f), `Tauracle/${f}`);
      await lua.doString(
        "__addon_ns.Sources:Register(__addon_ns.SourceAdapters.RestedXPSurvival); __addon_ns.Sources:Load()",
      );
      await lua.doString(`__case = ${toLua(c)}`);
      await lua.doString(FRAME);
      return lua.global.get("__line");
    },
  });

test(
  "the elites that patrol 30 yards from the Slitherblade naga of Other Fish to Fry (6143) are named, before the naga",
  skipIf(missing("Horde")),
  async () => {
    assert.match(
      String(await lineAt({ quest: 6143, level: 34, map: 1443, x: 0.326, y: 0.23 })),
      /^Deepstrider Searcher and Deepstrider Giant \(elite patrols, lvl 38-40\) at the step\. Slitherblade/,
    );
    assert.match(
      String(await lineAt({ quest: 6143, level: 34, map: 1443, x: 0.354, y: 0.286 })),
      /^Deepstrider Searcher and Deepstrider Giant \(elite patrols, lvl 38-40\) at the step\. Slitherblade/,
    );
  },
);

test(
  "the Abominable Greench is named near the snowfield he walks, though he counts in no pull",
  skipIf(missing("Horde")),
  async () => {
    assert.match(
      String(await lineAt({ quest: 1136, level: 34, map: 1416, x: 0.36, y: 0.7 })),
      /^The Abominable Greench \(elite patrol, lvl 36\)/,
    );
  },
);
