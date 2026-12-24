import assert from "node:assert/strict";
import { copyFileSync, cpSync, mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { addonRoot } from "../tools/config.mjs";
import { uiMapFrames } from "../tools/forever/maps.mjs";
import { globalAsJson } from "../tools/lua.mjs";
import { compileInstalled } from "../tools/route.mjs";
import { aggregateInputs, auditFaction } from "../tools/route-audit.mjs";
import { summary } from "../tools/route-bench.mjs";
import { tempDir } from "./temp-dir.mjs";

const fixtures = join(import.meta.dirname, "fixtures");
const AREAS = "    [17] = 1413, -- The Barrens\n    [215] = 1412, -- Mulgore\n";
const FRAMES = uiMapFrames(
  "Name_lang,ID,ParentUiMapID,System,Type\nMulgore,1412,1414,0,3",
  "UiMin_0,UiMin_1,UiMax_0,UiMax_1,Region_0,Region_1,Region_3,Region_4,UiMapID,OrderIndex,MapID\n0,0,1,1,-3835.4,-3675,266.7,2479.2,1412,0,1",
);

const write = (file, text) => {
  mkdirSync(join(file, ".."), { recursive: true });
  writeFileSync(file, text);
};

/** An addon folder with the real Tauracle files, empty quest data, one Horde guide a file and QuestieDB's tables. */
function addonFolder(t) {
  const dir = tempDir(t, "taur-route-inputs-");
  cpSync(join(addonRoot, "Tauracle"), join(dir, "Tauracle"), { recursive: true });
  write(join(dir, "Tauracle", "Generated", "Plan.lua"), "local _, ns = ...\nns.GeneratedPlan = {}");
  for (const f of ["Zones.lua", "Mobs.lua", "Travel.lua", "End.lua"])
    write(join(dir, "Tauracle_Data", f), "");
  write(
    join(dir, "Tauracle_Data", "Quests.lua"),
    'TauracleData.quests = { digits = "", offset = 0, fields = {}, first = {}, npcFlags = {}, drops = {}, quest = {}, npc = {}, object = {}, item = {}, factions = {} }',
  );
  write(join(dir, "Tauracle_Data", "Begin.lua"), "TauracleData = { zones = {} }");
  const route = join(dir, "Tauracle_RouteHorde");
  write(
    join(route, "Route.lua"),
    'local _, ns = ...\nns.GeneratedRoute = { guides = { { name = "R", steps = {} } } }',
  );
  write(
    join(route, "Aggregate.lua"),
    'local _, ns = ...\nns.GeneratedAggregate = { factions = { Horde = { { name = "A", steps = {} } } } }',
  );
  const questie = join(dir, "Tauracle_QuestieDB", "support", "Forever");
  write(join(questie, "Zones", "areaIdToUiMapId.lua"), AREAS);
  mkdirSync(join(questie, "QuestXP"));
  for (const f of ["xpDB-classic.lua", "xpDB-traces.lua"])
    copyFileSync(join(fixtures, "questxp", f), join(questie, "QuestXP", f));
  return dir;
}

test("the audit walks the shipped guides, or the ones it is given, and offers the shipped ones as arrows either way", async (t) => {
  const addons = addonFolder(t);
  const loaded = (options) =>
    auditFaction("Horde", {
      addons,
      frames: FRAMES,
      ...options,
      afterLoad: async (lua) => {
        await lua.doString(`__names = {}
for _, r in ipairs(__routes) do __names[#__names + 1] = r.source .. ":" .. r.guides[1].name end
for _, k in ipairs({ "route", "aggregate" }) do __names[#__names + 1] = "arrow:" .. (__arrows[k] and __arrows[k][1].name or "none") end`);
        return globalAsJson(lua, "__names");
      },
    });
  assert.deepEqual(await loaded(), ["route:R", "aggregate:A", "arrow:R", "arrow:A"]);
  assert.deepEqual(await loaded({ aggregate: false }), ["route:R", "arrow:R", "arrow:none"]);
  const routes = '{ { source = "given", guides = { { name = "G", steps = {} } } } }';
  assert.deepEqual(await loaded({ routes }), ["given:G", "arrow:R", "arrow:A"]);
  assert.deepEqual(await loaded({ routes, aggregate: false }), ["given:G", "arrow:R", "arrow:A"]);
  await assert.rejects(
    auditFaction("Alliance", { addons, frames: FRAMES }),
    /missing .*Route\.lua/,
  );
});

test("the audit reads the compiler's zone, area and quest XP tables from the addon folder it is given", async (t) => {
  const addons = addonFolder(t);
  const inputs = await aggregateInputs("Horde", {
    addons,
    store: join(addons, "no-store"),
    reputation: false,
  });
  assert.deepEqual(Object.keys(inputs), ["maps", "leveling", "zones", "areas", "xp", "forever"]);
  assert.deepEqual(Object.keys(inputs.maps), ["Horde"]);
  assert.equal(inputs.zones.get("The Barrens"), 1413);
  assert.deepEqual(
    [...inputs.areas],
    [
      [17, 1413],
      [215, 1412],
    ],
  );
  assert.deepEqual(inputs.xp.get(101), [12, 875]);
  assert.ok(inputs.leveling.factions.Horde.length > 0);
  assert.equal(inputs.forever.quests.size, 0);
});

test("the installed guides compile with the quest ids of the maps, the extra guides only when there are any", (t) => {
  const addons = tempDir(t, "taur-route-installed-");
  cpSync(join(fixtures, "addons", "RXPGuides"), join(addons, "RXPGuides"), { recursive: true });
  write(join(addons, "QuestieDB", "support", "Forever", "Zones", "areaIdToUiMapId.lua"), AREAS);
  const compile = (maps) =>
    compileInstalled(addons, maps, { frames: null, store: join(addons, "no-store") });
  const without = compile([]).report;
  const known = compile([{ quests: [{ id: 747, name: "A" }] }, {}, { quests: [{ id: 747 }] }]);
  assert.equal(without.extra, 0);
  assert.ok(without.extraSkipped > 0);
  assert.ok(known.report.extra > 0);
  assert.equal(known.report.hash, without.hash);
});

test("a run summary averages each source over its runs and keeps the fullest log", () => {
  const level = {
    seconds: 3600,
    travel: 1800,
    quest: 900,
    turnins: 4,
    stops: 2,
    zones: 1,
    deaths: 1,
    death: 360,
  };
  const blank = Object.fromEntries(
    ["kill", "grind", "crossings", "flights", "held", "accepts", "overHold", "overSolo"].map(
      (k) => [k, 0],
    ),
  );
  const run = (o) => ({
    source: "route",
    from: 1,
    to: 30,
    levels: { 5: { ...blank, ...level, ...o } },
    quests: [],
    orphans: [],
    skipped: [],
  });
  const out = summary([
    { ...run({}), fullest: 12 },
    { ...run({ zones: 3, held: 2 }), fullest: 9 },
  ]);
  assert.deepEqual(out, {
    route: {
      runs: 2,
      hours: 1,
      xpPerHour: 900,
      zones: 2,
      crossings: 0,
      perStop: 2,
      travelShare: 0.5,
      held: 1,
      orphans: 0,
      skipped: 0,
      overHold: 0,
      overSolo: 0,
      deaths: 1,
      deathHours: 0.1,
      fullest: 12,
    },
  });
  assert.deepEqual(Object.keys(out.route).slice(0, 3), ["runs", "hours", "xpPerHour"]);
});
