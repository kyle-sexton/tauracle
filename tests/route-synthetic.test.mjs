import assert from "node:assert/strict";
import { cpSync, mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { addonRoot } from "../tools/config.mjs";
import { uiMapFrames } from "../tools/forever/maps.mjs";
import { byNumber } from "../tools/order.mjs";
import { auditFaction, toLua } from "../tools/route-audit.mjs";
import { benchFaction } from "../tools/route-bench.mjs";
import { tempDir } from "./temp-dir.mjs";

const DUROTAR = 1411;
const FRAMES = uiMapFrames(
  `Name_lang,ID,ParentUiMapID,Flags,Type\nDurotar,${DUROTAR},1414,2,3\nKalimdor,1414,947,0,2`,
  `UiMin_0,UiMin_1,UiMax_0,UiMax_1,Region_0,Region_1,Region_3,Region_4,OrderIndex,MapID,UiMapID\n0,0,1,1,-1716,-7250,1808,-1962,0,1,${DUROTAR}`,
);
const HUMAN = 1;
const ORC = 2;
const ALLIANCE_SKYBORNE = 2 ** 32;
const HORDE_SKYBORNE = 2 ** 33;
const UNKNOWN_RACE = 2 ** 34;
const RACES_BY_QUEST = {
  1: 0,
  2: ORC,
  3: HUMAN,
  4: HUMAN + ORC,
  5: ALLIANCE_SKYBORNE,
  6: HORDE_SKYBORNE,
  7: HUMAN + HORDE_SKYBORNE,
  8: UNKNOWN_RACE,
  9: HUMAN + UNKNOWN_RACE,
};

const accept = (questId) => ({
  elements: [{ kind: "accept", questId }],
  guards: [],
  warnings: [],
  point: { uiMapId: DUROTAR, zx: 0.5, zy: 0.5, space: "map" },
});

function builtAddons(t, faction, overrides = "") {
  const root = tempDir(t, "tauracle-route-");
  const write = (path, text) => {
    mkdirSync(join(root, path, ".."), { recursive: true });
    writeFileSync(join(root, path), text);
  };
  cpSync(join(addonRoot, "Tauracle"), join(root, "Tauracle"), { recursive: true });
  write(
    "Tauracle/Generated/Plan.lua",
    "local _, ns = ...\nns.GeneratedPlan = { plans = {}, defaults = {} }",
  );
  for (const file of ["Begin", "Zones", "Mobs", "Travel", "Quests", "End"])
    write(`Tauracle_Data/${file}.lua`, file === "Begin" ? "TauracleData = { zones = {} }" : "");
  const quests = Object.fromEntries(
    Object.entries(RACES_BY_QUEST).map(([id, races]) => [
      id,
      { id: Number(id), name: `Quest ${id}`, level: 1, races, objectives: [] },
    ]),
  );
  const guides = [
    {
      name: "Synthetic",
      faction,
      variant: "standard",
      defaultfor: faction,
      from: 1,
      to: 2,
      steps: Object.keys(quests).map((id) => accept(Number(id))),
    },
  ];
  write(
    `Tauracle_Route${faction}/Route.lua`,
    `local _, ns = ...
local quests = ${toLua(quests)}
local source = __addon_ns.SourceAdapters.TauracleData.provides.QuestSource
source.Quest = function(_, id) return quests[id] end
source.Npc = function() return nil end
source.Prerequisites = function() return nil end
source.Xp = function() return nil end
ns.GeneratedRoute = { guides = ${toLua(guides)} }
${overrides}`,
  );
  return root;
}

for (const [faction, otherFactionQuests] of [
  ["Horde", [3, 5]],
  ["Alliance", [2, 6]],
])
  test(`the ${faction} audit flags exactly the quests whose known races all belong to the other faction`, async (t) => {
    const { findings } = await auditFaction(faction, {
      addons: builtAddons(t, faction),
      frames: FRAMES,
      aggregate: false,
    });
    const flagged = findings.filter((f) => f.kind === "quest-other-faction").map((f) => f.questId);
    assert.deepEqual([...new Set(flagged)].sort(byNumber), otherFactionQuests);
  });

for (const [elementState, expected] of [
  ["done", { iterations: 1, stuck: undefined }],
  ["open", { iterations: 5, stuck: "Synthetic#1:accept:1:nil" }],
])
  test(`the bench stops on a step it cannot leave whose element stays ${elementState}`, async (t) => {
    const addons = builtAddons(
      t,
      "Horde",
      `__addon_ns.RoutePort.Current = function(steps) return steps[1] end
__addon_ns.RoutePort.Element = function() return "${elementState}" end`,
    );
    writeFileSync(
      join(addons, "Tauracle_RouteHorde", "Aggregate.lua"),
      "local _, ns = ...\nns.GeneratedAggregate = { factions = { Horde = {} } }",
    );
    const [run] = await benchFaction("Horde", {
      addons,
      frames: FRAMES,
      sources: ["route"],
      starts: [["Orc", "WARRIOR"]],
      facts: { xp: {}, counts: {} },
      to: 2,
    });
    assert.deepEqual({ iterations: run.iterations, stuck: run.stuck }, expected);
  });
